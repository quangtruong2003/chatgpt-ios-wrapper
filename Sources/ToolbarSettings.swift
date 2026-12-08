import Foundation

/// All user-configurable actions that can appear on the native toolbar.
/// The dedicated expand/collapse (or composer-toggle) button always stays pinned at the end.
enum ToolbarAction: String, CaseIterable, Codable, Identifiable, Equatable, Hashable {
    case reload
    case paste
    case photoPicker
    case screenshot
    case back
    case forward
    case camera
    case newChat
    case temporaryChat
    case scrollBottom
    case scrollTop
    case previousResponse
    case findOnPage
    case downloads
    case toggleComposer
    case copyLastResponse
    case copyLink
    case chatLinks
    case exportChat
    case settings

    var id: String { rawValue }

    static let defaultActions: [ToolbarAction] = [
        .reload, .paste, .photoPicker, .screenshot, .back, .forward, .camera
    ]

    var symbolName: String {
        switch self {
        case .reload: return "arrow.clockwise"
        case .paste: return "clipboard"
        case .photoPicker: return "photo.on.rectangle.angled"
        case .screenshot: return "camera.viewfinder"
        case .back: return "chevron.left"
        case .forward: return "chevron.right"
        case .camera: return "camera.fill"
        case .newChat: return "square.and.pencil"
        case .temporaryChat: return "eye.slash"
        case .scrollBottom: return "arrow.down.to.line"
        case .scrollTop: return "arrow.up.to.line"
        case .previousResponse: return "arrow.up"
        case .findOnPage: return "magnifyingglass"
        case .downloads: return "arrow.down.circle"
        case .toggleComposer: return "keyboard.chevron.compact.down"
        case .copyLastResponse: return "doc.on.doc"
        case .copyLink: return "link"
        case .chatLinks: return "link.circle"
        case .exportChat: return "square.and.arrow.up"
        case .settings: return "gearshape"
        }
    }

    var accessibilityIdentifier: String {
        switch self {
        case .reload: return "toolbar.reload"
        case .paste: return "toolbar.paste"
        case .photoPicker: return "toolbar.photos"
        case .screenshot: return "toolbar.screenshot"
        case .back: return "toolbar.back"
        case .forward: return "toolbar.forward"
        case .camera: return "toolbar.camera"
        case .newChat: return "toolbar.newChat"
        case .temporaryChat: return "toolbar.temporaryChat"
        case .scrollBottom: return "toolbar.scrollBottom"
        case .scrollTop: return "toolbar.scrollTop"
        case .previousResponse: return "toolbar.previousResponse"
        case .findOnPage: return "toolbar.find"
        case .downloads: return "toolbar.downloads"
        case .toggleComposer: return "toolbar.composer"
        case .copyLastResponse: return "toolbar.copyLastResponse"
        case .copyLink: return "toolbar.copyLink"
        case .chatLinks: return "toolbar.chatLinks"
        case .exportChat: return "toolbar.exportChat"
        case .settings: return "toolbar.settings"
        }
    }

    var localizedTitle: String {
        switch self {
        case .reload: return NSLocalizedString("Reload page", comment: "")
        case .paste: return NSLocalizedString("Paste", comment: "")
        case .photoPicker: return NSLocalizedString("Choose photos", comment: "")
        case .screenshot: return NSLocalizedString("Capture screenshot", comment: "")
        case .back: return NSLocalizedString("Go back", comment: "")
        case .forward: return NSLocalizedString("Go forward", comment: "")
        case .camera: return NSLocalizedString("Quick camera", comment: "")
        case .newChat: return NSLocalizedString("New chat", comment: "")
        case .temporaryChat: return NSLocalizedString("Temporary chat", comment: "")
        case .scrollBottom: return NSLocalizedString("Scroll to bottom", comment: "")
        case .scrollTop: return NSLocalizedString("Scroll to top", comment: "")
        case .previousResponse: return NSLocalizedString("Previous sent message", comment: "")
        case .findOnPage: return NSLocalizedString("Find on page", comment: "")
        case .downloads: return NSLocalizedString("Downloads", comment: "")
        case .toggleComposer: return NSLocalizedString("Toggle composer", comment: "")
        case .copyLastResponse: return NSLocalizedString("Copy latest response", comment: "")
        case .copyLink: return NSLocalizedString("Copy chat link", comment: "")
        case .chatLinks: return NSLocalizedString("Links in chat", comment: "")
        case .exportChat: return NSLocalizedString("Export chat", comment: "")
        case .settings: return NSLocalizedString("Toolbar settings", comment: "")
        }
    }

    var localizedSubtitle: String {
        switch self {
        case .reload: return NSLocalizedString("Reloads the current page", comment: "")
        case .paste: return NSLocalizedString("Tap to paste all or hold to pick one item", comment: "")
        case .photoPicker: return NSLocalizedString("Pick photos from your library and attach to chat", comment: "")
        case .screenshot: return NSLocalizedString("Captures the visible page and opens sharing", comment: "")
        case .back: return NSLocalizedString("Navigates to the previous page", comment: "")
        case .forward: return NSLocalizedString("Navigates to the next page", comment: "")
        case .camera: return NSLocalizedString("Hold to preview and release to attach a photo", comment: "")
        case .newChat: return NSLocalizedString("Starts a fresh conversation", comment: "")
        case .temporaryChat: return NSLocalizedString("Opens a temporary chat session", comment: "")
        case .scrollBottom: return NSLocalizedString("Jumps to the latest message", comment: "")
        case .scrollTop: return NSLocalizedString("Jumps to the start of the conversation", comment: "")
        case .previousResponse: return NSLocalizedString("Jumps to the beginning of your sent message; tap again for an earlier message", comment: "")
        case .findOnPage: return NSLocalizedString("Searches text inside the current page", comment: "")
        case .downloads: return NSLocalizedString("Views and shares downloaded files", comment: "")
        case .toggleComposer: return NSLocalizedString("Shows or hides the message input box", comment: "")
        case .copyLastResponse: return NSLocalizedString("Copies the latest ChatGPT response", comment: "")
        case .copyLink: return NSLocalizedString("Copies the current conversation URL", comment: "")
        case .chatLinks: return NSLocalizedString("Browse and open links shared in this chat", comment: "")
        case .exportChat: return NSLocalizedString("Saves the conversation as Markdown to Downloads", comment: "")
        case .settings: return NSLocalizedString("Customizes toolbar buttons and layout", comment: "")
        }
    }

    var localizedAccessibilityHint: String {
        switch self {
        case .paste:
            return NSLocalizedString("Tap to paste all; hold and slide to select; use actions to choose one item", comment: "")
        case .camera:
            return NSLocalizedString("Hold to preview; release to attach photo; use actions for camera controls", comment: "")
        case .previousResponse:
            return NSLocalizedString("Hold to choose a sent message", comment: "")
        default:
            return localizedSubtitle
        }
    }
}

/// Persisted user preferences for the floating/docked toolbar and camera speed.
struct ToolbarConfiguration: Codable, Equatable {
    static let defaultDockedGap: Double = 5.0
    static let minDockedGap: Double = 0.0
    static let maxDockedGap: Double = 28.0
    static let defaultOpacity: Double = 0.94
    static let minOpacity: Double = 0.72
    static let maxOpacity: Double = 1.0
    static let defaultPageZoom: Double = 1.0
    static let minPageZoom: Double = 0.80
    static let maxPageZoom: Double = 1.40
    static let pageZoomStep: Double = 0.05

    var actions: [ToolbarAction]
    var docked: Bool
    var dockedComposerGap: Double
    var panelOpacity: Double
    var hapticsEnabled: Bool
    var fastCameraCapture: Bool
    var webPageZoom: Double
    var openLinksExternally: Bool
    var keepScreenAwake: Bool

    private enum CodingKeys: String, CodingKey {
        case actions
        case docked
        case dockedComposerGap
        case panelOpacity
        case hapticsEnabled
        case fastCameraCapture
        case webPageZoom
        case openLinksExternally
        case keepScreenAwake
    }

    init(actions: [ToolbarAction] = ToolbarAction.defaultActions,
         docked: Bool = false,
         dockedComposerGap: Double = ToolbarConfiguration.defaultDockedGap,
         panelOpacity: Double = ToolbarConfiguration.defaultOpacity,
         hapticsEnabled: Bool = true,
         fastCameraCapture: Bool = true,
         webPageZoom: Double = ToolbarConfiguration.defaultPageZoom,
         openLinksExternally: Bool = false,
         keepScreenAwake: Bool = false) {
        self.actions = Self.sanitizedActions(actions)
        self.docked = docked
        self.dockedComposerGap = Self.clampGap(dockedComposerGap)
        self.panelOpacity = Self.clampOpacity(panelOpacity)
        self.hapticsEnabled = hapticsEnabled
        self.fastCameraCapture = fastCameraCapture
        self.webPageZoom = Self.clampPageZoom(webPageZoom)
        self.openLinksExternally = openLinksExternally
        self.keepScreenAwake = keepScreenAwake
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let actions = try container.decode([ToolbarAction].self, forKey: .actions)
        let docked = try container.decode(Bool.self, forKey: .docked)
        let dockedComposerGap = try container.decode(Double.self, forKey: .dockedComposerGap)
        let panelOpacity = try container.decode(Double.self, forKey: .panelOpacity)
        let hapticsEnabled = try container.decode(Bool.self, forKey: .hapticsEnabled)
        let fastCameraCapture = try container.decode(Bool.self, forKey: .fastCameraCapture)
        let webPageZoom = try container.decode(Double.self, forKey: .webPageZoom)
        let openLinksExternally = try container.decodeIfPresent(Bool.self, forKey: .openLinksExternally) ?? false
        let keepScreenAwake = try container.decodeIfPresent(Bool.self, forKey: .keepScreenAwake) ?? false
        self.init(
            actions: actions,
            docked: docked,
            dockedComposerGap: dockedComposerGap,
            panelOpacity: panelOpacity,
            hapticsEnabled: hapticsEnabled,
            fastCameraCapture: fastCameraCapture,
            webPageZoom: webPageZoom,
            openLinksExternally: openLinksExternally,
            keepScreenAwake: keepScreenAwake
        )
    }

    var availableToAdd: [ToolbarAction] {
        let active = Set(actions)
        return ToolbarAction.allCases.filter { !active.contains($0) }
    }

    static func sanitizedActions(_ raw: [ToolbarAction]) -> [ToolbarAction] {
        var seen: Set<ToolbarAction> = []
        var unique: [ToolbarAction] = []
        for action in raw where seen.insert(action).inserted {
            unique.append(action)
        }
        return unique.isEmpty ? ToolbarAction.defaultActions : unique
    }

    static func clampGap(_ value: Double) -> Double {
        guard value.isFinite else { return defaultDockedGap }
        return min(maxDockedGap, max(minDockedGap, value.rounded()))
    }

    static func clampOpacity(_ value: Double) -> Double {
        guard value.isFinite else { return defaultOpacity }
        return min(maxOpacity, max(minOpacity, value))
    }

    static func clampPageZoom(_ value: Double) -> Double {
        guard value.isFinite else { return defaultPageZoom }
        let clamped = min(maxPageZoom, max(minPageZoom, value))
        return ((clamped * 20).rounded() * 5) / 100
    }

    mutating func add(_ action: ToolbarAction) {
        guard !actions.contains(action) else { return }
        actions.append(action)
    }

    @discardableResult
    mutating func remove(_ action: ToolbarAction) -> Bool {
        guard actions.count > 1, let index = actions.firstIndex(of: action) else { return false }
        actions.remove(at: index)
        return true
    }

    mutating func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        let moving = source.sorted().filter { actions.indices.contains($0) }
        guard !moving.isEmpty else { return }
        let items = moving.map { actions[$0] }
        let removedBefore = moving.filter { $0 < destination }.count
        for index in moving.reversed() { actions.remove(at: index) }
        let target = min(actions.count, max(0, destination - removedBefore))
        actions.insert(contentsOf: items, at: target)
    }

    mutating func resetToDefaults(preservingDocked: Bool = true) {
        let currentDocked = docked
        self = ToolbarConfiguration(docked: preservingDocked ? currentDocked : false)
    }
}

/// Thin UserDefaults persistence for toolbar settings; mirrors legacy `toolbarDocked`
/// so existing installations and tests remain seamlessly compatible.
final class ToolbarSettingsPersistence {
    static let actionsKey = "toolbarActionsV1"
    static let dockedKey = "toolbarDocked"
    static let dockedGapKey = "toolbarDockedComposerGap"
    static let opacityKey = "toolbarPanelOpacity"
    static let hapticsKey = "toolbarHapticsEnabled"
    static let fastCameraKey = "toolbarFastCameraCapture"
    static let pageZoomKey = "toolbarWebPageZoom"
    static let openLinksExternallyKey = "toolbarOpenLinksExternally"
    static let keepScreenAwakeKey = "toolbarKeepScreenAwake"

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func load() -> ToolbarConfiguration {
        let actions: [ToolbarAction]
        if let raw = defaults.stringArray(forKey: Self.actionsKey) {
            let decoded = raw.compactMap(ToolbarAction.init(rawValue:))
            actions = decoded.isEmpty ? ToolbarAction.defaultActions : decoded
        } else {
            actions = ToolbarAction.defaultActions
        }
        let docked = defaults.bool(forKey: Self.dockedKey)
        let gap = defaults.object(forKey: Self.dockedGapKey) as? Double ?? ToolbarConfiguration.defaultDockedGap
        let opacity = defaults.object(forKey: Self.opacityKey) as? Double ?? ToolbarConfiguration.defaultOpacity
        let haptics = defaults.object(forKey: Self.hapticsKey) as? Bool ?? true
        let fastCamera = defaults.object(forKey: Self.fastCameraKey) as? Bool ?? true
        let pageZoom = defaults.object(forKey: Self.pageZoomKey) as? Double ?? ToolbarConfiguration.defaultPageZoom
        let openLinksExternally = defaults.object(forKey: Self.openLinksExternallyKey) as? Bool ?? false
        let keepScreenAwake = defaults.object(forKey: Self.keepScreenAwakeKey) as? Bool ?? false
        return ToolbarConfiguration(actions: actions, docked: docked, dockedComposerGap: gap,
                                    panelOpacity: opacity, hapticsEnabled: haptics,
                                    fastCameraCapture: fastCamera, webPageZoom: pageZoom,
                                    openLinksExternally: openLinksExternally,
                                    keepScreenAwake: keepScreenAwake)
    }

    func save(_ config: ToolbarConfiguration) {
        let sanitized = ToolbarConfiguration(actions: config.actions,
                                             docked: config.docked,
                                             dockedComposerGap: config.dockedComposerGap,
                                             panelOpacity: config.panelOpacity,
                                             hapticsEnabled: config.hapticsEnabled,
                                             fastCameraCapture: config.fastCameraCapture,
                                             webPageZoom: config.webPageZoom,
                                             openLinksExternally: config.openLinksExternally,
                                             keepScreenAwake: config.keepScreenAwake)
        defaults.set(sanitized.actions.map(\.rawValue), forKey: Self.actionsKey)
        defaults.set(sanitized.docked, forKey: Self.dockedKey)
        defaults.set(sanitized.dockedComposerGap, forKey: Self.dockedGapKey)
        defaults.set(sanitized.panelOpacity, forKey: Self.opacityKey)
        defaults.set(sanitized.hapticsEnabled, forKey: Self.hapticsKey)
        defaults.set(sanitized.fastCameraCapture, forKey: Self.fastCameraKey)
        defaults.set(sanitized.webPageZoom, forKey: Self.pageZoomKey)
        defaults.set(sanitized.openLinksExternally, forKey: Self.openLinksExternallyKey)
        defaults.set(sanitized.keepScreenAwake, forKey: Self.keepScreenAwakeKey)
    }
}

/// Semantic version comparison and GitHub Releases response parsing for in-app update checks.
struct AppReleaseUpdate: Equatable {
    let version: String
    let tagName: String
    let releaseNotes: String
    let releasePageURL: URL
    let ipaDownloadURL: URL?
}

enum UpdateCheckOutcome: Equatable {
    case updateAvailable(AppReleaseUpdate)
    case upToDate(currentVersion: String, latestVersion: String)
}

enum AppUpdateChecker {
    static let latestReleaseAPIURL = URL(string: "https://api.github.com/repos/quangtruong2003/chatgpt-ios-wrapper/releases/latest")!

    private struct GitHubReleaseResponse: Decodable {
        struct Asset: Decodable {
            let name: String
            let browserDownloadURL: String

            enum CodingKeys: String, CodingKey {
                case name
                case browserDownloadURL = "browser_download_url"
            }
        }

        let tagName: String
        let htmlURL: String
        let body: String?
        let draft: Bool?
        let prerelease: Bool?
        let assets: [Asset]?

        enum CodingKeys: String, CodingKey {
            case tagName = "tag_name"
            case htmlURL = "html_url"
            case body
            case draft
            case prerelease
            case assets
        }
    }

    enum ParseError: Error, Equatable {
        case invalidResponse
        case untrustedURL
        case draftRelease
    }

    static func normalizedVersion(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("v") || trimmed.hasPrefix("V") {
            return String(trimmed.dropFirst())
        }
        return trimmed
    }

    /// Compares dot-separated numeric versions (ignoring optional `-prerelease` / `+build` suffix,
    /// while treating a final release as newer than a prerelease with the same numeric core).
    static func isVersion(_ candidate: String, newerThan current: String) -> Bool {
        guard let lhs = parseVersion(candidate), let rhs = parseVersion(current) else { return false }
        let count = max(lhs.numbers.count, rhs.numbers.count)
        for index in 0..<count {
            let a = index < lhs.numbers.count ? lhs.numbers[index] : 0
            let b = index < rhs.numbers.count ? rhs.numbers[index] : 0
            if a != b { return a > b }
        }
        // Same numeric triple: stable beats prerelease.
        if lhs.prerelease == nil && rhs.prerelease != nil { return true }
        if lhs.prerelease != nil && rhs.prerelease == nil { return false }
        if let a = lhs.prerelease, let b = rhs.prerelease { return a.localizedStandardCompare(b) == .orderedDescending }
        return false
    }

    private static func parseVersion(_ raw: String) -> (numbers: [Int], prerelease: String?)? {
        let clean = normalizedVersion(raw)
        guard !clean.isEmpty else { return nil }
        let withoutBuild = clean.split(separator: "+", maxSplits: 1).first.map(String.init) ?? clean
        let parts = withoutBuild.split(separator: "-", maxSplits: 1)
        let core = String(parts[0])
        let prerelease = parts.count > 1 ? String(parts[1]) : nil
        let segments = core.split(separator: ".")
        guard !segments.isEmpty else { return nil }
        var numbers: [Int] = []
        for segment in segments {
            guard let value = Int(segment), value >= 0 else { return nil }
            numbers.append(value)
        }
        return (numbers, prerelease)
    }

    private static let repositoryReleasePrefix = "/quangtruong2003/chatgpt-ios-wrapper/releases"

    private static func validatedReleasePageURL(_ raw: String) -> URL? {
        guard let url = URL(string: raw),
              url.scheme?.lowercased() == "https",
              url.user == nil, url.password == nil,
              let host = url.host?.lowercased(),
              host == "github.com",
              url.path.lowercased().hasPrefix(repositoryReleasePrefix) else { return nil }
        return url
    }

    private static func validatedAssetDownloadURL(_ raw: String) -> URL? {
        guard let url = URL(string: raw),
              url.scheme?.lowercased() == "https",
              url.user == nil, url.password == nil,
              let host = url.host?.lowercased() else {
            return nil
        }
        if host == "github.com" {
            return url.path.lowercased().hasPrefix(repositoryReleasePrefix + "/download/") ? url : nil
        }
        if host == "objects.githubusercontent.com" || host == "release-assets.githubusercontent.com" {
            return url
        }
        return nil
    }

    static func parseLatestRelease(data: Data, currentVersion: String) throws -> UpdateCheckOutcome {
        let release: GitHubReleaseResponse
        do {
            release = try JSONDecoder().decode(GitHubReleaseResponse.self, from: data)
        } catch {
            throw ParseError.invalidResponse
        }
        if release.draft == true { throw ParseError.draftRelease }
        guard let releasePageURL = validatedReleasePageURL(release.htmlURL) else {
            throw ParseError.untrustedURL
        }
        let latest = normalizedVersion(release.tagName)
        let current = normalizedVersion(currentVersion)
        guard parseVersion(latest) != nil else { throw ParseError.invalidResponse }
        if release.prerelease == true {
            return .upToDate(currentVersion: current, latestVersion: latest)
        }
        guard isVersion(latest, newerThan: current) else {
            return .upToDate(currentVersion: current, latestVersion: latest)
        }
        let ipaURL = release.assets?
            .first(where: { $0.name.lowercased().hasSuffix(".ipa") })
            .flatMap { validatedAssetDownloadURL($0.browserDownloadURL) }
        let notes = (release.body ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: \.isNewline)
            .prefix(4)
            .joined(separator: "\n")
        return .updateAvailable(AppReleaseUpdate(
            version: latest,
            tagName: release.tagName,
            releaseNotes: String(notes.prefix(280)),
            releasePageURL: releasePageURL,
            ipaDownloadURL: ipaURL
        ))
    }
}
