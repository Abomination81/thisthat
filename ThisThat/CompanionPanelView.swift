//
//  CompanionPanelView.swift
//  ThisThat
//
//  SwiftUI content hosted inside the menu bar panel. Minimal layout:
//  status header, permissions setup or hotkey hint, optional workflow
//  checklist, Codex MCP status, toggles, developer section, footer.
//  Dark aesthetic via DS.
//

import SwiftUI

struct CompanionPanelView: View {
    @ObservedObject var companionManager: CompanionManager
    @ObservedObject private var workflowRunner: WorkflowRunner = .shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            panelHeader
            Divider()
                .background(DS.Colors.borderSubtle)
                .padding(.horizontal, 16)

            permissionsCopySection
                .padding(.top, 16)
                .padding(.horizontal, 16)

            Spacer().frame(height: 12)
            codexBridgeSection
                .padding(.horizontal, 16)

            if companionManager.allPermissionsGranted {
                Spacer().frame(height: 10)
                highlightInstructionSection
                    .padding(.horizontal, 16)

                Spacer().frame(height: 8)
                codexHighlightHandoffSettingsSection
                    .padding(.horizontal, 16)
            }

            if companionManager.lastFocusHighlightContext != nil {
                Spacer().frame(height: 10)
                codexHighlightContextSection
                    .padding(.horizontal, 16)
            }

            if companionManager.isMultiStepTourGuideEnabled,
               let activePlan = workflowRunner.activePlan,
               !activePlan.steps.isEmpty {
                Spacer().frame(height: 12)
                planChecklistSection(plan: activePlan)
                    .padding(.horizontal, 16)
            }

            if !companionManager.allPermissionsGranted {
                Spacer().frame(height: 16)
                permissionsListSection
                    .padding(.horizontal, 16)
            }

            if !companionManager.hasCompletedOnboarding && companionManager.allPermissionsGranted {
                Spacer().frame(height: 16)
                startButton
                    .padding(.horizontal, 16)
            }

            if companionManager.hasCompletedOnboarding && companionManager.allPermissionsGranted {
                Spacer().frame(height: 14)
                    .padding(.horizontal, 16)

                Spacer().frame(height: 4)
                autopilotToggleRow
                    .padding(.horizontal, 16)
            }

            Spacer().frame(height: 12)

            Divider()
                .background(DS.Colors.borderSubtle)
                .padding(.horizontal, 16)

            footerSection
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
        }
        .frame(width: 320)
        .background(panelBackground)
    }

    // MARK: - Header

    private var panelHeader: some View {
        HStack {
            HStack(spacing: 8) {
                Circle()
                    .fill(statusDotColor)
                    .frame(width: 8, height: 8)
                    .shadow(color: statusDotColor.opacity(0.6), radius: 4)

                Text("ThisThat")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(DS.Colors.textPrimary)
            }

            Spacer()

            Text(statusText)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(DS.Colors.textTertiary)

            pinToggleButton

            Button(action: {
                NotificationCenter.default.post(name: .thisThatDismissPanel, object: nil)
            }) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(DS.Colors.textTertiary)
                    .frame(width: 20, height: 20)
                    .background(
                        Circle()
                            .fill(Color.white.opacity(0.08))
                    )
            }
            .buttonStyle(.plain)
            .pointerCursor()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
    }

    /// Pushpin toggle. When on, the panel stays visible regardless of
    /// outside clicks. When off (default), the panel behaves like a
    /// standard menu bar popover.
    private var pinToggleButton: some View {
        Button(action: {
            companionManager.setPanelPinned(!companionManager.isPanelPinned)
        }) {
            Image(systemName: companionManager.isPanelPinned ? "pin.fill" : "pin")
                .font(.system(size: 10, weight: .semibold))
                .foregroundColor(
                    companionManager.isPanelPinned
                        ? DS.Colors.accent
                        : DS.Colors.textTertiary
                )
                .rotationEffect(.degrees(companionManager.isPanelPinned ? 0 : 45))
                .frame(width: 20, height: 20)
                .background(
                    Circle()
                        .fill(
                            companionManager.isPanelPinned
                                ? DS.Colors.accent.opacity(0.15)
                                : Color.white.opacity(0.08)
                        )
                )
        }
        .buttonStyle(.plain)
        .pointerCursor()
        .help(companionManager.isPanelPinned
            ? "Unpin: panel will close when you click outside"
            : "Pin: panel will stay open when you click outside")
    }

    // MARK: - Permissions Copy

    @ViewBuilder
    private var permissionsCopySection: some View {
        if companionManager.hasCompletedOnboarding && companionManager.allPermissionsGranted {
            Text("Codex can now use ThisThat through the local MCP bridge. Your normal Mac cursor stays visible unless you highlight or ThisThat is pointing at a target.")
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(DS.Colors.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else if companionManager.allPermissionsGranted {
            Text("You're all set. Start ThisThat to enable the local Codex bridge.")
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(DS.Colors.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else if companionManager.hasCompletedOnboarding {
            VStack(alignment: .leading, spacing: 6) {
                Text("Permissions needed")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(DS.Colors.textSecondary)

                Text("Some permissions were revoked. Grant the permissions below to keep using ThisThat.")
                    .font(.system(size: 11))
                    .foregroundColor(DS.Colors.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Text("Hi, I'm ThisThat.")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(DS.Colors.textSecondary)

                Text("Codex can use this signed menu-bar app to see, highlight, and act on your Mac through MCP.")
                    .font(.system(size: 11))
                    .foregroundColor(DS.Colors.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)

                Text("Grant the permissions below to get started.")
                    .font(.system(size: 11))
                    .foregroundColor(DS.Colors.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - Start Button

    @ViewBuilder
    private var startButton: some View {
        if !companionManager.hasCompletedOnboarding && companionManager.allPermissionsGranted {
            Button(action: {
                companionManager.triggerOnboarding()
            }) {
                Text("Start")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(DS.Colors.textOnAccent)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: DS.CornerRadius.large, style: .continuous)
                            .fill(DS.Colors.accent)
                    )
            }
            .buttonStyle(.plain)
            .pointerCursor()
        }
    }

    // MARK: - Permissions List

    private var permissionsListSection: some View {
        VStack(spacing: 2) {
            Text("PERMISSIONS")
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .foregroundColor(DS.Colors.textTertiary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, 6)

            accessibilityPermissionRow
            screenRecordingPermissionRow
            screenContentPermissionRow

            if !companionManager.allPermissionsGranted {
                permissionSetupActionsSection

                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "lock.shield")
                        .font(.system(size: 10))
                        .foregroundColor(DS.Colors.textTertiary)
                        .padding(.top, 1)
                    Text("Codex uses the local MCP bridge. Screen frames are only returned when Codex asks for visual grounding.")
                        .font(.system(size: 10))
                        .foregroundColor(DS.Colors.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 8)
            }
        }
    }

    private var permissionSetupActionsSection: some View {
        HStack(spacing: 8) {
            Button(action: {
                WindowPositionManager.revealAppInFinder()
                _ = WindowPositionManager.requestAccessibilityPermission()
                _ = WindowPositionManager.requestScreenRecordingPermission()
                companionManager.requestScreenContentPermission()
            }) {
                HStack(spacing: 6) {
                    Image(systemName: "checklist")
                        .font(.system(size: 10, weight: .semibold))
                    Text("Set Up Permissions")
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundColor(DS.Colors.textOnAccent)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(DS.Colors.accent)
                )
            }
            .buttonStyle(.plain)
            .pointerCursor()

            Button(action: {
                WindowPositionManager.revealAppInFinder()
            }) {
                Image(systemName: "folder")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(DS.Colors.textSecondary)
                    .frame(width: 28, height: 28)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .stroke(DS.Colors.borderSubtle, lineWidth: 0.8)
                    )
            }
            .buttonStyle(.plain)
            .pointerCursor()
            .help("Reveal the signed ThisThat app bundle that needs macOS permissions")
        }
        .padding(.top, 8)
    }

    private var accessibilityPermissionRow: some View {
        let isGranted = companionManager.hasAccessibilityPermission
        return HStack(alignment: .top) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "hand.raised")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(isGranted ? DS.Colors.textTertiary : DS.Colors.warning)
                    .frame(width: 16)
                    .padding(.top, 1)

                VStack(alignment: .leading, spacing: 1) {
                    Text("Accessibility")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(DS.Colors.textSecondary)
                    Text("So I can move the cursor and read what's on screen.")
                        .font(.system(size: 10))
                        .foregroundColor(DS.Colors.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer()

            if isGranted {
                grantedPill
            } else {
                HStack(spacing: 6) {
                    grantButton {
                        WindowPositionManager.requestAccessibilityPermission()
                    }
                    Button(action: {
                        WindowPositionManager.revealAppInFinder()
                        WindowPositionManager.openAccessibilitySettings()
                    }) {
                        Text("Find App")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(DS.Colors.textSecondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(
                                Capsule()
                                    .stroke(DS.Colors.borderSubtle, lineWidth: 0.8)
                            )
                    }
                    .buttonStyle(.plain)
                    .pointerCursor()
                }
            }
        }
        .padding(.vertical, 6)
    }

    private var screenRecordingPermissionRow: some View {
        let isGranted = companionManager.hasScreenRecordingPermission
        return HStack {
            HStack(spacing: 8) {
                Image(systemName: "rectangle.dashed.badge.record")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(isGranted ? DS.Colors.textTertiary : DS.Colors.warning)
                    .frame(width: 16)

                VStack(alignment: .leading, spacing: 1) {
                    Text("Screen Recording")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(DS.Colors.textSecondary)
                    Text(isGranted
                         ? "So I can see your screen when you ask for help."
                         : "Quit and reopen after granting.")
                        .font(.system(size: 10))
                        .foregroundColor(DS.Colors.textTertiary)
                }
            }

            Spacer()

            if isGranted {
                grantedPill
            } else {
                grantButton {
                    WindowPositionManager.requestScreenRecordingPermission()
                }
            }
        }
        .padding(.vertical, 6)
    }

    private var screenContentPermissionRow: some View {
        let isGranted = companionManager.hasScreenContentPermission
        return HStack(alignment: .top) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "eye")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(isGranted ? DS.Colors.textTertiary : DS.Colors.warning)
                    .frame(width: 16)
                    .padding(.top, 1)

                VStack(alignment: .leading, spacing: 1) {
                    Text("Screen Content")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(DS.Colors.textSecondary)
                    Text(companionManager.hasScreenRecordingPermission
                         ? "Lets me capture visual frames for Codex without picking a window each time."
                         : "Grant Screen Recording first, then trigger this capture prompt.")
                        .font(.system(size: 10))
                        .foregroundColor(DS.Colors.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer()

            if isGranted {
                grantedPill
            } else {
                grantButton {
                    companionManager.requestScreenContentPermission()
                }
            }
        }
        .padding(.vertical, 6)
    }

    private var grantedPill: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(DS.Colors.success)
                .frame(width: 6, height: 6)
            Text("Granted")
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(DS.Colors.success)
        }
    }

    private func grantButton(action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text("Grant")
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(DS.Colors.textOnAccent)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(
                    Capsule()
                        .fill(DS.Colors.accent)
                )
        }
        .buttonStyle(.plain)
        .pointerCursor()
    }

    // MARK: - Autopilot Toggle

    /// Promotes ThisThat from teaching ("show me how") to autopilot
    /// ("do it for me"). When ON, the cursor flies to each resolved
    /// element and ThisThat clicks it for the user; workflow plans
    /// drive themselves end-to-end (including keyboard shortcuts and
    /// text typing). When OFF, ThisThat only points and the
    /// user clicks themselves.
    ///
    /// We give this prominence in the panel because it's a real change
    /// in behavior the user should be
    /// aware of every time they open the panel.
    private var autopilotToggleRow: some View {
        HStack {
            HStack(spacing: 8) {
                Image(systemName: companionManager.isAutopilotEnabled
                      ? "wand.and.stars"
                      : "hand.tap")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(
                        companionManager.isAutopilotEnabled
                            ? DS.Colors.accent
                            : DS.Colors.textTertiary
                    )
                    .frame(width: 16)

                VStack(alignment: .leading, spacing: 1) {
                    Text("Autopilot")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(DS.Colors.textSecondary)
                    Text(
                        companionManager.isAutopilotEnabled
                            ? "ThisThat clicks for you"
                            : "ThisThat only points; you click"
                    )
                    .font(.system(size: 10))
                    .foregroundColor(DS.Colors.textTertiary)
                }
            }

            Spacer()

            Toggle("", isOn: Binding(
                get: { companionManager.isAutopilotEnabled },
                set: { companionManager.setAutopilotEnabled($0) }
            ))
            .toggleStyle(.switch)
            .labelsHidden()
            .tint(DS.Colors.accent)
            .scaleEffect(0.8)
        }
        .padding(.vertical, 4)
    }

    // MARK: - Plan Checklist

    /// Minimal checklist shown while a workflow plan is active. Lists every
    /// step with the current one highlighted.
    private func planChecklistSection(plan: WorkflowPlan) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "list.bullet")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(DS.Colors.textTertiary)
                Text(plan.goal)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(DS.Colors.textPrimary)
                    .lineLimit(1)
                Spacer()
                if let app = plan.app, !app.isEmpty {
                    Text(app)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(DS.Colors.textTertiary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            RoundedRectangle(cornerRadius: 4)
                                .fill(Color.white.opacity(0.06))
                        )
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(plan.steps.enumerated()), id: \.element.id) { index, step in
                    planChecklistRow(
                        step: step,
                        index: index,
                        isCurrent: index == workflowRunner.activeStepIndex
                    )
                }
            }

            if let failureLabel = workflowRunner.currentStepResolutionFailureLabel {
                planResolutionFailurePrompt(failureLabel: failureLabel)
            }

            Divider()
                .background(DS.Colors.borderSubtle)
                .padding(.top, 2)

            planControlsRow

            advanceOnAnyClickDebugToggleRow
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 12)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.white.opacity(0.04))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(DS.Colors.borderSubtle, lineWidth: 0.5)
        )
    }

    /// Debug switch that tells ClickDetector to advance on any click.
    private var advanceOnAnyClickDebugToggleRow: some View {
        HStack(spacing: 6) {
            Image(systemName: "ladybug")
                .font(.system(size: 10, weight: .medium))
                .foregroundColor(DS.Colors.textTertiary)
            Text("Advance on any click")
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(DS.Colors.textTertiary)
            Spacer()
            Toggle("", isOn: Binding(
                get: { companionManager.advanceOnAnyClickEnabled },
                set: { companionManager.setAdvanceOnAnyClickEnabled($0) }
            ))
            .toggleStyle(.switch)
            .labelsHidden()
            .tint(DS.Colors.accent)
            .scaleEffect(0.7)
        }
    }

    private struct PlanControlButtonStyle: ButtonStyle {
        let isPrimary: Bool

        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .foregroundColor(isPrimary ? .white : DS.Colors.textSecondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(isPrimary
                              ? DS.Colors.accent.opacity(configuration.isPressed ? 0.7 : 1.0)
                              : Color.white.opacity(configuration.isPressed ? 0.14 : 0.08))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .stroke(DS.Colors.borderSubtle, lineWidth: 0.5)
                )
                .onHover { isHovering in
                    if isHovering { NSCursor.pointingHand.push() }
                    else { NSCursor.pop() }
                }
        }
    }

    private func planChecklistRow(step: WorkflowStep, index: Int, isCurrent: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("\(index + 1)")
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundColor(isCurrent ? .white : DS.Colors.textTertiary)
                .frame(width: 18, height: 18)
                .background(
                    Circle().fill(isCurrent ? DS.Colors.accent : Color.white.opacity(0.06))
                )

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(step.label ?? "(unlabeled)")
                        .font(.system(size: 12, weight: isCurrent ? .semibold : .regular))
                        .foregroundColor(isCurrent ? DS.Colors.textPrimary : DS.Colors.textSecondary)
                        .lineLimit(1)

                    if isCurrent && workflowRunner.isResolvingCurrentStep {
                        ProgressView()
                            .progressViewStyle(.circular)
                            .scaleEffect(0.5)
                            .frame(width: 12, height: 12)
                    }
                }
                if !step.hint.isEmpty {
                    Text(step.hint)
                        .font(.system(size: 10))
                        .foregroundColor(DS.Colors.textTertiary)
                        .lineLimit(2)
                }
            }
        }
    }

    private func planResolutionFailurePrompt(failureLabel: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(.orange)

            Text("Can't find \"\(failureLabel)\"")
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(DS.Colors.textSecondary)
                .lineLimit(1)

            Spacer()

            Button("Retry") {
                workflowRunner.retryCurrentStep()
            }
            .buttonStyle(PlanControlButtonStyle(isPrimary: false))

            Button("Skip") {
                workflowRunner.skipCurrentStep()
            }
            .buttonStyle(PlanControlButtonStyle(isPrimary: true))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.orange.opacity(0.10))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .stroke(Color.orange.opacity(0.35), lineWidth: 0.5)
        )
    }

    private var planControlsRow: some View {
        HStack(spacing: 8) {
            Button(role: .destructive) {
                workflowRunner.stop()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "stop.fill")
                        .font(.system(size: 9, weight: .semibold))
                    Text("Stop")
                        .font(.system(size: 11, weight: .semibold))
                }
            }
            .buttonStyle(PlanControlButtonStyle(isPrimary: false))

            Spacer()

            Button {
                workflowRunner.skipCurrentStep()
            } label: {
                HStack(spacing: 4) {
                    Text("Skip step")
                        .font(.system(size: 11, weight: .medium))
                    Image(systemName: "arrow.right")
                        .font(.system(size: 9, weight: .semibold))
                }
            }
            .buttonStyle(PlanControlButtonStyle(isPrimary: true))
        }
    }

    // MARK: - Codex Bridge

    private var codexBridgeSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "point.3.connected.trianglepath.dotted")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(DS.Colors.accent)

                Text("Codex MCP bridge")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(DS.Colors.textSecondary)

                Spacer()

                Text("Local")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(DS.Colors.success)
            }

            Text("The signed menu-bar app owns macOS permissions. Codex launches the MCP, the MCP launches this app, and visual frames flow through localhost.")
                .font(.system(size: 10))
                .foregroundColor(DS.Colors.textTertiary)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var highlightInstructionSection: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "highlighter")
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(DS.Colors.accent)
                .frame(width: 16)
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 2) {
                Text("Highlight an area for Codex")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(DS.Colors.textSecondary)

                Text("Hold Control + Shift, then drag over the text, control, image, canvas, or screen region you mean. Release to create a screenshot crop, metadata files, and a Codex-ready draft.")
                    .font(.system(size: 10))
                    .foregroundColor(DS.Colors.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: DS.CornerRadius.medium, style: .continuous)
                .fill(Color.white.opacity(0.045))
        )
        .overlay(
            RoundedRectangle(cornerRadius: DS.CornerRadius.medium, style: .continuous)
                .stroke(DS.Colors.borderSubtle, lineWidth: 0.8)
        )
    }

    private var codexHighlightHandoffSettingsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("APPEARANCE")
                .font(.system(size: 9, weight: .semibold, design: .rounded))
                .tracking(0.4)
                .foregroundColor(DS.Colors.textTertiary)

            colorSettingRow(
                title: "Pointer",
                subtitle: "Control + Shift cursor color",
                systemImage: "cursorarrow",
                color: Binding(
                    get: { companionManager.pointerColor },
                    set: { companionManager.setPointerColor($0) }
                )
            )

            colorSettingRow(
                title: "Highlight",
                subtitle: "Paint stroke color",
                systemImage: "highlighter",
                color: Binding(
                    get: { companionManager.highlightColor },
                    set: { companionManager.setHighlightColor($0) }
                )
            )

            Divider()
                .background(DS.Colors.borderSubtle)

            handoffToggleRow(
                title: "Send highlights to Codex",
                subtitle: "Creates screenshot + context files in ~/.codex/ThisThat/highlights.",
                systemImage: "square.and.arrow.up",
                isOn: Binding(
                    get: { companionManager.isCodexHighlightHandoffEnabled },
                    set: { companionManager.setCodexHighlightHandoffEnabled($0) }
                )
            )

            handoffToggleRow(
                title: "Attach markdown in Codex",
                subtitle: "Copies the generated .md context file and attempts Cmd+V into Codex.",
                systemImage: "doc.on.clipboard",
                isOn: Binding(
                    get: { companionManager.shouldPasteCodexHighlightDraft },
                    set: { companionManager.setShouldPasteCodexHighlightDraft($0) }
                )
            )
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: DS.CornerRadius.medium, style: .continuous)
                .fill(Color.white.opacity(0.035))
        )
        .overlay(
            RoundedRectangle(cornerRadius: DS.CornerRadius.medium, style: .continuous)
                .stroke(DS.Colors.borderSubtle, lineWidth: 0.8)
        )
    }

    private func handoffToggleRow(
        title: String,
        subtitle: String,
        systemImage: String,
        isOn: Binding<Bool>
    ) -> some View {
        HStack(spacing: 8) {
            Image(systemName: systemImage)
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(isOn.wrappedValue ? DS.Colors.accent : DS.Colors.textTertiary)
                .frame(width: 16)

            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(DS.Colors.textSecondary)
                Text(subtitle)
                    .font(.system(size: 9))
                    .foregroundColor(DS.Colors.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 6)

            Toggle("", isOn: isOn)
                .toggleStyle(.switch)
                .labelsHidden()
                .tint(DS.Colors.accent)
                .scaleEffect(0.68)
        }
    }

    private func colorSettingRow(
        title: String,
        subtitle: String,
        systemImage: String,
        color: Binding<Color>
    ) -> some View {
        HStack(spacing: 8) {
            Image(systemName: systemImage)
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(color.wrappedValue)
                .frame(width: 16)

            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(DS.Colors.textSecondary)
                Text(subtitle)
                    .font(.system(size: 9))
                    .foregroundColor(DS.Colors.textTertiary)
            }

            Spacer(minLength: 6)

            ColorPicker("", selection: color, supportsOpacity: false)
                .labelsHidden()
                .frame(width: 42)
        }
    }

    private var codexHighlightContextSection: some View {
        guard let context = companionManager.lastFocusHighlightContext else {
            return AnyView(EmptyView())
        }

        let appName = context.hoveredWindow?.appName ?? "current app"
        let selectedText = context.textSelection?.selectedText
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let hasSelectedText = selectedText?.isEmpty == false
        let ageSeconds = max(0, Int(Date().timeIntervalSince(context.createdAt)))
        let handoff = companionManager.lastCodexHighlightHandoff
        let handoffStatus: String = {
            guard let handoff, handoff.highlightID == context.id else {
                return "Preparing screenshot context..."
            }
            if let imageURL = handoff.imageURL {
                return handoff.pasteSucceeded
                    ? "Draft pasted. Crop saved at \(imageURL.lastPathComponent)."
                    : "Context copied. Crop saved at \(imageURL.lastPathComponent)."
            }
            if let error = handoff.errorMessage {
                return "Context copied without screenshot: \(error)"
            }
            return "Context copied."
        }()

        return AnyView(
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "highlighter")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(DS.Colors.accent)
                    .frame(width: 16)
                    .padding(.top, 1)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text("Highlight ready for Codex")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(DS.Colors.textSecondary)

                        Text("\(ageSeconds)s")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundColor(DS.Colors.textTertiary)
                    }

                    Text(highlightContextSummary(appName: appName, hasSelectedText: hasSelectedText))
                        .font(.system(size: 10))
                        .foregroundColor(DS.Colors.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)

                    Text(handoffStatus)
                        .font(.system(size: 9))
                        .foregroundColor(DS.Colors.textTertiary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 0)

                Button(action: {
                    companionManager.resendLatestCodexHighlightHandoff()
                }) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(DS.Colors.textTertiary)
                        .frame(width: 22, height: 22)
                        .background(
                            Circle()
                                .fill(Color.white.opacity(0.07))
                        )
                }
                .buttonStyle(.plain)
                .help("Copy or paste this highlight context again")
            }
            .padding(8)
            .background(
                RoundedRectangle(cornerRadius: DS.CornerRadius.medium, style: .continuous)
                    .fill(Color.white.opacity(0.055))
            )
            .overlay(
                RoundedRectangle(cornerRadius: DS.CornerRadius.medium, style: .continuous)
                    .stroke(DS.Colors.borderSubtle, lineWidth: 0.8)
            )
        )
    }

    private func highlightContextSummary(appName: String, hasSelectedText: Bool) -> String {
        if hasSelectedText {
            return "Codex MCP can use get_highlight_context to preserve this selected text range in \(appName)."
        }
        return "Codex MCP can inspect or act on this painted region in \(appName) with source=highlight."
    }

    // MARK: - Footer

    private var footerSection: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                // Always-visible Dev button for local visual debugging.
                // Debug-only rows stay #if DEBUG-gated inside the section.
                footerButton("Dev", systemImage: "wrench", toggled: showDevTools) {
                    showDevTools.toggle()
                }

                Spacer()

                footerButton("Quit", systemImage: "power") {
                    NSApp.terminate(nil)
                }
            }

            if showDevTools {
                devToolsSection
                    .padding(.top, 8)
            }
        }
    }

    private func footerButton(
        _ title: String,
        systemImage: String,
        toggled: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: systemImage)
                    .font(.system(size: 10))
                Text(title)
                    .font(.system(size: 11))
            }
            .foregroundColor(toggled ? DS.Colors.textSecondary : DS.Colors.textTertiary)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointerCursor()
    }

    // MARK: - Dev Tools

    /// Internal debug rows.
    @State private var showDevTools: Bool = false

    private var devToolsSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            #if DEBUG
            sectionHeader("DEBUG")

            devToolRow("Test Cursor Flight", systemImage: "arrow.up.right") {
                let s = NSScreen.main!
                companionManager.showCursorOverlayIfNeeded()
                companionManager.detectedElementScreenLocation = CGPoint(x: s.frame.midX, y: s.frame.midY)
                companionManager.detectedElementDisplayFrame = s.frame
                companionManager.detectedElementBubbleText = "Test"
                NotificationCenter.default.post(name: .thisThatDismissPanel, object: nil)
            }

            devToolRow("Show Detection Overlay", systemImage: "viewfinder") {
                companionManager.setDetectionOverlayEnabled(!companionManager.isDetectionOverlayEnabled)
                NotificationCenter.default.post(name: .thisThatDismissPanel, object: nil)
            } trailing: {
                Text(companionManager.isDetectionOverlayEnabled ? "On" : "Off")
                    .foregroundColor(companionManager.isDetectionOverlayEnabled ? DS.Colors.success : DS.Colors.textTertiary)
            }

            Spacer().frame(height: 6)
            #endif

        }
        .padding(.vertical, 4)
    }

    /// Compact uppercase section label used inside the Dev panel.
    private func sectionHeader(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 9, weight: .semibold, design: .rounded))
            .tracking(0.4)
            .foregroundColor(DS.Colors.textTertiary)
            .padding(.horizontal, 10)
            .padding(.top, 6)
            .padding(.bottom, 3)
    }

    private func devToolRow(
        _ title: String,
        systemImage: String,
        destructive: Bool = false,
        action: @escaping () -> Void,
        @ViewBuilder trailing: () -> some View = { EmptyView() }
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: systemImage)
                    .font(.system(size: 11))
                    .foregroundColor(destructive ? .red.opacity(0.7) : DS.Colors.textTertiary)
                    .frame(width: 16)

                Text(title)
                    .font(.system(size: 12))
                    .foregroundColor(destructive ? .red.opacity(0.7) : DS.Colors.textSecondary)

                Spacer()

                trailing()
                    .font(.system(size: 11))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(DevToolRowButtonStyle())
        .pointerCursor()
    }

    private struct DevToolRowButtonStyle: ButtonStyle {
        @State private var isHovered = false

        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .background(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(configuration.isPressed
                              ? DS.Colors.surface4
                              : isHovered ? DS.Colors.surface3 : Color.clear)
                )
                .onHover { isHovered = $0 }
        }
    }

    // MARK: - Visuals

    private var panelBackground: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(DS.Colors.background)
            .shadow(color: Color.black.opacity(0.5), radius: 20, x: 0, y: 10)
            .shadow(color: Color.black.opacity(0.3), radius: 4, x: 0, y: 2)
    }

    private var statusDotColor: Color {
        if !companionManager.isOverlayVisible {
            return DS.Colors.textTertiary
        }
        guard companionManager.isLegacyVoiceUIEnabled else {
            return DS.Colors.success
        }
        switch companionManager.voiceState {
        case .idle:
            return DS.Colors.success
        case .listening:
            return DS.Colors.blue400
        case .processing, .responding:
            return DS.Colors.blue400
        }
    }

    private var statusText: String {
        if !companionManager.hasCompletedOnboarding || !companionManager.allPermissionsGranted {
            return "Setup"
        }
        if !companionManager.isOverlayVisible {
            return "Ready"
        }
        guard companionManager.isLegacyVoiceUIEnabled else {
            return "Active"
        }
        switch companionManager.voiceState {
        case .idle:
            return "Active"
        case .listening:
            return "Listening"
        case .processing:
            return "Processing"
        case .responding:
            return "Responding"
        }
    }
}
