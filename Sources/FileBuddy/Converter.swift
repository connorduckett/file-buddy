import Foundation
import CoreGraphics
import ImageIO
import PDFKit
import UniformTypeIdentifiers

enum ConversionError: LocalizedError {
    case ffmpegMissing
    case unreadable(String)
    case failed(String)
    case cancelled

    var errorDescription: String? {
        switch self {
        case .ffmpegMissing:
            return "ffmpeg isn't installed. Audio and video conversion need it.\n\nInstall it with Homebrew:\nbrew install ffmpeg"
        case .unreadable(let name): return "Couldn't read \(name)."
        case .failed(let msg): return msg
        case .cancelled: return "Cancelled."
        }
    }
}

/// Runs conversions. One job at a time; `cancel()` stops the running one.
final class Converter: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    private var isCancelled = false
    private let downloader: LinkDownloader

    init(downloadFolder: URL = .downloadsDirectory) {
        downloader = LinkDownloader(destination: downloadFolder)
    }

    func cancel() {
        lock.lock(); defer { lock.unlock() }
        isCancelled = true
        process?.terminate()
        downloader.cancel()
    }

    /// Converts every file. `progress` receives overall progress 0...1 and the index of the current file.
    func convert(files: [URL], category: FileCategory, target: TargetFormat,
                 progress: @escaping @Sendable (Double, Int) -> Void) async throws -> [URL] {
        lock.withLock { isCancelled = false }
        downloader.prepare()
        var outputs: [URL] = []

        // Several images into PDF → one combined PDF.
        if category == .image && target.ext == "pdf" {
            progress(0, 0)
            let out = Self.outputURL(for: files[0], ext: "pdf")
            try ImageTools.imagesToPDF(files, out: out)
            progress(1, files.count - 1)
            return [out]
        }

        for (i, file) in files.enumerated() {
            try checkCancelled()
            let report: @Sendable (Double) -> Void = { p in
                progress((Double(i) + max(0, min(1, p))) / Double(files.count), i)
            }
            report(0)
            switch category {
            case .image:
                outputs.append(try ImageTools.convert(file, to: target))
            case .pdf:
                outputs.append(contentsOf: try ImageTools.convertPDF(file, to: target, progress: report))
            case .audio, .video:
                outputs.append(try await convertMedia(file, category: category, target: target, progress: report))
            case .link:
                outputs.append(try await downloader.download(file, to: target, progress: report))
            }
            report(1)
        }
        return outputs
    }

    private func checkCancelled() throws {
        lock.lock(); defer { lock.unlock() }
        if isCancelled { throw ConversionError.cancelled }
    }

    // MARK: - Output naming

    static func outputURL(for src: URL, ext: String) -> URL {
        let dir = src.deletingLastPathComponent()
        let base = src.deletingPathExtension().lastPathComponent
        var candidate = dir.appendingPathComponent(base).appendingPathExtension(ext)
        var n = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = dir.appendingPathComponent("\(base) \(n)").appendingPathExtension(ext)
            n += 1
        }
        return candidate
    }

    static func outputFolder(for src: URL, name: String) -> URL {
        let dir = src.deletingLastPathComponent()
        var candidate = dir.appendingPathComponent(name, isDirectory: true)
        var n = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = dir.appendingPathComponent("\(name) \(n)", isDirectory: true)
            n += 1
        }
        return candidate
    }

    // MARK: - ffmpeg

    static var ffmpegURL: URL? { findTool("ffmpeg") }
    static var ffprobeURL: URL? { findTool("ffprobe") }

    static func findTool(_ name: String) -> URL? {
        var dirs = ["/opt/homebrew/bin", "/usr/local/bin", "/opt/local/bin", "/usr/bin"]
        if let path = ProcessInfo.processInfo.environment["PATH"] {
            dirs += path.split(separator: ":").map(String.init)
        }
        for dir in dirs {
            let url = URL(fileURLWithPath: dir).appendingPathComponent(name)
            if FileManager.default.isExecutableFile(atPath: url.path) { return url }
        }
        return nil
    }

    struct Probe {
        var duration: Double = 0
        var videoCodec: String?
        var audioCodec: String?
        var sampleFormat: String?
        var bits: Int = 0
    }

    static func probe(_ url: URL) -> Probe {
        guard let ffprobe = ffprobeURL else { return Probe() }
        let p = Process()
        p.executableURL = ffprobe
        p.arguments = ["-v", "error", "-show_entries",
                       "format=duration:stream=codec_type,codec_name,sample_fmt,bits_per_raw_sample,bits_per_sample",
                       "-of", "json", url.path]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return Probe() }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()

        var result = Probe()
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return result }
        if let format = json["format"] as? [String: Any], let d = format["duration"] as? String {
            result.duration = Double(d) ?? 0
        }
        for stream in (json["streams"] as? [[String: Any]]) ?? [] {
            let type = stream["codec_type"] as? String
            let codec = stream["codec_name"] as? String
            // Skip cover-art "video" streams (mjpeg/png) that audio files often carry.
            if type == "video", result.videoCodec == nil, !["mjpeg", "png"].contains(codec ?? "") {
                result.videoCodec = codec
            } else if type == "audio", result.audioCodec == nil {
                result.audioCodec = codec
                result.sampleFormat = stream["sample_fmt"] as? String
                let raw = Int(stream["bits_per_raw_sample"] as? String ?? "") ?? 0
                let bps = (stream["bits_per_sample"] as? Int) ?? 0
                result.bits = max(raw, bps)
            }
        }
        return result
    }

    private func convertMedia(_ src: URL, category: FileCategory, target: TargetFormat,
                              progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        guard let ffmpeg = Self.ffmpegURL else { throw ConversionError.ffmpegMissing }
        let info = Self.probe(src)
        let out = Self.outputURL(for: src, ext: target.ext)
        let input = ["-hide_banner", "-y", "-nostdin", "-loglevel", "error",
                     "-progress", "pipe:1", "-nostats", "-i", src.path]

        let audioOnly = category == .audio || target.id == "video.mp3" || target.id == "video.wav"
        if audioOnly {
            guard info.audioCodec != nil || category == .audio else {
                throw ConversionError.failed("\(src.lastPathComponent) has no audio track.")
            }
            let args = input + ["-map", "0:a:0", "-vn", "-map_metadata", "0"]
                + Self.audioCodecArgs(target: target, info: info) + [out.path]
            try await run(ffmpeg, args, duration: info.duration, output: out, progress: progress)
            return out
        }

        // Video: try a fast lossless remux first when the codecs fit the new container.
        if let copyArgs = Self.remuxArgs(target: target, info: info) {
            do {
                try await run(ffmpeg, input + copyArgs + [out.path], duration: info.duration, output: out, progress: progress)
                return out
            } catch ConversionError.cancelled {
                throw ConversionError.cancelled
            } catch {
                try? FileManager.default.removeItem(at: out)
            }
        }
        try await run(ffmpeg, input + Self.encodeArgs(target: target) + [out.path],
                      duration: info.duration, output: out, progress: progress)
        return out
    }

    private static let lossyAudio: Set<String> = ["mp3", "aac", "opus", "vorbis", "ac3", "eac3", "wmav2", "wmav1", "amr_nb", "amr_wb"]

    static func audioCodecArgs(target: TargetFormat, info: Probe) -> [String] {
        let lossy = lossyAudio.contains(info.audioCodec ?? "")
        let deep = ["s32", "s32p", "flt", "fltp", "dbl", "dblp", "s64", "s64p"].contains(info.sampleFormat ?? "")
        let hiRes = !lossy && (info.bits > 16 || deep)
        switch target.ext {
        case "mp3": return ["-c:a", "libmp3lame", "-b:a", "320k"]
        case "wav": return ["-c:a", hiRes ? "pcm_s24le" : "pcm_s16le"]
        case "aiff": return ["-c:a", hiRes ? "pcm_s24be" : "pcm_s16be"]
        case "flac": return ["-c:a", "flac"]
        case "ogg": return ["-c:a", "libopus", "-b:a", "192k"]
        case "m4a":
            return target.id == "audio.alac" ? ["-c:a", "alac"] : ["-c:a", "aac", "-b:a", "256k"]
        default: return []
        }
    }

    static func remuxArgs(target: TargetFormat, info: Probe) -> [String]? {
        guard let v = info.videoCodec else { return nil }
        let a = info.audioCodec
        let base = ["-map", "0:v:0", "-map", "0:a?", "-c", "copy", "-map_metadata", "0"]
        switch target.ext {
        case "mp4", "m4v":
            let okV: Set = ["h264", "hevc", "mpeg4", "av1"]
            let okA: Set = ["aac", "mp3", "alac", "ac3", "eac3"]
            guard okV.contains(v), a == nil || okA.contains(a!) else { return nil }
            var args = base + ["-movflags", "+faststart"]
            if v == "hevc" { args += ["-tag:v", "hvc1"] }
            return args
        case "mov":
            let okV: Set = ["h264", "hevc", "prores", "mpeg4", "mjpeg"]
            guard okV.contains(v), a == nil || a!.hasPrefix("pcm_") || ["aac", "alac", "mp3"].contains(a!) else { return nil }
            var args = base
            if v == "hevc" { args += ["-tag:v", "hvc1"] }
            return args
        case "mkv":
            return base
        default:
            return nil
        }
    }

    static func encodeArgs(target: TargetFormat) -> [String] {
        let evenSize = ["-vf", "scale=trunc(iw/2)*2:trunc(ih/2)*2"]
        let h264 = ["-map", "0:v:0", "-map", "0:a:0?", "-c:v", "libx264", "-crf", "18", "-preset", "medium",
                    "-pix_fmt", "yuv420p"] + evenSize + ["-c:a", "aac", "-b:a", "192k", "-map_metadata", "0"]
        switch target.ext {
        case "mp4", "m4v": return h264 + ["-movflags", "+faststart"]
        case "mov", "mkv": return h264
        case "webm":
            return ["-map", "0:v:0", "-map", "0:a:0?", "-c:v", "libvpx-vp9", "-crf", "32", "-b:v", "0",
                    "-row-mt", "1", "-deadline", "good", "-cpu-used", "4", "-c:a", "libopus", "-b:a", "128k"]
        case "gif":
            return ["-map", "0:v:0", "-an", "-vf",
                    "fps=15,scale='min(640,iw)':-1:flags=lanczos,split[a][b];[a]palettegen=stats_mode=diff[p];[b][p]paletteuse=dither=bayer:bayer_scale=4",
                    "-loop", "0"]
        default: return h264
        }
    }

    private func run(_ tool: URL, _ args: [String], duration: Double, output: URL,
                     progress: @escaping @Sendable (Double) -> Void) async throws {
        let p = Process()
        p.executableURL = tool
        p.arguments = args
        let outPipe = Pipe(), errPipe = Pipe()
        p.standardOutput = outPipe
        p.standardError = errPipe

        outPipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty, duration > 0, let text = String(data: data, encoding: .utf8) else { return }
            for line in text.split(separator: "\n") where line.hasPrefix("out_time_us=") {
                if let us = Double(line.dropFirst("out_time_us=".count)) {
                    progress(us / 1_000_000 / duration)
                }
            }
        }

        try checkCancelled()
        lock.withLock { process = p }
        defer { lock.withLock { process = nil } }

        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            p.terminationHandler = { [weak self] proc in
                outPipe.fileHandleForReading.readabilityHandler = nil
                let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                let errText = String(data: errData, encoding: .utf8)?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if proc.terminationStatus == 0 {
                    cont.resume()
                    return
                }
                try? FileManager.default.removeItem(at: output)
                var cancelled = false
                if let self { cancelled = self.lock.withLock { self.isCancelled } }
                if cancelled {
                    cont.resume(throwing: ConversionError.cancelled)
                } else {
                    let last = errText.split(separator: "\n").suffix(3).joined(separator: "\n")
                    cont.resume(throwing: ConversionError.failed(last.isEmpty ? "ffmpeg failed (code \(proc.terminationStatus))." : last))
                }
            }
            do { try p.run() } catch { cont.resume(throwing: error) }
        }
    }
}

// MARK: - Images & PDFs (no ffmpeg needed)

enum ImageTools {
    static func utType(forExt ext: String) -> UTType {
        switch ext {
        case "png": return .png
        case "jpg": return .jpeg
        case "heic": return .heic
        case "tiff": return .tiff
        case "gif": return .gif
        case "bmp": return .bmp
        default: return .png
        }
    }

    static func convert(_ src: URL, to target: TargetFormat) throws -> URL {
        if target.ext == "pdf" {
            let out = Converter.outputURL(for: src, ext: "pdf")
            try imagesToPDF([src], out: out)
            return out
        }
        guard let source = CGImageSourceCreateWithURL(src as CFURL, nil),
              CGImageSourceGetCount(source) > 0,
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw ConversionError.unreadable(src.lastPathComponent)
        }
        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
        let out = Converter.outputURL(for: src, ext: target.ext)
        try write(image, properties: props, to: out, ext: target.ext)
        return out
    }

    static func write(_ image: CGImage, properties: [CFString: Any], to out: URL, ext: String) throws {
        var image = image
        if ext == "jpg" || ext == "bmp", hasAlpha(image), let flat = flatten(image) {
            image = flat
        }
        guard let dest = CGImageDestinationCreateWithURL(out as CFURL, utType(forExt: ext).identifier as CFString, 1, nil) else {
            throw ConversionError.failed("Can't write .\(ext) files on this Mac.")
        }
        var props = properties
        props[kCGImageDestinationLossyCompressionQuality] = 0.9
        CGImageDestinationAddImage(dest, image, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {
            try? FileManager.default.removeItem(at: out)
            throw ConversionError.failed("Couldn't save \(out.lastPathComponent).")
        }
    }

    static func hasAlpha(_ image: CGImage) -> Bool {
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: return false
        default: return true
        }
    }

    /// Draws the image onto white so formats without transparency don't get black backgrounds.
    static func flatten(_ image: CGImage) -> CGImage? {
        guard let ctx = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(rect)
        ctx.draw(image, in: rect)
        return ctx.makeImage()
    }

    /// One PDF page per image, sized to the image (orientation applied).
    static func imagesToPDF(_ files: [URL], out: URL) throws {
        guard let ctx = CGContext(out as CFURL, mediaBox: nil, nil) else {
            throw ConversionError.failed("Couldn't create \(out.lastPathComponent).")
        }
        var pages = 0
        for file in files {
            guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
                  let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else { continue }
            let w = props[kCGImagePropertyPixelWidth] as? Int ?? 0
            let h = props[kCGImagePropertyPixelHeight] as? Int ?? 0
            let opts: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: max(w, h, 1),
            ]
            guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, opts as CFDictionary) else { continue }
            let dpi = max(72, props[kCGImagePropertyDPIWidth] as? Double ?? 72)
            var box = CGRect(x: 0, y: 0, width: Double(image.width) * 72 / dpi, height: Double(image.height) * 72 / dpi)
            ctx.beginPage(mediaBox: &box)
            ctx.draw(image, in: box)
            ctx.endPage()
            pages += 1
        }
        ctx.closePDF()
        if pages == 0 {
            try? FileManager.default.removeItem(at: out)
            throw ConversionError.unreadable(files.first?.lastPathComponent ?? "image")
        }
    }

    static func convertPDF(_ src: URL, to target: TargetFormat, progress: (Double) -> Void) throws -> [URL] {
        guard let doc = PDFDocument(url: src) else { throw ConversionError.unreadable(src.lastPathComponent) }
        if target.ext == "txt" {
            let out = Converter.outputURL(for: src, ext: "txt")
            try (doc.string ?? "").write(to: out, atomically: true, encoding: .utf8)
            return [out]
        }
        let count = doc.pageCount
        guard count > 0 else { throw ConversionError.unreadable(src.lastPathComponent) }
        let base = src.deletingPathExtension().lastPathComponent

        if count == 1 {
            guard let page = doc.page(at: 0), let img = render(page) else { throw ConversionError.unreadable(src.lastPathComponent) }
            let out = Converter.outputURL(for: src, ext: target.ext)
            try write(img, properties: dpiProps, to: out, ext: target.ext)
            return [out]
        }

        // Multi-page → a folder of numbered images.
        let folder = Converter.outputFolder(for: src, name: "\(base) (\(target.label))")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let digits = max(2, String(count).count)
        for i in 0..<count {
            guard let page = doc.page(at: i), let img = render(page) else { continue }
            let num = String(format: "%0\(digits)d", i + 1)
            let out = folder.appendingPathComponent("\(base)-\(num)").appendingPathExtension(target.ext)
            try write(img, properties: dpiProps, to: out, ext: target.ext)
            progress(Double(i + 1) / Double(count))
        }
        return [folder]
    }

    static let renderDPI: CGFloat = 200
    static var dpiProps: [CFString: Any] { [kCGImagePropertyDPIWidth: renderDPI, kCGImagePropertyDPIHeight: renderDPI] }

    static func render(_ page: PDFPage) -> CGImage? {
        guard let ref = page.pageRef else { return nil }
        let box = ref.getBoxRect(.cropBox)
        let rotated = abs(ref.rotationAngle) % 180 == 90
        let size = rotated ? CGSize(width: box.height, height: box.width) : box.size
        let scale = renderDPI / 72
        let w = Int((size.width * scale).rounded()), h = Int((size.height * scale).rounded())
        guard w > 0, h > 0,
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.interpolationQuality = .high
        ctx.scaleBy(x: scale, y: scale)
        // Rect matches the rotated page size at 1:1, so this transform only rotates/translates.
        ctx.concatenate(ref.getDrawingTransform(.cropBox, rect: CGRect(origin: .zero, size: size), rotate: 0, preserveAspectRatio: true))
        ctx.drawPDFPage(ref)
        return ctx.makeImage()
    }
}
