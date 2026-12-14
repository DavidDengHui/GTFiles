import SwiftUI

/// Meta-driven native creation form for a HCM model.
struct HCMModelFormView: View {
    let model: String
    let fields: [HCMField]
    var onSaved: () -> Void = {}

    @Environment(\.dismiss) private var dismiss
    @State private var values: [String: String] = [:]
    @State private var busy = false
    @State private var message: String?

    private var editable: [HCMField] {
        fields.filter { !["id", "id_", "company_id"].contains($0.key) && $0.type != "object" }
    }

    var body: some View {
        NavigationStack {
            Form {
                ForEach(editable.prefix(24)) { field in
                    fieldRow(field)
                }
                if let message {
                    Section {
                        Text(message)
                            .font(.footnote)
                            .foregroundStyle(Theme.red)
                    }
                }
            }
            .navigationTitle("新增")
            .navigationBarTitleDisplayMode(.inline)
            .disabled(busy)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { Task { await save() } }
                        .disabled(busy)
                }
            }
            .overlay { if busy { ProgressView() } }
        }
    }

    private func fieldRow(_ field: HCMField) -> some View {
        let binding = Binding(
            get: { values[field.key] ?? "" },
            set: { values[field.key] = $0 }
        )
        return Group {
            switch field.type {
            case "integer", "float", "double":
                TextField(field.label, text: binding)
                    .keyboardType(.numberPad)
            case "boolean":
                Toggle(field.label, isOn: Binding(
                    get: { values[field.key] == "true" },
                    set: { values[field.key] = $0 ? "true" : "false" }
                ))
            case "datetime", "date":
                TextField(field.label + "（yyyy-MM-dd）", text: binding)
                    .textInputAutocapitalization(.never)
            default:
                TextField(field.label, text: binding, axis: .vertical)
                    .lineLimit(1...3)
            }
        }
    }

    private func save() async {
        busy = true
        message = nil
        var info: [String: Any] = [:]
        for field in editable {
            let raw = (values[field.key] ?? "").trimmingCharacters(in: .whitespaces)
            if raw.isEmpty {
                if field.required {
                    message = "请填写「\(field.label)」"
                    busy = false
                    return
                }
                continue
            }
            switch field.type {
            case "integer": info[field.key] = Int(raw) ?? raw
            case "float", "double": info[field.key] = Double(raw) ?? raw
            case "boolean": info[field.key] = (raw == "true")
            default: info[field.key] = raw
            }
        }
        do {
            _ = try await HCMModelService.shared.create(model: model, info: info)
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            onSaved()
            dismiss()
        } catch {
            message = error.localizedDescription
        }
        busy = false
    }
}
