import AppKit
import Foundation

/// Recognises YouTube links and reduces them to one plain video URL.
enum YouTubeLink {
    private static let hosts: Set<String> = ["youtube.com", "www.youtube.com", "m.youtube.com",
                                             "music.youtube.com", "youtube-nocookie.com", "www.youtube-nocookie.com"]

    /// `https://www.youtube.com/watch?v=ID` for any link to a single video, otherwise nil.
    /// Playlist, tracking and timestamp parameters are dropped.
    static func canonical(_ url: URL) -> URL? {
        guard let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
              let host = url.host()?.lowercased() else { return nil }
        let path = url.pathComponents.filter { $0 != "/" }
        var id: String?
        if host == "youtu.be" {
            id = path.first
        } else if hosts.contains(host) {
            if path.first == "watch" {
                id = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                    .queryItems?.first { $0.name == "v" }?.value
            } else if path.count >= 2, ["shorts", "live", "embed", "v"].contains(path[0]) {
                id = path[1]
            }
        }
        guard let id, id.range(of: "^[A-Za-z0-9_-]{11}$", options: .regularExpression) != nil else { return nil }
        return URL(string: "https://www.youtube.com/watch?v=\(id)")
    }

    /// The first video link in some text, with or without "https://".
    static func find(in text: String) -> URL? {
        for word in text.prefix(5000).split(whereSeparator: \.isWhitespace) {
            let s = word.contains("://") ? String(word) : "https://\(word)"
            if let url = URL(string: s), let link = canonical(url) { return link }
        }
        return nil
    }
}

extension NSPasteboard {
    /// What File Buddy can use from a drag or the clipboard: a YouTube link, otherwise files.
    var fileBuddyURLs: [URL] {
        let urls = readObjects(forClasses: [NSURL.self]) as? [URL] ?? []
        if let link = urls.lazy.compactMap(YouTubeLink.canonical).first { return [link] }
        let files = urls.filter(\.isFileURL)
        if !files.isEmpty { return files }
        if let text = string(forType: .string), let link = YouTubeLink.find(in: text) { return [link] }
        return []
    }
}

/// Downloads a YouTube video, or just its audio, with yt-dlp.
final class LinkDownloader: @unchecked Sendable {
    /// Where finished downloads go.
    let destination: URL
    private let lock = NSLock()
    private var process: Process?
    private var isCancelled = false

    init(destination: URL) { self.destination = destination }

    func prepare() { lock.withLock { isCancelled = false } }

    func cancel() {
        lock.withLock {
            isCancelled = true
            process?.interrupt()   // lets yt-dlp stop ffmpeg and clean up
        }
    }

    static func formatArgs(for target: TargetFormat) -> [String] {
        switch target.ext {
        case "mp3": return ["-f", "ba/b", "-x", "--audio-format", "mp3", "--audio-quality", "320K"]
        case "wav": return ["-f", "ba/b", "-x", "--audio-format", "wav"]
        case "m4a": return ["-f", "ba[ext=m4a]/ba/b", "-x", "--audio-format", "m4a"]
        default:
            // H.264 first (up to 1080p on YouTube): it plays in QuickTime, ProPresenter and most editors.
            return ["-f", "bv*+ba/b", "-S", "vcodec:h264,res,acodec:aac", "--merge-output-format", "mp4"]
        }
    }

    func download(_ link: URL, to target: TargetFormat,
                  progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        guard let link = YouTubeLink.canonical(link) else {
            throw ConversionError.failed("That isn't a link to a YouTube video.")
        }
        guard let ytdlp = Converter.findTool("yt-dlp") else {
            throw ConversionError.failed("yt-dlp isn't installed. YouTube downloads need it.\n\nInstall it with Homebrew:\nbrew install yt-dlp")
        }
        guard Converter.ffmpegURL != nil else { throw ConversionError.ffmpegMissing }

        // Work in a temporary folder, so a cancelled or failed download leaves nothing behind.
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("FileBuddyDownload-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }

        let args = ["--ignore-config", "--no-playlist", "--no-warnings", "--quiet", "--progress", "--newline",
                    "--progress-template",
                    "download:FB %(info.vcodec)s %(progress.downloaded_bytes)s %(progress.total_bytes)s %(progress.total_bytes_estimate)s",
                    "--embed-metadata", "-P", work.path, "-o", "%(title).150B.%(ext)s"]
            + Self.formatArgs(for: target) + ["--", link.absoluteString]
        try await run(ytdlp, args, wantsVideo: target.ext == "mp4", progress: progress)

        guard let file = try fm.contentsOfDirectory(at: work, includingPropertiesForKeys: nil)
            .first(where: { $0.pathExtension.lowercased() == target.ext }) else {
            throw ConversionError.failed("The download finished but no .\(target.ext) file was made.")
        }
        let out = Converter.outputURL(for: destination.appendingPathComponent(file.lastPathComponent), ext: target.ext)
        try fm.moveItem(at: file, to: out)
        return out
    }

    /// Overall progress from one yt-dlp line. Video and audio arrive as separate downloads, so the
    /// video fills 0–85% and the audio 85–95%; the rest is merging or converting.
    static func parseProgress(_ line: Substring, wantsVideo: Bool) -> Double? {
        let f = line.split(separator: " ")
        guard f.count == 5, f[0] == "FB", let done = Double(f[2]),
              let total = Double(f[3]) ?? Double(f[4]), total > 0 else { return nil }
        let p = min(1, done / total)
        guard wantsVideo else { return p * 0.95 }
        return f[1] == "none" ? 0.85 + p * 0.10 : p * 0.85
    }

    /// Collects output and hands back whole lines.
    private final class LineBuffer: @unchecked Sendable {
        private var data = Data()
        func append(_ new: Data) -> [String] {
            data.append(new)
            var lines: [String] = []
            while let nl = data.firstIndex(of: 0x0A) {
                lines.append(String(decoding: data[data.startIndex..<nl], as: UTF8.self))
                data = Data(data[data.index(after: nl)...])
            }
            return lines
        }
    }

    private func run(_ tool: URL, _ args: [String], wantsVideo: Bool,
                     progress: @escaping @Sendable (Double) -> Void) async throws {
        let p = Process()
        p.executableURL = tool
        p.arguments = args
        // Apps opened from Finder get a bare PATH; yt-dlp has to find ffmpeg and deno itself.
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/opt/local/bin:" + (env["PATH"] ?? "/usr/bin:/bin")
        p.environment = env
        let outPipe = Pipe(), errPipe = Pipe()
        p.standardOutput = outPipe
        p.standardError = errPipe

        let buffer = LineBuffer()
        outPipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty else { handle.readabilityHandler = nil; return }
            for line in buffer.append(data) {
                if let value = Self.parseProgress(line[...], wantsVideo: wantsVideo) { progress(value) }
            }
        }
        defer { lock.withLock { process = nil } }

        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            p.terminationHandler = { proc in
                outPipe.fileHandleForReading.readabilityHandler = nil
                let err = String(decoding: errPipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                if self.lock.withLock({ self.isCancelled }) {
                    cont.resume(throwing: ConversionError.cancelled)
                } else if proc.terminationStatus == 0 {
                    cont.resume()
                } else {
                    cont.resume(throwing: ConversionError.failed(Self.message(from: err)))
                }
            }
            do {
                try p.run()
                lock.withLock {
                    process = p
                    if isCancelled { p.interrupt() }
                }
            } catch {
                outPipe.fileHandleForReading.readabilityHandler = nil
                cont.resume(throwing: error)
            }
        }
    }

    private static func message(from stderr: String) -> String {
        let line = stderr.split(separator: "\n").last { $0.hasPrefix("ERROR:") }
            ?? stderr.split(separator: "\n").last ?? "The download failed."
        return line.replacingOccurrences(of: "ERROR: ", with: "")
            + "\n\nIf other videos fail too, YouTube may have changed something. Updating yt-dlp usually fixes it:\nbrew upgrade yt-dlp"
    }
}
