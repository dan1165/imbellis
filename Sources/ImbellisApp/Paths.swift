import Foundation

/// Well-known locations inside the app sandbox. Everything the user creates
/// (downloads, cookies, updater copies, archives) lives under Application Support
/// or Documents; the signed app bundle is treated as read-only.
enum Paths {
    static let fm = FileManager.default

    static func ensureDirectory(_ url: URL) {
        try? fm.createDirectory(at: url, withIntermediateDirectories: true)
    }

    static var appSupport: URL {
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("Imbellis", isDirectory: true)
        ensureDirectory(dir)
        return dir
    }

    static var documents: URL {
        fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    /// Root folder visible in the Files app ("On My iPhone › Imbellis").
    static var imbellisDocuments: URL {
        let dir = documents.appendingPathComponent("Imbellis", isDirectory: true)
        ensureDirectory(dir)
        return dir
    }

    static var videoDirectory: URL {
        let dir = imbellisDocuments.appendingPathComponent("Video", isDirectory: true)
        ensureDirectory(dir)
        return dir
    }

    static var audioDirectory: URL {
        let dir = imbellisDocuments.appendingPathComponent("Audio", isDirectory: true)
        ensureDirectory(dir)
        return dir
    }

    static var commandsDirectory: URL {
        let dir = imbellisDocuments.appendingPathComponent("Commands", isDirectory: true)
        ensureDirectory(dir)
        return dir
    }

    static var cookiesDirectory: URL {
        let dir = appSupport.appendingPathComponent("Cookies", isDirectory: true)
        ensureDirectory(dir)
        return dir
    }

    static var ytdlpDirectory: URL {
        let dir = appSupport.appendingPathComponent("yt-dlp", isDirectory: true)
        ensureDirectory(dir)
        return dir
    }

    // JSON stores
    static var tasksFile: URL { appSupport.appendingPathComponent("tasks.json") }
    static var libraryFile: URL { appSupport.appendingPathComponent("library.json") }
    static var templatesFile: URL { appSupport.appendingPathComponent("templates.json") }
    static var cookiesIndexFile: URL { appSupport.appendingPathComponent("cookies.json") }
    static var updateMetadataFile: URL { appSupport.appendingPathComponent("yt-dlp-update.json") }

    /// yt-dlp's `--download-archive` file.
    static var archiveFile: URL { appSupport.appendingPathComponent("download-archive.txt") }

    /// Updater-managed zipapp. Wins over the bundled copy when present.
    static var userYtdlpArchive: URL { ytdlpDirectory.appendingPathComponent("yt-dlp") }

    static var bundledYtdlpArchive: URL {
        (Bundle.main.resourceURL ?? Bundle.main.bundleURL).appendingPathComponent("yt-dlp")
    }

    static var activeYtdlpArchive: URL {
        fm.fileExists(atPath: userYtdlpArchive.path) ? userYtdlpArchive : bundledYtdlpArchive
    }

    static func cookieFileURL(named fileName: String) -> URL {
        cookiesDirectory.appendingPathComponent(fileName)
    }

    // MARK: Document-relative paths

    /// Stores a path relative to Documents so history survives container moves.
    static func relativeToDocuments(_ url: URL) -> String {
        let base = documents.resolvingSymlinksInPath().standardizedFileURL.path
        let path = url.resolvingSymlinksInPath().standardizedFileURL.path
        let prefix = base.hasSuffix("/") ? base : base + "/"
        if path.hasPrefix(prefix) {
            return String(path.dropFirst(prefix.count))
        }
        return url.lastPathComponent
    }

    static func absoluteURL(forDocumentRelative relativePath: String) -> URL {
        if relativePath.hasPrefix("/") {
            return URL(fileURLWithPath: relativePath)
        }
        return documents.appendingPathComponent(relativePath)
    }

    /// Returns a non-existing URL by appending " (2)", " (3)", … before the extension.
    static func uniqueURL(_ url: URL) -> URL {
        guard fm.fileExists(atPath: url.path) else { return url }
        let dir = url.deletingLastPathComponent()
        let ext = url.pathExtension
        let stem = url.deletingPathExtension().lastPathComponent
        var index = 2
        while index < 10_000 {
            let name = ext.isEmpty ? "\(stem) (\(index))" : "\(stem) (\(index)).\(ext)"
            let candidate = dir.appendingPathComponent(name)
            if !fm.fileExists(atPath: candidate.path) { return candidate }
            index += 1
        }
        return dir.appendingPathComponent("\(stem)-\(UUID().uuidString.prefix(6)).\(ext)")
    }

    static func fileSize(_ url: URL) -> Int64 {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .totalFileAllocatedSizeKey])
        if let size = values?.fileSize, size > 0 { return Int64(size) }
        if let size = values?.totalFileAllocatedSize, size > 0 { return Int64(size) }
        return 0
    }
}

enum JSONFile {
    static func load<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(type, from: data)
    }

    static func save<T: Encodable>(_ value: T, to url: URL) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        do {
            let data = try encoder.encode(value)
            Paths.ensureDirectory(url.deletingLastPathComponent())
            try data.write(to: url, options: .atomic)
        } catch {
            NSLog("Imbellis: could not save \(url.lastPathComponent): \(error.localizedDescription)")
        }
    }
}
