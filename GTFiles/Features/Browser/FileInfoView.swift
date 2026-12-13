import SwiftUI
import UIKit

struct FileInfoView: View {
    @Environment(\.dismiss) private var dismiss

    let info: FileInfo
    @State private var copiedTitle: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    infoRow("路径", info.path)
                    infoRow("种类", info.kind)
                    infoRow("大小", info.sizeText)
                    infoRow("创建时间", info.createdText)
                    infoRow("修改时间", info.modifiedText)
                    infoRow("所有者", info.owner)
                    infoRow("权限", info.permissions)
                    infoRow("Inode", info.inode)
                    if let count = info.itemCount {
                        infoRow("文件", count)
                    }
                } footer: {
                    Text("轻点某一行即可拷贝其值。")
                }
            }
            .scrollContentBackground(.hidden)
            .overlay(alignment: .top) {
                if let copiedTitle {
                    Text("已拷贝 \(copiedTitle)")
                        .font(.footnote.weight(.medium))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .gtGlass(cornerRadius: 14)
                        .padding(.top, 8)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .navigationTitle(info.name)
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .background(LiquidBackground())
        }
        .presentationDetents([.large])
    }

    private func infoRow(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.subheadline.weight(.semibold))
            Text(value)
                .font(.system(size: 13, design: .monospaced))
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
        .onTapGesture {
            UIPasteboard.general.string = value
            UISelectionFeedbackGenerator().selectionChanged()
            withAnimation(.easeOut(duration: 0.15)) { copiedTitle = title }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.3) {
                if copiedTitle == title {
                    withAnimation(.easeIn(duration: 0.15)) { copiedTitle = nil }
                }
            }
        }
    }
}
