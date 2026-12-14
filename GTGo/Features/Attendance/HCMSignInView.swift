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

/// Single punch page: user picks 签到 or 外勤; the hidden engine injects the
/// chosen precise coordinates into the real page's geolocation so the site
/// itself resolves and submits that place.
struct HCMPunchView: View {
    @EnvironmentObject private var session: HCMSession
    @StateObject private var location = SignLocation()
    @State private var addressText = ""
    @State private var manualAddress = ""
    @State private var places: [HCMModelService.Place] = []
    @State private var nearby: [String] = []
    @State private var searchText = ""
    @State private var chosen: HCMModelService.Place?
    @State private var shift: [String] = []
    @State private var shiftLoaded = false
    @State private var reason = ""
    @State private var busy = false
    @State private var message: String?
    @State private var result: String?

    private var coord: CLLocationCoordinate2D? {
        if let chosen { return CLLocationCoordinate2D(latitude: chosen.lat, longitude: chosen.lng) }
        return location.coordinate
    }

    private var address: String {
        if let chosen { return chosen.name }
        if !manualAddress.trimmingCharacters(in: .whitespaces).isEmpty { return manualAddress }
        return addressText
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
                LabeledContent("坐标", value: coord.map { String(format: "%.5f, %.5f", $0.latitude, $0.longitude) } ?? location.status)
                LabeledContent("地名", value: address.isEmpty ? "解析中…" : address)
                HStack {
                    TextField("搜索地点（如：长沙南站）", text: $searchText)
                        .textInputAutocapitalization(.never)
                    Button("搜索") { Task { await search() } }
                        .font(.footnote)
                }
                if !places.isEmpty {
                    ForEach(places) { place in
                        Button {
                            chosen = place
                            places = []
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(place.name).font(.footnote)
                                Text(place.address).font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                HStack {
                    TextField("手动输入地名（覆盖自动解析）", text: $manualAddress)
                        .textInputAutocapitalization(.never)
                    if !nearby.isEmpty {
                        Menu("选择") {
                            ForEach(nearby, id: \.self) { place in
                                Button(place) { manualAddress = place; chosen = nil }
                            }
                        }
                        .font(.footnote)
                    }
                }
                Button("刷新定位") {
                    chosen = nil
                    location.request()
                    Task { await resolveAddress() }
                }
            }
            Section("外勤事由") {
                TextField("外勤时填写，默认“打卡”", text: $reason, axis: .vertical)
                    .lineLimit(2...4)
            }
            Section {
                Button {
                    Task { await submit(fieldwork: false) }
                } label: {
                    Label("签到", systemImage: "checkmark.circle")
                        .frame(maxWidth: .infinity)
                }
                .disabled(busy || coord == nil)
                Button {
                    Task { await submit(fieldwork: true) }
                } label: {
                    Label("外勤", systemImage: "airplane.departure")
                        .frame(maxWidth: .infinity)
                }
                .disabled(busy || coord == nil)
            } footer: {
                Text(result ?? message ?? "签到走签到接口、外勤走外勤接口，由你选择；所选精准位置会注入真实页面并被提交。")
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
            await resolveAddress()
            if let cal = try? await HCMDOMService.shared.calendar(date: today) {
                shift = (cal["shift"] as? [String]) ?? []
            }
            shiftLoaded = true
        }
        .onChange(of: location.status) { _ in
            if chosen == nil { Task { await resolveAddress() } }
        }
    }

    private var today: String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: Date())
    }

    private func resolveAddress() async {
        guard let c = coord else { return }
        addressText = (try? await HCMModelService.shared.reverseGeocode(latitude: c.latitude, longitude: c.longitude)) ?? ""
        nearby = (try? await HCMModelService.shared.nearbyPlaces(latitude: c.latitude, longitude: c.longitude)) ?? []
    }

    private func search() async {
        let kw = searchText.trimmingCharacters(in: .whitespaces)
        guard !kw.isEmpty else { return }
        busy = true
        places = (try? await HCMModelService.shared.searchPlaces(keyword: kw)) ?? []
        if places.isEmpty { message = "未搜到地点" }
        busy = false
    }

    private func submit(fieldwork: Bool) async {
        guard let c = coord else { return }
        busy = true
        message = nil
        result = nil
        let remark = reason.trimmingCharacters(in: .whitespaces).isEmpty ? "打卡" : reason
        let place = address.isEmpty ? "当前位置" : address
        var info: [String: Any] = [
            "employee_id": session.employeeID,
            "date": today,
            "sign_type": fieldwork ? "fieldwork" : "punchin",
            "latitude": c.latitude,
            "longitude": c.longitude,
            "geo_location": place,
            "address": place,
        ]
        if fieldwork {
            info["remark"] = remark
            info["reason"] = remark
        }
        do {
            _ = try await HCMModelService.shared.signInSubmit(info: info)
            result = (fieldwork ? "外勤" : "签到") + "已提交（API）：" + place
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        } catch {
            do {
                let text = try await HCMDOMService.shared.submitPunch(fieldwork: fieldwork, reason: remark, latitude: c.latitude, longitude: c.longitude)
                result = (fieldwork ? "外勤" : "签到") + "已提交（网页透传）：" + place + (text.isEmpty ? "" : " · " + text)
            } catch {
                message = error.localizedDescription
            }
        }
        busy = false
    }
}
