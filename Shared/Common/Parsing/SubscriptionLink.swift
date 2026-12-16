import Foundation

/// A subscription is a single remote resource. Lists and proxy URIs stay local.
struct SubscriptionLink: Equatable, Sendable {
    let url: URL
    let name: String?

    init?(_ text: String, automatic: Bool = false) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FEFF}")))
        guard !trimmed.contains(where: \.isNewline),
              var parts = URLComponents(string: trimmed) else { return nil }

        let wrapped = ["throne", "sing-box"].contains(parts.scheme?.lowercased() ?? "")
        var title = parts.fragment
        if wrapped {
            let items = parts.queryItems ?? []
            let keys = ["url", "link", "uri", "config", "profile"]
            guard let nested = items.first(where: { keys.contains($0.name.lowercased()) })?.value,
                  let inner = URLComponents(string: nested) else { return nil }
            // URLComponents already decoded the wrapper. Keep escapes in the inner token intact.
            parts = inner
            title = items.first(where: { $0.name.lowercased() == "name" })?.value ?? title ?? inner.fragment
        }

        guard let scheme = parts.scheme?.lowercased(), scheme == "https" || scheme == "http",
              let host = parts.host, !host.isEmpty,
              !host.contains(where: \.isWhitespace),
              parts.port.map({ (1...65535).contains($0) }) ?? true else { return nil }

        // HTTP proxy share links have a bare authority, often with credentials and a port.
        // The explicit subscription form also accepts a subscription served at host:port.
        if automatic && !wrapped && (parts.path.isEmpty || parts.path == "/") &&
            (parts.user != nil || (parts.port != nil && parts.query == nil)) {
            return nil
        }
        parts.fragment = nil
        guard let url = parts.url else { return nil }
        self.url = url
        let trimmedName = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.name = trimmedName.isEmpty ? nil : trimmedName
    }

    func group(in groups: [ProxyGroup]) -> ProxyGroup {
        if let existing = groups.first(where: { $0.isSubscription && SubscriptionLink($0.url)?.url == url }) {
            return existing
        }
        return ProxyGroup(name: name ?? "", url: url.absoluteString)
    }
}
