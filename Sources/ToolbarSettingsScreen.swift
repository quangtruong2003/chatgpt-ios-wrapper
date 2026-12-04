import SwiftUI

struct ToolbarSettingsScreen: View {
    let browser: Browser
    @ObservedObject var status: BrowserStatus
    @Environment(\.dismiss) private var dismiss
    @State private var editMode: EditMode = .inactive

    private var config: ToolbarConfiguration { status.toolbarSettings }

    var body: some View {
        NavigationStack {
            List {
                previewSection
                layoutSection
                activeActionsSection
                if !config.availableToAdd.isEmpty {
                    availableActionsSection
                }
                experienceSection
                updatesAndResetSection
            }
            .listStyle(.insetGrouped)
            .environment(\.editMode, $editMode)
            .navigationTitle(NSLocalizedString("Toolbar settings", comment: ""))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(NSLocalizedString("Done", comment: "")) { dismiss() }
                        .accessibilityIdentifier("settings.done")
                }
            }
        }
    }

    private var previewSection: some View {
        Section {
            ToolbarLivePreviewCard(config: config)
                .listRowInsets(EdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12))
                .listRowBackground(Color(white: 0.11))
                .accessibilityIdentifier("settings.preview")
        } header: {
            Text(NSLocalizedString("Preview", comment: ""))
        }
    }

    private var layoutSection: some View {
        Section {
            Picker(NSLocalizedString("Toolbar layout", comment: ""), selection: Binding(
                get: { config.docked },
                set: { docked in browser.updateToolbarSettings { $0.docked = docked } }
            )) {
                Text(NSLocalizedString("Floating toolbar", comment: "")).tag(false)
                Text(NSLocalizedString("Docked toolbar", comment: "")).tag(true)
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("settings.layoutPicker")

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label(NSLocalizedString("Input spacing", comment: ""), systemImage: "arrow.up.and.down")
                    Spacer()
                    Text("\(Int(config.dockedComposerGap)) pt")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("settings.gapValue")
                }
                Slider(
                    value: Binding(
                        get: { config.dockedComposerGap },
                        set: { value in browser.updateToolbarSettings { $0.dockedComposerGap = ToolbarConfiguration.clampGap(value) } }
                    ),
                    in: ToolbarConfiguration.minDockedGap...ToolbarConfiguration.maxDockedGap,
                    step: 1
                )
                .accessibilityIdentifier("settings.gapSlider")
                Text(NSLocalizedString("Distance between the message input and the horizontal docked toolbar.", comment: ""))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 2)

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label(NSLocalizedString("Toolbar opacity", comment: ""), systemImage: "circle.lefthalf.filled")
                    Spacer()
                    Text("\(Int((config.panelOpacity * 100).rounded()))%")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Slider(
                    value: Binding(
                        get: { config.panelOpacity },
                        set: { value in browser.updateToolbarSettings { $0.panelOpacity = ToolbarConfiguration.clampOpacity(value) } }
                    ),
                    in: ToolbarConfiguration.minOpacity...ToolbarConfiguration.maxOpacity,
                    step: 0.02
                )
                .accessibilityIdentifier("settings.opacitySlider")
            }
            .padding(.vertical, 2)
        } header: {
            Text(NSLocalizedString("Layout & appearance", comment: ""))
        }
    }

    private var activeActionsSection: some View {
        Section {
            ForEach(config.actions) { action in
                HStack(spacing: 12) {
                    Image(systemName: action.symbolName)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 30, height: 30)
                        .background(Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(action.localizedTitle)
                            .font(.body)
                        Text(action.localizedSubtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                    Spacer(minLength: 8)
                    if editMode == .inactive, config.actions.count > 1 {
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                browser.updateToolbarSettings { _ = $0.remove(action) }
                            }
                        } label: {
                            Image(systemName: "minus.circle.fill")
                                .font(.system(size: 20))
                                .foregroundStyle(.red.opacity(0.9))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text("\(NSLocalizedString("Remove action", comment: "")): \(action.localizedTitle)"))
                        .accessibilityIdentifier("settings.remove.\(action.rawValue)")
                    }
                }
                .deleteDisabled(config.actions.count <= 1)
            }
            .onMove { source, destination in
                browser.updateToolbarSettings { $0.move(fromOffsets: source, toOffset: destination) }
            }
            .onDelete { offsets in
                guard config.actions.count > offsets.count else { return }
                browser.updateToolbarSettings { settings in
                    for index in offsets.sorted(by: >) where settings.actions.indices.contains(index) {
                        _ = settings.remove(settings.actions[index])
                    }
                }
            }
        } header: {
            HStack {
                Text(NSLocalizedString("Active buttons", comment: ""))
                Spacer()
                Button(editMode == .active
                       ? NSLocalizedString("Done", comment: "")
                       : NSLocalizedString("Reorder", comment: "")) {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        editMode = editMode == .active ? .inactive : .active
                    }
                }
                .font(.caption.weight(.semibold))
                .textCase(nil)
                .accessibilityIdentifier("settings.reorder")
            }
        } footer: {
            Text(NSLocalizedString("Add, remove, or drag buttons to reorder. The mode/expand control stays at the end.", comment: ""))
        }
    }

    private var availableActionsSection: some View {
        Section {
            ForEach(config.availableToAdd) { action in
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        browser.updateToolbarSettings { $0.add(action) }
                    }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "plus.circle.fill")
                            .font(.system(size: 20))
                            .foregroundStyle(.green)
                            .accessibilityHidden(true)
                        Image(systemName: action.symbolName)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 30, height: 30)
                            .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(action.localizedTitle)
                                .font(.body)
                                .foregroundStyle(.primary)
                            Text(action.localizedSubtitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                        Spacer(minLength: 4)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("settings.add.\(action.rawValue)")
            }
        } header: {
            Text(NSLocalizedString("Add buttons", comment: ""))
        }
    }

    private var experienceSection: some View {
        Section {
            Toggle(isOn: Binding(
                get: { config.fastCameraCapture },
                set: { fast in browser.updateToolbarSettings { $0.fastCameraCapture = fast } }
            )) {
                Label(NSLocalizedString("Fast camera startup (1080p)", comment: ""), systemImage: "bolt.fill")
            }
            .accessibilityIdentifier("settings.fastCamera")

            Toggle(isOn: Binding(
                get: { config.hapticsEnabled },
                set: { enabled in browser.updateToolbarSettings { $0.hapticsEnabled = enabled } }
            )) {
                Label(NSLocalizedString("Haptic feedback", comment: ""), systemImage: "iphone.radiowaves.left.and.right")
            }
            .accessibilityIdentifier("settings.haptics")
        } header: {
            Text(NSLocalizedString("Experience", comment: ""))
        } footer: {
            Text(NSLocalizedString("1080p starts Quick Camera fastest. Turn off to capture up to 4K when battery and thermals allow.", comment: ""))
        }
    }

    private var updatesAndResetSection: some View {
        Section {
            Button {
                Task { await browser.checkForUpdates() }
            } label: {
                HStack(spacing: 12) {
                    Label(NSLocalizedString("Check for updates", comment: ""), systemImage: "arrow.triangle.2.circlepath.circle.fill")
                        .foregroundStyle(.primary)
                    Spacer()
                    if status.checkingForUpdates {
                        ProgressView()
                    } else {
                        Text("v\(browser.appVersion)")
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .disabled(status.checkingForUpdates)
            .accessibilityIdentifier("settings.checkUpdates")

            Button(role: .destructive) {
                withAnimation(.easeInOut(duration: 0.2)) {
                    editMode = .inactive
                    browser.updateToolbarSettings { $0.resetToDefaults(preservingDocked: false) }
                }
            } label: {
                Label(NSLocalizedString("Reset toolbar to defaults", comment: ""), systemImage: "arrow.counterclockwise")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .accessibilityIdentifier("settings.reset")
        } header: {
            Text(NSLocalizedString("About & updates", comment: ""))
        } footer: {
            Text("ChatGPT Web v\(browser.appVersion)")
                .padding(.bottom, 24)
        }
    }
}

private struct ToolbarLivePreviewCard: View {
    let config: ToolbarConfiguration
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            if config.docked {
                VStack(spacing: CGFloat(config.dockedComposerGap)) {
                    HStack(spacing: 8) {
                        Image(systemName: "plus")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Text("ChatGPT")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.title3)
                            .foregroundStyle(.white.opacity(0.85))
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 38)
                    .background(Color(white: 0.20), in: Capsule())

                    HStack(spacing: 0) {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 0) {
                                ForEach(config.actions) { action in
                                    Image(systemName: action.symbolName)
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(.white)
                                        .frame(minWidth: 34, maxWidth: .infinity)
                                }
                            }
                        }
                        Rectangle()
                            .fill(Color.white.opacity(0.20))
                            .frame(width: 1, height: 18)
                        Image(systemName: "keyboard.chevron.compact.down")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 34)
                    }
                    .padding(.horizontal, 4)
                    .frame(height: 36)
                    .background(
                        Color(white: 0.17).opacity(min(1.0, max(0.82, config.panelOpacity + 0.06))),
                        in: Capsule()
                    )
                    .overlay(Capsule().stroke(Color.white.opacity(0.22), lineWidth: 0.5))
                }
                .padding(.vertical, 6)
                .transition(.opacity)
            } else {
                HStack(alignment: .center, spacing: 14) {
                    VStack(alignment: .leading, spacing: 6) {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.white.opacity(0.10))
                            .frame(height: 12)
                            .frame(maxWidth: 160)
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.white.opacity(0.07))
                            .frame(height: 12)
                            .frame(maxWidth: 120)
                    }
                    Spacer(minLength: 8)
                    HStack(spacing: 8) {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) {
                                ForEach(config.actions) { action in
                                    Image(systemName: action.symbolName)
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(.white)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                        .frame(maxWidth: 184)
                        Rectangle()
                            .fill(Color.white.opacity(0.20))
                            .frame(width: 1, height: 16)
                        Image(systemName: "ellipsis")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 34)
                    .background(Color(white: 0.13).opacity(config.panelOpacity), in: Capsule())
                    .overlay(Capsule().stroke(Color.white.opacity(0.22), lineWidth: 0.5))
                }
                .padding(.vertical, 6)
                .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity)
        .animation(reduceMotion ? .easeOut(duration: 0.14) : .spring(response: 0.28, dampingFraction: 0.92), value: config.docked)
        .animation(reduceMotion ? .easeOut(duration: 0.14) : .spring(response: 0.24, dampingFraction: 0.94), value: config.actions)
        .animation(.easeOut(duration: 0.15), value: config.dockedComposerGap)
        .accessibilityHidden(true)
    }
}
