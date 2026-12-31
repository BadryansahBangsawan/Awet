import AwetCore
import Foundation
import Network
import Testing
@testable import AwetCooler

struct AirMathTests {
    @Test func lowestPlateIsDewPointPlusTwo() {
        #expect(AirMath.lowestPlate(dewPointC: 18) == 20)
        #expect(AirMath.lowestPlate(dewPointC: 24.5) == 26.5)
    }

    @Test func lowestPlateStaysBetweenTenAndThirtyFive() {
        #expect(AirMath.lowestPlate(dewPointC: -40) == 10)
        #expect(AirMath.lowestPlate(dewPointC: 2) == 10)
        #expect(AirMath.lowestPlate(dewPointC: 34) == 35)
        #expect(AirMath.lowestPlate(dewPointC: 35) == 35)
    }

    @Test(arguments: [Double.nan, .infinity, -.infinity, -40.1, 35.1])
    func impossibleDewPointIsUnknown(dew: Double) {
        #expect(AirMath.lowestPlate(dewPointC: dew) == nil)
    }

    /// Dew point table of the DAfStb guideline "Schutz und Instandsetzung von Betonbauteilen", annex D, row 20 degrees:
    /// https://www.umwelt-online.de/recht/bau/din/dafstb3c.htm
    @Test(arguments: [(50.0, 9.30), (65.0, 13.22), (80.0, 16.46)])
    func magnusMatchesThePublishedTable(humidity: Double, dew: Double) {
        #expect(abs(AirMath.dewPoint(celsius: 20, humidity: humidity) - dew) < 0.1)
    }

    @Test func airConditionedRoomIsEighteenAndTwenty() {
        #expect(AirMath.airConditioned == CoolerAir(source: .airConditioned, dewPointC: 18, roomC: 25, lowestPlateC: 20))
    }
}

struct WeatherTests {
    @Test func coordinatesAreRoundedToOneDecimal() {
        #expect(Spot(latitude: -6.2449, longitude: 106.8501) == Spot(latTenths: -62, lonTenths: 1069))
        #expect(Spot(latitude: -0.04, longitude: 0.04) == Spot(latTenths: 0, lonTenths: 0))
        #expect(Spot(latitude: .nan, longitude: 1) == nil)
        #expect(Spot(latitude: 91, longitude: 1) == nil)
        #expect(Spot(latitude: 1, longitude: 181) == nil)
    }

    @Test func requestCarriesTheRoundedSpotAndNothingElse() throws {
        let request = Weather.request(for: try #require(Spot(latitude: -6.175392, longitude: 106.827153)))
        #expect(request.url?.absoluteString
            == "https://api.open-meteo.com/v1/forecast?latitude=-6.2&longitude=106.8&current=temperature_2m,relative_humidity_2m,dew_point_2m&timezone=UTC")
        #expect(request.allHTTPHeaderFields == ["User-Agent": "Mozilla/5.0", "Accept": "application/json", "Accept-Language": "en"])
        #expect(request.httpBody == nil)
        #expect(request.timeoutInterval == 10)
    }

    @Test func sessionKeepsNothing() {
        let configuration = Weather.configuration
        #expect(configuration.httpCookieStorage == nil)
        #expect(!configuration.httpShouldSetCookies)
        #expect(configuration.urlCache == nil)
        #expect(configuration.urlCredentialStorage == nil)
        #expect(configuration.timeoutIntervalForRequest == 10)
        #expect(configuration.timeoutIntervalForResource == 10)
    }

    /// What really leaves the Mac, caught by a listener on this Mac.
    @Test(.timeLimit(.minutes(1))) func nothingElseGoesOverTheWire() async throws {
        var request = Weather.request(for: Spot(latTenths: -62, lonTenths: 1068))
        let listener = try NWListener(using: .tcp, on: .any)
        let (heads, head) = AsyncStream<String>.makeStream()
        listener.newConnectionHandler = { connection in
            connection.start(queue: .global())
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, _, _ in
                head.yield(String(decoding: data ?? Data(), as: UTF8.self))
                connection.send(content: Data("HTTP/1.1 204 No Content\r\nSet-Cookie: a=1\r\n\r\n".utf8), completion: .idempotent)
            }
        }
        let (ports, port) = AsyncStream<UInt16>.makeStream()
        listener.stateUpdateHandler = { if case .ready = $0 { port.yield(listener.port?.rawValue ?? 0) } }
        listener.start(queue: .global())
        defer { listener.cancel() }
        let number = try #require(await ports.first { _ in true })
        request.url = URL(string: "http://127.0.0.1:\(number)/v1/forecast?\(request.url?.query ?? "")")
        let session = URLSession(configuration: Weather.configuration)
        _ = try await session.data(for: request)
        let sent = try #require(await heads.first { _ in true })
        let names = Set(sent.split(separator: "\r\n").dropFirst().compactMap { $0.split(separator: ":").first.map { $0.lowercased() } })
        #expect(names == ["host", "user-agent", "accept", "accept-language", "accept-encoding", "connection"])
        #expect(sent.contains("User-Agent: Mozilla/5.0\r\n"))
        #expect(!sent.lowercased().contains("awet"))
    }

    @Test func answerIsReadWithItsTimeInUTC() throws {
        let json = #"{"utc_offset_seconds":0,"current":{"time":"2026-12-29T12:00","interval":900,"temperature_2m":29.0,"relative_humidity_2m":79,"dew_point_2m":25.0}}"#
        let answer = try #require(Weather.parse(Data(json.utf8)))
        #expect(answer.dewPointC == 25)
        #expect(answer.date == Date(timeIntervalSince1970: 1_798_545_600))
    }

    @Test(arguments: ["", "{}", "<html>", #"{"current":{"time":"yesterday","dew_point_2m":25}}"#, #"{"current":{"time":"2026-12-29T12:00","dew_point_2m":null}}"#])
    func brokenAnswerIsNothing(text: String) {
        #expect(Weather.parse(Data(text.utf8)) == nil)
    }
}
