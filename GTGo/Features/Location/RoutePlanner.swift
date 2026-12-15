import CoreLocation
import Foundation
import MapKit

enum RoutePlanner {
    static func plan(points: [Coordinate], mode: TravelMode) async throws -> PlannedRoute {
        guard points.count >= 2 else { throw RoutePlannerError.notEnoughPoints }

        var merged: [Coordinate] = []
        var cumulative: [Double] = []
        var expectedTime: TimeInterval = 0

        for index in 0..<(points.count - 1) {
            let route = try await directions(from: points[index], to: points[index + 1], mode: mode)
            var leg = route.polyline.coordinateList
            if let last = merged.last, let first = leg.first, first == last {
                leg.removeFirst()
            }
            guard !leg.isEmpty else {
                expectedTime += route.expectedTravelTime
                continue
            }
            if merged.isEmpty {
                merged.append(leg[0])
                cumulative.append(0)
                leg.removeFirst()
            }
            var running = cumulative.last ?? 0
            for point in leg {
                guard let previous = merged.last else { break }
                running += Self.distance(previous, point)
                merged.append(point)
                cumulative.append(running)
            }
            expectedTime += route.expectedTravelTime
        }

        guard merged.count >= 2, let total = cumulative.last, total > 1 else {
            throw RoutePlannerError.noRoute
        }
        return PlannedRoute(mode: mode,
                            points: merged,
                            cumulative: cumulative,
                            expectedTravelTime: expectedTime)
    }

    private static func directions(from: Coordinate, to: Coordinate,
                                   mode: TravelMode) async throws -> MKRoute {
        if let route = try? await quickest(from: from, to: to, mode: mode) {
            return route
        }
        // Apple exposes no cycling directions; when the walking network has no
        // answer, cycling falls back to the road network.
        if mode == .cycling, let route = try? await quickest(from: from, to: to, mode: .driving) {
            return route
        }
        throw RoutePlannerError.directionsUnavailable
    }

    private static func quickest(from: Coordinate, to: Coordinate, mode: TravelMode) async throws -> MKRoute {
        let request = MKDirections.Request()
        request.source = mapItem(from)
        request.destination = mapItem(to)
        request.transportType = mode.transportType
        request.requestsAlternateRoutes = false
        let response = try await MKDirections(request: request).calculate()
        guard let route = response.routes.min(by: { $0.expectedTravelTime < $1.expectedTravelTime }) else {
            throw RoutePlannerError.noRoute
        }
        return route
    }

    private static func mapItem(_ coordinate: Coordinate) -> MKMapItem {
        MKMapItem(placemark: MKPlacemark(coordinate: coordinate.mapCoordinate))
    }

    private static func distance(_ a: Coordinate, _ b: Coordinate) -> Double {
        CLLocation(latitude: a.latitude, longitude: a.longitude)
            .distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude))
    }
}

extension MKPolyline {
    var coordinateList: [Coordinate] {
        var coordinates = [CLLocationCoordinate2D](repeating: CLLocationCoordinate2D(),
                                                   count: pointCount)
        getCoordinates(&coordinates, range: NSRange(location: 0, length: pointCount))
        return coordinates.map { Coordinate(latitude: $0.latitude, longitude: $0.longitude) }
    }
}