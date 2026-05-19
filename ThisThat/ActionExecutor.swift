//
//  ActionExecutor.swift
//  ThisThat
//
//  Autopilot execution layer. ThisThat decides what should happen
//  (Codex MCP action -> AX/visual-coordinate resolution -> workflow
//  state); CUA Driver Core handles the low-level macOS input delivery.
//

import AppKit
import CuaDriverCore
import Foundation

enum ActionExecutorError: Error, LocalizedError {
    case targetAppUnavailable
    case unparseableKeyboardShortcut(String)
    case invalidScrollDirection(String)
    case highlightedTextRangeUnavailable
    case fileUnavailable(String)
    case fileSelectionNotConfirmed(String)

    var errorDescription: String? {
        switch self {
        case .targetAppUnavailable:
            return "No target app is available for this autopilot action."
        case .unparseableKeyboardShortcut(let shortcutString):
            return "Couldn't parse keyboard shortcut \"\(shortcutString)\"."
        case .invalidScrollDirection(let direction):
            return "Invalid scroll direction \"\(direction)\"."
        case .highlightedTextRangeUnavailable:
            return "The highlighted text range is no longer available."
        case .fileUnavailable(let path):
            return "File is not readable or does not exist: \(path)"
        case .fileSelectionNotConfirmed(let path):
            return "Selected file path but could not confirm the native Open panel closed: \(path)"
        }
    }
}

@MainActor
final class ActionExecutor {

    struct FileSelectionResult {
        let path: String
        let filename: String
        let confirmedOpen: Bool
        let panelClosed: Bool
        let confirmationMethod: String
        let attemptCount: Int
    }

    static let shared = ActionExecutor()

    private let postActivationSettleSeconds: TimeInterval = 0.08
    private let postForegroundActivationSettleSeconds: TimeInterval = 0.35
    private var pendingTextReplacementRangeByProcessIdentifier: [pid_t: CFRange] = [:]

    // MARK: - Public API

    func click(
        atGlobalScreenPoint globalScreenPoint: CGPoint,
        activatingTargetApp targetApp: NSRunningApplication? = nil
    ) async throws {
        try AXInput.requireAuthorized()

        let targetApplication = try targetApplication(for: targetApp)
        try await activateTargetApplicationIfNeeded(targetApplication)

        let targetProcessIdentifier = targetApplication.processIdentifier
        let cuaScreenPoint = convertGlobalAppKitPointToCuaScreenPoint(globalScreenPoint)

        try MouseInput.click(
            at: cuaScreenPoint,
            toPid: targetProcessIdentifier,
            button: .left,
            count: 1,
            useFrontmostHIDPath: true
        )
        print("[ActionExecutor] CUA clicked pid=\(targetProcessIdentifier) at \(cuaScreenPoint)")
        NotificationCenter.default.post(name: .thisThatUserInterfaceClickExecuted, object: nil)
    }

    func rightClick(
        atGlobalScreenPoint globalScreenPoint: CGPoint,
        activatingTargetApp targetApp: NSRunningApplication? = nil
    ) async throws {
        try await click(
            atGlobalScreenPoint: globalScreenPoint,
            activatingTargetApp: targetApp,
            button: .right,
            count: 1
        )
    }

    func doubleClick(
        atGlobalScreenPoint globalScreenPoint: CGPoint,
        activatingTargetApp targetApp: NSRunningApplication? = nil
    ) async throws {
        try await click(
            atGlobalScreenPoint: globalScreenPoint,
            activatingTargetApp: targetApp,
            button: .left,
            count: 2
        )
    }

    func moveMouse(
        toGlobalScreenPoint globalScreenPoint: CGPoint,
        activatingTargetApp targetApp: NSRunningApplication? = nil
    ) async throws {
        try AXInput.requireAuthorized()

        let targetApplication = try targetApplication(for: targetApp)
        try await activateTargetApplicationIfNeeded(targetApplication)

        let cuaScreenPoint = convertGlobalAppKitPointToCuaScreenPoint(globalScreenPoint)
        guard let event = CGEvent(
            mouseEventSource: nil,
            mouseType: .mouseMoved,
            mouseCursorPosition: cuaScreenPoint,
            mouseButton: .left
        ) else {
            return
        }
        event.post(tap: .cghidEventTap)
        print("[ActionExecutor] moved mouse pid=\(targetApplication.processIdentifier) to \(cuaScreenPoint)")
    }

    func drag(
        fromGlobalScreenPoint startPoint: CGPoint,
        toGlobalScreenPoint endPoint: CGPoint,
        durationMs: Int = 450,
        activatingTargetApp targetApp: NSRunningApplication? = nil
    ) async throws {
        try AXInput.requireAuthorized()

        let targetApplication = try targetApplication(for: targetApp)
        try await activateTargetApplicationIfNeeded(targetApplication)

        let start = convertGlobalAppKitPointToCuaScreenPoint(startPoint)
        let end = convertGlobalAppKitPointToCuaScreenPoint(endPoint)
        let clampedDurationMs = max(80, min(durationMs, 5_000))
        let stepCount = max(3, min(60, clampedDurationMs / 16))
        let stepDelayNanoseconds = UInt64(clampedDurationMs / stepCount) * 1_000_000

        func postMouseEvent(_ type: CGEventType, at point: CGPoint) {
            guard let event = CGEvent(
                mouseEventSource: nil,
                mouseType: type,
                mouseCursorPosition: point,
                mouseButton: .left
            ) else {
                return
            }
            event.post(tap: .cghidEventTap)
        }

        postMouseEvent(.leftMouseDown, at: start)
        for step in 1...stepCount {
            let t = CGFloat(step) / CGFloat(stepCount)
            let point = CGPoint(
                x: start.x + (end.x - start.x) * t,
                y: start.y + (end.y - start.y) * t
            )
            postMouseEvent(.leftMouseDragged, at: point)
            try await Task.sleep(nanoseconds: stepDelayNanoseconds)
        }
        postMouseEvent(.leftMouseUp, at: end)

        print("[ActionExecutor] dragged pid=\(targetApplication.processIdentifier) from \(start) to \(end) durationMs=\(clampedDurationMs)")
        NotificationCenter.default.post(name: .thisThatUserInterfaceClickExecuted, object: nil)
    }

    func pressKeyboardShortcut(
        _ shortcutString: String,
        activatingTargetApp targetApp: NSRunningApplication? = nil
    ) async throws {
        try AXInput.requireAuthorized()

        let targetApplication = try targetApplication(for: targetApp)
        try await activateTargetApplicationIfNeeded(targetApplication)

        let targetProcessIdentifier = targetApplication.processIdentifier
        let hotkeyTokens = try normalizedHotkeyTokens(from: shortcutString)

        try KeyboardInput.hotkey(
            hotkeyTokens,
            toPid: targetProcessIdentifier
        )
        print("[ActionExecutor] CUA pressed shortcut \"\(shortcutString)\" on pid=\(targetProcessIdentifier)")
    }

    func pressKey(
        _ keyName: String,
        activatingTargetApp targetApp: NSRunningApplication? = nil
    ) async throws {
        try AXInput.requireAuthorized()

        let targetApplication = try targetApplication(for: targetApp)
        try await activateTargetApplicationIfNeeded(targetApplication)
        let targetProcessIdentifier = targetApplication.processIdentifier

        if normalizeShortcutToken(keyName) == "delete",
           hasPendingTextReplacementRange(for: targetProcessIdentifier) {
            let focusedElement = try AXInput.focusedElement(pid: targetProcessIdentifier)
            try applyPendingTextReplacementRange(
                processIdentifier: targetProcessIdentifier,
                focusedElement: focusedElement
            )
        }

        try KeyboardInput.press(
            normalizeShortcutToken(keyName),
            toPid: targetProcessIdentifier
        )
        print("[ActionExecutor] CUA pressed key \"\(keyName)\" on pid=\(targetProcessIdentifier)")
    }

    func typeText(
        _ text: String,
        activatingTargetApp targetApp: NSRunningApplication? = nil
    ) async throws {
        try AXInput.requireAuthorized()

        let targetApplication = try targetApplication(for: targetApp)
        try await activateTargetApplicationIfNeeded(targetApplication)

        let targetProcessIdentifier = targetApplication.processIdentifier

        let hasArmedHighlightReplacementRange = hasPendingTextReplacementRange(
            for: targetProcessIdentifier
        )

        do {
            let focusedElement = try AXInput.focusedElement(pid: targetProcessIdentifier)
            if hasArmedHighlightReplacementRange {
                try applyPendingTextReplacementRange(
                    processIdentifier: targetProcessIdentifier,
                    focusedElement: focusedElement
                )
            }
            try AXInput.setAttribute(
                "AXSelectedText",
                on: focusedElement,
                value: text as CFString
            )
            print("[ActionExecutor] CUA inserted \(text.count) characters via AX on pid=\(targetProcessIdentifier)")
        } catch {
            guard !hasArmedHighlightReplacementRange else {
                print("[ActionExecutor] refused key-event fallback because highlighted range could not be applied: \(error)")
                throw ActionExecutorError.highlightedTextRangeUnavailable
            }

            try await pasteTextUsingClipboard(
                text,
                toPid: targetProcessIdentifier
            )
            print("[ActionExecutor] CUA pasted \(text.count) characters via clipboard hotkey on pid=\(targetProcessIdentifier)")
        }
    }

    func setFocusedValue(
        _ value: String,
        activatingTargetApp targetApp: NSRunningApplication? = nil
    ) async throws {
        try AXInput.requireAuthorized()

        let targetApplication = try targetApplication(for: targetApp)
        try await activateTargetApplicationIfNeeded(targetApplication)

        let targetProcessIdentifier = targetApplication.processIdentifier
        let focusedElement = try AXInput.focusedElement(pid: targetProcessIdentifier)

        if hasPendingTextReplacementRange(for: targetProcessIdentifier) {
            try applyPendingTextReplacementRange(
                processIdentifier: targetProcessIdentifier,
                focusedElement: focusedElement
            )
            try AXInput.setAttribute(
                "AXSelectedText",
                on: focusedElement,
                value: value as CFString
            )
            print("[ActionExecutor] CUA replaced highlighted text via setValue payload on pid=\(targetProcessIdentifier)")
            return
        }

        try AXInput.setAttribute(
            "AXValue",
            on: focusedElement,
            value: value as CFString
        )
        print("[ActionExecutor] CUA set focused AXValue on pid=\(targetProcessIdentifier)")
    }

    func scroll(
        direction: String,
        amount: Int = 3,
        by granularity: String = "line",
        activatingTargetApp targetApp: NSRunningApplication? = nil
    ) async throws {
        try AXInput.requireAuthorized()

        let targetApplication = try targetApplication(for: targetApp)
        try await activateTargetApplicationIfNeeded(targetApplication)

        guard let keyName = scrollKeyName(direction: direction, granularity: granularity) else {
            throw ActionExecutorError.invalidScrollDirection("\(direction)/\(granularity)")
        }

        let targetProcessIdentifier = targetApplication.processIdentifier
        let clampedAmount = max(1, min(amount, 50))
        for _ in 0..<clampedAmount {
            try KeyboardInput.press(keyName, toPid: targetProcessIdentifier)
        }
        print("[ActionExecutor] CUA scrolled \(direction) via \(clampedAmount)x \(keyName) on pid=\(targetProcessIdentifier)")
    }

    func openApplication(named applicationName: String) async throws {
        let launchedApplication = try await AppLauncher.launch(
            name: applicationName,
            additionalArguments: remoteDebuggingArgumentsIfChromiumBrowser(applicationName)
        )
        if let runningApplication = NSRunningApplication(processIdentifier: launchedApplication.pid) {
            try await bringApplicationToForeground(runningApplication)
        }
        print("[ActionExecutor] CUA opened app \"\(applicationName)\" pid=\(launchedApplication.pid)")
    }

    func openURL(_ rawURLString: String, preferredApplicationName: String? = nil) async throws {
        let url = normalizedURL(from: rawURLString)
        if let preferredApplicationName, !preferredApplicationName.isEmpty {
            let launchedApplication = try await AppLauncher.launch(
                name: preferredApplicationName,
                urls: [url],
                additionalArguments: remoteDebuggingArgumentsIfChromiumBrowser(preferredApplicationName)
            )
            if let runningApplication = NSRunningApplication(processIdentifier: launchedApplication.pid) {
                try await bringApplicationToForeground(runningApplication)
            }
        } else {
            let launchedApplication = try await launchDefaultApplication(for: url)
            if let runningApplication = NSRunningApplication(processIdentifier: launchedApplication.pid) {
                try await bringApplicationToForeground(runningApplication)
            }
        }

        if let scheme = url.scheme?.lowercased(),
           scheme == "http" || scheme == "https" {
            try await Task.sleep(nanoseconds: 2_000_000_000)
        }

        print("[ActionExecutor] opened URL \(url.absoluteString)")
    }

    func chooseFileInOpenPanel(
        atPath rawPath: String,
        activatingTargetApp targetApp: NSRunningApplication? = nil
    ) async throws -> FileSelectionResult {
        try AXInput.requireAuthorized()

        let expandedPath = (rawPath as NSString).expandingTildeInPath
        guard FileManager.default.isReadableFile(atPath: expandedPath) else {
            throw ActionExecutorError.fileUnavailable(expandedPath)
        }

        let targetApplication = try targetApplication(for: targetApp)
        try await activateTargetApplicationIfNeeded(targetApplication)
        let targetProcessIdentifier = targetApplication.processIdentifier

        try KeyboardInput.hotkey(["cmd", "shift", "g"], toPid: targetProcessIdentifier)
        try await Task.sleep(nanoseconds: 250_000_000)
        try await pasteTextUsingClipboard(expandedPath, toPid: targetProcessIdentifier)
        try await Task.sleep(nanoseconds: 150_000_000)
        try KeyboardInput.press("return", toPid: targetProcessIdentifier)
        try await Task.sleep(nanoseconds: 450_000_000)

        var lastConfirmationMethod = "return_key"
        for attempt in 1...6 {
            try KeyboardInput.press("return", toPid: targetProcessIdentifier)
            try await Task.sleep(nanoseconds: 550_000_000)
            if !isOpenPanelLikelyVisible(for: targetProcessIdentifier) {
                let result = FileSelectionResult(
                    path: expandedPath,
                    filename: URL(fileURLWithPath: expandedPath).lastPathComponent,
                    confirmedOpen: true,
                    panelClosed: true,
                    confirmationMethod: lastConfirmationMethod,
                    attemptCount: attempt
                )
                print("[ActionExecutor] selected and confirmed file in open panel pid=\(targetProcessIdentifier) path=\(expandedPath) method=\(lastConfirmationMethod) attempts=\(attempt)")
                return result
            }

            if let pressedButtonTitle = pressOpenPanelConfirmationButton(for: targetProcessIdentifier) {
                lastConfirmationMethod = "ax_button:\(pressedButtonTitle)"
                try await Task.sleep(nanoseconds: 550_000_000)
                if !isOpenPanelLikelyVisible(for: targetProcessIdentifier) {
                    let result = FileSelectionResult(
                        path: expandedPath,
                        filename: URL(fileURLWithPath: expandedPath).lastPathComponent,
                        confirmedOpen: true,
                        panelClosed: true,
                        confirmationMethod: lastConfirmationMethod,
                        attemptCount: attempt
                    )
                    print("[ActionExecutor] selected and confirmed file in open panel pid=\(targetProcessIdentifier) path=\(expandedPath) method=\(lastConfirmationMethod) attempts=\(attempt)")
                    return result
                }
            }
        }

        print("[ActionExecutor] selected file path but open panel did not close pid=\(targetProcessIdentifier) path=\(expandedPath)")
        throw ActionExecutorError.fileSelectionNotConfirmed(expandedPath)
    }

    func setPendingTextReplacementRange(
        processIdentifier: pid_t,
        location: Int,
        length: Int
    ) {
        guard location >= 0, length > 0 else { return }
        pendingTextReplacementRangeByProcessIdentifier[processIdentifier] = CFRange(
            location: location,
            length: length
        )
        print("[ActionExecutor] armed pending text replacement range pid=\(processIdentifier) location=\(location) length=\(length)")
    }

    private func click(
        atGlobalScreenPoint globalScreenPoint: CGPoint,
        activatingTargetApp targetApp: NSRunningApplication?,
        button: MouseInput.Button,
        count: Int
    ) async throws {
        try AXInput.requireAuthorized()

        let targetApplication = try targetApplication(for: targetApp)
        try await activateTargetApplicationIfNeeded(targetApplication)

        let targetProcessIdentifier = targetApplication.processIdentifier
        let cuaScreenPoint = convertGlobalAppKitPointToCuaScreenPoint(globalScreenPoint)

        try MouseInput.click(
            at: cuaScreenPoint,
            toPid: targetProcessIdentifier,
            button: button,
            count: count,
            useFrontmostHIDPath: true
        )
        print("[ActionExecutor] CUA \(button.rawValue)-clicked pid=\(targetProcessIdentifier) at \(cuaScreenPoint)")
        NotificationCenter.default.post(name: .thisThatUserInterfaceClickExecuted, object: nil)
    }

    // MARK: - Target App

    private func targetApplication(for targetApp: NSRunningApplication?) throws -> NSRunningApplication {
        if let targetApp {
            return targetApp
        }
        if let userTargetAppOverride = AccessibilityTreeResolver.userTargetAppOverride {
            return userTargetAppOverride
        }
        if let frontmostApplication = NSWorkspace.shared.frontmostApplication {
            return frontmostApplication
        }
        throw ActionExecutorError.targetAppUnavailable
    }

    private func activateTargetApplicationIfNeeded(_ targetApplication: NSRunningApplication) async throws {
        if !targetApplication.isActive {
            targetApplication.activate()
            try await Task.sleep(nanoseconds: UInt64(postActivationSettleSeconds * 1_000_000_000))
        }
    }

    private func bringApplicationToForeground(_ targetApplication: NSRunningApplication) async throws {
        targetApplication.unhide()
        targetApplication.activate(options: [.activateAllWindows, .activateIgnoringOtherApps])
        try await Task.sleep(nanoseconds: UInt64(postForegroundActivationSettleSeconds * 1_000_000_000))
        raiseMainWindowIfPossible(for: targetApplication)
        try await Task.sleep(nanoseconds: UInt64(postActivationSettleSeconds * 1_000_000_000))
    }

    private func raiseMainWindowIfPossible(for targetApplication: NSRunningApplication) {
        let processIdentifier = targetApplication.processIdentifier
        guard processIdentifier > 0 else { return }

        let appElement = AXUIElementCreateApplication(processIdentifier)
        AXUIElementSetMessagingTimeout(appElement, 0.2)

        if let focusedWindow = accessibilityWindowAttribute(
            "AXFocusedWindow",
            of: appElement
        ) {
            AXUIElementPerformAction(focusedWindow, kAXRaiseAction as CFString)
            return
        }

        var windowsRef: AnyObject?
        guard AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &windowsRef) == .success,
              let windows = windowsRef as? [AXUIElement],
              let firstWindow = windows.first else {
            return
        }

        AXUIElementPerformAction(firstWindow, kAXRaiseAction as CFString)
    }

    private func accessibilityWindowAttribute(
        _ attributeName: String,
        of element: AXUIElement
    ) -> AXUIElement? {
        var valueRef: AnyObject?
        guard AXUIElementCopyAttributeValue(element, attributeName as CFString, &valueRef) == .success,
              let valueRef else {
            return nil
        }
        return valueRef as! AXUIElement
    }

    private func isOpenPanelLikelyVisible(for processIdentifier: pid_t) -> Bool {
        let appElement = AXUIElementCreateApplication(processIdentifier)
        AXUIElementSetMessagingTimeout(appElement, 0.2)

        return accessibilityDescendants(of: appElement, maxDepth: 6).contains { element in
            guard accessibilityRole(of: element) == kAXButtonRole as String else {
                return false
            }
            let title = accessibilityStringAttribute(kAXTitleAttribute as String, of: element)
                ?? accessibilityStringAttribute(kAXDescriptionAttribute as String, of: element)
                ?? ""
            return Self.openPanelConfirmationButtonTitles.contains(title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
        }
    }

    private func pressOpenPanelConfirmationButton(for processIdentifier: pid_t) -> String? {
        let appElement = AXUIElementCreateApplication(processIdentifier)
        AXUIElementSetMessagingTimeout(appElement, 0.2)

        let candidates = accessibilityDescendants(of: appElement, maxDepth: 6).compactMap { element -> (AXUIElement, String)? in
            guard accessibilityRole(of: element) == kAXButtonRole as String else {
                return nil
            }
            let title = accessibilityStringAttribute(kAXTitleAttribute as String, of: element)
                ?? accessibilityStringAttribute(kAXDescriptionAttribute as String, of: element)
                ?? ""
            let normalizedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard Self.openPanelConfirmationButtonTitles.contains(normalizedTitle) else {
                return nil
            }
            return (element, title)
        }

        guard let (button, title) = candidates.first else {
            return nil
        }
        let result = AXUIElementPerformAction(button, kAXPressAction as CFString)
        return result == .success ? title : nil
    }

    private func accessibilityDescendants(of rootElement: AXUIElement, maxDepth: Int) -> [AXUIElement] {
        guard maxDepth >= 0 else { return [] }

        var descendants: [AXUIElement] = [rootElement]
        var childrenRef: AnyObject?
        guard AXUIElementCopyAttributeValue(rootElement, kAXChildrenAttribute as CFString, &childrenRef) == .success,
              let children = childrenRef as? [AXUIElement] else {
            return descendants
        }

        for child in children {
            descendants.append(contentsOf: accessibilityDescendants(of: child, maxDepth: maxDepth - 1))
        }
        return descendants
    }

    private func accessibilityRole(of element: AXUIElement) -> String? {
        accessibilityStringAttribute(kAXRoleAttribute as String, of: element)
    }

    private func accessibilityStringAttribute(_ attributeName: String, of element: AXUIElement) -> String? {
        var valueRef: AnyObject?
        guard AXUIElementCopyAttributeValue(element, attributeName as CFString, &valueRef) == .success,
              let valueRef else {
            return nil
        }
        return valueRef as? String
    }

    private func hasPendingTextReplacementRange(for processIdentifier: pid_t) -> Bool {
        pendingTextReplacementRangeByProcessIdentifier[processIdentifier] != nil
    }

    private func applyPendingTextReplacementRange(
        processIdentifier: pid_t,
        focusedElement: AXUIElement
    ) throws {
        guard var pendingRange = pendingTextReplacementRangeByProcessIdentifier[processIdentifier] else {
            return
        }

        guard let selectedRangeValue = AXValueCreate(.cfRange, &pendingRange) else {
            throw ActionExecutorError.highlightedTextRangeUnavailable
        }

        try AXInput.setAttribute(
            "AXSelectedTextRange",
            on: focusedElement,
            value: selectedRangeValue
        )
        pendingTextReplacementRangeByProcessIdentifier.removeValue(forKey: processIdentifier)
        print("[ActionExecutor] applied pending text replacement range pid=\(processIdentifier) location=\(pendingRange.location) length=\(pendingRange.length)")
    }

    private func pasteTextUsingClipboard(
        _ text: String,
        toPid targetProcessIdentifier: pid_t
    ) async throws {
        let pasteboard = NSPasteboard.general
        let previousPasteboardItems = copyPasteboardItems(from: pasteboard)

        let stagedTextItem = NSPasteboardItem()
        stagedTextItem.setString(text, forType: .string)

        pasteboard.clearContents()
        pasteboard.writeObjects([stagedTextItem])

        do {
            try KeyboardInput.hotkey(["cmd", "v"], toPid: targetProcessIdentifier)
            try await Task.sleep(nanoseconds: 150_000_000)
            restorePasteboard(pasteboard, items: previousPasteboardItems)
        } catch {
            restorePasteboard(pasteboard, items: previousPasteboardItems)
            throw error
        }
    }

    private func copyPasteboardItems(from pasteboard: NSPasteboard) -> [NSPasteboardItem] {
        pasteboard.pasteboardItems?.map { pasteboardItem in
            let copiedPasteboardItem = NSPasteboardItem()
            for type in pasteboardItem.types {
                if let data = pasteboardItem.data(forType: type) {
                    copiedPasteboardItem.setData(data, forType: type)
                } else if let string = pasteboardItem.string(forType: type) {
                    copiedPasteboardItem.setString(string, forType: type)
                }
            }
            return copiedPasteboardItem
        } ?? []
    }

    private func restorePasteboard(
        _ pasteboard: NSPasteboard,
        items: [NSPasteboardItem]
    ) {
        pasteboard.clearContents()
        guard !items.isEmpty else { return }
        pasteboard.writeObjects(items)
    }

    private func normalizedURL(from rawURLString: String) -> URL {
        let trimmedURLString = rawURLString.trimmingCharacters(in: .whitespacesAndNewlines)

        if let url = URL(string: trimmedURLString), url.scheme != nil {
            return url
        }

        if trimmedURLString.hasPrefix("/") || trimmedURLString.hasPrefix("~") {
            let expandedPath = (trimmedURLString as NSString).expandingTildeInPath
            return URL(fileURLWithPath: expandedPath)
        }

        return URL(string: "https://\(trimmedURLString)") ?? URL(fileURLWithPath: trimmedURLString)
    }

    private func launchDefaultApplication(for url: URL) async throws -> AppInfo {
        if let defaultApplicationURL = NSWorkspace.shared.urlForApplication(toOpen: url),
           let bundleIdentifier = Bundle(url: defaultApplicationURL)?.bundleIdentifier {
            return try await AppLauncher.launch(
                bundleId: bundleIdentifier,
                urls: [url],
                additionalArguments: remoteDebuggingArgumentsIfChromiumBrowser(bundleIdentifier)
            )
        }

        return try await AppLauncher.launch(
            name: "Safari",
            urls: [url]
        )
    }

    private func remoteDebuggingArgumentsIfChromiumBrowser(_ applicationNameOrBundleIdentifier: String) -> [String] {
        let normalized = applicationNameOrBundleIdentifier.lowercased()
        let isChromiumBrowser = normalized.contains("chrome")
            || normalized.contains("chromium")
            || normalized.contains("brave")
            || normalized.contains("edge")
            || normalized.contains("thebrowser")
            || normalized.contains("arc")

        guard isChromiumBrowser else { return [] }
        return ["--remote-debugging-port=9222"]
    }

    // MARK: - Coordinate Conversion

    /// ThisThat stores global points in AppKit coordinates (bottom-left
    /// origin). CUA's pixel-addressed input primitives use screen points
    /// with a top-left origin.
    private func convertGlobalAppKitPointToCuaScreenPoint(_ globalAppKitPoint: CGPoint) -> CGPoint {
        guard let primaryScreen = NSScreen.screens.first(where: { $0.frame.origin == .zero })
            ?? NSScreen.main else {
            return globalAppKitPoint
        }
        return CGPoint(
            x: globalAppKitPoint.x,
            y: primaryScreen.frame.height - globalAppKitPoint.y
        )
    }

    // MARK: - Shortcut Parsing

    private func normalizedHotkeyTokens(from shortcutString: String) throws -> [String] {
        let rawTokens = shortcutString
            .split(whereSeparator: { $0 == "+" || $0 == "-" })
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        guard !rawTokens.isEmpty else {
            throw ActionExecutorError.unparseableKeyboardShortcut(shortcutString)
        }

        var modifierTokens: [String] = []
        var finalKeyToken: String?

        for rawToken in rawTokens {
            let normalizedToken = normalizeShortcutToken(rawToken)
            if Self.modifierTokens.contains(normalizedToken) {
                modifierTokens.append(normalizedToken)
            } else {
                guard finalKeyToken == nil else {
                    throw ActionExecutorError.unparseableKeyboardShortcut(shortcutString)
                }
                finalKeyToken = normalizedToken
            }
        }

        guard let finalKeyToken else {
            throw ActionExecutorError.unparseableKeyboardShortcut(shortcutString)
        }

        return modifierTokens + [finalKeyToken]
    }

    private func normalizeShortcutToken(_ token: String) -> String {
        let normalizedRawToken = token
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: ".,;:"))
            .lowercased()

        switch normalizedRawToken {
        case "cmd", "command", "⌘":
            return "cmd"
        case "opt", "option", "alt", "⌥":
            return "option"
        case "ctrl", "control", "⌃":
            return "ctrl"
        case "shift", "⇧":
            return "shift"
        case "esc":
            return "escape"
        case "del", "backspace":
            return "delete"
        case "return":
            return "return"
        default:
            return normalizedRawToken
        }
    }

    private func scrollKeyName(direction: String, granularity: String) -> String? {
        let normalizedDirection = direction.lowercased()
        let normalizedGranularity = granularity.lowercased()
        switch (normalizedDirection, normalizedGranularity) {
        case ("up", "line"): return "up"
        case ("down", "line"): return "down"
        case ("left", "line"): return "left"
        case ("right", "line"): return "right"
        case ("up", "page"): return "pageup"
        case ("down", "page"): return "pagedown"
        case ("left", "page"): return "left"
        case ("right", "page"): return "right"
        default: return nil
        }
    }

    private static let modifierTokens: Set<String> = [
        "cmd",
        "command",
        "shift",
        "option",
        "alt",
        "ctrl",
        "control",
        "fn"
    ]

    private static let openPanelConfirmationButtonTitles: Set<String> = [
        "open",
        "choose",
        "select",
        "upload",
        "attach"
    ]
}
