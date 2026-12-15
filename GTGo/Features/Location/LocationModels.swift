import CoreLocation
import Foundation

struct Coordinate: Codable, Equatable, Hashable, Sendable {
    let latitude: Double
    let longitude: Double

    var isValid: Bool {
        latitude.isFinite && longitude.isFinite &&
        (-90...90).contains(latitude) && (-180...180).contains(longitude)
    }

    var label: String { String(format: "%.5f, %.5f", latitude, longitude) }

    var mapCoordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    static let beijing = Coordinate(latitude: 39.90919, longitude: 116.39746)
    static let guangzhouRailway = Coordinate(latitude: 23.12435, longitude: 113.30047)

    static func parse(_ text: String) -> Coordinate? {
        let parts = text.split(whereSeparator: { $0 == "," || $0 == "，" || $0 == " " })
            .map(String.init)
            .filter { !$0.isEmpty }
        guard parts.count == 2, let latitude = Double(parts[0]), let longitude = Double(parts[1]) else { return nil }
        let coordinate = Coordinate(latitude: latitude, longitude: longitude)
        return coordinate.isValid ? coordinate : nil
    }
}

extension Coordinate {
    static func observedLocation(_ location: CLLocation, now: Date = Date()) -> Coordinate? {
        let coordinate = Coordinate(latitude: location.coordinate.latitude,
                                    longitude: location.coordinate.longitude)
        guard coordinate.isValid, location.horizontalAccuracy.isFinite,
              location.horizontalAccuracy >= 0,
              abs(location.timestamp.timeIntervalSince(now)) <= 30 else { return nil }
        return coordinate
    }
}

struct Place: Codable, Identifiable, Equatable, Sendable {
    var id = UUID()
    var name: String
    let coordinate: Coordinate
    var createdAt = Date()
}

enum LocationCommand: Equatable, Sendable {
    case set(Coordinate)
    case clear

    var coordinate: Coordinate? {
        if case .set(let coordinate) = self { return coordinate }
        return nil
    }
}

enum FakeLocationError: String, LocalizedError, Sendable {
    case invalidCoordinate
    case busy
    case pairingMissing
    case pairingInvalid
    case pairingFailed
    case pairingCancelled
    case pairingSaveFailed
    case importFailed
    case wifiRequired
    case tunnelUnavailable
    case dvtConnectionFailed
    case developerImageUnavailable
    case locationSimulationFailed
    case clearSimulationFailed
    case storageFailed

    var errorDescription: String? {
        switch self {
        case .invalidCoordinate:
            return "坐标无效，请检查纬度和经度。"
        case .busy:
            return "正在处理，请稍后再试。"
        case .pairingMissing:
            return "尚未完成设备配对。请先在设置中配对或导入配对文件。"
        case .pairingInvalid:
            return "配对文件无效或已过期，请重新配对。"
        case .pairingFailed:
            return "配对没有完成。请确认本地网络权限已开启，然后重试。"
        case .pairingCancelled:
            return "配对已取消。"
        case .pairingSaveFailed:
            return "配对文件保存失败，请解锁设备后重试。"
        case .importFailed:
            return "这不是有效的 RPPairing 配对文件。"
        case .wifiRequired:
            return "本机配对需要连接 Wi-Fi。"
        case .tunnelUnavailable:
            return "无法连接本机开发者服务。配对只接受经回环 VPN 隧道（10.7.0.1:49152）发起；蜂窝下隧道路由被系统覆盖时请改用 Wi-Fi。逐地址失败阶段见下方诊断信息。"
        case .dvtConnectionFailed:
            return "无法连接设备的开发者服务。请确认 Developer Mode 已开启、配对文件有效，并保持回环 VPN 连接。"
        case .developerImageUnavailable:
            return "开发者镜像（DDI）尚未挂载。请用 StikDebug 挂载开发者镜像，或用 Xcode 连接设备一次后重试。"
        case .locationSimulationFailed:
            return "定位指令没有完成，请重试。"
        case .clearSimulationFailed:
            return "恢复真实定位的指令没有完成，请检查回环 VPN 后重试。"
        case .storageFailed:
            return "本地存储读写失败，请检查设备空间。"
        }
    }
}
