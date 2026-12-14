import SwiftUI

struct HCMWorkflowView: View {
    @State private var rows: [[String: Any]] = []
    @State private var isLoading = true
    @State private var error: String?

    var body: some View {
        Group {
            if isLoading {
                ProgressView("正在读取…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let error {
                ScrollView {
                    EmptyHint(symbol: "exclamationmark.triangle", title: "读取失败", message: error)
                    Button("重试") { Task { await load() } }.font(.footnote)
                }
            } else if rows.isEmpty {
                ScrollView { EmptyHint(symbol: "tray", title: "暂无申请") }
                    .refreshable { await load() }
            } else {
                List(rows.indices, id: \.self) { index in
                    let row = rows[index]
                    VStack(alignment: .leading, spacing: 3) {
                        Text(text(row["title"] ?? row["name"] ?? row["caption"]))
                            .font(.body)
                        Text(text(row["state_name"] ?? row["state"] ?? row["create_time"]))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .listStyle(.insetGrouped)
                .refreshable { await load() }
            }
        }
        .navigationTitle("我的申请")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private func text(_ value: Any?) -> String {
        if let s = value as? String { return s }
        if let n = value as? NSNumber { return n.stringValue }
        return "—"
    }

    private func load() async {
        isLoading = true
        error = nil
        do {
            let value = try await HCMClient.shared.call("workflow.get.wf.all.v3", [:])
            if let dict = value as? [String: Any] {
                rows = (dict["list"] as? [[String: Any]]) ?? (dict["rows"] as? [[String: Any]]) ?? []
            } else if let array = value as? [[String: Any]] {
                rows = array
            }
        } catch {
            self.error = error.localizedDescription
        }
        isLoading = false
    }
}

struct HCMMessageView: View {
    @State private var rows: [[String: Any]] = []
    @State private var isLoading = true
    @State private var error: String?

    var body: some View {
        Group {
            if isLoading {
                ProgressView("正在读取…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let error {
                ScrollView {
                    EmptyHint(symbol: "exclamationmark.triangle", title: "读取失败", message: error)
                    Button("重试") { Task { await load() } }.font(.footnote)
                }
            } else if rows.isEmpty {
                ScrollView { EmptyHint(symbol: "bell.slash", title: "暂无消息") }
                    .refreshable { await load() }
            } else {
                List(rows.indices, id: \.self) { index in
                    let row = rows[index]
                    VStack(alignment: .leading, spacing: 3) {
                        Text(text(row["title"] ?? row["content"]))
                            .font(.body)
                            .lineLimit(2)
                        Text(text(row["create_time"] ?? row["send_time"]))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .listStyle(.insetGrouped)
                .refreshable { await load() }
            }
        }
        .navigationTitle("消息")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private func text(_ value: Any?) -> String {
        if let s = value as? String { return s }
        if let n = value as? NSNumber { return n.stringValue }
        return "—"
    }

    private func load() async {
        isLoading = true
        error = nil
        do {
            let value = try await HCMClient.shared.call("collect.activity.get.message.by.emp", [:])
            if let dict = value as? [String: Any] {
                rows = (dict["list"] as? [[String: Any]]) ?? (dict["rows"] as? [[String: Any]]) ?? []
            } else if let array = value as? [[String: Any]] {
                rows = array
            }
        } catch {
            self.error = error.localizedDescription
        }
        isLoading = false
    }
}
