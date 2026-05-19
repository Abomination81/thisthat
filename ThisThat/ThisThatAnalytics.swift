//
//  ThisThatAnalytics.swift
//  ThisThat
//
//  Centralized PostHog analytics wrapper. All event names and properties
//  are defined here so instrumentation is consistent and easy to audit.
//

import Foundation
import PostHog

enum ThisThatAnalytics {

    // MARK: - Setup

    static func configure() {
        let config = PostHogConfig(
            apiKey: "phc_eyoeIEaFImDiBTiTFjnX52WfMYRaJSol7W2uQi7slID",
            host: "https://us.i.posthog.com"
        )
        PostHogSDK.shared.setup(config)
    }

    // MARK: - App Lifecycle

    /// Fired once on every app launch in applicationDidFinishLaunching.
    static func trackAppOpened() {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown"
        PostHogSDK.shared.capture("app_opened", properties: [
            "app_version": version
        ])
    }

    // MARK: - Onboarding

    /// User clicked the Start button to begin onboarding for the first time.
    static func trackOnboardingStarted() {
        PostHogSDK.shared.capture("onboarding_started")
    }

    // MARK: - Permissions

    /// All Codex-native permissions are granted.
    static func trackAllPermissionsGranted() {
        PostHogSDK.shared.capture("all_permissions_granted")
    }

    /// A single permission was granted. Called when polling detects a change.
    static func trackPermissionGranted(permission: String) {
        PostHogSDK.shared.capture("permission_granted", properties: [
            "permission": permission
        ])
    }

    // MARK: - Codex Shortcut

    /// User pressed the global Codex companion shortcut.
    static func trackCodexShortcutPressed() {
        PostHogSDK.shared.capture("codex_shortcut_pressed")
    }

    /// User released the global Codex companion shortcut.
    static func trackCodexShortcutReleased() {
        PostHogSDK.shared.capture("codex_shortcut_released")
    }

    // MARK: - Errors

    /// An error occurred in the Codex-native companion runtime.
    static func trackResponseError(error: String) {
        PostHogSDK.shared.capture("response_error", properties: [
            "error": error
        ])
    }
}
