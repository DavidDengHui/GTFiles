import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Row frame store that works inside List (PreferenceKey does not propagate
/// out of UITableView-hosted rows).
final class RowFrameStore: ObservableObject {
    var frames: [String: CGRect] = [:]
}

/// Holds a ScrollViewProxy for edge auto-scroll stepping.
final class ReaderBox: ObservableObject {
    var reader: ScrollViewProxy?
}

/// Captures the enclosing UIScrollView so drag-selection can auto-scroll at edges.
final class ScrollProxy: ObservableObject {
    weak var scrollView: UIScrollView?

    func scrollBy(_ dy: CGFloat) {
        guard let sv = scrollView else { return }
        var off = sv.contentOffset
        off.y += dy
        let minY = -sv.adjustedContentInset.top
        let maxY = max(minY, sv.contentSize.height - sv.bounds.height + sv.adjustedContentInset.bottom)
        off.y = min(max(off.y, minY), maxY)
        sv.contentOffset = off
    }
}

struct ScrollViewProbe: UIViewRepresentable {
    let proxy: ScrollProxy

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        capture(from: view)
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        capture(from: uiView)
    }

    private func capture(from view: UIView) {
        DispatchQueue.main.async {
            var cur: UIView? = view
            while let c = cur {
                if let sv = c as? UIScrollView {
                    proxy.scrollView = sv
                    break
                }
                cur = c.superview
            }
        }
    }
}

/// UIKit pan that only begins for horizontal-dominant drags, so vertical
/// scrolling stays native while horizontal drags drive selection.
struct HorizontalSelectPan: UIViewRepresentable {
    let proxy: ScrollProxy
    var enabled: Bool
    var onChanged: (CGPoint) -> Void
    var onEnded: () -> Void

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        DispatchQueue.main.async {
            var cur: UIView? = view
            while let c = cur {
                if let sv = c as? UIScrollView {
                    proxy.scrollView = sv
                    let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handle(_:)))
                    pan.delegate = context.coordinator
                    sv.addGestureRecognizer(pan)
                    context.coordinator.pan = pan
                    break
                }
                cur = c.superview
            }
        }
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.pan?.isEnabled = enabled
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: HorizontalSelectPan
        weak var pan: UIPanGestureRecognizer?
        init(_ parent: HorizontalSelectPan) { self.parent = parent }

        @objc func handle(_ g: UIPanGestureRecognizer) {
            guard let sv = g.view as? UIScrollView else { return }
            let loc = g.location(in: sv)
            switch g.state {
            case .began, .changed: parent.onChanged(loc)
            case .ended, .cancelled, .failed: parent.onEnded()
            default: break
            }
        }

        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            true
        }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            true
        }
    }
}

/// Independent UIKit pan view for the leading check-column strip: dragging it
/// selects rows while the rest of the list scrolls natively.
struct SelectStripPan: UIViewRepresentable {
    var enabled: Bool
    var onChanged: (CGPoint) -> Void
    var onEnded: () -> Void

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handle(_:)))
        view.addGestureRecognizer(pan)
        context.coordinator.pan = pan
        pan.isEnabled = enabled
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.pan?.isEnabled = enabled
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject {
        var parent: SelectStripPan
        weak var pan: UIPanGestureRecognizer?
        init(_ parent: SelectStripPan) { self.parent = parent }

        @objc func handle(_ g: UIPanGestureRecognizer) {
            let loc = g.location(in: g.view)
            switch g.state {
            case .began, .changed: parent.onChanged(loc)
            case .ended, .cancelled, .failed: parent.onEnded()
            default: break
            }
        }
    }
}

/// Drives smooth, finger-following edge auto-scroll while drag-selecting.
/// Speed eases with how deep the finger is in the edge zone; onTick re-applies
/// selection so newly scrolled-in rows under the finger keep toggling.
@MainActor
final class EdgeScrollDriver: ObservableObject {
    private var task: Task<Void, Never>?
    private var location: CGPoint = .zero
    private var height: CGFloat = 0
    private weak var proxy: ScrollProxy?
    private var onTick: (() -> Void)?
    private var scrollStep: ((CGFloat) -> Void)?

    private let zone: CGFloat = 80

    private func edgeDepth(_ p: CGPoint, _ h: CGFloat) -> CGFloat {
        guard h > 0 else { return 0 }
        if p.y > h - zone { return p.y - (h - zone) }
        if p.y < zone { return p.y - zone }
        return 0
    }

    func update(location: CGPoint, height: CGFloat, proxy: ScrollProxy, onTick: @escaping () -> Void, scrollStep: ((CGFloat) -> Void)? = nil) {
        self.location = location
        self.height = height
        self.proxy = proxy
        self.onTick = onTick
        self.scrollStep = scrollStep
        if edgeDepth(location, height) == 0 {
            stop()
            return
        }
        guard task == nil else { return }
        task = Task { [weak self] in
            var tick = 0
            while !Task.isCancelled {
                guard let self else { return }
                let depth = self.edgeDepth(self.location, self.height)
                if depth == 0 { break }
                let t = min(1, abs(depth) / self.zone)
                let speed = 900 * t * t
                let dir: CGFloat = depth > 0 ? 1 : -1
                if let step = self.scrollStep {
                    tick += 1
                    if tick % 6 == 0 { step(dir) }
                } else {
                    self.proxy?.scrollBy(dir * speed / 60)
                }
                self.onTick?()
                try? await Task.sleep(nanoseconds: 16_000_000)
            }
            self?.task = nil
        }
    }

    func stop() {
        task?.cancel()
        task = nil
    }
}

/// Merged selection toolbar cluster in ONE toolbar item so neighbouring
/// buttons never get collapsed: [✕ exit][选择/全选]. The ✕ slot is always
/// reserved (invisible when inactive) so 选择/全选 never shifts position.
/// Initial "选择" has no long-press action; in selection mode it becomes
/// "全选" (tap toggles all, long-press offers 反选/全不选).
struct SelectionToolbar: ToolbarContent {
    @Binding var selectionMode: Bool
    @Binding var selection: Set<String>
    let allIDs: () -> [String]

    private var allSelected: Bool {
        let ids = allIDs()
        return !ids.isEmpty && selection.count == ids.count
    }

    var body: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            HStack(spacing: 10) {
                if selectionMode {
                    Button {
                        selectionMode = false
                        selection = []
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.body)
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityLabel("退出选择")
                }

                if selectionMode {
                    Menu {
                        Button {
                            selection = Set(allIDs()).subtracting(selection)
                            UISelectionFeedbackGenerator().selectionChanged()
                        } label: {
                            Label("反选", systemImage: "arrow.triangle.2.circlepath")
                        }
                        Button {
                            selection = []
                        } label: {
                            Label("全不选", systemImage: "xmark.circle")
                        }
                    } label: {
                        Text("全选")
                            .font(.footnote.weight(.semibold))
                    } primaryAction: {
                        selection = allSelected ? [] : Set(allIDs())
                    }
                } else {
                    Button("选择") {
                        selectionMode = true
                    }
                    .font(.footnote.weight(.semibold))
                }
            }
        }
    }
}

enum FileKind {
    static func symbol(for entry: FileEntry) -> String {
        if entry.isDirectory { return "folder.fill" }
        guard let type = UTType(filenameExtension: entry.pathExtension) else { return "doc.fill" }
        if type.conforms(to: .image) { return "photo.fill" }
        if type.conforms(to: .movie) || type.conforms(to: .video) { return "video.fill" }
        if type.conforms(to: .audio) { return "music.note" }
        if type.conforms(to: .pdf) { return "doc.richtext.fill" }
        if type.conforms(to: .spreadsheet) { return "tablecells.fill" }
        if type.conforms(to: .presentation) { return "rectangle.on.rectangle.fill" }
        if type.conforms(to: .archive) { return "archivebox.fill" }
        if type.conforms(to: .plainText) || type.conforms(to: .text) { return "doc.plaintext.fill" }
        if type.conforms(to: .sourceCode) { return "chevron.left.forwardslash.chevron.right" }
        return "doc.fill"
    }

    static func tint(for entry: FileEntry) -> Color {
        if entry.isDirectory { return Theme.accent }
        guard let type = UTType(filenameExtension: entry.pathExtension) else { return .gray }
        if type.conforms(to: .image) { return Color(hex: 0x9B51E0) }
        if type.conforms(to: .movie) || type.conforms(to: .video) { return Color(hex: 0xD6336C) }
        if type.conforms(to: .audio) { return Theme.indigo }
        if type.conforms(to: .pdf) { return Color(hex: 0xD63A3A) }
        if type.conforms(to: .spreadsheet) { return Theme.green }
        if type.conforms(to: .presentation) { return Color(hex: 0xE07A1F) }
        if type.conforms(to: .archive) { return Theme.brown }
        if type.conforms(to: .plainText) || type.conforms(to: .text) { return Color(hex: 0x5B6B7F) }
        if type.conforms(to: .sourceCode) { return Theme.teal }
        return Color(hex: 0x6B7684)
    }

    static func description(for entry: FileEntry) -> String {
        if entry.isDirectory { return "文件夹" }
        let ext = entry.pathExtension
        guard !ext.isEmpty, let type = UTType(filenameExtension: ext), let description = type.localizedDescription else {
            return ext.isEmpty ? "文件" : "\(ext.uppercased()) 文件"
        }
        return description
    }
}

struct FileIcon: View {
    let entry: FileEntry
    var size: CGFloat = 40

    var body: some View {
        Image(systemName: FileKind.symbol(for: entry))
            .font(.system(size: size * 0.62, weight: .regular))
            .foregroundStyle(FileKind.tint(for: entry).gradient)
            .frame(width: size + 4, height: size)
    }
}

struct BusyOverlay: View {
    let isVisible: Bool
    let text: String

    var body: some View {
        ZStack {
            if isVisible {
                Color.black.opacity(0.06)
                    .ignoresSafeArea()
                    .transition(.opacity)
                VStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.large)
                    if !text.isEmpty {
                        Text(text)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 20)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .transition(.scale(scale: 0.96).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.16), value: isVisible)
        .allowsHitTesting(isVisible)
    }
}

struct AccountScopeMenu: View {
    @EnvironmentObject private var model: AppModel

    var showsLabel: Bool = false
    @State private var hashes: [String] = []

    var body: some View {
        Menu {
            Button {
                model.setAccountScope(nil)
            } label: {
                Label("全部账户", systemImage: model.accountScope == nil ? "checkmark" : "person.2")
            }

            if !hashes.isEmpty {
                Divider()
                ForEach(hashes, id: \.self) { hash in
                    Button {
                        model.setAccountScope(hash)
                    } label: {
                        Label(
                            AppModel.accountShortName(hash),
                            systemImage: model.accountScope == hash ? "checkmark" : "person.crop.circle"
                        )
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: model.accountScope == nil ? "person.crop.circle" : "line.3.horizontal.decrease.circle.fill")
                if showsLabel {
                    Text(model.accountScope == nil ? "来源" : AppModel.accountShortName(model.accountScope ?? ""))
                        .font(.footnote.weight(.semibold))
                }
            }
        }
        .accessibilityLabel("账户：\(model.accountScopeLabel)")
        .task(id: model.isResolved) {
            hashes = await model.accountHashes()
            model.validateAccountScope(against: hashes)
        }
    }
}

/// Liquid-glass capsule bar with an accent tint (iOS 26+); material fallback.
struct GlassCapsule: ViewModifier {
    var tint: Color = Theme.accent

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.glassEffect(.regular.tint(tint).interactive(), in: Capsule())
        } else {
            content
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().fill(tint.opacity(0.35)))
        }
    }
}

extension View {
    func glassCapsule(tint: Color = Theme.accent) -> some View {
        modifier(GlassCapsule(tint: tint))
    }
}

struct EmptyHint: View {
    let symbol: String
    let title: String
    var message: String = ""

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(.tertiary)
            Text(title)
                .font(.headline)
                .foregroundStyle(.secondary)
            if !message.isEmpty {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 32)
        .padding(.vertical, 40)
    }
}
