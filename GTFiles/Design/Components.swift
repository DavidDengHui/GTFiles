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

struct TintedIcon: View {
    let systemName: String
    let tint: Color
    var size: CGFloat = 44

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: size * 0.42, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(Circle().fill(Theme.gradient(for: tint)))
            .overlay(Circle().strokeBorder(Color.white.opacity(0.35), lineWidth: 0.8))
            .shadow(color: tint.opacity(0.35), radius: 9, x: 0, y: 4)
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
                VStack(spacing: 12) {
                    ProgressView()
                        .controlSize(.large)
                    Text(text)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(.horizontal, 28)
                .padding(.vertical, 22)
                .gtGlass(cornerRadius: 22)
                .transition(.scale(scale: 0.94).combined(with: .opacity))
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
            Label(model.accountScopeLabel, systemImage: "line.3.horizontal.decrease.circle")
                .font(.footnote.weight(.semibold))
        }
        .task(id: model.isResolved) {
            hashes = await model.accountHashes()
            model.validateAccountScope(against: hashes)
        }
    }
}

struct EmptyHint: View {
    let symbol: String
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(Theme.accent.opacity(0.55))
            Text(title)
                .font(.headline)
            Text(message)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 32)
        .padding(.vertical, 40)
    }
}
