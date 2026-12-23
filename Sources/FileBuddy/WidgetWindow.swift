import AppKit
import SwiftUI

enum WidgetLevel: String, CaseIterable {
    case floating, normal, desktop

    var title: String {
        switch self {
        case .floating: return "Always on Top"
        case .normal: return "Normal Window"
        case .desktop: return "On Desktop (Behind Windows)"
        }
    }

    var windowLevel: NSWindow.Level {
        switch self {
        case .floating: return .floating
        case .normal: return .normal
        case .desktop: return NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        }
    }
}

/// Borderless, transparent window. Grows around its centre to show the format ring.
/// A non-activating panel, like Spotlight: it can take ⌘V without pulling you out of the app you're in.
final class WidgetWindow: NSPanel {
    static let compactSize = NSSize(width: 160, height: 160)
    static let expandedSize = NSSize(width: 420, height: 420)
    private static let originKey = "widgetOrigin"
    private static let levelKey = "widgetLevel"

    private(set) var isExpanded = false
    /// True while the widget has been called to the cursor with the shortcut.
    private(set) var isSummoned = false
    /// Screen point the widget is centred on while compact.
    private var anchor: NSPoint
    /// Where the widget lives when it isn't summoned.
    private var homeAnchor: NSPoint
    private static let onlyWhenSummonedKey = "onlyWhenSummoned"

    init(model: WidgetModel) {
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        var origin = NSPoint(x: screen.maxX - Self.compactSize.width - 40, y: screen.maxY - Self.compactSize.height - 40)
        if let saved = UserDefaults.standard.string(forKey: Self.originKey) {
            let p = NSPointFromString(saved)
            if NSScreen.screens.contains(where: { $0.frame.contains(NSPoint(x: p.x + 80, y: p.y + 80)) }) { origin = p }
        }
        anchor = NSPoint(x: origin.x + Self.compactSize.width / 2, y: origin.y + Self.compactSize.height / 2)
        homeAnchor = anchor

        super.init(contentRect: NSRect(origin: origin, size: Self.compactSize),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        level = Self.savedLevel.windowLevel

        let hosting = NSHostingView(rootView: WidgetView(model: model))
        contentView = DropContainerView(model: model, content: hosting)
        model.window = self
        self.model = model
    }

    override var canBecomeKey: Bool { true }

    private weak var model: WidgetModel?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command,
           event.charactersIgnoringModifiers?.lowercased() == "v" {
            model?.paste()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    static var savedLevel: WidgetLevel {
        WidgetLevel(rawValue: UserDefaults.standard.string(forKey: levelKey) ?? "") ?? .floating
    }

    func apply(level newLevel: WidgetLevel) {
        UserDefaults.standard.set(newLevel.rawValue, forKey: Self.levelKey)
        if !isSummoned { level = newLevel.windowLevel }
    }

    static var onlyWhenSummoned: Bool {
        get { UserDefaults.standard.bool(forKey: onlyWhenSummonedKey) }
        set { UserDefaults.standard.set(newValue, forKey: onlyWhenSummonedKey) }
    }

    /// Shows or hides the widget at home, following the "only when summoned" setting.
    func applyVisibility() {
        guard !isSummoned else { return }
        if Self.onlyWhenSummoned { orderOut(nil) } else { orderFrontRegardless() }
    }

    private func compactFrame(around point: NSPoint) -> NSRect {
        NSRect(x: point.x - Self.compactSize.width / 2, y: point.y - Self.compactSize.height / 2,
               width: Self.compactSize.width, height: Self.compactSize.height)
    }

    /// Pops the widget up centred under `point` (the mouse), above everything.
    func summon(to point: NSPoint) {
        guard !isExpanded else { return }
        if !isSummoned { homeAnchor = anchor }
        isSummoned = true
        var center = point
        if let visible = (NSScreen.screens.first { $0.frame.contains(point) } ?? NSScreen.main)?.visibleFrame {
            let hw = Self.compactSize.width / 2, hh = Self.compactSize.height / 2
            center.x = min(max(center.x, visible.minX + hw), visible.maxX - hw)
            center.y = min(max(center.y, visible.minY + hh), visible.maxY - hh)
        }
        anchor = center
        setFrame(compactFrame(around: center), display: true)
        level = .floating
        alphaValue = 0
        orderFrontRegardless()
        // Ready for ⌘V, unless something is being dragged.
        if NSEvent.pressedMouseButtons == 0 { makeKey() }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.12
            animator().alphaValue = 1
        }
    }

    /// Returns a summoned widget to its home spot (or hides it, if it only shows when summoned).
    func sendHome() {
        guard isSummoned, !isExpanded else { return }
        isSummoned = false
        anchor = homeAnchor
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.15
            animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            guard let self, !self.isSummoned else { return }
            self.setFrame(self.compactFrame(around: self.anchor), display: true)
            self.level = Self.savedLevel.windowLevel
            self.orderOut(nil)   // also hands the keyboard back
            if !Self.onlyWhenSummoned { self.orderFrontRegardless() }
            self.alphaValue = 1
        })
    }

    func setExpanded(_ expanded: Bool) {
        guard expanded != isExpanded else { return }
        isExpanded = expanded
        let size = expanded ? Self.expandedSize : Self.compactSize
        var frame = NSRect(x: anchor.x - size.width / 2, y: anchor.y - size.height / 2,
                           width: size.width, height: size.height)
        if expanded, let visible = screen?.visibleFrame {
            frame.origin.x = min(max(frame.minX, visible.minX), visible.maxX - frame.width)
            frame.origin.y = min(max(frame.minY, visible.minY), visible.maxY - frame.height)
        }
        // The window is transparent, so an instant resize is invisible — SwiftUI animates the contents.
        setFrame(frame, display: true, animate: false)
    }

    /// Moves the compact widget (used by the drag gesture on the icon).
    func move(by delta: CGSize) {
        guard !isExpanded else { return }
        if isSummoned {
            // Dragging a summoned widget makes wherever it's dropped its new home.
            isSummoned = false
            level = Self.savedLevel.windowLevel
        }
        let origin = NSPoint(x: frame.origin.x + delta.width, y: frame.origin.y + delta.height)
        setFrameOrigin(origin)
        anchor = NSPoint(x: origin.x + frame.width / 2, y: origin.y + frame.height / 2)
        homeAnchor = anchor
    }

    func saveOrigin() {
        guard !isExpanded else { return }
        UserDefaults.standard.set(NSStringFromPoint(frame.origin), forKey: Self.originKey)
    }
}

/// Receives file drags for the whole window and forwards them to the model.
final class DropContainerView: NSView {
    private let model: WidgetModel
    private let content: NSView

    init(model: WidgetModel, content: NSView) {
        self.model = model
        self.content = content
        super.init(frame: NSRect(origin: .zero, size: WidgetWindow.compactSize))
        content.frame = bounds
        content.autoresizingMask = [.width, .height]
        addSubview(content)
        // Make sure drags land here, not on the SwiftUI view.
        content.unregisterDraggedTypes()
        registerForDraggedTypes([.fileURL, .URL, .string])
    }

    required init?(coder: NSCoder) { fatalError() }

    private func urls(_ info: NSDraggingInfo) -> [URL] {
        info.draggingPasteboard.fileBuddyURLs
    }

    /// Browsers may offer a link only as .link or .generic; answering .copy would refuse the drop.
    private func allowed(_ operation: NSDragOperation, _ info: NSDraggingInfo) -> NSDragOperation {
        guard operation == .copy else { return operation }
        let mask = info.draggingSourceOperationMask
        return [.copy, .link, .generic].first { mask.contains($0) } ?? []
    }

    private func point(_ info: NSDraggingInfo) -> CGPoint {
        let p = convert(info.draggingLocation, from: nil)
        return CGPoint(x: p.x, y: bounds.height - p.y)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        MainActor.assumeIsolated { allowed(model.dragEntered(urls: urls(sender)), sender) }
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        MainActor.assumeIsolated { allowed(model.dragMoved(point: point(sender), size: bounds.size), sender) }
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        MainActor.assumeIsolated { model.dragExited() }
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { true }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        MainActor.assumeIsolated { model.dragDropped(point: point(sender), size: bounds.size) }
    }
}
