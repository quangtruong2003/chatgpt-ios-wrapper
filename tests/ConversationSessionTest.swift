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
        print("Conversation route, legacy migration, bounded offsets and restart: PASS")
    }
}
