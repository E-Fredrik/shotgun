import CoreLocation
import SwiftUI

/// The weather around the car now and in the coming hour, from Open-Meteo: free without a key for apps like this one (no ads, no
/// subscription), as long as its name with a link stands next to the numbers.
nonisolated struct Weather: Equatable {
    struct Sky: Equatable { var degrees: Int; var code: Int; var day: Bool }
    var now: Sky
    var next: Sky
    /// Chance of rain in the coming hour, in percent.
    var rain: Int?

    private struct Answer: Decodable {
        struct Now: Decodable { var temperature_2m: Double; var weather_code: Int; var is_day: Int }
        struct Hours: Decodable { var time: [Double]; var temperature_2m: [Double]; var weather_code: [Int]; var is_day: [Int]; var precipitation_probability: [Int?] }
        var current: Now, hourly: Hours
    }

    /// Rain at 15:00 means rain between 14:00 and 15:00. So at 14:20 the coming hour lies in the values of 15:00 and 16:00, and the worse one counts.
    static func read(_ data: Data, at now: Date) -> Weather? {
        guard let all = try? JSONDecoder().decode(Answer.self, from: data) else { return nil }
        let h = all.hourly, start = now.timeIntervalSince1970, count = [h.time.count, h.temperature_2m.count, h.weather_code.count, h.is_day.count, h.precipitation_probability.count].min()!
        let coming = (0..<count).filter { h.time[$0] > start && h.time[$0] - 3600 < start + 3600 }
        // ponytail: a higher code counts as worse. Nearly true, only showers (80) stand above heavy rain (65).
        guard let worst = coming.map({ h.weather_code[$0] }).max(),
              let near = coming.min(by: { abs(h.time[$0] - start - 3600) < abs(h.time[$1] - start - 3600) }),
              let warm = Int(exactly: all.current.temperature_2m.rounded()), let later = Int(exactly: h.temperature_2m[near].rounded()) else { return nil }
        return Weather(now: Sky(degrees: warm, code: all.current.weather_code, day: all.current.is_day == 1),
                       next: Sky(degrees: later, code: worst, day: h.is_day[near] == 1),
                       rain: coming.compactMap { h.precipitation_probability[$0] }.max())
    }
}

extension Weather.Sky {
    /// The codes of the World Meteorological Organization, as Open-Meteo lists them.
    nonisolated var look: (name: String, symbol: String) {
        switch code {
        case 0, 1: ("Clear", day ? "sun.max.fill" : "moon.stars.fill")
        case 2: ("Partly cloudy", day ? "cloud.sun.fill" : "cloud.moon.fill")
        case 45, 48: ("Fog", "cloud.fog.fill")
        case 51...57: ("Drizzle", "cloud.drizzle.fill")
        case 65, 67, 82: ("Heavy rain", "cloud.heavyrain.fill")
        case 61...66, 80, 81: ("Rain", "cloud.rain.fill")
        case 71...77, 85, 86: ("Snow", "cloud.snow.fill")
        case 95...99: ("Thunderstorm", "cloud.bolt.rain.fill")
        default: ("Cloudy", "cloud.fill")
        }
    }
}

@Observable final class Forecast {
    /// Nothing until it is known, and nothing again when it got old without a connection.
    private(set) var weather: Weather?
    @ObservationIgnored private let nav: NavModel
    @ObservationIgnored private var got: (at: Date, place: CLLocation)?
    @ObservationIgnored private var base = "https://api.open-meteo.com"

    init(nav: NavModel) {
        self.nav = nav
        #if DEBUG
        if let fake = ProcessInfo.processInfo.environment["WEATHER_BASE"] { base = fake }
        #endif
    }

    /// Runs while the app is on screen. A new forecast every 15 minutes or 10 km, a failed one is tried again soon.
    func watch() async {
        while !Task.isCancelled {
            if let here = nav.location {
                if got.map({ Date.now.timeIntervalSince($0.at) > 900 || $0.place.distance(from: here) > 10_000 }) ?? true { await load(here) }
                if let got, Date.now.timeIntervalSince(got.at) > 1800 { weather = nil }
            }
            try? await Task.sleep(for: .seconds(nav.location == nil ? 3 : 20))
        }
    }

    private func load(_ here: CLLocation) async {
        // Two decimals, about a kilometre: enough for the weather, and nobody learns the address.
        let spot = String(format: "latitude=%.2f&longitude=%.2f", locale: Locale(identifier: "en_US_POSIX"), here.coordinate.latitude, here.coordinate.longitude)
        let link = URL(string: base + "/v1/forecast?\(spot)&current=temperature_2m,weather_code,is_day&hourly=temperature_2m,weather_code,is_day,precipitation_probability&forecast_hours=4&timeformat=unixtime")!
        guard let (data, response) = try? await URLSession.shared.data(for: URLRequest(url: link, timeoutInterval: 15)), (response as? HTTPURLResponse)?.statusCode == 200,
              let new = Weather.read(data, at: .now) else { return }
        weather = new; got = (.now, here)
    }
}

/// Under the speed on the dashboard's map: now, and the coming hour with its chance of rain.
struct WeatherBadge: View {
    @Environment(Forecast.self) private var forecast
    var body: some View {
        if let w = forecast.weather {
            VStack(spacing: 3) {
                VStack(spacing: 3) {
                    row(w.now)
                    Rectangle().fill(.white.opacity(0.18)).frame(width: 40, height: 1).padding(.vertical, 2)
                    Text("Next hour").font(.system(size: 11, weight: .semibold)).opacity(0.75)
                    row(w.next)
                    if let rain = w.rain, rain >= 10 {
                        Label("\(rain)%", systemImage: "drop.fill").labelStyle(.titleAndIcon).font(.system(size: 13, weight: .semibold)).monospacedDigit().foregroundStyle(Color(red: 0.55, green: 0.8, blue: 1))
                    }
                }
                .accessibilityElement(children: .ignore).accessibilityLabel(spoken(w)).accessibilityIdentifier("weather")
                .allowsHitTesting(false)
                // The licence asks for this link next to the numbers.
                Link("Open-Meteo", destination: URL(string: "https://open-meteo.com/")!).font(.system(size: 9, weight: .medium)).foregroundStyle(.white.opacity(0.7)).accessibilityLabel("Weather data by Open-Meteo.com")
            }
            .fixedSize().padding(.horizontal, 7).padding(.vertical, 8).glass(18, strong: true)
        }
    }
    private func row(_ sky: Weather.Sky) -> some View {
        HStack(spacing: 4) {
            Image(systemName: sky.look.symbol).symbolRenderingMode(.multicolor).font(.system(size: 16)).frame(width: 24, height: 20)
            Text("\(sky.degrees)°").font(.system(size: 17, weight: .bold)).monospacedDigit()
        }
    }
    private func spoken(_ w: Weather) -> String {
        "Weather now: \(w.now.look.name), \(w.now.degrees) degrees. Next hour: \(w.next.look.name), \(w.next.degrees) degrees" + (w.rain.map { ", \($0) percent chance of rain" } ?? "")
    }
}
