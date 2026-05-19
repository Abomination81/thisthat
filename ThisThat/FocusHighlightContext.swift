//
//  FocusHighlightContext.swift
//  ThisThat
//
//  Spatial context painted by the user with the highlight hotkey.
//  This is not normal text selection; it is an attention region that
//  tells the Codex MCP bridge what "this area" means.
//

import CoreGraphics
import Foundation

struct FocusHighlightWindowContext: Equatable {
    let windowID: Int?
    let appName: String
    let bundleIdentifier: String?
    let processIdentifier: pid_t
    let windowTitle: String?
    let globalAppKitFrame: CGRect
}

struct FocusHighlightElementContext: Equatable {
    let role: String?
    let title: String?
    let value: String?
    let description: String?
    let globalAppKitFrame: CGRect?
}

struct FocusHighlightTextSelectionContext: Equatable {
    let selectedText: String
    let focusedElementRole: String?
    let selectedTextRangeLocation: Int?
    let selectedTextRangeLength: Int?
    let source: String
}

struct FocusHighlightSourceLocator: Equatable {
    let kind: String
    let confidence: String
    let method: String
    let appName: String?
    let bundleIdentifier: String?
    let pageURL: String?
    let pageTitle: String?
    let elementURL: String?
    let filePath: String?
    let selectedFilePaths: [String]
    let documentPath: String?
    let documentURL: String?
    let inferredURLs: [String]
    let inferredFilePaths: [String]
    let notes: [String]

    func codexDictionary() -> [String: Any] {
        var object: [String: Any] = [
            "kind": kind,
            "confidence": confidence,
            "method": method,
            "app_name": appName ?? NSNull(),
            "bundle_identifier": bundleIdentifier ?? NSNull(),
            "page_url": pageURL ?? NSNull(),
            "page_title": pageTitle ?? NSNull(),
            "element_url": elementURL ?? NSNull(),
            "file_path": filePath ?? NSNull(),
            "selected_file_paths": selectedFilePaths,
            "document_path": documentPath ?? NSNull(),
            "document_url": documentURL ?? NSNull(),
            "inferred_urls": inferredURLs,
            "inferred_file_paths": inferredFilePaths,
            "notes": notes
        ]
        object["codex_usage"] = "Prefer exact fields first: element_url, file_path, selected_file_paths, document_path, then page_url. Treat inferred_* as hints only."
        return object
    }
}

struct FocusHighlightContext: Equatable {
    let id: UUID
    let createdAt: Date
    let globalAppKitPoints: [CGPoint]
    let globalAppKitBoundingRect: CGRect
    let hoveredWindow: FocusHighlightWindowContext?
    let intersectedElement: FocusHighlightElementContext?
    let textSelection: FocusHighlightTextSelectionContext?
    let sourceLocator: FocusHighlightSourceLocator?

    var center: CGPoint {
        CGPoint(
            x: globalAppKitBoundingRect.midX,
            y: globalAppKitBoundingRect.midY
        )
    }

    init?(
        points: [CGPoint],
        hoveredWindow: FocusHighlightWindowContext?,
        intersectedElement: FocusHighlightElementContext?,
        textSelection: FocusHighlightTextSelectionContext?,
        sourceLocator: FocusHighlightSourceLocator?
    ) {
        guard points.count >= 2 else { return nil }

        let boundingRect = points.reduce(CGRect.null) { partialRect, point in
            partialRect.union(CGRect(origin: point, size: .zero))
        }.insetBy(dx: -12, dy: -12)

        guard !boundingRect.isNull, boundingRect.width > 4, boundingRect.height > 4 else {
            return nil
        }

        self.id = UUID()
        self.createdAt = Date()
        self.globalAppKitPoints = points
        self.globalAppKitBoundingRect = boundingRect
        self.hoveredWindow = hoveredWindow
        self.intersectedElement = intersectedElement
        self.textSelection = textSelection
        self.sourceLocator = sourceLocator
    }
}
