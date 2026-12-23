import AppKit
import SwiftUI
import ServiceManagement

@MainActor
final class WidgetModel: ObservableObject {
    enum Phase: Equatable { case idle, hovering, choosing, converting, done, failed }

    @Published var phase: Phase = .idle
    @Published var expanded = false
    /// Formats drawn in the ring. Kept until the ring has fully folded away, so clearing
    /// `files` mid-animation doesn't yank the tiles out (which left glass leftovers on screen).
    @Published var ringTargets: [TargetFormat] = []
    @Published var files: [URL] = []
    @Published var category: FileCategory?
    @Published var hovered: String?
    @Published var progress: Double = 0
    @Published var status = ""
    @Published var results: [URL] = []
    @Published var errorMessage = ""
    @Published var rejected = false
    @Published var launchAtLogin = SMAppService.mainApp.status == .enabled
    @Published var availableUpdate: Release?
    @Published var isUpdating = false
    @Published var hotKey = HotKeyChoice.saved
    @Published var onlyWhenSummoned = WidgetWindow.onlyWhenSummoned
    /// Last mouse position while dragging the widget around.
    var lastMouse: NSPoint?

    weak var window: WidgetWindow?
    private let converter = Converter()
    private var collapseToken = 0
    private var resetToken = 0

    // Ring geometry — shared by the view (to draw) and drag hit-testing (to pick a tile).
    static let ringRadius: CGFloat = 138
    static let tileSize: CGFloat = 74

    var targets: [TargetFormat] { category?.targets(for: files.first) ?? [] }

    func tileOffset(index: Int, count: Int) -> CGSize {
        let angle = -Double.pi / 2 + 2 * Double.pi * Double(index) / Double(max(count, 1))
        return CGSize(width: cos(angle) * Self.ringRadius, height: sin(angle) * Self.ringRadius)
    }

    /// `point` is in SwiftUI-style coordinates (origin top-left) of a view of `size`.
    func target(at point: CGPoint, in size: CGSize) -> TargetFormat? {
        let list = targets
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let half = Self.tileSize / 2 + 8
        for (i, t) in list.enumerated() {
            let o = tileOffset(index: i, count: list.count)
            if abs(point.x - (center.x + o.width)) < half && abs(point.y - (center.y + o.height)) < half {
                return t
            }
        }
        return nil
    }

    // MARK: - Drag & drop (called by DropContainerView)

    func dragEntered(urls: [URL]) -> NSDragOperation {
        guard phase != .converting else { return [] }
        collapseToken += 1
        if phase == .hovering && !files.isEmpty { return .copy }

        let accepted = accept(urls)
        guard !accepted.isEmpty else {
            flashReject()
            return []
        }
        files = accepted
        phase = .hovering
        hovered = nil
        expand()
        return .copy
    }

    func dragMoved(point: CGPoint, size: CGSize) -> NSDragOperation {
        guard phase == .hovering || phase == .choosing else { return [] }
        let id = target(at: point, in: size)?.id
        if id != hovered {
            withAnimation(.spring(response: 0.25, dampingFraction: 0.7)) { hovered = id }
            if id != nil { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
        }
        return .copy
    }

    func dragExited() {
        guard phase == .hovering else { return }
        hovered = nil
        collapseToken += 1
        let token = collapseToken
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self, self.collapseToken == token, self.phase == .hovering else { return }
            self.reset()
        }
    }

    func dragDropped(point: CGPoint, size: CGSize) -> Bool {
        guard phase == .hovering else { return false }
        if let t = target(at: point, in: size) {
            start(t)
        } else {
            // Dropped on the middle: stay open so a format can be clicked.
            phase = .choosing
            hovered = nil
        }
        return true
    }

    /// Keeps only files of the same kind as the first recognised one.
    private func accept(_ urls: [URL]) -> [URL] {
        guard let first = urls.first(where: { FileCategory.detect($0) != nil }),
              let cat = FileCategory.detect(first) else { return [] }
        category = cat
        return urls.filter { FileCategory.detect($0) == cat }
    }

    private func flashReject() {
        withAnimation(.default) { rejected = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            withAnimation(.default) { self?.rejected = false }
        }
    }

    // MARK: - Clicks

    func chooseFiles() {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.message = "Choose files to convert"
        guard panel.runModal() == .OK else { return }
        open(panel.urls)
    }

    /// ⌘V or the menu: a YouTube link (or files) from the clipboard.
    func paste() {
        guard phase != .converting else { return }
        let urls = NSPasteboard.general.fileBuddyURLs
        guard !accept(urls).isEmpty else {
            alert("Nothing to paste", "Copy a link to a YouTube video first, then paste it here.")
            return
        }
        open(urls)
    }

    /// Shows the format ring for files that arrived without a drag (open panel, Open With…).
    func open(_ urls: [URL]) {
        guard phase != .converting else { return }
        let accepted = accept(urls)
        guard !accepted.isEmpty else { flashReject(); return }
        files = accepted
        phase = .choosing
        hovered = nil
        expand()
    }

    func centerTapped() {
        switch phase {
        case .idle: chooseFiles()
        case .choosing, .hovering: reset()
        case .done: revealResults()
        case .failed: showError()
        case .converting: break
        }
    }

    func revealResults() {
        guard !results.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting(results)
        reset()
    }

    func showError() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = category == .link ? "Download failed" : "Conversion failed"
        alert.informativeText = errorMessage
        alert.alertStyle = .warning
        alert.runModal()
        reset()
    }

    func cancelConversion() { converter.cancel() }

    // MARK: - Updates

    private var updateTimer: Timer?

    /// Checks quietly now and once a day; a found update shows a badge on the icon.
    func startAutomaticUpdateChecks() {
        checkForUpdates(userInitiated: false)
        updateTimer = Timer.scheduledTimer(withTimeInterval: 24 * 60 * 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.checkForUpdates(userInitiated: false) }
        }
    }

    func checkForUpdates(userInitiated: Bool) {
        Task {
            do {
                let release = try await Updater.checkForUpdate()
                availableUpdate = release
                guard userInitiated else { return }
                if let release { promptToInstall(release) } else {
                    alert("You're up to date", "File Buddy \(Updater.currentVersion) is the newest version.")
                }
            } catch {
                if userInitiated { alert("Couldn't check for updates", error.localizedDescription) }
            }
        }
    }

    func promptToInstall(_ release: Release) {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = "File Buddy \(release.version) is available"
        let notes = release.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        a.informativeText = "You have version \(Updater.currentVersion)."
            + (notes.isEmpty ? "" : "\n\nWhat's new:\n" + String(notes.prefix(800)))
        a.addButton(withTitle: "Update Now")
        a.addButton(withTitle: "Later")
        a.addButton(withTitle: "View on GitHub")
        switch a.runModal() {
        case .alertFirstButtonReturn: install(release)
        case .alertThirdButtonReturn: NSWorkspace.shared.open(release.pageURL)
        default: break
        }
    }

    private func install(_ release: Release) {
        guard !isUpdating else { return }
        isUpdating = true
        status = "Updating to \(release.version)…"
        Task {
            do {
                try await Updater.install(release)
                NSApp.terminate(nil)   // the helper swaps in the new version and relaunches
            } catch {
                isUpdating = false
                status = ""
                alert("Update failed", error.localizedDescription)
            }
        }
    }

    private func alert(_ title: String, _ message: String) {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = title
        a.informativeText = message
        a.runModal()
    }

    // MARK: - Converting

    func start(_ target: TargetFormat) {
        guard let category, !files.isEmpty else { return }
        let files = self.files
        phase = .converting
        hovered = nil
        progress = 0
        status = files.count > 1 ? "1 of \(files.count)" : category == .link ? "Contacting YouTube…" : "Converting"
        collapse()

        let converter = self.converter
        Task { [weak self] in
            do {
                let outputs = try await Task.detached(priority: .userInitiated) {
                    try await converter.convert(files: files, category: category, target: target) { p, i in
                        Task { @MainActor in
                            guard let self else { return }
                            self.progress = p
                            if files.count > 1 { self.status = "\(i + 1) of \(files.count)" }
                            else if category == .link && p > 0 { self.status = p < 0.95 ? "Downloading" : "Finishing up" }
                        }
                    }
                }.value
                self?.finish(outputs)
            } catch ConversionError.cancelled {
                self?.reset()
            } catch {
                self?.fail(error.localizedDescription)
            }
        }
    }

    private func finish(_ outputs: [URL]) {
        results = outputs
        progress = 1
        status = outputs.count == 1 ? outputs[0].lastPathComponent : "\(outputs.count) files saved"
        withAnimation(.spring(response: 0.4, dampingFraction: 0.6)) { phase = .done }
        NSSound(named: "Glass")?.play()
        scheduleReset(after: 8)
    }

    private func fail(_ message: String) {
        errorMessage = message
        status = "Failed — click for details"
        withAnimation(.spring(response: 0.4, dampingFraction: 0.6)) { phase = .failed }
        NSSound(named: "Basso")?.play()
        scheduleReset(after: 20)
    }

    private func scheduleReset(after seconds: Double) {
        resetToken += 1
        let token = resetToken
        let phaseAtSchedule = phase
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            guard let self, self.resetToken == token, self.phase == phaseAtSchedule else { return }
            self.reset()
        }
    }

    // MARK: - Expand / collapse

    static let collapseDuration = 0.2

    private func expand() {
        collapseToken += 1
        window?.setExpanded(true)
        let fresh = ringTargets.isEmpty
        ringTargets = targets
        if fresh {
            // Insert the tiles folded up first, then animate them out on the next pass.
            DispatchQueue.main.async { [weak self] in
                withAnimation(.spring(response: 0.38, dampingFraction: 0.72)) { self?.expanded = true }
            }
        } else {
            withAnimation(.spring(response: 0.38, dampingFraction: 0.72)) { expanded = true }
        }
    }

    private func collapse() {
        withAnimation(.easeIn(duration: Self.collapseDuration)) { expanded = false }
        collapseToken += 1
        let token = collapseToken
        // Wait until the fold-in has finished, then remove the tiles and shrink the window.
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.collapseDuration + 0.08) { [weak self] in
            guard let self, self.collapseToken == token, !self.expanded else { return }
            var t = Transaction()
            t.disablesAnimations = true
            withTransaction(t) { self.ringTargets = [] }
            self.window?.setExpanded(false)
        }
    }

    func reset() {
        resetToken += 1
        phase = .idle
        hovered = nil
        files = []
        results = []
        status = ""
        collapse()
        // A summoned widget heads home once the ring has folded away.
        let token = resetToken
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self, self.resetToken == token, self.phase == .idle else { return }
            self.window?.sendHome()
        }
    }

    // MARK: - Shortcut

    private var summonToken = 0

    func setUpHotKey() {
        HotKey.onPress = { [weak self] in self?.hotKeyPressed() }
        HotKey.register(hotKey)
    }

    func hotKeyPressed() {
        guard let window, !expanded, phase != .hovering, phase != .choosing else { return }
        if window.isSummoned && phase == .idle {
            window.sendHome()
            return
        }
        window.summon(to: NSEvent.mouseLocation)
        // If nothing gets dropped on it, it goes back on its own.
        summonToken += 1
        let token = summonToken
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
            guard let self, self.summonToken == token, self.phase == .idle else { return }
            self.window?.sendHome()
        }
    }

    func choose(hotKey choice: HotKeyChoice) {
        hotKey = choice
        HotKeyChoice.saved = choice
        if !HotKey.register(choice) {
            alert("\(choice.title) is taken", "Another app is already using \(choice.title). Pick a different shortcut.")
        }
        if choice == .off && onlyWhenSummoned { setOnlyWhenSummoned(false) }
    }

    func setOnlyWhenSummoned(_ on: Bool) {
        onlyWhenSummoned = on
        WidgetWindow.onlyWhenSummoned = on
        window?.applyVisibility()
    }
}
