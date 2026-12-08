import AppKit
import CoreLocation
import SwiftUI

// MARK: - Weather (Open-Meteo, no account needed)

@MainActor
final class WeatherService: ObservableObject {
    static let shared = WeatherService()

    struct Now: Equatable {
        let place: String
        let temperature: Double
        let high: Double
        let low: Double
        let code: Int
        let isDay: Bool
    }

    @Published private(set) var now: Now?
    @Published private(set) var error: String?
    private var fetched = Date.distantPast
    private let d = UserDefaults.standard

    /// Coordinates chosen in Settings (a city, or your location), kept between launches.
    private var place: (lat: Double, lon: Double, name: String)? {
        get {
            guard let name = d.string(forKey: "weather.place") else { return nil }
            return (d.double(forKey: "weather.lat"), d.double(forKey: "weather.lon"), name)
        }
        set {
            d.set(newValue?.lat, forKey: "weather.lat")
            d.set(newValue?.lon, forKey: "weather.lon")
            d.set(newValue?.name, forKey: "weather.place")
        }
    }

    var placeName: String? { place?.name }

    func refreshIfStale() async {
        guard Date().timeIntervalSince(fetched) > 15 * 60 else { return }
        await refresh()
    }

    func refresh() async {
        guard let place else { return }
        let fahrenheit = Locale.current.measurementSystem == .us
        var c = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        c.queryItems = [
            .init(name: "latitude", value: String(format: "%.3f", place.lat)),
            .init(name: "longitude", value: String(format: "%.3f", place.lon)),
            .init(name: "current", value: "temperature_2m,weather_code,is_day"),
            .init(name: "daily", value: "temperature_2m_max,temperature_2m_min"),
            .init(name: "timezone", value: "auto"),
            .init(name: "forecast_days", value: "1"),
            .init(name: "temperature_unit", value: fahrenheit ? "fahrenheit" : "celsius"),
        ]
        struct Reply: Decodable {
            struct Current: Decodable { let temperature_2m: Double; let weather_code: Int; let is_day: Int }
            struct Daily: Decodable { let temperature_2m_max: [Double]; let temperature_2m_min: [Double] }
            let current: Current
            let daily: Daily
        }
        do {
            let (data, _) = try await URLSession.shared.data(from: c.url!)
            let r = try JSONDecoder().decode(Reply.self, from: data)
            now = Now(place: place.name, temperature: r.current.temperature_2m,
                      high: r.daily.temperature_2m_max.first ?? r.current.temperature_2m,
                      low: r.daily.temperature_2m_min.first ?? r.current.temperature_2m,
                      code: r.current.weather_code, isDay: r.current.is_day == 1)
            fetched = Date()
            error = nil
        } catch {
            self.error = "Couldn't get the weather."
        }
    }

    /// Looks up a city by name and uses it from now on.
    func setCity(_ name: String) async -> Bool {
        var c = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")!
        c.queryItems = [.init(name: "name", value: name), .init(name: "count", value: "1")]
        struct Reply: Decodable {
            struct Result: Decodable { let name: String; let latitude: Double; let longitude: Double; let country: String? }
            let results: [Result]?
        }
        guard let (data, _) = try? await URLSession.shared.data(from: c.url!),
              let hit = (try? JSONDecoder().decode(Reply.self, from: data))?.results?.first else { return false }
        place = (hit.latitude, hit.longitude, [hit.name, hit.country].compactMap { $0 }.joined(separator: ", "))
        fetched = .distantPast
        await refresh()
        return true
    }

    /// Asks macOS for your location once and uses it.
    func useMyLocation() async -> Bool {
        guard let loc = await LocationOnce().get() else { return false }
        let name = (try? await CLGeocoder().reverseGeocodeLocation(loc).first?.locality) ?? "My location"
        place = (loc.coordinate.latitude, loc.coordinate.longitude, name)
        fetched = .distantPast
        await refresh()
        return true
    }

    /// WMO weather code → SF Symbol.
    static func symbol(_ code: Int, day: Bool) -> String {
        switch code {
        case 0: day ? "sun.max.fill" : "moon.stars.fill"
        case 1, 2: day ? "cloud.sun.fill" : "cloud.moon.fill"
        case 3: "cloud.fill"
        case 45, 48: "cloud.fog.fill"
        case 51...57: "cloud.drizzle.fill"
        case 61...67, 80...82: "cloud.rain.fill"
        case 71...77, 85, 86: "cloud.snow.fill"
        case 95...99: "cloud.bolt.rain.fill"
        default: "cloud.fill"
        }
    }
}

/// One-shot location request.
@MainActor
private final class LocationOnce: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var done: CheckedContinuation<CLLocation?, Never>?
    private static var keep: [LocationOnce] = []

    func get() async -> CLLocation? {
        Self.keep.append(self)
        defer { Self.keep.removeAll { $0 === self } }
        return await withCheckedContinuation { c in
            done = c
            manager.delegate = self
            manager.desiredAccuracy = kCLLocationAccuracyKilometer
            manager.requestWhenInUseAuthorization()
            manager.requestLocation()
        }
    }

    private func finish(_ loc: CLLocation?) { done?.resume(returning: loc); done = nil }

    nonisolated func locationManager(_ m: CLLocationManager, didUpdateLocations l: [CLLocation]) {
        MainActor.assumeIsolated { finish(l.last) }
    }
    nonisolated func locationManager(_ m: CLLocationManager, didFailWithError error: Error) {
        MainActor.assumeIsolated { finish(nil) }
    }
}

// MARK: - Bluetooth batteries (AirPods, keyboards, mice)

@MainActor
final class BluetoothBatteries: ObservableObject {
    static let shared = BluetoothBatteries()

    struct Device: Identifiable, Equatable {
        let name: String
        let kind: String
        var left: Int?, right: Int?, caseLevel: Int?, main: Int?
        var id: String { name }
        var symbol: String {
            let n = name.lowercased()
            if n.contains("airpods max") { return "airpodsmax" }
            if n.contains("airpods pro") { return "airpodspro" }
            if n.contains("airpods") { return "airpods" }
            switch kind {
            case "Keyboard": return "keyboard"
            case "Mouse": return "magicmouse"
            case "Trackpad": return "rectangle.and.hand.point.up.left"
            case "Headphones", "Headset": return "headphones"
            default: return "dot.radiowaves.left.and.right"
            }
        }
    }

    @Published private(set) var devices: [Device] = []

    /// Reads connected devices from System Information (takes a second or two).
    func refresh() async {
        let found = await Task.detached(priority: .userInitiated) { Self.read() }.value
        devices = found
    }

    nonisolated private static func read() -> [Device] {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        task.arguments = ["-json", "SPBluetoothDataType"]
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        guard (try? task.run()) != nil else { return [] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let top = (root["SPBluetoothDataType"] as? [[String: Any]])?.first,
              let connected = top["device_connected"] as? [[String: Any]] else { return [] }
        func level(_ v: Any?) -> Int? { (v as? String).flatMap { Int($0.replacingOccurrences(of: "%", with: "")) } }
        var out: [Device] = []
        for entry in connected {
            for (name, value) in entry {
                guard let info = value as? [String: Any] else { continue }
                let d = Device(name: name, kind: info["device_minorType"] as? String ?? "",
                               left: level(info["device_batteryLevelLeft"]), right: level(info["device_batteryLevelRight"]),
                               caseLevel: level(info["device_batteryLevelCase"]), main: level(info["device_batteryLevelMain"]))
                if d.left != nil || d.right != nil || d.main != nil { out.append(d) }
            }
        }
        return out.sorted { $0.name < $1.name }
    }
}

// MARK: - Lock screen cards

struct LockWeather: View {
    @ObservedObject var weather = WeatherService.shared

    var body: some View {
        if let w = weather.now {
            LockCard {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Image(systemName: WeatherService.symbol(w.code, day: w.isDay))
                            .symbolRenderingMode(.multicolor)
                            .font(.system(size: 24))
                        Text("\(Int(w.temperature.rounded()))°").font(.system(size: 30, weight: .semibold).monospacedDigit())
                    }
                    Text(w.place).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    Text("H \(Int(w.high.rounded()))°  L \(Int(w.low.rounded()))°")
                        .font(.system(size: 11.5, weight: .medium).monospacedDigit()).foregroundStyle(.white.opacity(0.65))
                }
                .foregroundStyle(.white)
                .frame(width: 130, alignment: .leading)
            }
        }
    }
}

struct LockDevices: View {
    @ObservedObject var bluetooth = BluetoothBatteries.shared

    var body: some View {
        if !bluetooth.devices.isEmpty {
            LockCard {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(bluetooth.devices) { d in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Image(systemName: d.symbol).font(.system(size: 13))
                                Text(d.name).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                            }
                            HStack(spacing: 10) {
                                if let l = d.left { level("L", l) }
                                if let r = d.right { level("R", r) }
                                if let c = d.caseLevel { level("Case", c) }
                                if let m = d.main { level(nil, m) }
                            }
                        }
                    }
                }
                .foregroundStyle(.white)
                .frame(minWidth: 150, alignment: .leading)
            }
        }
    }

    private func level(_ label: String?, _ value: Int) -> some View {
        HStack(spacing: 3) {
            if let label { Text(label).foregroundStyle(.white.opacity(0.55)) }
            Text("\(value)%").foregroundStyle(value <= 20 ? .red : .white)
        }
        .font(.system(size: 11.5, weight: .medium).monospacedDigit())
    }
}

/// Settings row: which place the weather is for.
struct WeatherPlaceRow: View {
    @ObservedObject var weather = WeatherService.shared
    @State private var city = ""
    @State private var busy = false
    @State private var failed: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                TextField("City", text: $city, prompt: Text(weather.placeName ?? "Type a city"))
                    .onSubmit(lookUp)
                Button("Set", action: lookUp).disabled(city.trimmingCharacters(in: .whitespaces).isEmpty || busy)
                Button("Use My Location") {
                    busy = true
                    Task {
                        failed = await weather.useMyLocation() ? nil : "Couldn't get your location. Allow Harbor in System Settings → Privacy & Security → Location Services, or type a city."
                        busy = false
                    }
                }
                .disabled(busy)
            }
            if let w = weather.now {
                Text("Now in \(w.place): \(Int(w.temperature.rounded()))°")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            } else if weather.placeName == nil {
                Text("Choose a place to show the weather.").font(.system(size: 11)).foregroundStyle(.secondary)
            }
            if let failed { Text(failed).font(.system(size: 11)).foregroundStyle(.red) }
            Text("Weather comes from Open-Meteo, which only gets the place you choose.")
                .font(.system(size: 11)).foregroundStyle(.tertiary)
        }
        .task { if weather.placeName != nil { await weather.refreshIfStale() } }
    }

    private func lookUp() {
        let name = city.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        busy = true
        Task {
            failed = await weather.setCity(name) ? nil : "Couldn't find “\(name)”."
            if failed == nil { city = "" }
            busy = false
        }
    }
}
