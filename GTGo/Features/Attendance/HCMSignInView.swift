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

/// Single punch page: 签到 and 外勤 buttons each drive their own real
/// interface on the site's vue punch page (hidden engine, no visible WebView).
struct HCMPunchView: View {
    @EnvironmentObject private var session: HCMSession
    @StateObject private var location = SignLocation()
    @State private var punch = HCMDOMService.PunchState()
    @State private var addressText = ""
    @State private var manualAddress = ""
    @State private var places: [String] = []
    @State private var shift: [String] = []
    @State private var shiftLoaded = false
    @State private var reason = ""
    @State private var busy = false
    @State private var message: String?
    @State private var result: String?

    private var address: String {
        if !manualAddress.trimmingCharacters(in: .whitespaces).isEmpty { return manualAddress }
        return addressText.isEmpty ? punch.address : addressText
    }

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
                LabeledContent("地名", value: address.isEmpty ? "解析中…" : address)
                HStack {
                    TextField("手动输入地名（覆盖自动解析）", text: $manualAddress)
                        .textInputAutocapitalization(.never)
                    if !places.isEmpty {
                        Menu("选择") {
                            ForEach(places, id: \.self) { place in
                                Button(place) { manualAddress = place }
                            }
                        }
                        .font(.footnote)
                    }
                }
                if !punch.banner.isEmpty {
                    Text(punch.banner)
                        .font(.footnote)
                        .foregroundStyle(Theme.amber)
                }
                Button("刷新定位与范围") { Task { await reload() } }
            }
            Section("外勤事由") {
                TextField("外勤时必填", text: $reason, axis: .vertical)
                    .lineLimit(2...4)
            }
            Section {
                Button {
                    Task { await submit(fieldwork: false) }
                } label: {
                    Label("签到", systemImage: "checkmark.circle")
                        .frame(maxWidth: .infinity)
                }
                .disabled(busy || !punch.canSubmit)
                Button {
                    Task { await submit(fieldwork: true) }
                } label: {
                    Label("外勤", systemImage: "airplane.departure")
                        .frame(maxWidth: .infinity)
                }
                .disabled(busy || address.isEmpty || reason.trimmingCharacters(in: .whitespaces).isEmpty)
            } footer: {
                Text(result ?? message ?? "签到需在有效打卡范围内；范围外请填事由后走外勤。两者分别调用站点真实签到/外勤接口。")
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("打卡")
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
            places = (try? await HCMModelService.shared.nearbyPlaces(latitude: coord.latitude, longitude: coord.longitude)) ?? []
        }
        punch = (try? await HCMDOMService.shared.punchState(fieldwork: false)) ?? HCMDOMService.PunchState()
        if let cal = try? await HCMDOMService.shared.calendar(date: today) {
            shift = (cal["shift"] as? [String]) ?? []
        }
        shiftLoaded = true
        busy = false
    }

    private func submit(fieldwork: Bool) async {
        busy = true
        message = nil
        result = nil
        do {
            let text = try await HCMDOMService.shared.submitPunch(fieldwork: fieldwork, reason: reason)
            result = (fieldwork ? "外勤：" : "签到：") + (text.isEmpty ? "已提交" : text)
            punch = (try? await HCMDOMService.shared.punchState(fieldwork: fieldwork)) ?? punch
        } catch {
            message = error.localizedDescription
        }
        busy = false
    }
}
