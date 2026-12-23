import AppKit

// Command-line mode, handy for testing and scripting:
//   FileBuddy --convert <format-id> <file> [file...]     e.g. --convert audio.mp3 song.wav
//   FileBuddy --convert link.mp3 <youtube link>           saves to the current folder
//   FileBuddy --formats                                   lists format ids
let args = CommandLine.arguments
if args.count > 1, ["--convert", "--formats", "--check-updates", "--update"].contains(args[1]) {
    CLI.run(Array(args.dropFirst()))
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var window: WidgetWindow?
    private var model: WidgetModel?

    // Set up before launch finishes: files opened with File Buddy while it was quit
    // ("Open With", dropping on the app icon) arrive before applicationDidFinishLaunching.
    func applicationWillFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            let model = WidgetModel()
            let window = WidgetWindow(model: model)
            self.model = model
            model.startAutomaticUpdateChecks()
            model.setUpHotKey()
            self.window = window
            window.applyVisibility()
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        MainActor.assumeIsolated {
            window?.orderFrontRegardless()
            model?.open(urls)
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // Opening the app again (Finder, Spotlight, Launchpad) brings a hidden widget to the middle of the screen.
        MainActor.assumeIsolated {
            guard let window else { return }
            if window.isVisible { window.orderFrontRegardless(); return }
            if let f = NSScreen.main?.visibleFrame { window.summon(to: NSPoint(x: f.midX, y: f.midY)) }
        }
        return false
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()

enum CLI {
    static func run(_ args: [String]) -> Never {
        if args.first == "--formats" {
            for cat in FileCategory.allCases {
                print("\(cat.rawValue): " + cat.targets.map(\.id).joined(separator: "  "))
            }
            exit(0)
        }
        if args.first == "--update" {
            Task.detached {
                do {
                    guard let r = try await Updater.checkForUpdate() else { print("Up to date (\(Updater.currentVersion))"); exit(0) }
                    print("Updating \(Updater.currentVersion) → \(r.version)…")
                    try await Updater.install(r)
                    exit(0)
                } catch { fputs("Error: \(error.localizedDescription)\n", stderr); exit(1) }
            }
            dispatchMain()
        }
        if args.first == "--check-updates" {
            print("Installed: \(Updater.currentVersion)")
            Task.detached {
                do {
                    if let r = try await Updater.checkForUpdate() { print("Update available: \(r.version)  \(r.assetURL)") }
                    else { print("Up to date") }
                    exit(0)
                } catch { fputs("Error: \(error.localizedDescription)\n", stderr); exit(1) }
            }
            dispatchMain()
        }
        guard args.count >= 3, args[0] == "--convert", let target = TargetFormat.find(args[1]) else {
            fputs("usage: FileBuddy --convert <format-id> <file>...   |   FileBuddy --formats\n", stderr)
            exit(2)
        }
        let files = args.dropFirst(2).map { YouTubeLink.find(in: $0) ?? URL(fileURLWithPath: $0).standardizedFileURL }
        guard let category = files.first.flatMap(FileCategory.detect) else {
            fputs("Unsupported file type: \(files.first?.path ?? "")\n", stderr)
            exit(2)
        }
        guard target.id.hasPrefix(category.rawValue + ".") else {
            fputs("\(target.id) isn't offered for \(category.rawValue) files.\n", stderr)
            exit(2)
        }
        Task.detached {
            do {
                let outs = try await Converter(downloadFolder: .currentDirectory()).convert(files: files, category: category, target: target) { _, _ in }
                outs.forEach { print($0.path) }
                exit(0)
            } catch {
                fputs("Error: \(error.localizedDescription)\n", stderr)
                exit(1)
            }
        }
        dispatchMain()
    }
}
