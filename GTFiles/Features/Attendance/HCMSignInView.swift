import SwiftUI
import CoreLocation
import CryptoKit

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

struct HCMSignInView: View {
    let fieldwork: Bool

    @EnvironmentObject private var session: HCMSession
    @StateObject private var location = SignLocation()
    @State private var shiftText = "读取班次…"
    @State private var checkResult: String?
    @State private var busy = false
    @State private var remark = ""

    var body: some View {
        List {
            Section {
                LabeledContent("员工", value: session.accountName)
                LabeledContent("工号", value: session.employeeNumber)
                LabeledContent("日期", value: today)
                LabeledContent("班次", value: shiftText)
            }
            Section("位置") {
                LabeledContent("坐标", value: location.status)
                Button("重新定位") { location.request() }
            }
            if fieldwork {
                Section("外勤说明") {
                    TextField("外勤事由", text: $remark, axis: .vertical)
                        .lineLimit(2...4)
                }
            }
            Section {
                Button {
                    Task { await check() }
                } label: {
                    Label("校验打卡范围", systemImage: "checkmark.shield")
                }
                Button {
                    Task { await submit() }
                } label: {
                    Label(fieldwork ? "提交外勤打卡" : "签到", systemImage: "location.viewfinder")
                }
                .disabled(location.coordinate == nil || busy)
            } footer: {
                Text(checkResult ?? "先校验范围，再提交打卡。提交会写入考勤系统。")
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(fieldwork ? "打卡外勤" : "打卡签到")
        .navigationBarTitleDisplayMode(.inline)
        .disabled(busy)
        .overlay { if busy { ProgressView() } }
        .task {
            location.request()
            await loadShift()
        }
    }

    private var today: String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: Date())
    }

    private func loadShift() async {
        do {
            let value = try await HCMClient.shared.call("time.schedule.get.employee.datetime.shift", [
                "date_time": today, "employee_id": session.employeeID,
            ])
            if let dict = value as? [String: Any], let name = dict["shift_name"] as? String {
                shiftText = name
            } else if let dict = value as? [String: Any], !dict.isEmpty {
                shiftText = dict.keys.sorted().prefix(3).map { "\($0)" }.joined(separator: "/")
            } else {
                shiftText = "今日无班次"
            }
        } catch {
            shiftText = "班次读取失败"
        }
    }

    private func geoParams() -> [String: Any] {
        let lat = location.coordinate?.latitude ?? 0
        let lng = location.coordinate?.longitude ?? 0
        let acc = location.accuracy
        let ts = Int(Date().timeIntervalSince1970 * 1000)
        let raw = "\(lat)\(lng)\(acc)\(ts)hcm cloud"
        let hash = Insecure.MD5.hash(data: Data(raw.utf8)).map { String(format: "%02x", $0) }.joined()
        return ["latitude": lat, "longitude": lng, "accuracy": acc, "timestamp": ts, "hash": hash]
    }

    private func check() async {
        busy = true
        checkResult = nil
        do {
            if fieldwork {
                let value = try await HCMClient.shared.call("attend.signin.geocheck.without.regeo", geoParams())
                checkResult = describe(value) ?? "定位校验通过"
            } else {
                let value = try await HCMClient.shared.call("attend.signin.wificheck", [:])
                checkResult = describe(value) ?? "WiFi 校验通过"
            }
        } catch {
            checkResult = "校验失败：\(error.localizedDescription)"
        }
        busy = false
    }

    private func describe(_ value: Any) -> String? {
        if let dict = value as? [String: Any], !dict.isEmpty {
            if let msg = dict["message"] as? String { return msg }
            if let ok = dict["result"] as? Bool { return ok ? "校验通过" : "校验未通过" }
            return "校验返回 \(dict.count) 个字段"
        }
        return nil
    }

    private func submit() async {
        busy = true
        checkResult = nil
        var info: [String: Any] = [
            "employee_id": session.employeeID,
            "date": today,
        ]
        if let coord = location.coordinate {
            info["latitude"] = coord.latitude
            info["longitude"] = coord.longitude
        }
        if fieldwork { info["remark"] = remark }
        do {
            _ = try await HCMModelService.shared.create(model: "TimeSign", info: info)
            checkResult = "打卡已提交"
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        } catch {
            checkResult = "提交失败：\(error.localizedDescription)"
        }
        busy = false
    }
}
