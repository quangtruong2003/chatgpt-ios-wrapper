import Foundation

@main
struct ToolbarSettingsTest {
    static func main() {
        var config = ToolbarConfiguration()
        precondition(ToolbarAction.defaultActions == [.reload, .paste, .photoPicker, .screenshot, .back, .forward, .camera])
        precondition(!ToolbarAction.defaultActions.contains(.exportChat))
        precondition(!ToolbarAction.defaultActions.contains(.chatLinks))
        precondition(config.actions == ToolbarAction.defaultActions)
        precondition(config.actions.contains(.photoPicker))
        precondition(config.dockedComposerGap == 5.0)
        precondition(config.fastCameraCapture == true)
        precondition(config.hapticsEnabled == true)
        precondition(config.webPageZoom == 1.0)
        precondition(config.openLinksExternally == false)
        precondition(config.keepScreenAwake == false)
        precondition(config.availableToAdd.contains(.copyLastResponse))
        precondition(config.availableToAdd.contains(.chatLinks))
        precondition(config.availableToAdd.contains(.exportChat))
        precondition(ToolbarAction.copyLastResponse.accessibilityIdentifier == "toolbar.copyLastResponse")
        precondition(ToolbarAction.chatLinks.symbolName == "link.circle")
        precondition(ToolbarAction.chatLinks.accessibilityIdentifier == "toolbar.chatLinks")
        precondition(ToolbarAction.chatLinks.localizedTitle == NSLocalizedString("Links in chat", comment: "") &&
                     !ToolbarAction.chatLinks.localizedTitle.isEmpty)
        precondition(ToolbarAction.chatLinks.localizedSubtitle == NSLocalizedString("Browse and open links shared in this chat", comment: "") &&
                     !ToolbarAction.chatLinks.localizedSubtitle.isEmpty)
        precondition(ToolbarAction.exportChat.symbolName == "square.and.arrow.up")
        precondition(ToolbarAction.exportChat.accessibilityIdentifier == "toolbar.exportChat")
        precondition(ToolbarAction.exportChat.localizedTitle == NSLocalizedString("Export chat", comment: "") &&
                     !ToolbarAction.exportChat.localizedTitle.isEmpty)
        precondition(ToolbarAction.exportChat.localizedSubtitle == NSLocalizedString("Saves the conversation as Markdown to Downloads", comment: "") &&
                     !ToolbarAction.exportChat.localizedSubtitle.isEmpty)

        config.add(.chatLinks)
        precondition(config.actions.last == .chatLinks)
        precondition(!config.availableToAdd.contains(.chatLinks))
        precondition(config.remove(.chatLinks))
        precondition(config.availableToAdd.contains(.chatLinks))

        // Add, deduplicate, reorder, and prevent removing the last remaining button.
        config.add(.exportChat)
        precondition(config.actions.last == .exportChat)
        precondition(!config.availableToAdd.contains(.exportChat))
        let countAfterExportAdd = config.actions.count
        config.add(.exportChat)
        precondition(config.actions.count == countAfterExportAdd)
        config.move(fromOffsets: IndexSet(integer: config.actions.count - 1), toOffset: 0)
        precondition(config.actions.first == .exportChat)
        precondition(config.remove(.exportChat))
        precondition(!config.actions.contains(.exportChat))
        precondition(config.availableToAdd.contains(.exportChat))

        config.add(.scrollBottom)
        precondition(config.actions.last == .scrollBottom)
        let countAfterAdd = config.actions.count
        config.add(.scrollBottom)
        precondition(config.actions.count == countAfterAdd)

        config.move(fromOffsets: IndexSet(integer: config.actions.count - 1), toOffset: 0)
        precondition(config.actions.first == .scrollBottom)

        precondition(config.remove(.scrollBottom))
        precondition(!config.actions.contains(.scrollBottom))
        precondition(config.availableToAdd.contains(.scrollBottom))
        precondition(config.availableToAdd.contains(.previousResponse))
        config.add(.previousResponse)
        precondition(config.actions.last == .previousResponse)
        precondition(ToolbarAction.previousResponse.accessibilityIdentifier == "toolbar.previousResponse")
        precondition(ToolbarAction.previousResponse.localizedAccessibilityHint == NSLocalizedString("Hold to choose a sent message", comment: ""))
        precondition(config.remove(.previousResponse))

        var single = ToolbarConfiguration(actions: [.reload])
        precondition(!single.remove(.reload))
        precondition(single.actions == [.reload])

        // Clamping bounds for gap and opacity.
        let clamped = ToolbarConfiguration(actions: [.reload, .reload], docked: true,
                                           dockedComposerGap: 99, panelOpacity: 0.1)
        precondition(clamped.actions == [.reload])
        precondition(clamped.dockedComposerGap == ToolbarConfiguration.maxDockedGap)
        precondition(clamped.panelOpacity == ToolbarConfiguration.minOpacity)

        let negativeClamped = ToolbarConfiguration(dockedComposerGap: -10, panelOpacity: .nan, webPageZoom: .nan)
        precondition(negativeClamped.dockedComposerGap == 0)
        precondition(negativeClamped.panelOpacity == ToolbarConfiguration.defaultOpacity)
        precondition(negativeClamped.webPageZoom == ToolbarConfiguration.defaultPageZoom)
        precondition(ToolbarConfiguration.clampPageZoom(0.4) == ToolbarConfiguration.minPageZoom)
        precondition(ToolbarConfiguration.clampPageZoom(3.0) == ToolbarConfiguration.maxPageZoom)
        precondition(ToolbarConfiguration.clampPageZoom(.greatestFiniteMagnitude) == ToolbarConfiguration.maxPageZoom)
        precondition(ToolbarConfiguration.clampPageZoom(-.greatestFiniteMagnitude) == ToolbarConfiguration.minPageZoom)
        precondition(ToolbarConfiguration.clampPageZoom(.infinity) == ToolbarConfiguration.defaultPageZoom)
        precondition(ToolbarConfiguration.clampPageZoom(1.13) == 1.15)
        precondition(ToolbarConfiguration.clampPageZoom(0.95 + 0.05) == 1.0)
        var steppedZoom = ToolbarConfiguration.minPageZoom
        for expected in stride(from: 80, through: 140, by: 5) {
            precondition(Int((steppedZoom * 100).rounded()) == expected)
            steppedZoom = ToolbarConfiguration.clampPageZoom(steppedZoom + ToolbarConfiguration.pageZoomStep)
        }

        // Persistence round-trip on an isolated UserDefaults suite.
        let suiteName = "ToolbarSettingsTest.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = ToolbarSettingsPersistence(defaults: defaults)
        var custom = ToolbarConfiguration(
            actions: [.photoPicker, .camera, .scrollBottom, .previousResponse, .copyLastResponse, .chatLinks, .exportChat, .settings],
            docked: true,
            dockedComposerGap: 14,
            panelOpacity: 0.84,
            hapticsEnabled: false,
            fastCameraCapture: false,
            webPageZoom: 1.15,
            openLinksExternally: true,
            keepScreenAwake: true
        )
        store.save(custom)
        precondition(store.load() == custom)
        precondition(store.load().actions.contains(.chatLinks))
        precondition(store.load().actions.contains(.exportChat))
        precondition(store.load().openLinksExternally == true)
        precondition(store.load().keepScreenAwake == true)
        precondition(defaults.bool(forKey: ToolbarSettingsPersistence.dockedKey) == true)
        precondition(defaults.double(forKey: ToolbarSettingsPersistence.pageZoomKey) == 1.15)
        precondition(defaults.bool(forKey: ToolbarSettingsPersistence.openLinksExternallyKey) == true)
        precondition(defaults.bool(forKey: ToolbarSettingsPersistence.keepScreenAwakeKey) == true)

        let encodedCustom = try! JSONEncoder().encode(custom)
        let decodedCustom = try! JSONDecoder().decode(ToolbarConfiguration.self, from: encodedCustom)
        precondition(decodedCustom == custom)

        // Backwards-compatible decoding when legacy JSON omits openLinksExternally & keepScreenAwake.
        let legacyJSON = """
        {
          "actions": ["reload", "paste", "chatLinks"],
          "docked": true,
          "dockedComposerGap": 12,
          "panelOpacity": 0.9,
          "hapticsEnabled": false,
          "fastCameraCapture": true,
          "webPageZoom": 1.1
        }
        """.data(using: .utf8)!
        let decodedLegacy = try! JSONDecoder().decode(ToolbarConfiguration.self, from: legacyJSON)
        precondition(decodedLegacy.actions == [.reload, .paste, .chatLinks])
        precondition(decodedLegacy.docked == true)
        precondition(decodedLegacy.dockedComposerGap == 12)
        precondition(decodedLegacy.panelOpacity == 0.9)
        precondition(decodedLegacy.hapticsEnabled == false)
        precondition(decodedLegacy.fastCameraCapture == true)
        precondition(decodedLegacy.webPageZoom == 1.1)
        precondition(decodedLegacy.openLinksExternally == false)
        precondition(decodedLegacy.keepScreenAwake == false)

        custom.resetToDefaults(preservingDocked: false)
        precondition(custom == ToolbarConfiguration())
        precondition(custom.actions == ToolbarAction.defaultActions)
        precondition(custom.openLinksExternally == false)
        precondition(custom.keepScreenAwake == false)

        // Semantic version comparison for in-app update checking.
        precondition(AppUpdateChecker.isVersion("v1.10.0", newerThan: "1.9.1"))
        precondition(AppUpdateChecker.isVersion("2.0.0", newerThan: "1.99.99"))
        precondition(AppUpdateChecker.isVersion("1.10.1", newerThan: "1.10.0"))
        precondition(AppUpdateChecker.isVersion("1.10.0", newerThan: "1.10.0-beta.1"))
        precondition(!AppUpdateChecker.isVersion("1.10.0", newerThan: "1.10.0"))
        precondition(!AppUpdateChecker.isVersion("1.9.1", newerThan: "1.10.0"))
        precondition(!AppUpdateChecker.isVersion("invalid", newerThan: "1.10.0"))

        // GitHub Releases JSON parsing & HTTPS host validation.
        let releaseJSON = """
        {
          "tag_name": "v2.0.0",
          "html_url": "https://github.com/quangtruong2003/chatgpt-ios-wrapper/releases/tag/v2.0.0",
          "body": "Line 1\\nLine 2",
          "draft": false,
          "prerelease": false,
          "assets": [
            {
              "name": "ChatGPTWeb-unsigned.ipa",
              "browser_download_url": "https://github.com/quangtruong2003/chatgpt-ios-wrapper/releases/download/v2.0.0/ChatGPTWeb-unsigned.ipa"
            }
          ]
        }
        """.data(using: .utf8)!
        let updateOutcome = try! AppUpdateChecker.parseLatestRelease(data: releaseJSON, currentVersion: "1.10.0")
        guard case .updateAvailable(let update) = updateOutcome else {
            preconditionFailure("Expected updateAvailable")
        }
        precondition(update.version == "2.0.0")
        precondition(update.ipaDownloadURL?.lastPathComponent == "ChatGPTWeb-unsigned.ipa")

        let upToDateOutcome = try! AppUpdateChecker.parseLatestRelease(data: releaseJSON, currentVersion: "2.0.0")
        guard case .upToDate(let current, let latest) = upToDateOutcome else {
            preconditionFailure("Expected upToDate")
        }
        precondition(current == "2.0.0" && latest == "2.0.0")

        // Untrusted release URL must be rejected.
        let badURLJSON = """
        {
          "tag_name": "v2.0.0",
          "html_url": "https://evil.example/release",
          "draft": false,
          "assets": []
        }
        """.data(using: .utf8)!
        do {
            _ = try AppUpdateChecker.parseLatestRelease(data: badURLJSON, currentVersion: "1.0.0")
            preconditionFailure("Untrusted URL must throw")
        } catch let error as AppUpdateChecker.ParseError {
            precondition(error == .untrustedURL)
        } catch {
            preconditionFailure("Unexpected error: \(error)")
        }

        // Foreign GitHub repository URL and prerelease builds must not prompt stable users.
        let foreignRepoJSON = """
        {
          "tag_name": "v9.0.0",
          "html_url": "https://github.com/another-owner/other-repo/releases/tag/v9.0.0",
          "draft": false,
          "assets": []
        }
        """.data(using: .utf8)!
        do {
            _ = try AppUpdateChecker.parseLatestRelease(data: foreignRepoJSON, currentVersion: "1.0.0")
            preconditionFailure("Foreign repo URL must throw")
        } catch let error as AppUpdateChecker.ParseError {
            precondition(error == .untrustedURL)
        } catch {
            preconditionFailure("Unexpected error: \(error)")
        }

        let prereleaseJSON = """
        {
          "tag_name": "v9.0.0-beta.1",
          "html_url": "https://github.com/quangtruong2003/chatgpt-ios-wrapper/releases/tag/v9.0.0-beta.1",
          "draft": false,
          "prerelease": true,
          "assets": []
        }
        """.data(using: .utf8)!
        let prereleaseOutcome = try! AppUpdateChecker.parseLatestRelease(data: prereleaseJSON, currentVersion: "1.10.0")
        guard case .upToDate = prereleaseOutcome else {
            preconditionFailure("Prerelease must be treated as upToDate for stable channel")
        }

        print("Toolbar settings customization, persistence, and update checker: PASS")
    }
}
