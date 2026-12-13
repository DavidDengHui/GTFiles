import SwiftUI
import UniformTypeIdentifiers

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
            Image(systemName: model.accountScope == nil ? "person.crop.circle" : "line.3.horizontal.decrease.circle.fill")
        }
        .accessibilityLabel("账户：\(model.accountScopeLabel)")
        .task(id: model.isResolved) {
            hashes = await model.accountHashes()
            model.validateAccountScope(against: hashes)
        }
    }
}

struct GTPressButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.92 : 1)
            .animation(.spring(response: 0.3, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

/// A list row with tap + long-press actions. While pressed the whole row
/// lifts as a floating card (shadow + slight scale-up), matching the native
/// context-menu lift, instead of shrinking the text.
struct PressableRow<Label: View>: View {
    let onTap: () -> Void
    var onLongPress: (() -> Void)? = nil
    @ViewBuilder let label: () -> Label

    @State private var pressed = false

    var body: some View {
        label()
            .contentShape(Rectangle())
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color(.secondarySystemGroupedBackground))
                    .shadow(color: .black.opacity(pressed ? 0.16 : 0), radius: pressed ? 10 : 0, y: pressed ? 5 : 0)
                    .opacity(pressed ? 1 : 0)
            )
            .scaleEffect(pressed ? 1.02 : 1)
            .animation(.spring(response: 0.3, dampingFraction: 0.7), value: pressed)
            .onTapGesture { onTap() }
            .onLongPressGesture(minimumDuration: 0.45, maximumDistance: 40, pressing: { pressed = $0 }, perform: { onLongPress?() })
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
