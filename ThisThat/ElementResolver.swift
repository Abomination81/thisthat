//
//  ElementResolver.swift
//  ThisThat
//
//  Single entry point for "where on screen should the cursor fly to?"
//
//  Tries lookup strategies in order of reliability:
//    1. macOS Accessibility tree (~30ms, pixel-perfect when the app
//       supports AX — almost all native Mac apps, most Cocoa third-party
//       apps, and Electron apps that respect AXManualAccessibility).
//    2. Local perception cache from the on-device overlay, which can
//       resolve visible labels without continuous screenshot streaming.
//    3. Native detector cache refinement for apps with weak AX trees.
//    4. Explicit screenshot coordinates from the current tool payload as
//       the absolute fallback. These coordinates are already tied to the
//       captured frame that the MCP handed to Codex.
//
//  The resolver returns a global AppKit screen coordinate so the cursor
//  overlay can fly to it without further conversion.
//

import AppKit
import Foundation

final class ElementResolver: @unchecked Sendable {

    static let shared = ElementResolver()

    private let axResolver = AccessibilityTreeResolver()

    // MARK: - Public Types

    /// Where the resolved coordinate came from — useful for logging and
    /// telling the cursor what confidence to render with.
    enum ResolutionSource {
        case accessibilityTree       // AX tree gave us exact frame
        case nativeDetectorCache     // Local CoreML/Vision detector refined the visual hint
        case localPerceptionCache    // Local overlay detector resolved without remote screenshot coords
        case directVisualCoordinates // Explicit screenshot coordinates, no local refinement
    }

    struct Resolution {
        /// Global AppKit-space coordinate — ready to pass to the overlay.
        let globalScreenPoint: CGPoint
        /// The display the point is on.
        let displayFrame: CGRect
        /// Human-readable label describing what was pointed at.
        let label: String
        /// Where the resolution came from — for logging/telemetry.
        let source: ResolutionSource
        /// Global AppKit-space rect for the matched element, when the
        /// resolution source can produce one. AX always gives us this
        /// (pixel-perfect). Raw box_2d does not — the click detector
        /// falls back to a radius around `globalScreenPoint` when this
        /// is nil.
        let globalScreenRect: CGRect?
    }

    // MARK: - Resolution

    /// Try AX tree only. Runs on a background task so the walk doesn't
    /// block main. Returns nil if AX has no match for the label.
    /// `targetAppHint` (e.g. "Blender") lets us query the app the user
    /// is actually looking at when the system's focused app is a
    /// background recorder like Cap.
    func tryAccessibilityTree(label: String, targetAppHint: String? = nil) async -> Resolution? {
        let axResolverRef = axResolver
        let axResult = await Task.detached(priority: .userInitiated) {
            return axResolverRef.findElement(byLabel: label, targetAppHint: targetAppHint)
        }.value

        guard let axResult else { return nil }

        let globalPoint = await MainActor.run {
            displayFrameContaining(axResult.center) ?? axResult.screenFrame
        }
        print("[ElementResolver] ✓ AX matched \"\(label)\" → \"\(axResult.title)\" [\(axResult.role)] at \(axResult.center)")
        return Resolution(
            globalScreenPoint: axResult.center,
            displayFrame: globalPoint,
            label: label,
            source: .accessibilityTree,
            globalScreenRect: axResult.screenFrame
        )
    }

    /// Absolute last resort: use an explicit screenshot coordinate as-is.
    func directVisualCoordinate(
        label: String,
        visualHintInScreenshotPixels: CGPoint,
        capture: CompanionScreenCapture
    ) -> Resolution {
        let globalPoint = screenshotPixelToGlobalScreen(visualHintInScreenshotPixels, capture: capture)
        print("[ElementResolver] ⚠ using direct visual coordinate for \"\(label)\" → screenshotPixel=\(visualHintInScreenshotPixels), capture=\(capture.screenshotWidthInPixels)x\(capture.screenshotHeightInPixels), displayFrame=\(capture.displayFrame), screen=\(globalPoint)")
        return Resolution(
            globalScreenPoint: globalPoint,
            displayFrame: capture.displayFrame,
            label: label,
            source: .directVisualCoordinates,
            globalScreenRect: nil
        )
    }

    /// Poll the AX tree repeatedly for up to `timeoutSeconds` waiting
    /// for `label` to appear. Returns the first successful resolution.
    /// Used by the workflow runner to wait for a newly-opened menu or
    /// sheet to settle after a click, instead of sleeping a fixed time.
    /// Polling is cheap (~20-40ms per tick) and exits early on match.
    func pollAccessibilityTree(
        label: String,
        targetAppHint: String?,
        timeoutSeconds: Double,
        pollIntervalSeconds: Double = 0.08
    ) async -> Resolution? {
        // Short-circuit for apps we already know don't expose an AX
        // tree (Blender, Unity, games). Saves up to a full `timeoutSeconds`
        // of wasted polling per step and CPU churn during active workflows.
        if AccessibilityTreeResolver.isAppKnownToLackAXTree(hint: targetAppHint) {
            print("[AX] skipping poll for \"\(label)\" — app \"\(targetAppHint ?? "?")\" flagged as no-AX-tree")
            return nil
        }
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while Date() < deadline {
            if let hit = await tryAccessibilityTree(label: label, targetAppHint: targetAppHint) {
                return hit
            }
            try? await Task.sleep(nanoseconds: UInt64(pollIntervalSeconds * 1_000_000_000))
        }
        return nil
    }

    /// Full resolution pipeline: AX → local detector/OCR → explicit visual coordinate, tried in order
    /// with early exit.
    ///
    /// Tier order is deliberate:
    ///   1. AX tree first. Pixel-perfect when the app exposes one, and
    ///      it's the only path that gives us a real element rect for
    ///      the click detector to use as a tight hit region.
    ///   2. Native detector cache for canvas/no-AX apps like Blender.
    ///      A screenshot coordinate hint becomes a proximity hint, then
    ///      local CoreML/OCR detections snap it to a real nearby UI box.
    ///   3. Explicit screenshot coordinates as final fallback. Those
    ///      coordinates are only used when they came from the same cached
    ///      frame that the MCP action payload references.
    ///
    /// If every tier misses, we return nil — the caller surfaces this
    /// to the user rather than silently flying the cursor somewhere
    /// wrong.
    func resolve(
        label: String,
        visualHintInScreenshotPixels: CGPoint?,
        latestCapture: CompanionScreenCapture?,
        targetAppHint: String? = nil,
        proximityAnchorInGlobalScreen: CGPoint? = nil,
        preferLocalHintBeforeAccessibility: Bool = false
    ) async -> Resolution? {

        // Staleness check on the screenshot — resolving against a frame
        // >1s old means the cursor is likely to land on an element that
        // has moved or disappeared. Log so it shows up in traces; don't
        // block, because even a stale frame often works.
        if let capture = latestCapture {
            let ageSeconds = Date().timeIntervalSince(capture.captureTimestamp)
            if ageSeconds > 1.0 {
                print("[ElementResolver] ⚠ screenshot is \(String(format: "%.2f", ageSeconds))s old — coords may have drifted for \"\(label)\"")
            }
        }

        let shouldSkipAX = shouldSkipAXForVisionOnlyApp(targetAppHint: targetAppHint)
        if shouldSkipAX {
            print("[ElementResolver] ⏭ vision-only app \"\(targetAppHint ?? "?")\" — skipping AX for \"\(label)\"")
        }

        if preferLocalHintBeforeAccessibility,
           let localPerceptionResolution = localPerceptionResolution(
               label: label,
               visualHintInScreenshotPixels: visualHintInScreenshotPixels,
               proximityAnchorInGlobalScreen: proximityAnchorInGlobalScreen
           ) {
            return localPerceptionResolution
        }

        // 1. AX tree first — fastest and most reliable for native apps.
        //    Target app hint lets us bypass the system's "frontmost" when
        //    that's a background recorder (Cap) instead of the app the
        //    user is actually working in (e.g. Blender).
        //
        //    Skip the walk entirely when we've already learned this app
        //    has no AX tree (Blender/games/canvas apps). Saves 30-300ms
        //    of wasted IPC on every subsequent pointing call.
        if !shouldSkipAX,
           !AccessibilityTreeResolver.isAppKnownToLackAXTree(hint: targetAppHint) {
            if let axResolution = await tryAccessibilityTree(label: label, targetAppHint: targetAppHint) {
                return axResolution
            }

            // Multilingual safety net: AX missed because the user's
            // spoken language doesn't match the UI's display language
            // (a planner might ask for "Guardar" when the UI has
            // "Save", or vice versa). In the Codex-native path this
            // stays local unless a future explicit model-neutral label
            // matcher is added; the legacy worker hook is disabled.
            if let translatedLabel = await translateLabelViaSemanticMatch(
                originalLabel: label,
                targetAppHint: targetAppHint
            ),
               translatedLabel.caseInsensitiveCompare(label) != .orderedSame,
               let axResolution = await tryAccessibilityTree(
                   label: translatedLabel,
                   targetAppHint: targetAppHint
               ) {
                print("[ElementResolver] ✓ multilingual fallback resolved \"\(label)\" → \"\(translatedLabel)\"")
                return axResolution
            }
        }

        // 2. Local perception cache from the on-device detector/OCR overlay.
        //    This path does not require screenshot streaming or a model
        //    coordinate hint. It lets commands like "click Add" resolve
        //    entirely from local UI labels in canvas-heavy apps.
        if let localPerceptionResolution = localPerceptionResolution(
            label: label,
            visualHintInScreenshotPixels: visualHintInScreenshotPixels,
            proximityAnchorInGlobalScreen: proximityAnchorInGlobalScreen
        ) {
            return localPerceptionResolution
        }

        guard let capture = latestCapture else {
            print("[ElementResolver] ✗ no AX/local match and no screenshot capture — giving up on \"\(label)\"")
            return nil
        }

        // 4. If the native detector overlay/cache is warm, use it to
        //    refine the screenshot point before falling back to direct
        //    coordinates.
        //    This matters for apps like Blender where AX exposes almost
        //    nothing, but the local detector can still see tabs/buttons.
        if let nativeDetectorResolution = await nativeDetectorResolution(
            label: label,
            visualHintInScreenshotPixels: visualHintInScreenshotPixels,
            capture: capture
        ) {
            return nativeDetectorResolution
        }

        // 5. Use an explicit screenshot coordinate only after the local
        //    semantic and detector paths miss. The caller is responsible
        //    for passing coordinates from the matching cached capture.
        if let hint = visualHintInScreenshotPixels {
            return directVisualCoordinate(
                label: label,
                visualHintInScreenshotPixels: hint,
                capture: capture
            )
        }

        print("[ElementResolver] ✗ could not resolve \"\(label)\" — AX missed and no visual coordinate hint")
        return nil
    }

    private func localPerceptionResolution(
        label: String,
        visualHintInScreenshotPixels: CGPoint?,
        proximityAnchorInGlobalScreen: CGPoint?
    ) -> Resolution? {
        let cursorAnchor = proximityAnchorInGlobalScreen ?? NSEvent.mouseLocation
        guard let target = LocalPerceptionTargetCache.shared.resolve(
            label: label,
            preferMatchesNearGlobalPoint: cursorAnchor,
            pointHintInScreenshotPixels: visualHintInScreenshotPixels
        ) else {
            return nil
        }

        print("[ElementResolver] ✓ local perception resolved \"\(label)\" → \"\(target.label)\" [\(target.source)] at \(target.globalScreenPoint), cacheAge=\(target.cacheAgeMs)ms")
        return Resolution(
            globalScreenPoint: target.globalScreenPoint,
            displayFrame: target.displayFrame,
            label: target.label,
            source: .localPerceptionCache,
            globalScreenRect: target.globalScreenRect
        )
    }

    private func nativeDetectorResolution(
        label: String,
        visualHintInScreenshotPixels: CGPoint?,
        capture: CompanionScreenCapture
    ) async -> Resolution? {
        var nativeDetectorMatch = nativeDetectorCachedMatch(
            label: label,
            visualHintInScreenshotPixels: visualHintInScreenshotPixels
        )

        if nativeDetectorMatch == nil,
           let screenshotImage = NSBitmapImageRep(data: capture.imageData)?.cgImage {
            _ = await NativeElementDetector.shared.detectElements(in: screenshotImage)
            nativeDetectorMatch = nativeDetectorCachedMatch(
                label: label,
                visualHintInScreenshotPixels: visualHintInScreenshotPixels
            )
        }

        guard let nativeDetectorMatch else { return nil }

        let globalPoint = screenshotPixelToGlobalScreen(nativeDetectorMatch.center, capture: capture)
        let globalRect = screenshotPixelRectToGlobalScreen(nativeDetectorMatch.bbox, capture: capture)
        print("[ElementResolver] ✓ native detector refined \"\(label)\" → \"\(nativeDetectorMatch.label)\" at screenshotPixel=\(nativeDetectorMatch.center), screen=\(globalPoint), cacheAge=\(nativeDetectorMatch.cacheAgeMs)ms")

        return Resolution(
            globalScreenPoint: globalPoint,
            displayFrame: capture.displayFrame,
            label: label,
            source: .nativeDetectorCache,
            globalScreenRect: globalRect
        )
    }

    private func nativeDetectorCachedMatch(
        label: String,
        visualHintInScreenshotPixels: CGPoint?
    ) -> NativeElementDetector.FoundElement? {
        if let hint = visualHintInScreenshotPixels {
            return NativeElementDetector.shared.refineCoordinate(hint: hint, label: label)
                ?? NativeElementDetector.shared.findFromCache(query: label, preferMatchesNearPixel: hint)
        }
        return NativeElementDetector.shared.findFromCache(query: label)
    }

    private func shouldSkipAXForVisionOnlyApp(targetAppHint: String?) -> Bool {
        guard let normalizedTargetAppHint = targetAppHint?.lowercased() else { return false }
        return normalizedTargetAppHint.contains("blender")
            || normalizedTargetAppHint.contains("org.blenderfoundation.blender")
    }

    // MARK: - Multilingual Fallback

    /// Legacy semantic label matching hook.
    ///
    /// The Codex-native product does not call an external label-matching worker.
    /// Codex can inspect AX labels, OCR, crops, and annotated frames directly
    /// through MCP tools, so hidden model calls from the companion would make
    /// behavior harder to audit. Keep this fail-closed until a model-neutral
    /// local matcher is explicitly introduced.
    private func translateLabelViaSemanticMatch(
        originalLabel: String,
        targetAppHint: String?
    ) async -> String? {
        _ = originalLabel
        _ = targetAppHint
        return nil
    }

    // MARK: - Coordinate Conversion

    /// Convert a point in screenshot pixel space (top-left origin) to
    /// global AppKit screen coordinates (bottom-left origin, spans all displays).
    /// Uses the capture's metadata (display frame, pixel dimensions) to scale.
    private func screenshotPixelToGlobalScreen(_ pixel: CGPoint, capture: CompanionScreenCapture) -> CGPoint {
        let screenshotWidth = CGFloat(capture.screenshotWidthInPixels)
        let screenshotHeight = CGFloat(capture.screenshotHeightInPixels)
        let displayWidth = CGFloat(capture.displayWidthInPoints)
        let displayHeight = CGFloat(capture.displayHeightInPoints)
        let displayFrame = capture.displayFrame

        let clampedX = max(0, min(pixel.x, screenshotWidth))
        let clampedY = max(0, min(pixel.y, screenshotHeight))

        let displayLocalX = clampedX * (displayWidth / screenshotWidth)
        let displayLocalY = clampedY * (displayHeight / screenshotHeight)
        let appKitY = displayHeight - displayLocalY

        return CGPoint(
            x: displayLocalX + displayFrame.origin.x,
            y: appKitY + displayFrame.origin.y
        )
    }

    private func screenshotPixelRectToGlobalScreen(_ pixelRect: CGRect, capture: CompanionScreenCapture) -> CGRect {
        let topLeft = screenshotPixelToGlobalScreen(
            CGPoint(x: pixelRect.minX, y: pixelRect.minY),
            capture: capture
        )
        let bottomRight = screenshotPixelToGlobalScreen(
            CGPoint(x: pixelRect.maxX, y: pixelRect.maxY),
            capture: capture
        )

        return CGRect(
            x: min(topLeft.x, bottomRight.x),
            y: min(topLeft.y, bottomRight.y),
            width: abs(bottomRight.x - topLeft.x),
            height: abs(topLeft.y - bottomRight.y)
        )
    }

    /// Find the NSScreen whose frame contains the given global AppKit point.
    private func displayFrameContaining(_ globalPoint: CGPoint) -> CGRect? {
        for screen in NSScreen.screens {
            if screen.frame.contains(globalPoint) {
                return screen.frame
            }
        }
        return nil
    }
}
