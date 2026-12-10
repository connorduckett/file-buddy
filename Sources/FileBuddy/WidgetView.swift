import SwiftUI
import ServiceManagement

struct WidgetView: View {
    @ObservedObject var model: WidgetModel
    @AppStorage("widgetLevel") private var levelRaw = WidgetLevel.floating.rawValue

    private var tint: Color { model.category?.tint ?? .accentColor }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                backdrop
                ring
                centerIcon
                caption.offset(y: 64)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }

    // MARK: Backdrop

    private var backdrop: some View {
        Circle()
            .fill(.ultraThinMaterial)
            .overlay(Circle().fill(tint.opacity(0.10)))
            .overlay(Circle().strokeBorder(.white.opacity(0.25), lineWidth: 1))
            .frame(width: 404, height: 404)
            .shadow(color: .black.opacity(0.3), radius: 16, y: 6)
            .scaleEffect(model.expanded ? 1 : 0.2)
            .opacity(model.expanded ? 1 : 0)
            .allowsHitTesting(model.expanded)
    }

    // MARK: Format ring

    private var ring: some View {
        let targets = model.targets
        return ZStack {
            ForEach(Array(targets.enumerated()), id: \.element.id) { index, target in
                let offset = model.tileOffset(index: index, count: targets.count)
                TileView(target: target, tint: target.id.hasPrefix("video.") && target.alwaysShow ? FileCategory.audio.tint : tint,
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
                    .animation(.spring(response: 0.42, dampingFraction: 0.68).delay(model.expanded ? Double(index) * 0.025 : 0),
                               value: model.expanded)
                    .allowsHitTesting(model.expanded)
            }
        }
    }

    // MARK: Centre icon

    private var iconGradient: LinearGradient {
        let colors: [Color]
        switch model.phase {
        case .done: colors = [Color(red: 0.25, green: 0.85, blue: 0.45), Color(red: 0.10, green: 0.60, blue: 0.35)]
        case .failed: colors = [Color(red: 1.0, green: 0.40, blue: 0.40), Color(red: 0.75, green: 0.15, blue: 0.20)]
        default:
            if let c = model.category, model.phase != .idle {
                colors = [c.tint, c.tint.opacity(0.75)]
            } else {
                colors = [Color(red: 0.30, green: 0.55, blue: 1.0), Color(red: 0.55, green: 0.30, blue: 0.95)]
            }
        }
        return LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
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
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(iconGradient)
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .fill(LinearGradient(colors: [.white.opacity(0.35), .clear], startPoint: .top, endPoint: .center))
                )
                .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(.white.opacity(0.3), lineWidth: 1))
                .shadow(color: .black.opacity(0.35), radius: 8, y: 4)

            if model.phase == .converting {
                Circle().stroke(.white.opacity(0.25), lineWidth: 5).frame(width: 58, height: 58)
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
        .overlay(alignment: .topTrailing) {
            if model.availableUpdate != nil && model.phase == .idle {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: 22, weight: .bold))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, Color(red: 1.0, green: 0.35, blue: 0.3))
                    .background(Circle().fill(.white).padding(2))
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
        .help(model.phase == .idle ? "Drop a file here, or click to choose one" : "")
    }

    @ViewBuilder private var menu: some View {
        Button("Choose Files…") { model.chooseFiles() }
        if model.phase == .converting {
            Button("Cancel Conversion") { model.cancelConversion() }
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
        case .choosing: return (fileSummary, "Click a format · click icon to cancel")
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
        .background(Capsule().fill(.black.opacity(0.45)))
        .frame(maxWidth: model.expanded ? 220 : 150)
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
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(LinearGradient(colors: [tint, tint.opacity(0.7)], startPoint: .topLeading, endPoint: .bottomTrailing))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(.white.opacity(hovered ? 0.95 : 0.25), lineWidth: hovered ? 3 : 1)
        )
        .shadow(color: .black.opacity(hovered ? 0.4 : 0.25), radius: hovered ? 10 : 5, y: 3)
        .scaleEffect(hovered ? 1.16 : 1)
        .contentShape(Rectangle())
    }
}
