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
        print("Conversation route, legacy migration, bounded offsets and restart: PASS")
    }
}
