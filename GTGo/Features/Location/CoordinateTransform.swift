import Foundation

// Apple/AutoNavi/Tencent maps in China use GCJ-02, and CoreLocation applies the
// same shift to simulated locations on output. DVT therefore needs WGS-84 input
// or every consumer sees the offset twice.
enum CoordinateTransform {
    private static let semiMajorAxis = 6378245.0
    private static let eccentricitySquared = 0.00669342162296594323

    static func isInChina(latitude: Double, longitude: Double) -> Bool {
        (72.004...137.8347).contains(longitude) && (0.8293...55.8271).contains(latitude)
    }

    static func wgs84ToGcj02(_ coordinate: Coordinate) -> Coordinate {
        guard isInChina(latitude: coordinate.latitude, longitude: coordinate.longitude) else {
            return coordinate
        }
        let (dLat, dLon) = offset(latitude: coordinate.latitude, longitude: coordinate.longitude)
        return Coordinate(latitude: coordinate.latitude + dLat, longitude: coordinate.longitude + dLon)
    }

    static func gcj02ToWgs84(_ coordinate: Coordinate) -> Coordinate {
        guard isInChina(latitude: coordinate.latitude, longitude: coordinate.longitude) else {
            return coordinate
        }
        var wgs = coordinate
        for _ in 0..<4 {
            let guess = wgs84ToGcj02(wgs)
            wgs = Coordinate(latitude: wgs.latitude + coordinate.latitude - guess.latitude,
                             longitude: wgs.longitude + coordinate.longitude - guess.longitude)
        }
        return wgs
    }

    private static func offset(latitude: Double, longitude: Double) -> (Double, Double) {
        let x = longitude - 105.0
        let y = latitude - 35.0
        var dLat = transformLat(x, y)
        var dLon = transformLon(x, y)
        let radLat = latitude / 180.0 * Double.pi
        var magic = sin(radLat)
        magic = 1 - eccentricitySquared * magic * magic
        let sqrtMagic = sqrt(magic)
        dLat = (dLat * 180.0) / ((semiMajorAxis * (1 - eccentricitySquared)) / (magic * sqrtMagic) * Double.pi)
        dLon = (dLon * 180.0) / (semiMajorAxis / sqrtMagic * cos(radLat) * Double.pi)
        return (dLat, dLon)
    }

    private static func transformLat(_ x: Double, _ y: Double) -> Double {
        var value = -100.0 + 2.0 * x + 3.0 * y + 0.2 * y * y + 0.1 * x * y + 0.2 * sqrt(abs(x))
        value += (20.0 * sin(6.0 * x * Double.pi) + 20.0 * sin(2.0 * x * Double.pi)) * 2.0 / 3.0
        value += (20.0 * sin(y * Double.pi) + 40.0 * sin(y / 3.0 * Double.pi)) * 2.0 / 3.0
        value += (160.0 * sin(y / 12.0 * Double.pi) + 320.0 * sin(y * Double.pi / 30.0)) * 2.0 / 3.0
        return value
    }

    private static func transformLon(_ x: Double, _ y: Double) -> Double {
        var value = 300.0 + x + 2.0 * y + 0.1 * x * x + 0.1 * x * y + 0.1 * sqrt(abs(x))
        value += (20.0 * sin(6.0 * x * Double.pi) + 20.0 * sin(2.0 * x * Double.pi)) * 2.0 / 3.0
        value += (20.0 * sin(x * Double.pi) + 40.0 * sin(x / 3.0 * Double.pi)) * 2.0 / 3.0
        value += (150.0 * sin(x / 12.0 * Double.pi) + 300.0 * sin(x / 30.0 * Double.pi)) * 2.0 / 3.0
        return value
    }
}
