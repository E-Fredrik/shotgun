import Foundation
import Testing
@testable import Shotgun

private func answer(codes: String = "[95,3,61,95]", rain: String = "[90,10,70,90]", warm: String = "30.5") -> Data {
    Data("""
    {"current":{"time":0,"temperature_2m":\(warm),"weather_code":2,"is_day":1},"hourly":{"time":[36000,39600,43200,46800],"temperature_2m":[1,29.6,31.2,2],"weather_code":\(codes),"is_day":[1,1,0,1],"precipitation_probability":\(rain)}}
    """.utf8)
}
private func at(_ minutes: Double) -> Date { Date(timeIntervalSince1970: 36000 + minutes * 60) }

/// 36000 is ten o'clock. The value of an hour tells about the hour before it.
@Test func `the coming hour is the worst of the hours it touches, and no other`() throws {
    let early = try #require(Weather.read(answer(), at: at(20)))
    #expect(early == Weather(now: .init(degrees: 31, code: 2, day: true), next: .init(degrees: 30, code: 61, day: true), rain: 70))
    #expect(try #require(Weather.read(answer(), at: at(40))).next == .init(degrees: 31, code: 61, day: false))
    #expect(try #require(Weather.read(answer(), at: at(0))).next == .init(degrees: 30, code: 3, day: true), "on the full hour only the next one")
}
@Test func `a missing chance of rain is no zero`() throws { #expect(try #require(Weather.read(answer(rain: "[null,null,null,null]"), at: at(20))).rain == nil) }
@Test func `a broken or old answer gives nothing`() {
    #expect(Weather.read(answer(warm: "null"), at: at(20)) == nil)
    #expect(Weather.read(answer(warm: "1e300"), at: at(20)) == nil)
    #expect(Weather.read(answer(codes: "[]"), at: at(20)) == nil)
    #expect(Weather.read(answer(), at: at(600)) == nil)
    #expect(Weather.read(Data("<html>".utf8), at: at(20)) == nil)
}
@Test func `every code of the list has a picture`() {
    let codes = [0, 1, 2, 3, 45, 48, 51, 53, 55, 56, 57, 61, 63, 65, 66, 67, 71, 73, 75, 77, 80, 81, 82, 85, 86, 95, 96, 97, 99]
    #expect(codes.map { Weather.Sky(degrees: 0, code: $0, day: true).look.name } == ["Clear", "Clear", "Partly cloudy", "Cloudy", "Fog", "Fog"] + Array(repeating: "Drizzle", count: 5) + ["Rain", "Rain", "Heavy rain", "Rain", "Heavy rain", "Snow", "Snow", "Snow", "Snow", "Rain", "Rain", "Heavy rain", "Snow", "Snow"] + Array(repeating: "Thunderstorm", count: 4))
}
