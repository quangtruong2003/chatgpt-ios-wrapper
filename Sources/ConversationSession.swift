import Foundation

final class ConversationSession {
    private struct ScrollRecord: Codable {
        enum CodingKeys: String, CodingKey { case path, y }
        let path: String
        let y: Double
        var sampledAt: Double = 0
    }

    private static let routeKey = "lastChatGPTRoute"
    private static let legacyScrollKey = "lastChatGPTScroll"
    private static let scrollMapKey = "lastChatGPTScrollMap"
    private let defaults: UserDefaults
    private var offsets: [ScrollRecord] = []

    init(defaults: UserDefaults) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.scrollMapKey) {
            offsets = Array((try? JSONDecoder().decode([ScrollRecord].self, from: data))?.suffix(12) ?? [])
        } else if let route = lastRoute, let y = defaults.object(forKey: Self.legacyScrollKey) as? NSNumber {
            record(y.doubleValue, for: route.path)
        }
    }

    static func route(_ url: URL?) -> URL? {
        guard let url, var parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme?.lowercased() == "https", parts.host?.lowercased() == "chatgpt.com",
              parts.user == nil, parts.password == nil, parts.port == nil || parts.port == 443 else { return nil }
        let path = parts.path.lowercased()
        guard !path.hasPrefix("/auth"), !path.hasPrefix("/api"), !path.hasPrefix("/login") else { return nil }
        parts.port = nil
        parts.query = nil
        parts.fragment = nil
        if parts.path.isEmpty { parts.path = "/" }
        return parts.url
    }

    static func isConversationPath(_ path: String) -> Bool {
        let parts = path.split(separator: "/")
        return (parts.count == 2 && parts[0] == "c") ||
            (parts.count == 4 && parts[0] == "g" && parts[2] == "c")
    }

    var lastRoute: URL? {
        Self.route(defaults.string(forKey: Self.routeKey).flatMap(URL.init(string:)))
    }

    func remember(_ candidate: URL?) {
        guard let url = Self.route(candidate) else { return }
        if defaults.string(forKey: Self.routeKey) != url.absoluteString {
            defaults.set(url.absoluteString, forKey: Self.routeKey)
        }
    }

    func offset(for path: String) -> Double? {
        offsets.last(where: { $0.path == path })?.y
    }

    func record(_ y: Double, for path: String, sampledAt: Double = 0) {
        guard Self.isConversationPath(path), y.isFinite, y >= 0, y <= 10_000_000,
              sampledAt.isFinite, sampledAt >= 0 else { return }
        if let index = offsets.firstIndex(where: { $0.path == path }) {
            guard sampledAt >= offsets[index].sampledAt else { return }
            if abs(offsets[index].y - y) < 1 && index == offsets.count - 1 {
                offsets[index].sampledAt = sampledAt
                return
            }
            offsets.remove(at: index)
        }
        offsets.append(ScrollRecord(path: path, y: y, sampledAt: sampledAt))
        if offsets.count > 12 {
            offsets.removeFirst(offsets.count - 12)
        }
        if let data = try? JSONEncoder().encode(offsets) {
            defaults.set(data, forKey: Self.scrollMapKey)
        }
    }
}
