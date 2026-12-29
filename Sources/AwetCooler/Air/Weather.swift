import AwetCore
import Foundation

enum AirMath {
    /// The plate stays this far above the dew point.
    static let margin = 2.0

    /// nil when the dew point cannot be true.
    static func lowestPlate(dewPointC: Double) -> Double? {
        guard dewPointC.isFinite, (-40...35).contains(dewPointC) else { return nil }
        return min(max(dewPointC + margin, GuardTalk.coldestLimit), 35)
    }

    /// Magnus formula over water with b = 17.62 and c = 243.12 (Sonntag 1990, as in the WMO Guide to Instruments and
    /// Methods of Observation, WMO-No. 8, annex 4.B). Humidity in percent.
    static func dewPoint(celsius: Double, humidity: Double) -> Double {
        let b = 17.62, c = 243.12
        let gamma = log(humidity / 100) + b * celsius / (c + celsius)
        return c * gamma / (b - gamma)
    }

    /// A room with AC is taken as 25 degrees and 65 %.
    static let airConditioned: CoolerAir = {
        let dew = dewPoint(celsius: 25, humidity: 65).rounded()
        return CoolerAir(source: .airConditioned, dewPointC: dew, roomC: 25, lowestPlateC: dew + margin)
    }()
}

/// A place rounded to 0.1 degrees, about 11 km: all the weather service is told.
struct Spot: Codable, Equatable {
    var latTenths: Int
    var lonTenths: Int

    init(latTenths: Int, lonTenths: Int) {
        self.latTenths = latTenths
        self.lonTenths = lonTenths
    }

    init?(latitude: Double, longitude: Double) {
        guard (-90...90).contains(latitude), (-180...180).contains(longitude) else { return nil }
        self.init(latTenths: Int((latitude * 10).rounded()), lonTenths: Int((longitude * 10).rounded()))
    }

    /// More than 0.3 degrees apart.
    func isFar(from other: Spot) -> Bool {
        let east = abs(lonTenths - other.lonTenths)
        return abs(latTenths - other.latTenths) > 3 || min(east, 3600 - east) > 3
    }
}

/// Open-Meteo (https://open-meteo.com, CC BY 4.0).
enum Weather {
    static func request(for spot: Spot) -> URLRequest {
        let latitude = String(format: "%.1f", Double(spot.latTenths) / 10), longitude = String(format: "%.1f", Double(spot.lonTenths) / 10)
        let url = "https://api.open-meteo.com/v1/forecast?latitude=\(latitude)&longitude=\(longitude)"
            + "&current=temperature_2m,relative_humidity_2m,dew_point_2m&timezone=UTC"
        var request = URLRequest(url: URL(string: url)!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        // Set, or the system writes the app's name and the user's languages here.
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("en", forHTTPHeaderField: "Accept-Language")
        return request
    }

    static var configuration: URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = 10
        configuration.timeoutIntervalForResource = 10
        return configuration
    }

    private struct Answer: Decodable {
        struct Current: Decodable {
            var time: String
            var dew_point_2m: Double
        }
        var current: Current
    }

    static func parse(_ data: Data) -> (date: Date, dewPointC: Double)? {
        guard let current = (try? JSONDecoder().decode(Answer.self, from: data))?.current,
            // The answer's time is UTC, without seconds or a zone.
            let date = ISO8601DateFormatter().date(from: current.time + ":00Z") else { return nil }
        return (date, current.dew_point_2m)
    }
}
