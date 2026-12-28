import Foundation

/// yt-dlp versions are date-like (2026.12.12) or nightly timestamps
/// (2026.12.22.232701). Compare dot-separated numeric components, padding the
/// shorter value with zeros.
public struct YtdlpVersion: Hashable, Comparable, Sendable, CustomStringConvertible {
    public let raw: String
    public let components: [Int]

    public init(_ raw: String) {
        self.raw = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        var parts: [Int] = []
        var current = ""
        for ch in self.raw {
            if ch.isNumber {
                current.append(ch)
            } else if !current.isEmpty {
                parts.append(Int(current) ?? 0)
                current = ""
            }
        }
        if !current.isEmpty { parts.append(Int(current) ?? 0) }
        // Drop leading "v" style noise naturally; keep trailing zeros trimmed for equality.
        while parts.count > 1 && parts.last == 0 { parts.removeLast() }
        self.components = parts
    }

    public var isValid: Bool { !components.isEmpty }

    public var description: String { raw }

    public static func < (lhs: YtdlpVersion, rhs: YtdlpVersion) -> Bool {
        let count = max(lhs.components.count, rhs.components.count)
        for i in 0..<count {
            let a = i < lhs.components.count ? lhs.components[i] : 0
            let b = i < rhs.components.count ? rhs.components[i] : 0
            if a != b { return a < b }
        }
        if lhs.components.isEmpty && rhs.components.isEmpty {
            return lhs.raw.localizedStandardCompare(rhs.raw) == .orderedAscending
        }
        return false
    }

    public static func == (lhs: YtdlpVersion, rhs: YtdlpVersion) -> Bool {
        !(lhs < rhs) && !(rhs < lhs)
    }
}

public struct YtdlpAsset: Codable, Hashable, Sendable {
    public var name: String
    public var browserDownloadUrl: String
    public var size: Int64?

    enum CodingKeys: String, CodingKey {
        case name
        case browserDownloadUrl = "browser_download_url"
        case size
    }

    public init(name: String, browserDownloadUrl: String, size: Int64? = nil) {
        self.name = name
        self.browserDownloadUrl = browserDownloadUrl
        self.size = size
    }
}

public struct YtdlpRelease: Codable, Hashable, Sendable {
    public var tagName: String
    public var htmlUrl: String
    public var name: String
    public var publishedAt: String
    public var body: String
    public var assets: [YtdlpAsset]

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case htmlUrl = "html_url"
        case name, publishedAt = "published_at", body, assets
    }

    public init(
        tagName: String, htmlUrl: String = "", name: String = "", publishedAt: String = "",
        body: String = "", assets: [YtdlpAsset] = []
    ) {
        self.tagName = tagName
        self.htmlUrl = htmlUrl
        self.name = name
        self.publishedAt = publishedAt
        self.body = body
        self.assets = assets
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tagName = try c.decode(String.self, forKey: .tagName)
        htmlUrl = try c.decodeIfPresent(String.self, forKey: .htmlUrl) ?? ""
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? tagName
        publishedAt = try c.decodeIfPresent(String.self, forKey: .publishedAt) ?? ""
        body = try c.decodeIfPresent(String.self, forKey: .body) ?? ""
        assets = try c.decodeIfPresent([YtdlpAsset].self, forKey: .assets) ?? []
    }

    public var version: YtdlpVersion { YtdlpVersion(tagName) }

    public var archiveURL: URL? {
        assets.first(where: { $0.name == "yt-dlp" }).flatMap { URL(string: $0.browserDownloadUrl) }
    }

    public var checksumsURL: URL? {
        assets.first(where: { $0.name == "SHA2-256SUMS" }).flatMap { URL(string: $0.browserDownloadUrl) }
    }

    public var archiveSize: Int64? {
        assets.first(where: { $0.name == "yt-dlp" })?.size
    }

    /// Parses GitHub's SHA2-256SUMS file and returns the hash for `yt-dlp`.
    public static func expectedSHA256(from checksums: String, assetName: String = "yt-dlp") -> String? {
        for line in checksums.split(whereSeparator: \.isNewline) {
            let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            guard parts.count >= 2 else { continue }
            let name = parts.last!.trimmingCharacters(in: CharacterSet(charactersIn: "*"))
            if name == assetName {
                let hash = parts[0].lowercased()
                if hash.count == 64, hash.allSatisfy({ $0.isHexDigit }) { return hash }
            }
        }
        return nil
    }

    /// Returns the first URL-like link in the release notes, if any.
    public var primaryLink: URL? {
        guard let range = body.range(of: #"https?://[^\s<>)\]]+"#, options: .regularExpression) else { return nil }
        return URL(string: String(body[range]))
    }
}
