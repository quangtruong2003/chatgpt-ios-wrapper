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

    static func historyLabel(title: String?, url: URL) -> (title: String, subtitle: String?) {
        let trimmed = (title ?? "")
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        if url.isFileURL {
            let fallback = url.lastPathComponent.isEmpty ? url.path : url.lastPathComponent
            return (String((trimmed.isEmpty ? fallback : trimmed).prefix(80)), nil)
        }
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let host = components?.host?.lowercased() ?? ""
        let path = components?.path ?? ""
        let isRoot = path.isEmpty || path == "/"
        let isTemporaryChat = host == "chatgpt.com" && isRoot &&
            (components?.queryItems?.contains(where: { item in
                guard item.name == "temporary-chat" else { return false }
                let value = item.value?.lowercased()
                return value != "false" && value != "0"
            }) ?? false)

        if host == "chatgpt.com" {
            if isTemporaryChat {
                let fallback = NSLocalizedString("Temporary chat", comment: "")
                let resolved = trimmed.isEmpty || trimmed.caseInsensitiveCompare("ChatGPT") == .orderedSame ? fallback : trimmed
                return (String(resolved.prefix(80)), resolved == fallback ? nil : fallback)
            }
            if isRoot {
                let fallback = NSLocalizedString("New chat", comment: "")
                let resolved = trimmed.isEmpty || trimmed.caseInsensitiveCompare("ChatGPT") == .orderedSame ? fallback : trimmed
                return (String(resolved.prefix(80)), nil)
            }
            let genericTitle = trimmed.isEmpty || trimmed.caseInsensitiveCompare("ChatGPT") == .orderedSame
            if isConversationPath(path) {
                if !genericTitle {
                    return (String(trimmed.prefix(80)), nil)
                }
                return ("ChatGPT", String(path.prefix(40)))
            }
            let displayTitle = trimmed.isEmpty ? String(path.prefix(80)) : String(trimmed.prefix(80))
            let subtitle: String? = (trimmed.isEmpty || trimmed == path) ? nil : String(path.prefix(60))
            return (displayTitle, subtitle)
        }

        let fallback: String
        if !host.isEmpty {
            fallback = host
        } else if var stripped = components {
            stripped.query = nil
            stripped.fragment = nil
            fallback = stripped.string ?? url.scheme ?? "ChatGPT"
        } else {
            fallback = url.scheme ?? "ChatGPT"
        }
        let displayTitle = String((trimmed.isEmpty ? fallback : trimmed).prefix(80))
        let subtitle: String? = (!host.isEmpty && displayTitle.caseInsensitiveCompare(host) != .orderedSame)
            ? String(host.prefix(60)) : nil
        return (displayTitle, subtitle)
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
        guard Self.isConversationPath(path), y.isFinite, abs(y) <= 10_000_000,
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

enum ExternalLinkPolicy {
    static let allowedAppSchemes: Set<String> = ["mailto", "tel", "sms", "facetime", "facetime-audio"]
    static let directDownloadExtensions: Set<String> = [
        "ipa", "apk", "zip", "rar", "7z", "tar", "gz", "xz",
        "dmg", "exe", "msi", "pdf", "docx", "xlsx", "pptx", "csv", "epub",
        "mobileconfig", "deb", "pkg"
    ]

    private static let allowedBridgeCharacters = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~:/?#@!$&'()*+,;="
    )

    static func isInternalURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https",
              url.user == nil, url.password == nil,
              let host = url.host?.lowercased(), !host.isEmpty else { return false }
        return host == "chatgpt.com" || host.hasSuffix(".chatgpt.com")
            || host == "openai.com" || host.hasSuffix(".openai.com")
    }

    static func validatedExternalWebURL(_ url: URL) -> URL? {
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil else { return nil }
        let raw = url.absoluteString
        guard raw.utf8.count <= 16_384,
              raw.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
              raw.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        return url
    }

    static func safeExternalAppURL(_ url: URL) -> URL? {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = components.scheme?.lowercased(),
              allowedAppSchemes.contains(scheme),
              components.user == nil, components.password == nil,
              url.user == nil, url.password == nil else { return nil }
        let raw = url.absoluteString
        guard raw.utf8.count <= 4_096,
              raw.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
              raw.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        let path = components.path.trimmingCharacters(in: .whitespacesAndNewlines)
        let query = components.query?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let host = (scheme == "facetime" || scheme == "facetime-audio")
            ? (components.host?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "")
            : ""
        guard !path.isEmpty || !query.isEmpty || !host.isEmpty else { return nil }
        return url
    }

    static func parsedExternalBridgeURL(from raw: String) -> URL? {
        guard !raw.isEmpty,
              raw.utf8.count <= 16_384,
              raw.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.utf8.count <= 16_384 else { return nil }
        let lower = trimmed.lowercased()
        let hasAllowedPrefix = lower.hasPrefix("http://") || lower.hasPrefix("https://") ||
            allowedAppSchemes.contains { lower.hasPrefix($0 + ":") }
        guard hasAllowedPrefix else { return nil }

        let hasWhitespaceOrNonASCII = trimmed.unicodeScalars.contains { scalar in
            !scalar.isASCII || CharacterSet.whitespacesAndNewlines.contains(scalar)
        }
        if !containsStrayPercent(trimmed) && !hasWhitespaceOrNonASCII,
           let direct = URL(string: trimmed) {
            return direct
        }

        guard let encoded = encodeBridgeURLString(trimmed),
              encoded.utf8.count <= 16_384 else { return nil }
        return URL(string: encoded)
    }

    static func directDownloadURL(_ url: URL) -> Bool {
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              url.user == nil, url.password == nil,
              let host = url.host?.lowercased(), !host.isEmpty else { return false }
        let path = url.path.lowercased()
        if host == "github.com" {
            return path.contains("/releases/download/") || path.contains("/releases/latest/download/")
        }
        if host == "release-assets.githubusercontent.com" ||
            host == "objects.githubusercontent.com" || host == "codeload.github.com" { return true }
        if host == "chatgpt.com" &&
            (path.hasPrefix("/backend-api/files/") && path.hasSuffix("/download") ||
             path == "/backend-api/estuary/content") { return true }
        if directDownloadExtensions.contains(url.pathExtension.lowercased()) {
            return true
        }
        if let queryItems = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems {
            for item in queryItems {
                let name = item.name.lowercased()
                if (name == "rscd" || name == "response-content-disposition"),
                   let value = item.value?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                   value.hasPrefix("attachment") {
                    return true
                }
            }
        }
        return false
    }

    static func shouldOpenSubframeLinkExternally(_ url: URL, sourceURL: URL?, isOAuth: Bool) -> Bool {
        if safeExternalAppURL(url) != nil {
            return true
        }
        guard let webURL = validatedExternalWebURL(url),
              !isInternalURL(webURL),
              !isOAuth,
              let webScheme = webURL.scheme?.lowercased(),
              let webHost = webURL.host?.lowercased(), !webHost.isEmpty else {
            return false
        }
        let webPort = webURL.port ?? (webScheme == "https" ? 443 : 80)

        guard let sourceURL,
              let srcScheme = sourceURL.scheme?.lowercased(),
              srcScheme == "http" || srcScheme == "https",
              let srcHost = sourceURL.host?.lowercased(), !srcHost.isEmpty else {
            return true
        }
        let srcPort = sourceURL.port ?? (srcScheme == "https" ? 443 : 80)
        return (webScheme, webHost, webPort) != (srcScheme, srcHost, srcPort)
    }

    private static func isASCIIHexDigit(_ ch: Character) -> Bool {
        guard ch.isASCII else { return false }
        return ("0"..."9").contains(ch) || ("a"..."f").contains(ch) || ("A"..."F").contains(ch)
    }

    private static func containsStrayPercent(_ value: String) -> Bool {
        var index = value.startIndex
        while index < value.endIndex {
            if value[index] == "%" {
                let next1 = value.index(after: index)
                guard next1 < value.endIndex else { return true }
                let next2 = value.index(after: next1)
                guard next2 < value.endIndex,
                      isASCIIHexDigit(value[next1]),
                      isASCIIHexDigit(value[next2]) else {
                    return true
                }
                index = value.index(after: next2)
            } else {
                index = value.index(after: index)
            }
        }
        return false
    }

    private static func encodeBridgeURLString(_ value: String) -> String? {
        var result = ""
        result.reserveCapacity(value.utf8.count)
        var index = value.startIndex
        var spanStart = index

        while index < value.endIndex {
            if value[index] == "%" {
                if spanStart < index {
                    guard let encodedSpan = String(value[spanStart..<index])
                        .addingPercentEncoding(withAllowedCharacters: allowedBridgeCharacters) else {
                        return nil
                    }
                    result.append(encodedSpan)
                }
                let next1 = value.index(after: index)
                if next1 < value.endIndex {
                    let next2 = value.index(after: next1)
                    if next2 < value.endIndex,
                       isASCIIHexDigit(value[next1]),
                       isASCIIHexDigit(value[next2]) {
                        let afterHex = value.index(after: next2)
                        result.append(contentsOf: value[index..<afterHex])
                        index = afterHex
                        spanStart = index
                        continue
                    }
                }
                result.append("%25")
                index = next1
                spanStart = index
            } else {
                index = value.index(after: index)
            }
        }

        if spanStart < value.endIndex {
            guard let encodedSpan = String(value[spanStart..<value.endIndex])
                .addingPercentEncoding(withAllowedCharacters: allowedBridgeCharacters) else {
                return nil
            }
            result.append(encodedSpan)
        }
        return result
    }
}
