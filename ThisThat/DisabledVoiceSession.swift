//
//  DisabledVoiceSession.swift
//  ThisThat
//
//  ThisThat's public Codex-native build does not include a voice model,
//  microphone capture, external planner, or external vision API. This stub
//  preserves old UI/state boundaries while failing closed if any disabled voice
//  path is accidentally invoked.
//

import AppKit
import Combine
import Foundation

@MainActor
final class DisabledVoiceSession: ObservableObject {
    @Published private(set) var isActive: Bool = false
    @Published private(set) var inputTranscript: String = ""
    @Published private(set) var isModelSpeaking: Bool = false
    @Published private(set) var currentAudioPowerLevel: CGFloat = 0
    @Published private(set) var latestCapture: CompanionScreenCapture?

    var isAudioPlaying: Bool { false }

    var onPointAtElement: ((_ id: String, _ label: String, _ box2DNormalized: [Int]?, _ screenshotJPEG: Data?) async -> [String: Any])?
    var onSubmitWorkflowPlan: ((_ id: String, _ goal: String, _ app: String, _ steps: [[String: Any]]) async -> [String: Any])?
    var onInputTranscriptUpdate: ((String) -> Void)?
    var onTurnComplete: (() -> Void)?
    var onError: ((Error) -> Void)?

    init(apiKeyURL: String?, systemPrompt: String) {}

    func start(initialScreenshot: Data?) async throws {
        throw NSError(
            domain: "ThisThat.DisabledVoiceSession",
            code: 1,
            userInfo: [NSLocalizedDescriptionKey: "Voice sessions are not compiled into the Codex-native build."]
        )
    }

    func stop() {
        isActive = false
        isModelSpeaking = false
        currentAudioPowerLevel = 0
    }

    func enterNarrationMode() {}
    func suppressScreenshotsUntilUserSpeaks() {}
    func exitNarrationMode() {}
    func sendText(_ text: String) {}
    func setScreenshotStreamingEnabled(_ enabled: Bool) {}
    func invalidateScreenshotHashCache() {}
}
