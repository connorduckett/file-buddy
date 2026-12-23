import SwiftUI
import ServiceManagement

struct WidgetView: View {
    @ObservedObject var model: WidgetModel
    @AppStorage("widgetLevel") private var levelRaw = WidgetLevel.floating.rawValue


    var body: some View {
        GeometryReader { geo in
            ZStack {
                backdrop
                dividers
                // One glass container, so the format tiles bud out of the centre icon.
                GlassGroup(spacing: 22) {
                    ZStack {
                        ring
                        centerIcon
                    }
                }
                caption.offset(y: 64)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }

    // MARK: Backdrop

    private var backdrop: some View {
        Circle()
            .fill(.ultraThinMaterial)
            .overlay(Circle().fill(Palette.navy.opacity(0.14)))
            .overlay(Circle().strokeBorder(Palette.mist.opacity(0.35), lineWidth: 1))
            .frame(width: 404, height: 404)
            .shadow(color: Palette.navy.opacity(0.35), radius: 18, y: 6)
            .scaleEffect(model.expanded ? 1 : 0.2)
            .opacity(model.expanded ? 1 : 0)
            .allowsHitTesting(model.expanded)
    }

    // MARK: Dividers

    /// Thin spokes between neighbouring formats, fading out at both ends.
    private var dividers: some View {
        let count = model.ringTargets.count
        let inner: CGFloat = 100, outer: CGFloat = 194
        return ZStack {
            if count > 1 {
                ForEach(0..<count, id: \.self) { i in
                    Capsule()
                        .fill(LinearGradient(colors: [.clear, Palette.mist.opacity(0.55), Palette.mist.opacity(0.55), .clear],
                                             startPoint: .leading, endPoint: .trailing))
                        .frame(width: outer - inner, height: 1.5)
                        .offset(x: (inner + outer) / 2)
                        .rotationEffect(.degrees(-90 + 360 * (Double(i) + 0.5) / Double(count)))
                }
            }
        }
        .scaleEffect(model.expanded ? 1 : 0.3)
        .opacity(model.expanded ? 1 : 0)
        .animation(model.expanded ? .spring(response: 0.45, dampingFraction: 0.8).delay(0.08)
                                  : .easeIn(duration: WidgetModel.collapseDuration), value: model.expanded)
        .allowsHitTesting(false)
    }

    // MARK: Format ring

    private var ring: some View {
        let targets = model.ringTargets
        return ZStack {
            ForEach(Array(targets.enumerated()), id: \.element.id) { index, target in
                let offset = model.tileOffset(index: index, count: targets.count)
                TileView(target: target, tint: target.isAudioOnly ? Palette.slate : Palette.blue,
                         hovered: model.hovered == target.id)
                    .onHover { inside in
                        guard model.phase == .choosing else { return }
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.7)) {
                            if inside { model.hovered = target.id } else if model.hovered == target.id { model.hovered = nil }
                        }
                    }
                    .onTapGesture { model.start(target) }
                    .offset(model.expanded ? offset : .zero)
                    .scaleEffect(model.expanded ? 1 : 0.3)
                    .opacity(model.expanded ? 1 : 0)
                    .animation(model.expanded ? .spring(response: 0.42, dampingFraction: 0.68).delay(Double(index) * 0.025)
                                              : .easeIn(duration: WidgetModel.collapseDuration),
                               value: model.expanded)
                    .allowsHitTesting(model.expanded)
            }
        }
    }

    // MARK: Centre icon

    private var iconTint: Color {
        model.phase == .failed ? Palette.slate : Palette.blue
    }

    private var iconSymbol: String {
        switch model.phase {
        case .idle: return "arrow.triangle.2.circlepath"
        case .hovering, .choosing, .converting: return model.category?.symbol ?? "doc"
        case .done: return "checkmark"
        case .failed: return "xmark"
        }
    }

    private var centerIcon: some View {
        ZStack {
            if model.phase == .converting {
                Circle().stroke(Palette.mist.opacity(0.3), lineWidth: 5).frame(width: 58, height: 58)
                Circle()
                    .trim(from: 0, to: max(0.02, model.progress))
                    .stroke(.white, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .frame(width: 58, height: 58)
                    .animation(.linear(duration: 0.2), value: model.progress)
                Text("\(Int(model.progress * 100))%")
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
            } else {
                Image(systemName: iconSymbol)
                    .font(.system(size: 34, weight: .semibold))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.2), radius: 2, y: 1)
                    .contentTransition(.symbolEffect(.replace))
            }
        }
        .frame(width: 84, height: 84)
        // Glass behind the glyph — the glyph is the glass view's own content, so it stays on top.
        .liquidGlass(tint: iconTint, in: RoundedRectangle(cornerRadius: 24, style: .continuous), interactive: true)
        .overlay(alignment: .topTrailing) {
            if model.availableUpdate != nil && model.phase == .idle {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: 22, weight: .bold))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, Palette.blue)
                    .background(Circle().fill(.white).padding(2))
                    .shadow(color: Palette.navy.opacity(0.4), radius: 3, y: 1)
                    .offset(x: 8, y: -8)
                    .help("A new version is available — right-click to update")
                    .onTapGesture { if let u = model.availableUpdate { model.promptToInstall(u) } }
            }
        }
        .scaleEffect(model.phase == .hovering && model.hovered == nil ? 1.08 : 1)
        .rotationEffect(.degrees(model.rejected ? 10 : 0))
        .animation(.spring(response: 0.3, dampingFraction: 0.35), value: model.rejected)
        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: model.phase)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 3)
                .onChanged { _ in
                    let m = NSEvent.mouseLocation
                    if let last = model.lastMouse {
                        model.window?.move(by: CGSize(width: m.x - last.x, height: m.y - last.y))
                    }
                    model.lastMouse = m
                }
                .onEnded { _ in
                    model.lastMouse = nil
                    model.window?.saveOrigin()
                }
                .exclusively(before: TapGesture().onEnded { model.centerTapped() })
        )
        .contextMenu { menu }
        .help(model.phase == .idle ? "Drop a file or YouTube link here, or click to choose a file"
              : model.phase == .choosing ? "Click to cancel" : "")
    }

    @ViewBuilder private var menu: some View {
        Button("Choose Files…") { model.chooseFiles() }
        Button("Paste YouTube Link") { model.paste() }
            .disabled(model.phase == .converting)
        if model.phase == .converting {
            Button(model.category == .link ? "Cancel Download" : "Cancel Conversion") { model.cancelConversion() }
        }
        Divider()
        Picker("Window Position", selection: Binding(
            get: { levelRaw },
            set: { raw in
                levelRaw = raw
                if let level = WidgetLevel(rawValue: raw) { model.window?.apply(level: level) }
            })) {
            ForEach(WidgetLevel.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) }
        }
        Picker("Shortcut to Summon", selection: Binding(
            get: { model.hotKey },
            set: { model.choose(hotKey: $0) })) {
            ForEach(HotKeyChoice.allCases, id: \.self) { Text($0.title).tag($0) }
        }
        Toggle("Only Show When Summoned", isOn: Binding(
            get: { model.onlyWhenSummoned },
            set: { model.setOnlyWhenSummoned($0) }))
            .disabled(model.hotKey == .off)
        Toggle("Open at Login", isOn: Binding(
            get: { model.launchAtLogin },
            set: { on in
                do {
                    if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                } catch {
                    NSLog("File Buddy login item: \(error)")
                }
                model.launchAtLogin = SMAppService.mainApp.status == .enabled
            }))
        Divider()
        if let update = model.availableUpdate {
            Button("Update to \(update.version)…") { model.promptToInstall(update) }
        } else {
            Button("Check for Updates…") { model.checkForUpdates(userInitiated: true) }
        }
        Text("Version \(Updater.currentVersion)")
        Divider()
        Button("Quit File Buddy") { NSApp.terminate(nil) }
    }

    // MARK: Caption

    private var fileSummary: String {
        guard let first = model.files.first else { return "" }
        if model.category == .link { return "YouTube video" }
        if model.files.count == 1 { return first.lastPathComponent }
        return "\(model.files.count) \(model.category?.title.lowercased() ?? "file") files"
    }

    private var captionLines: (String, String?) {
        switch model.phase {
        case .idle:
            if model.isUpdating { return (model.status, nil) }
            if let u = model.availableUpdate { return ("File Buddy", "Update \(u.version) available") }
            return ("File Buddy", nil)
        case .hovering: return (fileSummary, "Drag onto a format")
        case .choosing: return (fileSummary, "Pick a format")
        case .converting: return (model.status, nil)
        case .done: return (model.status, "Click to show in Finder")
        case .failed: return (model.status, nil)
        }
    }

    private var caption: some View {
        let lines = captionLines
        return VStack(spacing: 1) {
            Text(lines.0)
                .font(.system(size: 11, weight: .semibold))
                .lineLimit(1)
                .truncationMode(.middle)
            if let sub = lines.1 {
                Text(sub).font(.system(size: 9, weight: .medium)).opacity(0.8)
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 9)
        .padding(.vertical, 3)
        .liquidGlass(tint: Palette.navy, in: Capsule(), strength: 0.7)
        // Narrow enough to clear the side tiles in a six-format ring.
        .frame(maxWidth: 150)
        .allowsHitTesting(false)
    }
}

struct TileView: View {
    let target: TargetFormat
    let tint: Color
    let hovered: Bool

    var body: some View {
        VStack(spacing: 2) {
            Text(target.label)
                .font(.system(size: 17, weight: .heavy, design: .rounded))
            Text(target.detail)
                .font(.system(size: 9, weight: .semibold))
                .opacity(0.85)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 4)
        .frame(width: WidgetModel.tileSize, height: WidgetModel.tileSize)
        .liquidGlass(tint: tint, in: RoundedRectangle(cornerRadius: 20, style: .continuous),
                     strength: hovered ? 0.95 : 0.6)
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(.white.opacity(hovered ? 0.9 : 0), lineWidth: 2.5)
        )
        .scaleEffect(hovered ? 1.16 : 1)
        .contentShape(Rectangle())
    }
}
