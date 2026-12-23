import AppKit
import Foundation

/// A newer version published as a GitHub Release.
struct Release: Equatable {
    let version: String
    let notes: String
    let assetURL: URL
    let pageURL: URL
}

enum UpdateError: LocalizedError {
    case noReleases(signedIn: Bool)
    case noAsset(String)
    case http(Int)
    case notInstalledAsApp
    case badDownload(String)

    var errorDescription: String? {
        switch self {
        case .noReleases(true):
            return "No versions have been published on GitHub yet."
        case .noReleases(false):
            return "No releases were found on GitHub.\n\nIf the repository is private, this Mac needs to be signed in to GitHub with access to it (run “gh auth login” in Terminal), or the repository needs to be made public."
        case .noAsset(let v): return "Version \(v) has no File-Buddy.zip attached to its release."
        case .http(let code): return "GitHub returned an error (\(code))."
        case .notInstalledAsApp: return "Updates only work when File Buddy is running as an app (File Buddy.app)."
        case .badDownload(let why): return "The download didn't look right: \(why)"
        }
    }
}

/// Checks GitHub Releases for a newer version and installs it.
///
/// Publishing an update = a GitHub Release tagged `vX.Y.Z` with `File-Buddy.zip` attached
/// (see scripts/release.sh).
enum Updater {
    static let repo = "connorduckett/file-buddy"
    static let assetName = "File-Buddy.zip"

    static var currentVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0.0"
    }

    /// Returns the latest release if it's newer than this build, otherwise nil.
    static func checkForUpdate() async throws -> Release? {
        var request = URLRequest(url: URL(string: "https://api.github.com/repos/\(repo)/releases/latest")!)
        // GitHub lets responses be reused for 60 s, which would hide a release published moments ago.
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        authorize(&request)
        let (data, response) = try await URLSession.shared.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        if code == 404 { throw UpdateError.noReleases(signedIn: token != nil) }
        guard code == 200 else { throw UpdateError.http(code) }

        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = json["tag_name"] as? String else { throw UpdateError.noReleases(signedIn: token != nil) }
        let version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        guard isNewer(version, than: currentVersion) else { return nil }

        let assets = json["assets"] as? [[String: Any]] ?? []
        let asset = assets.first { ($0["name"] as? String) == assetName }
            ?? assets.first { ($0["name"] as? String)?.hasSuffix(".zip") == true }
        guard let urlString = asset?["url"] as? String, let assetURL = URL(string: urlString) else {
            throw UpdateError.noAsset(version)
        }
        let page = URL(string: json["html_url"] as? String ?? "") ?? URL(string: "https://github.com/\(repo)/releases")!
        return Release(version: version, notes: json["body"] as? String ?? "", assetURL: assetURL, pageURL: page)
    }

    /// Downloads the release and starts a helper that swaps the app bundle once this process quits, then relaunches it.
    static func install(_ release: Release) async throws {
        let appURL = Bundle.main.bundleURL
        guard appURL.pathExtension == "app" else { throw UpdateError.notInstalledAsApp }

        var request = URLRequest(url: release.assetURL)
        request.setValue("application/octet-stream", forHTTPHeaderField: "Accept")
        authorize(&request)
        let (download, response) = try await URLSession.shared.download(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw UpdateError.http(code) }

        let staging = FileManager.default.temporaryDirectory
            .appendingPathComponent("FileBuddyUpdate-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        let zip = staging.appendingPathComponent(assetName)
        try FileManager.default.moveItem(at: download, to: zip)
        try run("/usr/bin/ditto", ["-x", "-k", zip.path, staging.path])

        guard let newApp = try FileManager.default.contentsOfDirectory(at: staging, includingPropertiesForKeys: nil)
            .first(where: { $0.pathExtension == "app" }) else {
            throw UpdateError.badDownload("no app inside the zip")
        }
        let newID = Bundle(url: newApp)?.bundleIdentifier
        guard newID != nil, newID == Bundle.main.bundleIdentifier else {
            throw UpdateError.badDownload("it isn't File Buddy")
        }

        // Wait for this process to exit, replace the bundle, relaunch.
        let script = """
        while kill -0 "$1" 2>/dev/null; do sleep 0.2; done
        rm -rf "$3" && mv "$2" "$3"
        xattr -dr com.apple.quarantine "$3" 2>/dev/null
        open "$3"
        rm -rf "$4"
        """
        let swapper = Process()
        swapper.executableURL = URL(fileURLWithPath: "/bin/sh")
        swapper.arguments = ["-c", script, "sh", String(ProcessInfo.processInfo.processIdentifier),
                             newApp.path, appURL.path, staging.path]
        try swapper.run()
        // The caller quits the app; the swap happens as soon as it does.
    }

    static func isNewer(_ a: String, than b: String) -> Bool {
        let pa = a.split(separator: ".").map { Int($0) ?? 0 }
        let pb = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(pa.count, pb.count) {
            let x = i < pa.count ? pa[i] : 0, y = i < pb.count ? pb[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    // MARK: - GitHub auth (needed while the repo is private)

    private static func authorize(_ request: inout URLRequest) {
        if let token = token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
    }

    /// GITHUB_TOKEN if set, otherwise the GitHub CLI's login, if there is one.
    private static let token: String? = {
        if let env = ProcessInfo.processInfo.environment["GITHUB_TOKEN"], !env.isEmpty { return env }
        for path in ["/opt/homebrew/bin/gh", "/usr/local/bin/gh"] where FileManager.default.isExecutableFile(atPath: path) {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: path)
            p.arguments = ["auth", "token"]
            let pipe = Pipe()
            p.standardOutput = pipe
            p.standardError = FileHandle.nullDevice
            guard (try? p.run()) != nil else { continue }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            let t = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if p.terminationStatus == 0, !t.isEmpty { return t }
        }
        return nil
    }()

    private static func run(_ tool: String, _ args: [String]) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        try p.run()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { throw UpdateError.badDownload("couldn't unzip it") }
    }
}
