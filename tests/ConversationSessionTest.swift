import Foundation

@main
struct ConversationSessionTest {
    static func main() {
        let suite = "ConversationSessionTest-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let earlier = URL(string: "https://chatgpt.com/c/earlier?source=test")!
        let later = URL(string: "https://chatgpt.com/c/later")!
        let home = URL(string: "https://chatgpt.com/")!
        defaults.set(earlier.absoluteString, forKey: "lastChatGPTRoute")
        defaults.set(540.0, forKey: "lastChatGPTScroll")
        let session = ConversationSession(defaults: defaults)
        precondition(session.lastRoute?.query == nil)
        precondition(session.offset(for: earlier.path) == 540)
        precondition(session.offset(for: later.path) == nil)

        session.record(120, for: later.path)
        session.remember(home)
        session.record(.infinity, for: earlier.path)
        session.record(-.infinity, for: earlier.path)
        session.record(.nan, for: earlier.path)
        session.record(20_000_000, for: earlier.path)
        session.record(-20_000_000, for: earlier.path)
        let reopened = ConversationSession(defaults: defaults)
        precondition(reopened.lastRoute == home)
        precondition(reopened.offset(for: earlier.path) == 540)
        precondition(reopened.offset(for: later.path) == 120)
        precondition(reopened.offset(for: home.path) == nil)

        // Modern reversed timelines use negative scrollTop above the bottom.
        let modernPath = "/c/modern-reversed"
        reopened.record(-1412, for: modernPath, sampledAt: 900)
        precondition(ConversationSession(defaults: defaults).offset(for: modernPath) == -1412)
        reopened.record(0, for: modernPath, sampledAt: 950)
        precondition(ConversationSession(defaults: defaults).offset(for: modernPath) == 0)

        reopened.record(290, for: later.path, sampledAt: 1200)
        reopened.record(290, for: later.path, sampledAt: 1400)
        reopened.record(80, for: later.path, sampledAt: 1300)
        precondition(reopened.offset(for: later.path) == 290)

        for index in 1...12 {
            reopened.record(Double(index), for: "/c/\(index)")
        }
        let bounded = ConversationSession(defaults: defaults)
        precondition(bounded.offset(for: earlier.path) == nil)
        precondition(bounded.offset(for: later.path) == nil)
        precondition(bounded.offset(for: "/c/1") == 1)
        bounded.record(0, for: "/c/12")
        precondition(ConversationSession(defaults: defaults).offset(for: "/c/12") == 0)

        for path in ["/", "/gpts", "/apps", "/images", "/settings", "/g/g-project/project"] {
            precondition(!ConversationSession.isConversationPath(path))
            bounded.record(100, for: path)
            precondition(bounded.offset(for: path) == nil)
        }
        precondition(ConversationSession.isConversationPath("/c/chat"))
        precondition(ConversationSession.isConversationPath("/g/g-project/c/chat"))
        let auth = URL(string: "https://chatgpt.com/auth/callback?code=redacted")!
        precondition(ConversationSession.route(auth) == nil)
        precondition(ConversationSession.route(URL(string: "https://example.org/c/earlier")) == nil)

        // History menu labels stay readable and never expose query tokens.
        let homeLabel = ConversationSession.historyLabel(title: "ChatGPT", url: home)
        precondition(homeLabel.title == NSLocalizedString("New chat", comment: "") && homeLabel.subtitle == nil)
        let tempLabel = ConversationSession.historyLabel(title: "ChatGPT", url: URL(string: "https://chatgpt.com/?temporary-chat=true&token=secret")!)
        precondition(tempLabel.title == NSLocalizedString("Temporary chat", comment: "") && tempLabel.subtitle == nil)
        let tempNamed = ConversationSession.historyLabel(title: "Quick draft", url: URL(string: "https://chatgpt.com/?temporary-chat=true")!)
        precondition(tempNamed.title == "Quick draft" && tempNamed.subtitle == NSLocalizedString("Temporary chat", comment: ""))
        let chatLabel = ConversationSession.historyLabel(title: "Swift Concurrency", url: URL(string: "https://chatgpt.com/c/abc?model=gpt")!)
        precondition(chatLabel.title == "Swift Concurrency" && chatLabel.subtitle == nil)
        let untitledChat = ConversationSession.historyLabel(title: "  ", url: URL(string: "https://chatgpt.com/c/abc?token=secret")!)
        precondition(untitledChat.title == "ChatGPT" && untitledChat.subtitle == "/c/abc")
        let gptsLabel = ConversationSession.historyLabel(title: "ChatGPT", url: URL(string: "https://chatgpt.com/gpts?q=secret")!)
        precondition(gptsLabel.title == "ChatGPT" && gptsLabel.subtitle == "/gpts")
        let longPath = "/" + String(repeating: "segment/", count: 14)
        let longPathLabel = ConversationSession.historyLabel(title: "", url: URL(string: "https://chatgpt.com" + longPath)!)
        precondition(longPathLabel.title.count == 80 && longPathLabel.subtitle == nil)
        let authLabel = ConversationSession.historyLabel(title: "Sign in", url: auth)
        precondition(authLabel.title == "Sign in" && authLabel.subtitle == "/auth/callback")
        let oauthLabel = ConversationSession.historyLabel(title: "Sign in", url: URL(string: "https://auth.openai.com/login?state=secret")!)
        precondition(oauthLabel.title == "Sign in" && oauthLabel.subtitle == "auth.openai.com")
        let tempDisabled = ConversationSession.historyLabel(title: "ChatGPT", url: URL(string: "https://chatgpt.com/?temporary-chat=0")!)
        precondition(tempDisabled.title == NSLocalizedString("New chat", comment: "") && tempDisabled.subtitle == nil)
        let hostlessLabel = ConversationSession.historyLabel(title: "", url: URL(string: "about:blank?token=secret#frag")!)
        precondition(hostlessLabel.title == "about:blank" && hostlessLabel.subtitle == nil)
        let multilineLabel = ConversationSession.historyLabel(title: "  Swift\n\tGuide  ", url: URL(string: "https://chatgpt.com/c/multi")!)
        precondition(multilineLabel.title == "Swift Guide" && multilineLabel.subtitle == nil)

        // ExternalLinkPolicy: internal URL checks
        precondition(ExternalLinkPolicy.isInternalURL(URL(string: "https://chatgpt.com/c/123")!))
        precondition(ExternalLinkPolicy.isInternalURL(URL(string: "https://chat.chatgpt.com/")!))
        precondition(ExternalLinkPolicy.isInternalURL(URL(string: "https://openai.com/blog")!))
        precondition(ExternalLinkPolicy.isInternalURL(URL(string: "https://auth.openai.com/authorize")!))
        precondition(!ExternalLinkPolicy.isInternalURL(URL(string: "http://chatgpt.com/")!))
        precondition(!ExternalLinkPolicy.isInternalURL(URL(string: "https://notchatgpt.com/")!))
        precondition(!ExternalLinkPolicy.isInternalURL(URL(string: "https://evilopenai.com/")!))
        precondition(!ExternalLinkPolicy.isInternalURL(URL(string: "https://user@chatgpt.com/")!))
        precondition(!ExternalLinkPolicy.isInternalURL(URL(string: "https://user:pass@openai.com/")!))

        // ExternalLinkPolicy: validatedExternalWebURL & safeExternalAppURL
        precondition(ExternalLinkPolicy.validatedExternalWebURL(URL(string: "https://example.com/page")!) != nil)
        precondition(ExternalLinkPolicy.validatedExternalWebURL(URL(string: "http://example.com:8080/path?q=1")!) != nil)
        precondition(ExternalLinkPolicy.validatedExternalWebURL(URL(string: "ftp://example.com/file")!) == nil)
        precondition(ExternalLinkPolicy.validatedExternalWebURL(URL(string: "javascript:alert(1)")!) == nil)
        precondition(ExternalLinkPolicy.validatedExternalWebURL(URL(string: "https://user@example.com/")!) == nil)
        precondition(ExternalLinkPolicy.validatedExternalWebURL(URL(string: "https://user:pass@example.com/")!) == nil)
        if let noHost = URL(string: "https:///nohost") {
            precondition(ExternalLinkPolicy.validatedExternalWebURL(noHost) == nil)
        }
        let overlongWeb = URL(string: "https://example.com/" + String(repeating: "a", count: 16_400))!
        precondition(ExternalLinkPolicy.validatedExternalWebURL(overlongWeb) == nil)

        precondition(ExternalLinkPolicy.safeExternalAppURL(URL(string: "mailto:user@example.com")!) != nil)
        precondition(ExternalLinkPolicy.safeExternalAppURL(URL(string: "mailto:?subject=Report")!) != nil)
        precondition(ExternalLinkPolicy.safeExternalAppURL(URL(string: "tel:+1-555-123-4567")!) != nil)
        precondition(ExternalLinkPolicy.safeExternalAppURL(URL(string: "sms:+15551234567")!) != nil)
        precondition(ExternalLinkPolicy.safeExternalAppURL(URL(string: "facetime:user@example.com")!) != nil)
        precondition(ExternalLinkPolicy.safeExternalAppURL(URL(string: "facetime://apple.com")!) != nil)
        precondition(ExternalLinkPolicy.safeExternalAppURL(URL(string: "facetime-audio://apple.com")!) != nil)
        precondition(ExternalLinkPolicy.safeExternalAppURL(URL(string: "facetime://user@apple.com")!) == nil)
        precondition(ExternalLinkPolicy.safeExternalAppURL(URL(string: "facetime-audio://user:pass@apple.com")!) == nil)
        for emptyAppRaw in ["mailto:", "tel:", "sms:", "facetime://", "mailto:%20%20"] {
            if let emptyAppURL = URL(string: emptyAppRaw) {
                precondition(ExternalLinkPolicy.safeExternalAppURL(emptyAppURL) == nil)
            }
        }
        precondition(ExternalLinkPolicy.safeExternalAppURL(URL(string: "http://example.com")!) == nil)
        let overlongApp = URL(string: "mailto:a@b.com?body=" + String(repeating: "x", count: 4_100))!
        precondition(ExternalLinkPolicy.safeExternalAppURL(overlongApp) == nil)

        // ExternalLinkPolicy: parsedExternalBridgeURL (stray %, valid %XX, app schemes, Unicode, rejections)
        let trimmedURL = ExternalLinkPolicy.parsedExternalBridgeURL(from: "  https://example.com/ok  ")
        precondition(trimmedURL?.absoluteString == "https://example.com/ok")

        let strayPercent = ExternalLinkPolicy.parsedExternalBridgeURL(from: "https://example.com/sale/50%off")
        precondition(strayPercent?.absoluteString == "https://example.com/sale/50%25off")

        let mixedPercent = ExternalLinkPolicy.parsedExternalBridgeURL(from: "https://example.com/q?a=100%working&b=hello%20world")
        precondition(mixedPercent?.absoluteString == "https://example.com/q?a=100%25working&b=hello%20world")

        let trailingPercent = ExternalLinkPolicy.parsedExternalBridgeURL(from: "https://example.com/trailing%")
        precondition(trailingPercent?.absoluteString == "https://example.com/trailing%25")

        let shortHexPercent = ExternalLinkPolicy.parsedExternalBridgeURL(from: "https://example.com/trailing%a")
        precondition(shortHexPercent?.absoluteString == "https://example.com/trailing%25a")

        let doublePercent = ExternalLinkPolicy.parsedExternalBridgeURL(from: "https://example.com/%%20")
        precondition(doublePercent?.absoluteString == "https://example.com/%25%20")

        let unicodeSpaceURL = ExternalLinkPolicy.parsedExternalBridgeURL(from: "https://example.com/path with spaces/Việt Nam")
        precondition(unicodeSpaceURL != nil && ExternalLinkPolicy.validatedExternalWebURL(unicodeSpaceURL!) != nil)
        precondition(unicodeSpaceURL?.absoluteString == "https://example.com/path%20with%20spaces/Vi%E1%BB%87t%20Nam")

        let spacedTel = ExternalLinkPolicy.parsedExternalBridgeURL(from: "tel:+1 (555) 123-4567")
        precondition(spacedTel?.absoluteString == "tel:+1%20(555)%20123-4567")
        precondition(spacedTel.flatMap(ExternalLinkPolicy.safeExternalAppURL) != nil)

        let spacedMailto = ExternalLinkPolicy.parsedExternalBridgeURL(from: "mailto:user@example.com?subject=Meeting Notes&body=50% done")
        precondition(spacedMailto?.absoluteString == "mailto:user@example.com?subject=Meeting%20Notes&body=50%25%20done")
        precondition(spacedMailto.flatMap(ExternalLinkPolicy.safeExternalAppURL) != nil)

        let spacedSMS = ExternalLinkPolicy.parsedExternalBridgeURL(from: "sms:+1 (555) 123-4567")
        precondition(spacedSMS?.absoluteString == "sms:+1%20(555)%20123-4567")
        precondition(spacedSMS.flatMap(ExternalLinkPolicy.safeExternalAppURL) != nil)

        let hostFaceTime = ExternalLinkPolicy.parsedExternalBridgeURL(from: "facetime://apple.com")
        precondition(hostFaceTime.flatMap(ExternalLinkPolicy.safeExternalAppURL) != nil)

        let spacedFaceTimeAudio = ExternalLinkPolicy.parsedExternalBridgeURL(from: "facetime-audio:+1 (555) 123-4567")
        precondition(spacedFaceTimeAudio?.absoluteString == "facetime-audio:+1%20(555)%20123-4567")
        precondition(spacedFaceTimeAudio.flatMap(ExternalLinkPolicy.safeExternalAppURL) != nil)

        let ipv6URL = ExternalLinkPolicy.parsedExternalBridgeURL(from: "http://[::1]:8080/health")
        precondition(ipv6URL?.absoluteString == "http://[::1]:8080/health")

        precondition(ExternalLinkPolicy.parsedExternalBridgeURL(from: "") == nil)
        precondition(ExternalLinkPolicy.parsedExternalBridgeURL(from: "   ") == nil)
        precondition(ExternalLinkPolicy.parsedExternalBridgeURL(from: "javascript:alert(1)") == nil)
        precondition(ExternalLinkPolicy.parsedExternalBridgeURL(from: "javascript:alert(1) // x") == nil)
        precondition(ExternalLinkPolicy.parsedExternalBridgeURL(from: "data:text/html,<script>alert(1)</script>") == nil)
        precondition(ExternalLinkPolicy.parsedExternalBridgeURL(from: "file:///etc/passwd") == nil)
        precondition(ExternalLinkPolicy.parsedExternalBridgeURL(from: "https://example.com/a\nb") == nil)
        precondition(ExternalLinkPolicy.parsedExternalBridgeURL(from: "https://example.com/a\rb") == nil)
        precondition(ExternalLinkPolicy.parsedExternalBridgeURL(from: "https://example.com/a\0b") == nil)
        precondition(ExternalLinkPolicy.parsedExternalBridgeURL(from: "https://example.com/" + String(repeating: "a", count: 16_400)) == nil)
        precondition(ExternalLinkPolicy.parsedExternalBridgeURL(from: "https://example.com/" + String(repeating: " ", count: 6_000) + "end") == nil)

        // ExternalLinkPolicy: directDownloadURL
        precondition(ExternalLinkPolicy.directDownloadURL(URL(string: "https://example.com/report.pdf")!))
        precondition(ExternalLinkPolicy.directDownloadURL(URL(string: "https://example.com/archive.ZIP")!))
        precondition(ExternalLinkPolicy.directDownloadURL(URL(string: "https://github.com/org/repo/releases/download/v1.0/app.bin")!))
        precondition(ExternalLinkPolicy.directDownloadURL(URL(string: "https://github.com/org/repo/releases/latest/download/app")!))
        precondition(!ExternalLinkPolicy.directDownloadURL(URL(string: "https://github.com/org/repo/blob/main/report.pdf")!))
        precondition(ExternalLinkPolicy.directDownloadURL(URL(string: "https://objects.githubusercontent.com/some/path")!))
        precondition(ExternalLinkPolicy.directDownloadURL(URL(string: "https://release-assets.githubusercontent.com/some/path")!))
        precondition(ExternalLinkPolicy.directDownloadURL(URL(string: "https://codeload.github.com/org/repo/zip/main")!))
        precondition(ExternalLinkPolicy.directDownloadURL(URL(string: "https://chatgpt.com/backend-api/files/file-123/download")!))
        precondition(ExternalLinkPolicy.directDownloadURL(URL(string: "https://chatgpt.com/backend-api/estuary/content?id=1")!))
        precondition(ExternalLinkPolicy.directDownloadURL(URL(string: "https://example.com/export?rscd=attachment%3B%20filename%3Dreport.txt")!))
        precondition(ExternalLinkPolicy.directDownloadURL(URL(string: "https://example.com/export?Response-Content-Disposition=ATTACHMENT")!))
        precondition(!ExternalLinkPolicy.directDownloadURL(URL(string: "https://example.com/export?rscd=inline")!))
        precondition(!ExternalLinkPolicy.directDownloadURL(URL(string: "https://user:pass@example.com/report.pdf")!))
        precondition(!ExternalLinkPolicy.directDownloadURL(URL(string: "ftp://example.com/report.pdf")!))

        // ExternalLinkPolicy: shouldOpenSubframeLinkExternally
        let widgetHTTPS = URL(string: "https://widget.example.com/embed")!
        precondition(ExternalLinkPolicy.shouldOpenSubframeLinkExternally(
            URL(string: "mailto:help@example.com")!, sourceURL: URL(string: "https://chatgpt.com/c/1")!, isOAuth: false))
        precondition(ExternalLinkPolicy.shouldOpenSubframeLinkExternally(
            URL(string: "tel:+15551234567")!, sourceURL: widgetHTTPS, isOAuth: false))
        precondition(!ExternalLinkPolicy.shouldOpenSubframeLinkExternally(
            URL(string: "facetime://user@apple.com")!, sourceURL: widgetHTTPS, isOAuth: false))
        precondition(!ExternalLinkPolicy.shouldOpenSubframeLinkExternally(
            URL(string: "javascript:alert(1)")!, sourceURL: widgetHTTPS, isOAuth: false))
        precondition(!ExternalLinkPolicy.shouldOpenSubframeLinkExternally(
            URL(string: "https://chatgpt.com/c/2")!, sourceURL: widgetHTTPS, isOAuth: false))
        precondition(!ExternalLinkPolicy.shouldOpenSubframeLinkExternally(
            URL(string: "https://accounts.google.com/o/oauth2/v2/auth")!, sourceURL: widgetHTTPS, isOAuth: true))
        precondition(!ExternalLinkPolicy.shouldOpenSubframeLinkExternally(
            URL(string: "https://widget.example.com/next")!, sourceURL: widgetHTTPS, isOAuth: false))
        precondition(!ExternalLinkPolicy.shouldOpenSubframeLinkExternally(
            URL(string: "https://widget.example.com:443/next")!, sourceURL: widgetHTTPS, isOAuth: false))
        precondition(ExternalLinkPolicy.shouldOpenSubframeLinkExternally(
            URL(string: "https://widget.example.com:8443/next")!, sourceURL: widgetHTTPS, isOAuth: false))
        precondition(ExternalLinkPolicy.shouldOpenSubframeLinkExternally(
            URL(string: "http://widget.example.com/next")!, sourceURL: widgetHTTPS, isOAuth: false))
        precondition(ExternalLinkPolicy.shouldOpenSubframeLinkExternally(
            URL(string: "https://other.example.com/article")!, sourceURL: widgetHTTPS, isOAuth: false))
        precondition(ExternalLinkPolicy.shouldOpenSubframeLinkExternally(
            URL(string: "https://other.example.com/article")!, sourceURL: URL(string: "about:blank")!, isOAuth: false))
        precondition(ExternalLinkPolicy.shouldOpenSubframeLinkExternally(
            URL(string: "https://other.example.com/article")!, sourceURL: URL(string: "about:srcdoc")!, isOAuth: false))
        precondition(ExternalLinkPolicy.shouldOpenSubframeLinkExternally(
            URL(string: "https://other.example.com/article")!, sourceURL: nil, isOAuth: false))
        precondition(!ExternalLinkPolicy.shouldOpenSubframeLinkExternally(
            URL(string: "https://user:pass@other.example.com/article")!, sourceURL: widgetHTTPS, isOAuth: false))

        print("Conversation route, legacy migration, bounded offsets, ExternalLinkPolicy and restart: PASS")
    }
}
