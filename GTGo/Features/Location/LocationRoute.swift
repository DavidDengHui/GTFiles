import CoreLocation
import Foundation
import MapKit

enum TravelMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case walking
    case cycling
    case driving

    var id: String { rawValue }

    var title: String {
        switch self {
        case .walking: return "步行"
        case .cycling: return "骑行"
        case .driving: return "驾车"
        }
    }

    var symbol: String {
        switch self {
        case .walking: return "figure.walk"
        case .cycling: return "bicycle"
        case .driving: return "car.fill"
        }
    }

    // MKDirections has no public cycling profile, so cycling is planned on the
    // walking network and simulated at a typical cycling speed.
    var transportType: MKDirectionsTransportType {
        switch self {
        case .walking, .cycling: return .walking
        case .driving: return .automobile
        }
    }

    /// Typical cruise speed in meters per second used as the drift midpoint.
    var baseSpeed: Double {
        switch self {
        case .walking: return 1.35
        case .cycling: return 5.2
        case .driving: return 10.5
        }
    }
}

struct PlannedRoute: Identifiable, Sendable {
    let id = UUID()
    let mode: TravelMode
    let points: [Coordinate]
    let cumulative: [Double]
    let expectedTravelTime: TimeInterval

    var distance: Double { cumulative.last ?? 0 }

    var estimatedDuration: TimeInterval {
        mode.baseSpeed > 0 ? distance / mode.baseSpeed : expectedTravelTime
    }

    func coordinate(at distance: Double) -> Coordinate {
        guard let first = points.first else { return .beijing }
        guard points.count > 1 else { return first }
        let target = min(max(distance, 0), self.distance)
        var low = 0
        var high = points.count - 1
        while low + 1 < high {
            let mid = (low + high) / 2
            if cumulative[mid] <= target { low = mid } else { high = mid }
        }
        let span = cumulative[high] - cumulative[low]
        guard span > 0.001 else { return points[high] }
        let t = (target - cumulative[low]) / span
        let a = points[low]
        let b = points[high]
        return Coordinate(latitude: a.latitude + (b.latitude - a.latitude) * t,
                          longitude: a.longitude + (b.longitude - a.longitude) * t)
    }
}

enum RoutePlannerError: String, LocalizedError, Sendable {
    case notEnoughPoints
    case directionsUnavailable
    case noRoute

    var errorDescription: String? {
        switch self {
        case .notEnoughPoints:
            return "请至少选择起点和终点。"
        case .directionsUnavailable:
            return "无法规划该路线。请确认起终点在可导航区域内，或换一种交通方式重试。"
        case .noRoute:
            return "规划结果无效，请调整起终点后重试。"
        }
    }
}