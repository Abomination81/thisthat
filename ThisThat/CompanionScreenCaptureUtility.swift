//
//  CompanionScreenCaptureUtility.swift
//  ThisThat
//
//  Standalone screenshot capture for Codex bridge observations and the
//  companion UI. Decoupled from the legacy ScreenshotManager so on-demand
//  visual tools can capture screenshots independently without session state.
//

import AppKit
import ScreenCaptureKit

struct CompanionScreenCapture {
    let imageData: Data
    let label: String
    let isCursorScreen: Bool
    let displayWidthInPoints: Int
    let displayHeightInPoints: Int
    let displayFrame: CGRect
    let sourceDisplayWidthInPixels: Int
    let sourceDisplayHeightInPixels: Int
    let screenshotWidthInPixels: Int
    let screenshotHeightInPixels: Int
    let isDownsampled: Bool
    /// When this frame was captured. Used by ElementResolver to warn
    /// when resolution runs against a stale screenshot — large drift
    /// means the cursor is likely to land on a moved/gone element.
    let captureTimestamp: Date
}

enum CompanionScreenCaptureImageFormat: String {
    case jpeg
    case png

    var fileExtension: String {
        switch self {
        case .jpeg: return "jpg"
        case .png: return "png"
        }
    }

    var bitmapFileType: NSBitmapImageRep.FileType {
        switch self {
        case .jpeg: return .jpeg
        case .png: return .png
        }
    }

    func representationProperties(compressionQuality: CGFloat) -> [NSBitmapImageRep.PropertyKey: Any] {
        switch self {
        case .jpeg:
            return [.compressionFactor: compressionQuality]
        case .png:
            return [:]
        }
    }
}

@MainActor
enum CompanionScreenCaptureUtility {

    /// Captures all connected displays as image data, labeling each with
    /// whether the user's cursor is on that screen. This gives Codex
    /// full context across multiple monitors when an observation tool asks.
    static func captureAllScreensAsJPEG(
        imageFormat: CompanionScreenCaptureImageFormat = .jpeg,
        excludeOwnWindows: Bool = true
    ) async throws -> [CompanionScreenCapture] {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)

        guard !content.displays.isEmpty else {
            throw NSError(domain: "CompanionScreenCapture", code: -1,
                          userInfo: [NSLocalizedDescriptionKey: "No display available for capture"])
        }

        let mouseLocation = NSEvent.mouseLocation

        // Exclude all windows belonging to this app for normal observation
        // tools. Highlight handoff capture opts out so Codex sees the same
        // ThisThat overlay/validation graphics the user was looking at.
        let ownBundleIdentifier = Bundle.main.bundleIdentifier
        let ownAppWindows = excludeOwnWindows
            ? content.windows.filter { window in
                window.owningApplication?.bundleIdentifier == ownBundleIdentifier
            }
            : []

        // Build a lookup from display ID to NSScreen so we can use AppKit-coordinate
        // frames instead of CG-coordinate frames. NSEvent.mouseLocation and NSScreen.frame
        // both use AppKit coordinates (bottom-left origin), while SCDisplay.frame uses
        // Core Graphics coordinates (top-left origin). On multi-display setups, the Y
        // origins differ for secondary displays, which breaks cursor-contains checks
        // and downstream coordinate conversions.
        var nsScreenByDisplayID: [CGDirectDisplayID: NSScreen] = [:]
        for screen in NSScreen.screens {
            if let screenNumber = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID {
                nsScreenByDisplayID[screenNumber] = screen
            }
        }

        // Sort displays so the cursor screen is always first
        let sortedDisplays = content.displays.sorted { displayA, displayB in
            let frameA = nsScreenByDisplayID[displayA.displayID]?.frame ?? displayA.frame
            let frameB = nsScreenByDisplayID[displayB.displayID]?.frame ?? displayB.frame
            let aContainsCursor = frameA.contains(mouseLocation)
            let bContainsCursor = frameB.contains(mouseLocation)
            if aContainsCursor != bContainsCursor { return aContainsCursor }
            return false
        }

        var capturedScreens: [CompanionScreenCapture] = []

        for (displayIndex, display) in sortedDisplays.enumerated() {
            // Use NSScreen.frame (AppKit coordinates, bottom-left origin) so
            // displayFrame is in the same coordinate system as NSEvent.mouseLocation
            // and the overlay window's screenFrame in BlueCursorView.
            let displayFrame = nsScreenByDisplayID[display.displayID]?.frame
                ?? CGRect(x: display.frame.origin.x, y: display.frame.origin.y,
                          width: CGFloat(display.width), height: CGFloat(display.height))
            let isCursorScreen = displayFrame.contains(mouseLocation)

            let filter = SCContentFilter(display: display, excludingWindows: ownAppWindows)

            let configuration = SCStreamConfiguration()
            if isCursorScreen || imageFormat == .png {
                configuration.width = display.width
                configuration.height = display.height
            } else {
                let maxSecondaryScreenDimension = 1280
                let aspectRatio = CGFloat(display.width) / CGFloat(display.height)
                if display.width >= display.height {
                    configuration.width = maxSecondaryScreenDimension
                    configuration.height = Int(CGFloat(maxSecondaryScreenDimension) / aspectRatio)
                } else {
                    configuration.height = maxSecondaryScreenDimension
                    configuration.width = Int(CGFloat(maxSecondaryScreenDimension) * aspectRatio)
                }
            }
            let isDownsampled = configuration.width != display.width
                || configuration.height != display.height

            let cgImage = try await SCScreenshotManager.captureImage(
                contentFilter: filter,
                configuration: configuration
            )

            let jpegCompressionQuality = isCursorScreen ? 0.9 : 0.8
            guard let imageData = NSBitmapImageRep(cgImage: cgImage)
                    .representation(
                        using: imageFormat.bitmapFileType,
                        properties: imageFormat.representationProperties(compressionQuality: jpegCompressionQuality)
                    ) else {
                continue
            }

            let screenLabel: String
            if sortedDisplays.count == 1 {
                screenLabel = "user's screen (cursor is here)"
            } else if isCursorScreen {
                screenLabel = "screen \(displayIndex + 1) of \(sortedDisplays.count) — cursor is on this screen (primary focus)"
            } else {
                screenLabel = "screen \(displayIndex + 1) of \(sortedDisplays.count) — secondary screen"
            }

            capturedScreens.append(CompanionScreenCapture(
                imageData: imageData,
                label: screenLabel,
                isCursorScreen: isCursorScreen,
                displayWidthInPoints: Int(displayFrame.width),
                displayHeightInPoints: Int(displayFrame.height),
                displayFrame: displayFrame,
                sourceDisplayWidthInPixels: display.width,
                sourceDisplayHeightInPixels: display.height,
                screenshotWidthInPixels: cgImage.width,
                screenshotHeightInPixels: cgImage.height,
                isDownsampled: isDownsampled,
                captureTimestamp: Date()
            ))
        }

        guard !capturedScreens.isEmpty else {
            throw NSError(domain: "CompanionScreenCapture", code: -2,
                          userInfo: [NSLocalizedDescriptionKey: "Failed to capture any screen"])
        }

        return capturedScreens
    }

    /// Lightweight capture of the cursor screen as a raw CGImage.
    /// Skips JPEG encoding — use this for on-device detection where
    /// you need a CGImage directly (no network transfer).
    static func capturePrimaryScreenAsCGImage() async throws -> CGImage {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)

        guard !content.displays.isEmpty else {
            throw NSError(domain: "CompanionScreenCapture", code: -1,
                          userInfo: [NSLocalizedDescriptionKey: "No display available for capture"])
        }

        let mouseLocation = NSEvent.mouseLocation

        let ownBundleIdentifier = Bundle.main.bundleIdentifier
        let ownAppWindows = content.windows.filter { window in
            window.owningApplication?.bundleIdentifier == ownBundleIdentifier
        }

        // Find the display the cursor is on
        var nsScreenByDisplayID: [CGDirectDisplayID: NSScreen] = [:]
        for screen in NSScreen.screens {
            if let screenNumber = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID {
                nsScreenByDisplayID[screenNumber] = screen
            }
        }

        let cursorDisplay = content.displays.first { display in
            let frame = nsScreenByDisplayID[display.displayID]?.frame ?? display.frame
            return frame.contains(mouseLocation)
        } ?? content.displays[0]

        let filter = SCContentFilter(display: cursorDisplay, excludingWindows: ownAppWindows)

        let configuration = SCStreamConfiguration()
        configuration.width = cursorDisplay.width
        configuration.height = cursorDisplay.height

        return try await SCScreenshotManager.captureImage(
            contentFilter: filter,
            configuration: configuration
        )
    }
}
