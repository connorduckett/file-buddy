import Foundation
import SwiftUI
import UniformTypeIdentifiers

/// The kind of file that was dropped. Decides which formats the widget offers.
enum FileCategory: String, CaseIterable {
    case image, pdf, audio, video
    /// A YouTube link rather than a file.
    case link

    var title: String {
        switch self {
        case .image: return "Photo"
        case .pdf: return "PDF"
        case .audio: return "Audio"
        case .video: return "Video"
        case .link: return "YouTube"
        }
    }

    var symbol: String {
        switch self {
        case .image: return "photo.fill"
        case .pdf: return "doc.richtext.fill"
        case .audio: return "waveform"
        case .video: return "film.fill"
        case .link: return "play.rectangle.fill"
        }
    }

    var targets: [TargetFormat] {
        switch self {
        case .image:
            return [
                .init(id: "image.png", label: "PNG", ext: "png", detail: "Lossless"),
                .init(id: "image.jpg", label: "JPEG", ext: "jpg", detail: "Small"),
                .init(id: "image.heic", label: "HEIC", ext: "heic", detail: "Apple"),
                .init(id: "image.tiff", label: "TIFF", ext: "tiff", detail: "Print"),
                .init(id: "image.gif", label: "GIF", ext: "gif", detail: "Web"),
                .init(id: "image.bmp", label: "BMP", ext: "bmp", detail: "Bitmap"),
                .init(id: "image.pdf", label: "PDF", ext: "pdf", detail: "Document"),
            ]
        case .pdf:
            return [
                .init(id: "pdf.png", label: "PNG", ext: "png", detail: "Pages"),
                .init(id: "pdf.jpg", label: "JPEG", ext: "jpg", detail: "Pages"),
                .init(id: "pdf.tiff", label: "TIFF", ext: "tiff", detail: "Pages"),
                .init(id: "pdf.heic", label: "HEIC", ext: "heic", detail: "Pages"),
                .init(id: "pdf.txt", label: "TXT", ext: "txt", detail: "Text only"),
            ]
        case .audio:
            return [
                .init(id: "audio.mp3", label: "MP3", ext: "mp3", detail: "320 kbps"),
                .init(id: "audio.wav", label: "WAV", ext: "wav", detail: "PCM"),
                .init(id: "audio.aiff", label: "AIFF", ext: "aiff", detail: "PCM"),
                .init(id: "audio.m4a", label: "M4A", ext: "m4a", detail: "AAC 256k"),
                .init(id: "audio.flac", label: "FLAC", ext: "flac", detail: "Lossless"),
                .init(id: "audio.alac", label: "ALAC", ext: "m4a", detail: "Apple lossless", alwaysShow: true),
                .init(id: "audio.ogg", label: "OGG", ext: "ogg", detail: "Opus"),
            ]
        case .video:
            return [
                .init(id: "video.mp4", label: "MP4", ext: "mp4", detail: "H.264"),
                .init(id: "video.mov", label: "MOV", ext: "mov", detail: "QuickTime"),
                .init(id: "video.mkv", label: "MKV", ext: "mkv", detail: "Matroska"),
                .init(id: "video.webm", label: "WEBM", ext: "webm", detail: "VP9"),
                .init(id: "video.m4v", label: "M4V", ext: "m4v", detail: "Apple"),
                .init(id: "video.gif", label: "GIF", ext: "gif", detail: "Animated"),
                .init(id: "video.mp3", label: "MP3", ext: "mp3", detail: "Audio only", alwaysShow: true),
                .init(id: "video.wav", label: "WAV", ext: "wav", detail: "Audio only", alwaysShow: true),
            ]
        case .link:
            return [
                .init(id: "link.mp4", label: "MP4", ext: "mp4", detail: "Whole video"),
                .init(id: "link.mp3", label: "MP3", ext: "mp3", detail: "Audio only"),
                .init(id: "link.wav", label: "WAV", ext: "wav", detail: "Audio only"),
                .init(id: "link.m4a", label: "M4A", ext: "m4a", detail: "Audio only"),
            ]
        }
    }

    /// Formats offered for a given source file, hiding the one it already is.
    func targets(for source: URL?) -> [TargetFormat] {
        guard let source else { return targets }
        let srcExt = FileCategory.normalize(source.pathExtension)
        return targets.filter { $0.alwaysShow || FileCategory.normalize($0.ext) != srcExt }
    }

    static func normalize(_ ext: String) -> String {
        switch ext.lowercased() {
        case "jpeg", "jpe": return "jpg"
        case "tif": return "tiff"
        case "aif", "aifc": return "aiff"
        default: return ext.lowercased()
        }
    }

    private static let extraVideo: Set<String> = ["mkv", "webm", "avi", "flv", "wmv", "mts", "m2ts", "ts", "mpg", "mpeg", "3gp", "ogv", "mxf"]
    private static let extraAudio: Set<String> = ["opus", "ogg", "oga", "wma", "ape", "wv", "dsf", "caf", "amr"]
    private static let extraImage: Set<String> = ["webp", "heic", "heif", "avif", "dng", "cr2", "cr3", "nef", "arw"]

    static func detect(_ url: URL) -> FileCategory? {
        guard url.isFileURL else { return YouTubeLink.canonical(url) == nil ? nil : .link }
        let ext = url.pathExtension.lowercased()
        if ext == "pdf" { return .pdf }
        if extraVideo.contains(ext) { return .video }
        if extraAudio.contains(ext) { return .audio }
        if extraImage.contains(ext) { return .image }

        let type = (try? url.resourceValues(forKeys: [.contentTypeKey]))?.contentType
            ?? UTType(filenameExtension: ext)
        guard let type else { return nil }
        if type.conforms(to: .pdf) { return .pdf }
        if type.conforms(to: .image) { return .image }
        if type.conforms(to: .audio) { return .audio }
        if type.conforms(to: .movie) || type.conforms(to: .video) { return .video }
        return nil
    }
}

struct TargetFormat: Identifiable, Hashable {
    let id: String
    let label: String
    let ext: String
    let detail: String
    var alwaysShow: Bool = false

    /// Pulls just the sound out of a video or link; drawn in slate to stand apart.
    var isAudioOnly: Bool { detail == "Audio only" }

    static func find(_ id: String) -> TargetFormat? {
        FileCategory.allCases.lazy.flatMap(\.targets).first { $0.id == id }
    }
}
