import SwiftUI
import CoreLocation

@MainActor
final class SignLocation: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var coordinate: CLLocationCoordinate2D?
    @Published var accuracy: Double = 0
    @Published var status = "未定位"
    private let manager = CLLocationManager()

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
    }

    func request() {
        guard Bundle.main.object(forInfoDictionaryKey: "NSLocationWhenInUseUsageDescription") != nil else {
            status = "当前安装环境缺少定位授权声明"
            return
        }
        status = "定位中…"
        manager.requestWhenInUseAuthorization()
        manager.startUpdatingLocation()
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let loc = locations.last else { return }
        Task { @MainActor in
            self.coordinate = loc.coordinate
            self.accuracy = loc.horizontalAccuracy
            self.status = String(format: "%.5f, %.5f (±%.0fm)", loc.coordinate.latitude, loc.coordinate.longitude, loc.horizontalAccuracy)
            manager.stopUpdatingLocation()
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in self.status = "定位失败：\(error.localizedDescription)" }
    }
}

/// Sign-in / fieldwork driven by the real punch page in the hidden engine,
/// so address, range check and submit behave exactly like the web client.
struct HCMSignInView: View {
    let fieldwork: Bool

    @EnvironmentObject private var session: HCMSession
    @StateObject private var location = SignLocation()
    @State private var punch = HCMDOMService.PunchState()
    @State private var addressText = ""
    @State private var shift: [String] = []
    @State private var shiftLoaded = false
    @State private var reason = ""
    @State private var busy = false
    @State private var message: String?
    @State private var result: String?

    var body: some View {
        List {
            Section {
                LabeledContent("员工", value: session.accountName)
                LabeledContent("工号", value: session.employeeNumber)
                LabeledContent("日期", value: today)
                LabeledContent("班次", value: shift.first ?? (shiftLoaded ? "今日无排班" : "读取中…"))
                if shift.count > 1 {
                    LabeledContent("班次时间", value: shift[1])
                }
            }
            Section("位置") {
                LabeledContent("坐标", value: location.status)
                LabeledContent("地名", value: addressText.isEmpty ? (punch.address.isEmpty ? "解析中…" : punch.address) : addressText)
                if !punch.banner.isEmpty {
                    Text(punch.banner)
                        .font(.footnote)
                        .foregroundStyle(Theme.amber)
                }
                Button("刷新定位与范围") { Task { await reload() } }
            }
            if fieldwork {
                Section("外勤说明") {
                    TextField("外勤事由", text: $reason, axis: .vertical)
                        .lineLimit(2...4)
                }
            }
            Section {
                Button {
                    Task { await submit() }
                } label: {
                    Label(fieldwork ? "提交外勤打卡" : "签到", systemImage: "location.viewfinder")
                }
                .disabled(busy || !punch.canSubmit)
                if !punch.canSubmit {
                    Text("范围外或定位未完成时不可直接签到，请走外勤或刷新定位。")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            } footer: {
                Text(result ?? message ?? "打卡与网页端同源：地址、范围校验、提交均走真实签到页。")
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(fieldwork ? "打卡外勤" : "打卡签到")
        .navigationBarTitleDisplayMode(.inline)
        .disabled(busy)
        .overlay { if busy { ProgressView() } }
        .task {
            location.request()
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            await reload()
        }
        .onChange(of: location.status) { _ in
            if addressText.isEmpty, let coord = location.coordinate {
                Task {
                    addressText = (try? await HCMModelService.shared.reverseGeocode(latitude: coord.latitude, longitude: coord.longitude)) ?? ""
                }
            }
        }
    }

    private var today: String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: Date())
    }

    private func reload() async {
        busy = true
        message = nil
        if let coord = location.coordinate {
            addressText = (try? await HCMModelService.shared.reverseGeocode(latitude: coord.latitude, longitude: coord.longitude)) ?? ""
        }
        punch = (try? await HCMDOMService.shared.punchState(fieldwork: fieldwork)) ?? HCMDOMService.PunchState()
        if let cal = try? await HCMDOMService.shared.calendar(date: today) {
            shift = (cal["shift"] as? [String]) ?? []
        }
        shiftLoaded = true
        busy = false
    }

    private func submit() async {
        busy = true
        message = nil
        result = nil
        do {
            let text = try await HCMDOMService.shared.submitPunch(fieldwork: fieldwork, reason: reason)
            result = text.isEmpty ? "已提交" : text
            punch = (try? await HCMDOMService.shared.punchState(fieldwork: fieldwork)) ?? punch
        } catch {
            message = error.localizedDescription
        }
        busy = false
    }
}
