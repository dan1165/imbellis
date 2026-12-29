import Foundation

public enum URLTools {
    /// Trims and normalises a user-entered link. Returns nil for anything that is
    /// not an http(s) URL with a plausible host.
    public static func normalize(_ input: String) -> URL? {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        // Strip surrounding brackets/quotes that share sheets often add.
        let wrappers: [(Character, Character)] = [("<", ">"), ("\"", "\""), ("'", "'"), ("(", ")"), ("[", "]")]
        for (open, close) in wrappers where text.count >= 2 && text.first == open && text.last == close {
            text = String(text.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if text.hasPrefix("//") {
            text = "https:" + text
        } else if !text.lowercased().hasPrefix("http://") && !text.lowercased().hasPrefix("https://") {
            text = "https://" + text
        }
        guard var components = URLComponents(string: text) else { return nil }
        guard let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return nil }
        guard let host = components.host, !host.isEmpty else { return nil }
        if host != "localhost" && !host.contains(".") && !host.contains(":") {
            return nil
        }
        if host.contains(" ") { return nil }
        components.scheme = scheme
        guard let url = components.url else { return nil }
        return url
    }

    /// Extracts the first URL from arbitrary text (e.g. pasted share text).
    public static func extractFirstURL(from text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // Prefer an explicit http(s) URL anywhere in the text.
        if let range = trimmed.range(of: #"https?://[^\s<>"']+"#, options: [.regularExpression, .caseInsensitive]) {
            var candidate = String(trimmed[range])
            candidate = trimTrailingPunctuation(candidate)
            return normalize(candidate)?.absoluteString
        }
        // Fall back to a bare domain/path such as youtu.be/abc or example.com/watch?v=1.
        if let range = trimmed.range(
            of: #"(?:www\.)?[A-Za-z0-9](?:[A-Za-z0-9-]*[A-Za-z0-9])?(?:\.[A-Za-z0-9](?:[A-Za-z0-9-]*[A-Za-z0-9])?)+(?::\d+)?(?:/[^\s<>"']*)?"#,
            options: .regularExpression
        ) {
            var candidate = String(trimmed[range])
            candidate = trimTrailingPunctuation(candidate)
            return normalize(candidate)?.absoluteString
        }
        return nil
    }

    /// Extracts every link from pasted text, preserving their order and removing
    /// duplicates. Used by batch/multiple-link downloads.
    public static func extractAllURLs(from text: String) -> [String] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let ns = trimmed as NSString
        let full = NSRange(location: 0, length: ns.length)
        let patterns = [
            #"https?://[^\s<>"']+"#,
            #"(?:www\.)?[A-Za-z0-9](?:[A-Za-z0-9-]*[A-Za-z0-9])?(?:\.[A-Za-z0-9](?:[A-Za-z0-9-]*[A-Za-z0-9])?)+(?::\d+)?(?:/[^\s<>"']*)?"#,
        ]
        var matches: [(Int, String)] = []
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { continue }
            for match in regex.matches(in: trimmed, range: full) {
                matches.append((match.range.location, ns.substring(with: match.range)))
            }
        }
        matches.sort { $0.0 < $1.0 }
        var results: [String] = []
        var seen = Set<String>()
        for (_, raw) in matches {
            let candidate = trimTrailingPunctuation(raw)
            guard let normalized = normalize(candidate)?.absoluteString else { continue }
            if seen.insert(normalized).inserted {
                results.append(normalized)
            }
        }
        return results
    }

    private static func trimTrailingPunctuation(_ value: String) -> String {
        var text = value
        let trailing = CharacterSet(charactersIn: ".,;:!?)]}\"'")
        while let last = text.unicodeScalars.last, trailing.contains(last) {
            text.unicodeScalars.removeLast()
        }
        return text
    }

    /// Handles `imbellis://download?url=...` links as well as plain URLs passed to the app.
    public static func extractSharedURL(from deepLink: URL) -> String? {
        if deepLink.scheme?.lowercased() == "imbellis" {
            if let components = URLComponents(url: deepLink, resolvingAgainstBaseURL: false) {
                if let value = components.queryItems?.first(where: { $0.name.lowercased() == "url" || $0.name.lowercased() == "text" })?.value,
                   let extracted = extractFirstURL(from: value) {
                    return extracted
                }
                if let host = components.host, host.contains(".") {
                    var rebuilt = URLComponents()
                    rebuilt.scheme = "https"
                    rebuilt.host = host
                    rebuilt.path = components.path
                    rebuilt.query = components.query
                    if let url = rebuilt.url, let extracted = extractFirstURL(from: url.absoluteString) {
                        return extracted
                    }
                }
            }
            return nil
        }
        return extractFirstURL(from: deepLink.absoluteString)
    }
}

public enum DisplayFormat {
    public static func bytes(_ value: Int64?) -> String {
        guard let value, value > 0 else { return "—" }
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        formatter.countStyle = .file
        formatter.includesUnit = true
        formatter.isAdaptive = true
        return formatter.string(fromByteCount: value)
    }

    public static func planSize(_ bytes: Int64?, estimated: Bool) -> String {
        guard let bytes, bytes > 0 else { return "Size unknown" }
        return (estimated ? "~" : "") + self.bytes(bytes)
    }

    public static func duration(_ seconds: Double?) -> String {
        guard let seconds, seconds.isFinite, seconds >= 0 else { return "" }
        let total = Int(seconds.rounded())
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
        return String(format: "%d:%02d", m, s)
    }

    public static func speed(_ bytesPerSecond: Double?) -> String {
        guard let bytesPerSecond, bytesPerSecond.isFinite, bytesPerSecond > 0 else { return "" }
        return bytes(Int64(bytesPerSecond)) + "/s"
    }

    public static func eta(_ seconds: Double?) -> String {
        guard let seconds, seconds.isFinite, seconds >= 0 else { return "" }
        let total = Int(seconds.rounded())
        if total >= 3600 { return String(format: "%dh %02dm", total / 3600, (total % 3600) / 60) }
        if total >= 60 { return String(format: "%dm %02ds", total / 60, total % 60) }
        return "\(total)s"
    }

    public static func compactCount(_ value: Double?) -> String {
        guard let value, value >= 0 else { return "" }
        switch value {
        case 1_000_000_000...: return String(format: "%.1fB", value / 1_000_000_000)
        case 1_000_000...: return String(format: "%.1fM", value / 1_000_000)
        case 1_000...: return String(format: "%.1fK", value / 1_000)
        default: return String(Int(value))
        }
    }

    public static func shortDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter.string(from: date)
    }

    public static func dateTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }

    public static func relativeDate(_ date: Date, now: Date = Date()) -> String {
        let delta = now.timeIntervalSince(date)
        if delta < 60 { return "Just now" }
        if delta < 3600 { return "\(Int(delta / 60)) min ago" }
        if delta < 86_400 { return "\(Int(delta / 3600)) h ago" }
        if delta < 86_400 * 7 { return "\(Int(delta / 86_400)) d ago" }
        return shortDate(date)
    }

    /// Human-readable filesystem-safe folder name for custom destinations.
    public static func folderName(_ value: String) -> String {
        let bad = CharacterSet(charactersIn: "/\\:*?\"<>|\n\r\t")
        let cleaned = value.components(separatedBy: bad).joined(separator: " ")
        let collapsed = cleaned.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let trimmed = collapsed.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Unknown" : String(trimmed.prefix(80))
    }
}
