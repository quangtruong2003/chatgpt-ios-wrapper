import SwiftUI
import Combine

@MainActor
private final class ToolbarActionsSlice: ObservableObject {
    @Published private(set) var actions: [ToolbarAction]

    init(actions: [ToolbarAction]) {
        self.actions = actions
    }

    func update(_ newValue: [ToolbarAction]) {
        if actions != newValue {
            actions = newValue
        }
    }
}

@MainActor
private final class ToolbarAvailableActionsSlice: ObservableObject {
    @Published private(set) var availableActions: [ToolbarAction]

    init(availableActions: [ToolbarAction]) {
        self.availableActions = availableActions
    }

    func update(_ newValue: [ToolbarAction]) {
        if availableActions != newValue {
            availableActions = newValue
        }
    }
}

@MainActor
private final class ToolbarExperienceSlice: ObservableObject {
    struct Preferences: Equatable {
        var fastCameraCapture: Bool
        var hapticsEnabled: Bool
        var openLinksExternally: Bool
        var keepScreenAwake: Bool
    }

    @Published private(set) var prefs: Preferences

    init(prefs: Preferences) {
        self.prefs = prefs
    }

    func update(_ newValue: Preferences) {
        if prefs != newValue {
            prefs = newValue
        }
    }
}

@MainActor
private final class ToolbarSettingsSliceCoordinator: ObservableObject {
    let activeActions: ToolbarActionsSlice
    let availableActions: ToolbarAvailableActionsSlice
    let experience: ToolbarExperienceSlice
    @Published private(set) var hasAvailableActions: Bool

    private var cancellable: AnyCancellable?

    init(toolbarState: BrowserToolbarState) {
        let initial = toolbarState.toolbarSettings
        self.activeActions = ToolbarActionsSlice(actions: initial.actions)
        self.availableActions = ToolbarAvailableActionsSlice(availableActions: initial.availableToAdd)
        self.experience = ToolbarExperienceSlice(prefs: ToolbarExperienceSlice.Preferences(
            fastCameraCapture: initial.fastCameraCapture,
            hapticsEnabled: initial.hapticsEnabled,
            openLinksExternally: initial.openLinksExternally,
            keepScreenAwake: initial.keepScreenAwake
        ))
        self.hasAvailableActions = !initial.availableToAdd.isEmpty
        self.cancellable = toolbarState.$toolbarSettings.sink { [weak self] config in
            self?.sync(with: config)
        }
    }

    private func sync(with config: ToolbarConfiguration) {
        activeActions.update(config.actions)
        availableActions.update(config.availableToAdd)
        experience.update(ToolbarExperienceSlice.Preferences(
            fastCameraCapture: config.fastCameraCapture,
            hapticsEnabled: config.hapticsEnabled,
            openLinksExternally: config.openLinksExternally,
            keepScreenAwake: config.keepScreenAwake
        ))
        let available = !config.availableToAdd.isEmpty
        if hasAvailableActions != available {
            hasAvailableActions = available
        }
    }
}

struct ToolbarSettingsScreen: View {
    let browser: Browser
    let toolbarState: BrowserToolbarState
    let presentationState: BrowserPresentationState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var coordinator: ToolbarSettingsSliceCoordinator
    @State private var editMode: EditMode = .inactive
    @State private var undoResetConfig: ToolbarConfiguration?

    init(browser: Browser, toolbarState: BrowserToolbarState, presentationState: BrowserPresentationState) {
        self.browser = browser
        self.toolbarState = toolbarState
        self.presentationState = presentationState
        self._coordinator = StateObject(wrappedValue: ToolbarSettingsSliceCoordinator(toolbarState: toolbarState))
    }

    private func mutateSettings(saveImmediately: Bool, _ mutate: (inout ToolbarConfiguration) -> Void) {
        if undoResetConfig != nil {
            undoResetConfig = nil
        }
        browser.updateToolbarSettings(saveImmediately: saveImmediately, mutate)
    }

    var body: some View {
        NavigationStack {
            GeometryReader { proxy in
                let useSplitPane = !dynamicTypeSize.isAccessibilitySize && proxy.size.width >= 680
                let pinCompactPreview = !useSplitPane && !dynamicTypeSize.isAccessibilitySize && proxy.size.height >= 540
                let sidebarWidth = min(300, max(252, proxy.size.width * 0.36))
                let splitCanvasHeight = min(236, max(148, proxy.size.height - 148))
                Group {
                    if useSplitPane {
                        HStack(spacing: 0) {
                            SplitPreviewSidebar(toolbarState: toolbarState, canvasHeight: splitCanvasHeight)
                                .frame(width: sidebarWidth)
                            Rectangle()
                                .fill(Color.white.opacity(0.10))
                                .frame(width: 1)
                                .ignoresSafeArea(edges: .bottom)
                            settingsList(includeInlinePreview: false, listWidth: proxy.size.width - sidebarWidth - 1)
                        }
                    } else if pinCompactPreview {
                        VStack(spacing: 0) {
                            CompactPinnedPreview(toolbarState: toolbarState)
                            Rectangle()
                                .fill(Color.white.opacity(0.10))
                                .frame(height: 1)
                            settingsList(includeInlinePreview: false, listWidth: proxy.size.width)
                        }
                    } else {
                        settingsList(includeInlinePreview: true, listWidth: proxy.size.width)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .navigationTitle(NSLocalizedString("Toolbar settings", comment: ""))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(NSLocalizedString("Done", comment: "")) {
                        browser.flushToolbarSettingsPersistence()
                        dismiss()
                    }
                    .accessibilityIdentifier("settings.done")
                }
            }
        }
        .onDisappear {
            browser.flushToolbarSettingsPersistence()
        }
    }

    private func settingsList(includeInlinePreview: Bool, listWidth: CGFloat) -> some View {
        List {
            if includeInlinePreview {
                InlinePreviewSection(toolbarState: toolbarState)
            }
            LayoutSection(
                browser: browser,
                toolbarState: toolbarState,
                listWidth: listWidth,
                mutateSettings: mutateSettings
            )
            ActiveActionsSection(
                slice: coordinator.activeActions,
                editMode: $editMode,
                mutateSettings: mutateSettings
            )
            if coordinator.hasAvailableActions {
                AvailableActionsSection(
                    slice: coordinator.availableActions,
                    mutateSettings: mutateSettings
                )
            }
            ExperienceSection(
                slice: coordinator.experience,
                mutateSettings: mutateSettings
            )
            updatesAndResetSection
        }
        .listStyle(.insetGrouped)
        .environment(\.editMode, $editMode)
    }

    private var updatesAndResetSection: some View {
        Section {
            UpdateCheckRow(browser: browser, presentationState: presentationState)

            if let previous = undoResetConfig {
                Button {
                    withAnimation(MotionTokens.SwiftUIMotion.standard(reduceMotion: reduceMotion)) {
                        undoResetConfig = nil
                        browser.updateToolbarSettings { $0 = previous }
                    }
                } label: {
                    Label(NSLocalizedString("Undo reset", comment: ""), systemImage: "arrow.uturn.backward")
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .accessibilityIdentifier("settings.undoReset")
            }

            Button(role: .destructive) {
                let previous = toolbarState.toolbarSettings
                let defaults = ToolbarConfiguration(docked: false)
                withAnimation(MotionTokens.SwiftUIMotion.standard(reduceMotion: reduceMotion)) {
                    editMode = .inactive
                    undoResetConfig = previous != defaults ? previous : nil
                    browser.updateToolbarSettings { $0.resetToDefaults(preservingDocked: false) }
                }
            } label: {
                Label(NSLocalizedString("Reset toolbar to defaults", comment: ""), systemImage: "arrow.counterclockwise")
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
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

private struct CompactPinnedPreview: View {
    @ObservedObject var toolbarState: BrowserToolbarState

    var body: some View {
        VStack(spacing: 8) {
            ToolbarLivePreviewCard(config: toolbarState.toolbarSettings, expandedCanvas: false, expandedHeight: 236)
                .accessibilityIdentifier("settings.preview")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color(white: 0.09))
    }
}

private struct SplitPreviewSidebar: View {
    @ObservedObject var toolbarState: BrowserToolbarState
    let canvasHeight: CGFloat

    var body: some View {
        let config = toolbarState.toolbarSettings
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                Text(NSLocalizedString("Preview", comment: ""))
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)

                ToolbarLivePreviewCard(config: config, expandedCanvas: true, expandedHeight: canvasHeight)
                    .accessibilityIdentifier("settings.preview")

                HStack(spacing: 8) {
                    previewMetricBadge(
                        symbol: config.docked ? "rectangle.bottomthird.inset.filled" : "rectangle.portrait",
                        value: "\(config.actions.count)"
                    )
                    previewMetricBadge(
                        symbol: "circle.lefthalf.filled",
                        value: "\(Int((config.panelOpacity * 100).rounded()))%"
                    )
                    previewMetricBadge(
                        symbol: "textformat.size",
                        value: "\(Int((config.webPageZoom * 100).rounded()))%"
                    )
                }
            }
            .padding(20)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color(white: 0.08))
    }

    private func previewMetricBadge(symbol: String, value: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: symbol)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.caption.monospacedDigit().weight(.medium))
                .foregroundStyle(.primary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.white.opacity(0.10), lineWidth: 0.5)
        )
        .accessibilityHidden(true)
    }
}

private struct InlinePreviewSection: View {
    @ObservedObject var toolbarState: BrowserToolbarState

    var body: some View {
        Section {
            ToolbarLivePreviewCard(config: toolbarState.toolbarSettings, expandedCanvas: false, expandedHeight: 236)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
                .accessibilityIdentifier("settings.preview")
        } header: {
            Text(NSLocalizedString("Preview", comment: ""))
        }
    }
}

private struct LayoutSection: View {
    let browser: Browser
    @ObservedObject var toolbarState: BrowserToolbarState
    let listWidth: CGFloat
    let mutateSettings: (Bool, (inout ToolbarConfiguration) -> Void) -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var config: ToolbarConfiguration { toolbarState.toolbarSettings }

    var body: some View {
        Section {
            Picker(NSLocalizedString("Toolbar layout", comment: ""), selection: Binding(
                get: { config.docked },
                set: { docked in
                    withAnimation(MotionTokens.SwiftUIMotion.standard(reduceMotion: reduceMotion)) {
                        mutateSettings(true) { $0.docked = docked }
                    }
                }
            )) {
                Text(NSLocalizedString("Floating toolbar", comment: "")).tag(false)
                Text(NSLocalizedString("Docked toolbar", comment: "")).tag(true)
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("settings.layoutPicker")

            if config.docked {
                let gapText = "\(Int(config.dockedComposerGap)) pt"
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Label(NSLocalizedString("Input spacing", comment: ""), systemImage: "arrow.up.and.down")
                        Spacer()
                        Text(gapText)
                            .font(.subheadline.monospacedDigit().weight(.medium))
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier("settings.gapValue")
                    }
                    Slider(
                        value: Binding(
                            get: { config.dockedComposerGap },
                            set: { value in
                                mutateSettings(false) {
                                    $0.dockedComposerGap = ToolbarConfiguration.clampGap(value)
                                }
                            }
                        ),
                        in: ToolbarConfiguration.minDockedGap...ToolbarConfiguration.maxDockedGap,
                        step: 1,
                        onEditingChanged: { editing in
                            if !editing { browser.flushToolbarSettingsPersistence() }
                        }
                    )
                    .accessibilityValue(Text(gapText))
                    .accessibilityIdentifier("settings.gapSlider")
                    Text(NSLocalizedString("Distance between the message input and the horizontal docked toolbar.", comment: ""))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 2)
                .transition(.opacity)
            }

            let opacityText = "\(Int((config.panelOpacity * 100).rounded()))%"
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label(NSLocalizedString("Toolbar opacity", comment: ""), systemImage: "circle.lefthalf.filled")
                    Spacer()
                    Text(opacityText)
                        .font(.subheadline.monospacedDigit().weight(.medium))
                        .foregroundStyle(.secondary)
                }
                Slider(
                    value: Binding(
                        get: { config.panelOpacity },
                        set: { value in
                            mutateSettings(false) {
                                $0.panelOpacity = ToolbarConfiguration.clampOpacity(value)
                            }
                        }
                    ),
                    in: ToolbarConfiguration.minOpacity...ToolbarConfiguration.maxOpacity,
                    step: 0.02,
                    onEditingChanged: { editing in
                        if !editing { browser.flushToolbarSettingsPersistence() }
                    }
                )
                .accessibilityValue(Text(opacityText))
                .accessibilityIdentifier("settings.opacitySlider")
            }
            .padding(.vertical, 2)

            Group {
                if dynamicTypeSize >= .xLarge || listWidth < 380 {
                    VStack(alignment: .leading, spacing: 8) {
                        Label(NSLocalizedString("Text size", comment: ""), systemImage: "textformat.size")
                        zoomControls
                    }
                } else {
                    HStack(spacing: 8) {
                        Label(NSLocalizedString("Text size", comment: ""), systemImage: "textformat.size")
                        Spacer(minLength: 8)
                        zoomControls
                    }
                }
            }
            .padding(.vertical, 2)
        } header: {
            Text(NSLocalizedString("Layout & appearance", comment: ""))
        }
    }

    private var zoomControls: some View {
        let zoomPercent = "\(Int((config.webPageZoom * 100).rounded()))%"
        return HStack(spacing: 2) {
            Button {
                withAnimation(MotionTokens.SwiftUIMotion.snappy(reduceMotion: reduceMotion)) {
                    mutateSettings(true) {
                        $0.webPageZoom = ToolbarConfiguration.clampPageZoom($0.webPageZoom - ToolbarConfiguration.pageZoomStep)
                    }
                }
            } label: {
                Image(systemName: "minus")
                    .font(.subheadline.weight(.semibold))
                    .frame(width: 38, height: 34)
                    .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .disabled(config.webPageZoom <= ToolbarConfiguration.minPageZoom + 0.001)
            .accessibilityLabel(Text(NSLocalizedString("Zoom out", comment: "")))
            .accessibilityIdentifier("settings.zoomOut")

            Button {
                withAnimation(MotionTokens.SwiftUIMotion.snappy(reduceMotion: reduceMotion)) {
                    mutateSettings(true) { $0.webPageZoom = ToolbarConfiguration.defaultPageZoom }
                }
            } label: {
                Text(zoomPercent)
                    .font(.subheadline.monospacedDigit().weight(.medium))
                    .foregroundStyle(abs(config.webPageZoom - 1.0) > 0.001 ? Color.primary : Color.secondary)
                    .frame(minWidth: 50, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .disabled(abs(config.webPageZoom - 1.0) <= 0.001)
            .accessibilityLabel(Text(NSLocalizedString("Reset text size", comment: "")))
            .accessibilityValue(Text(zoomPercent))
            .accessibilityIdentifier("settings.zoomReset")

            Button {
                withAnimation(MotionTokens.SwiftUIMotion.snappy(reduceMotion: reduceMotion)) {
                    mutateSettings(true) {
                        $0.webPageZoom = ToolbarConfiguration.clampPageZoom($0.webPageZoom + ToolbarConfiguration.pageZoomStep)
                    }
                }
            } label: {
                Image(systemName: "plus")
                    .font(.subheadline.weight(.semibold))
                    .frame(width: 38, height: 34)
                    .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .disabled(config.webPageZoom >= ToolbarConfiguration.maxPageZoom - 0.001)
            .accessibilityLabel(Text(NSLocalizedString("Zoom in", comment: "")))
            .accessibilityIdentifier("settings.zoomIn")
        }
    }
}

private struct ActionIconBadge: View {
    let action: ToolbarAction
    let active: Bool

    private var tint: Color {
        switch action {
        case .reload, .back, .forward, .scrollBottom, .scrollTop, .previousResponse:
            return .blue
        case .paste, .photoPicker, .screenshot, .camera:
            return .indigo
        case .newChat, .temporaryChat, .copyLastResponse, .copyLink, .chatLinks, .exportChat:
            return .teal
        case .findOnPage, .downloads, .toggleComposer, .settings:
            return .orange
        }
    }

    var body: some View {
        Image(systemName: action.symbolName)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(active ? Color.white : Color.white.opacity(0.88))
            .frame(width: 32, height: 32)
            .background(
                tint.opacity(active ? 0.24 : 0.14),
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(tint.opacity(active ? 0.34 : 0.20), lineWidth: 0.5)
            )
            .accessibilityHidden(true)
    }
}

private struct ActiveActionsSection: View {
    @ObservedObject var slice: ToolbarActionsSlice
    @Binding var editMode: EditMode
    let mutateSettings: (Bool, (inout ToolbarConfiguration) -> Void) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let actions = slice.actions
        Section {
            ForEach(actions) { action in
                HStack(spacing: 12) {
                    ActionIconBadge(action: action, active: true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(action.localizedTitle)
                            .font(.body)
                        Text(action.localizedSubtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                    Spacer(minLength: 4)
                    if editMode == .inactive, actions.count > 1 {
                        Button {
                            withAnimation(MotionTokens.SwiftUIMotion.snappy(reduceMotion: reduceMotion)) {
                                mutateSettings(true) { _ = $0.remove(action) }
                            }
                        } label: {
                            Image(systemName: "minus.circle.fill")
                                .font(.system(size: 20))
                                .foregroundStyle(Color.red.opacity(0.9))
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(Text("\(NSLocalizedString("Remove action", comment: "")): \(action.localizedTitle)"))
                        .accessibilityIdentifier("settings.remove.\(action.rawValue)")
                    }
                }
                .deleteDisabled(editMode == .active || actions.count <= 1)
            }
            .onMove { source, destination in
                mutateSettings(true) { $0.move(fromOffsets: source, toOffset: destination) }
            }
            .onDelete { offsets in
                guard actions.count > offsets.count else { return }
                mutateSettings(true) { settings in
                    for index in offsets.sorted(by: >) where settings.actions.indices.contains(index) {
                        _ = settings.remove(settings.actions[index])
                    }
                }
            }
        } header: {
            HStack {
                Text("\(NSLocalizedString("Active buttons", comment: "")) · \(actions.count)")
                Spacer()
                Button {
                    withAnimation(MotionTokens.SwiftUIMotion.snappy(reduceMotion: reduceMotion)) {
                        editMode = editMode == .active ? .inactive : .active
                    }
                } label: {
                    Text(editMode == .active
                         ? NSLocalizedString("Done", comment: "")
                         : NSLocalizedString("Reorder", comment: ""))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                        .textCase(nil)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(
                            editMode == .active ? Color.accentColor.opacity(0.20) : Color.white.opacity(0.08),
                            in: Capsule()
                        )
                        .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("settings.reorder")
            }
        } footer: {
            Text(NSLocalizedString("Add, remove, or drag buttons to reorder. The mode/expand control stays at the end.", comment: ""))
        }
    }
}

private struct AvailableActionsSection: View {
    @ObservedObject var slice: ToolbarAvailableActionsSlice
    let mutateSettings: (Bool, (inout ToolbarConfiguration) -> Void) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Section {
            ForEach(slice.availableActions) { action in
                Button {
                    withAnimation(MotionTokens.SwiftUIMotion.snappy(reduceMotion: reduceMotion)) {
                        mutateSettings(true) { $0.add(action) }
                    }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "plus.circle.fill")
                            .font(.system(size: 20))
                            .foregroundStyle(.green)
                            .accessibilityHidden(true)
                        ActionIconBadge(action: action, active: false)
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
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("settings.add.\(action.rawValue)")
            }
        } header: {
            Text(NSLocalizedString("Add buttons", comment: ""))
        }
    }
}

private struct ExperienceSection: View {
    @ObservedObject var slice: ToolbarExperienceSlice
    let mutateSettings: (Bool, (inout ToolbarConfiguration) -> Void) -> Void

    var body: some View {
        Section {
            Toggle(isOn: Binding(
                get: { slice.prefs.fastCameraCapture },
                set: { fast in mutateSettings(true) { $0.fastCameraCapture = fast } }
            )) {
                Label(NSLocalizedString("Fast camera startup (1080p)", comment: ""), systemImage: "bolt.fill")
            }
            .accessibilityIdentifier("settings.fastCamera")

            Toggle(isOn: Binding(
                get: { slice.prefs.hapticsEnabled },
                set: { enabled in mutateSettings(true) { $0.hapticsEnabled = enabled } }
            )) {
                Label(NSLocalizedString("Haptic feedback", comment: ""), systemImage: "iphone.radiowaves.left.and.right")
            }
            .accessibilityIdentifier("settings.haptics")

            Toggle(isOn: Binding(
                get: { slice.prefs.openLinksExternally },
                set: { external in mutateSettings(true) { $0.openLinksExternally = external } }
            )) {
                Label(NSLocalizedString("Open links in external browser", comment: ""), systemImage: "safari")
            }
            .accessibilityIdentifier("settings.openLinksExternally")

            Toggle(isOn: Binding(
                get: { slice.prefs.keepScreenAwake },
                set: { awake in mutateSettings(true) { $0.keepScreenAwake = awake } }
            )) {
                Label(NSLocalizedString("Keep screen awake", comment: ""), systemImage: "sun.max.fill")
            }
            .accessibilityIdentifier("settings.keepScreenAwake")
        } header: {
            Text(NSLocalizedString("Experience", comment: ""))
        } footer: {
            Text("\(NSLocalizedString("1080p starts Quick Camera fastest. Turn off to capture up to 4K when battery and thermals allow.", comment: "")) \(NSLocalizedString("External browser opens web links outside the app. Keep screen awake prevents auto-lock while ChatGPT is active.", comment: ""))")
        }
    }
}

private struct UpdateCheckRow: View {
    let browser: Browser
    @ObservedObject var presentationState: BrowserPresentationState

    var body: some View {
        Button {
            Task { await browser.checkForUpdates() }
        } label: {
            HStack(spacing: 12) {
                Label(NSLocalizedString("Check for updates", comment: ""), systemImage: "arrow.triangle.2.circlepath.circle.fill")
                    .foregroundStyle(.primary)
                Spacer()
                if presentationState.checkingForUpdates {
                    ProgressView()
                } else {
                    Text("v\(browser.appVersion)")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            .frame(minHeight: 44)
        }
        .disabled(presentationState.checkingForUpdates)
        .accessibilityIdentifier("settings.checkUpdates")
    }
}

private struct ToolbarLivePreviewCard: View {
    let config: ToolbarConfiguration
    let expandedCanvas: Bool
    let expandedHeight: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var previewScale: CGFloat {
        CGFloat(min(1.22, max(0.84, config.webPageZoom)))
    }

    private var zoomBadge: String? {
        guard abs(config.webPageZoom - 1.0) > 0.005 else { return nil }
        return "\(Int((config.webPageZoom * 100).rounded()))%"
    }

    var body: some View {
        ZStack {
            if config.docked {
                dockedPreview
                    .transition(.opacity)
            } else {
                floatingPreview
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, expandedCanvas ? 14 : 10)
        .frame(maxWidth: .infinity)
        .frame(height: expandedCanvas ? expandedHeight : 132)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(white: 0.12))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.5)
        )
        .overlay(alignment: .topLeading) {
            if let zoomBadge {
                Text(zoomBadge)
                    .font(.caption2.monospacedDigit().weight(.semibold))
                    .foregroundStyle(Color.white.opacity(0.9))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Color.blue.opacity(0.32), in: Capsule())
                    .overlay(Capsule().stroke(Color.blue.opacity(0.5), lineWidth: 0.5))
                    .padding(8)
                    .transition(.opacity)
            }
        }
        .animation(MotionTokens.SwiftUIMotion.standard(reduceMotion: reduceMotion), value: config.docked)
        .animation(MotionTokens.SwiftUIMotion.snappy(reduceMotion: reduceMotion), value: config.actions)
        .animation(MotionTokens.SwiftUIMotion.snappy(reduceMotion: reduceMotion), value: config.webPageZoom)
        .animation(MotionTokens.SwiftUIMotion.progress(reduceMotion: reduceMotion), value: config.dockedComposerGap)
        .accessibilityHidden(true)
    }

    private var mockTranscriptLines: some View {
        VStack(alignment: .leading, spacing: expandedCanvas ? 10 : 7) {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.white.opacity(0.14))
                .frame(width: min(145, 108 * previewScale), height: max(11, 14 * previewScale))
                .frame(maxWidth: .infinity, alignment: .trailing)

            VStack(alignment: .leading, spacing: 5) {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(Color.white.opacity(0.10))
                    .frame(height: max(8, 10 * previewScale))
                    .frame(maxWidth: min(210, 165 * previewScale))
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(Color.white.opacity(0.08))
                    .frame(height: max(8, 10 * previewScale))
                    .frame(maxWidth: min(176, 132 * previewScale))
                if expandedCanvas {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(Color.white.opacity(0.06))
                        .frame(height: max(8, 10 * previewScale))
                        .frame(maxWidth: min(140, 100 * previewScale))
                }
            }
        }
    }

    private var dockedPreview: some View {
        VStack(spacing: 0) {
            if expandedCanvas {
                mockTranscriptLines
                Spacer(minLength: 14)
            }
            VStack(spacing: CGFloat(config.dockedComposerGap) * (expandedCanvas ? 1.0 : 0.65)) {
                HStack(spacing: 8) {
                    Image(systemName: "plus")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text("ChatGPT")
                        .font(.system(size: min(17, max(12, 14 * previewScale))))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.title3)
                        .foregroundStyle(Color.white.opacity(0.85))
                }
                .padding(.horizontal, 14)
                .frame(height: 36)
                .background(Color(white: 0.20), in: Capsule())

                HStack(spacing: 0) {
                    if config.actions.count <= 7 {
                        HStack(spacing: 0) {
                            ForEach(config.actions) { action in
                                Image(systemName: action.symbolName)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .frame(maxWidth: .infinity)
                            }
                        }
                    } else {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 0) {
                                ForEach(config.actions) { action in
                                    Image(systemName: action.symbolName)
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(.white)
                                        .frame(width: 34)
                                }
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
        }
    }

    private var floatingPreview: some View {
        HStack(alignment: .center, spacing: 14) {
            mockTranscriptLines
            Spacer(minLength: 4)
            VStack(spacing: 5) {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 4) {
                        ForEach(config.actions) { action in
                            Image(systemName: action.symbolName)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 24, height: 20)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .frame(height: min(expandedCanvas ? max(84, expandedHeight - 84) : 72, CGFloat(config.actions.count) * 24 + 4))
                Rectangle()
                    .fill(Color.white.opacity(0.20))
                    .frame(width: 16, height: 1)
                Image(systemName: "chevron.up")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 24, height: 16)
            }
            .padding(.vertical, 6)
            .padding(.horizontal, 5)
            .background(Color(white: 0.13).opacity(config.panelOpacity), in: Capsule())
            .overlay(Capsule().stroke(Color.white.opacity(0.22), lineWidth: 0.5))
        }
    }
}
