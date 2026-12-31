//
//  ForecastService.swift
//  WearIt
//
//  3-day weather forecast service using Apple WeatherKit

import Foundation
import WeatherKit
import CoreLocation

// MARK: - Day Forecast Model

struct DayForecast: Identifiable, Equatable {
    let id: UUID
    let date: Date
    let temperatureC: Double
    let highTempC: Double
    let lowTempC: Double
    let rainProbability: Double  // 0.0 - 1.0
    let condition: WeatherCondition
    var thermalHours: [ThermalWeatherSample] = []
    
    init(
        id: UUID = UUID(),
        date: Date,
        temperatureC: Double,
        highTempC: Double,
        lowTempC: Double,
        rainProbability: Double,
        condition: WeatherCondition,
        thermalHours: [ThermalWeatherSample] = []
    ) {
        self.id = id
        self.date = date
        self.temperatureC = temperatureC
        self.highTempC = highTempC
        self.lowTempC = lowTempC
        self.rainProbability = rainProbability
        self.condition = condition
        self.thermalHours = thermalHours
    }
    
    static func == (lhs: DayForecast, rhs: DayForecast) -> Bool {
        lhs.id == rhs.id &&
        lhs.date == rhs.date &&
        lhs.temperatureC == rhs.temperatureC &&
        lhs.highTempC == rhs.highTempC &&
        lhs.lowTempC == rhs.lowTempC &&
        lhs.thermalHours == rhs.thermalHours &&
        lhs.rainProbability == rhs.rainProbability &&
        lhs.condition == rhs.condition
    }
    
    var isRaining: Bool {
        rainProbability > 0.3
    }

    func thermalSamples(for lookTime: LookTime, now: Date = .now) -> [ThermalWeatherSample] {
        let calendar = Calendar.current
        return thermalHours.filter { sample in
            let hour = calendar.component(.hour, from: sample.date)
            let inWindow = lookTime == .evening ? hour >= 18 : (7..<18).contains(hour)
            return inWindow && sample.date.addingTimeInterval(3600) > now &&
                sample.comfortTemperatureC.isFinite
        }
    }

    func meanTemperature(in hours: Range<Int>) -> Double? {
        let values = thermalHours.filter {
            hours.contains(Calendar.current.component(.hour, from: $0.date)) && $0.temperatureC.isFinite
        }.map(\.temperatureC)
        guard !values.isEmpty else { return nil }
        return values.reduce(0, +) / Double(values.count)
    }
    
    var dayName: String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) {
            return String(localized: "day_today")
        } else if calendar.isDateInTomorrow(date) {
            return String(localized: "day_tomorrow")
        } else {
            return Self.dayNameFormatter.string(from: date)
        }
    }
    
    var shortDayName: String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) {
            return String(localized: "day_today")
        } else if calendar.isDateInTomorrow(date) {
            return String(localized: "day_tomorrow")
        } else {
            return Self.shortDayNameFormatter.string(from: date)
        }
    }

    private static let dayNameFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "EEEE"
        return formatter
    }()

    private static let shortDayNameFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "EEE"
        return formatter
    }()
}

enum WeatherCondition: String, Codable {
    case sunny = "sun.max.fill"
    case partlyCloudy = "cloud.sun.fill"
    case cloudy = "cloud.fill"
    case rain = "cloud.rain.fill"
    case storm = "cloud.bolt.rain.fill"
    case snow = "cloud.snow.fill"
    
    var icon: String { rawValue }
    
    var description: String {
        switch self {
        case .sunny: return String(localized: "weather_sunny")
        case .partlyCloudy: return String(localized: "weather_partly_cloudy")
        case .cloudy: return String(localized: "weather_cloudy")
        case .rain: return String(localized: "weather_rainy")
        case .storm: return String(localized: "weather_stormy")
        case .snow: return String(localized: "weather_snow")
        }
    }
}

// MARK: - Weather Provider Protocol

protocol WeatherProvider {
    func forecastNext3Days(for location: CLLocation) async throws -> [DayForecast]
}

// MARK: - WeatherKit Provider (Real Apple Weather)

final class WeatherKitProvider: WeatherProvider {
    // Use fully qualified name to avoid collision with local WeatherService enum
    private let appleWeatherService = WeatherKit.WeatherService.shared
    
    func forecastNext3Days(for location: CLLocation) async throws -> [DayForecast] {
        try await forecast(for: location, days: 3)
    }

    /// WeatherKit daily runs about 10 days ahead. Home forecasts ask for 3.
    func forecast(for location: CLLocation, days: Int) async throws -> [DayForecast] {
        // No WeatherKit entitlement in the free build: callers fall back to Open-Meteo.
        guard AppCapabilities.weatherKit else { throw URLError(.userAuthenticationRequired) }
        let limit = max(1, min(days, 10))
        // Request daily forecast from Apple WeatherKit
        let daily: Forecast<DayWeather> = try await appleWeatherService.weather(
            for: location,
            including: .daily
        )
        
        // Hourly failure must not discard a valid daily forecast.
        let hourly: Forecast<HourWeather>? = try? await appleWeatherService.weather(
            for: location, including: .hourly
        )
        let samples = hourly?.map { hour in
            ThermalWeatherSample(
                date: hour.date,
                temperatureC: hour.temperature.converted(to: .celsius).value,
                apparentTemperatureC: hour.apparentTemperature.converted(to: .celsius).value,
                rainProbability: hour.precipitationChance
            )
        } ?? []

        let next3 = daily.prefix(limit).map { day in
            DayForecast(
                date: day.date,
                temperatureC: day.highTemperature.converted(to: UnitTemperature.celsius).value,
                highTempC: day.highTemperature.converted(to: UnitTemperature.celsius).value,
                lowTempC: day.lowTemperature.converted(to: UnitTemperature.celsius).value,
                rainProbability: day.precipitationChance,
                condition: mapCondition(day.condition),
                thermalHours: samples.filter { Calendar.current.isDate($0.date, inSameDayAs: day.date) }
            )
        }
        
        return Array(next3)
    }
    
    private func mapCondition(_ condition: WeatherKit.WeatherCondition) -> WeatherCondition {
        switch condition {
        // Clear / Sunny
        case .clear, .hot, .mostlyClear, .sunFlurries, .sunShowers:
            return .sunny
        // Partly Cloudy
        case .partlyCloudy:
            return .partlyCloudy
        // Cloudy
        case .cloudy, .mostlyCloudy, .foggy, .haze, .smoky, .windy, .breezy, .blowingDust:
            return .cloudy
        // Rain
        case .rain, .drizzle, .heavyRain, .freezingDrizzle, .freezingRain, .hail:
            return .rain
        // Storm
        case .thunderstorms, .isolatedThunderstorms, .scatteredThunderstorms, .strongStorms, .tropicalStorm, .hurricane:
            return .storm
        // Snow
        case .snow, .flurries, .heavySnow, .sleet, .wintryMix, .blizzard, .blowingSnow, .frigid:
            return .snow
        @unknown default:
            return .cloudy
        }
    }
}

// MARK: - Open-Meteo Provider (Fallback)

final class OpenMeteoProvider: WeatherProvider {
    func forecastNext3Days(for location: CLLocation) async throws -> [DayForecast] {
        let days = await OpenMeteoPlaceForecast.fetch(for: location)
        guard !days.isEmpty else { throw URLError(.badServerResponse) }
        return days
    }
}

// MARK: - Seasonal Assumption

/// What planning assumes when there is no forecast. Never show it as weather.
enum SeasonalTemperature {
    /// Northern Hemisphere approximation.
    static func typicalC(on date: Date) -> Double {
        switch Calendar(identifier: .gregorian).component(.month, from: date) {
        case 12, 1, 2: return 8   // Winter
        case 3, 4, 5: return 16   // Spring
        case 6, 7, 8: return 28   // Summer
        default: return 18        // Fall
        }
    }
}

// MARK: - Forecast Service (Singleton)

@MainActor
final class ForecastService: ObservableObject {
    static let shared = ForecastService()
    
    @Published private(set) var forecasts: [DayForecast] = []
    @Published private(set) var isLoading: Bool = false
    @Published private(set) var lastUpdated: Date?
    @Published private(set) var errorMessage: String?
    /// The last refresh got no real forecast.
    @Published private(set) var isUnavailable: Bool = false
    @Published private(set) var locationName: String?
    /// Last device fix, so a calendar pin can be compared with home. Kept across
    /// launches so a pin works before the first location fix (or when it fails).
    private(set) var homeCoordinate: DeviceCoordinate? = DeviceCoordinate.saved {
        didSet { homeCoordinate?.save() }
    }
    
    private var provider: WeatherProvider = WeatherKitProvider()
    private var fallbackProvider: WeatherProvider = OpenMeteoProvider()
    
    /// Cache interval: refresh only if last update was more than this many seconds ago
    private let cacheInterval: TimeInterval = 3600  // 1 hour
    private let minRefreshInterval: TimeInterval = 3600
    /// After a failure, try again sooner.
    static let failureRetryInterval: TimeInterval = 5 * 60
    private var lastRefreshAttempt: Date?
    
    private init() {}
    
    /// Refresh forecasts using device location
    func refresh(force: Bool = false) async {
        guard !isLoading else { return }
        let now = Date()
        if !force, let lastAttempt = lastRefreshAttempt,
           now.timeIntervalSince(lastAttempt) < (isUnavailable ? Self.failureRetryInterval : minRefreshInterval) {
            return
        }
        // Check if we have recent data
        if !force, let lastUpdate = lastUpdated, now.timeIntervalSince(lastUpdate) < cacheInterval {
            return  // Use cached data
        }
        
        updateIfChanged(&isLoading, true)
        defer { updateIfChanged(&isLoading, false) }
        lastRefreshAttempt = now
        updateIfChanged(&errorMessage, nil)

        let clLocation: CLLocation
        do {
            let location = try await LocationManager.shared.requestLocation()
            homeCoordinate = DeviceCoordinate(latitude: location.latitude, longitude: location.longitude)
            clLocation = CLLocation(latitude: location.latitude, longitude: location.longitude)
        } catch {
            // A slow or busy fix can use the last real one; a refused permission can't.
            guard Self.canUseSavedLocation(after: error), let saved = homeCoordinate else {
                markUnavailable(error)
                return
            }
            clLocation = CLLocation(latitude: saved.latitude, longitude: saved.longitude)
        }

        // Resolve location name for UI display
        updateIfChanged(&locationName, await resolveLocationName(for: clLocation))

        do {
            let days: [DayForecast]
            do {
                days = try await provider.forecastNext3Days(for: clLocation)
            } catch {
                days = try await fallbackProvider.forecastNext3Days(for: clLocation)
            }
            setForecastsIfChanged(days)
            updateIfChanged(&lastUpdated, Date())
            updateIfChanged(&isUnavailable, false)
        } catch {
            markUnavailable(error)
        }
    }

    /// Keeps the real days already loaded (minus the ones that passed) and never invents any.
    private func markUnavailable(_ error: Error) {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        setForecastsIfChanged(forecasts.filter { calendar.startOfDay(for: $0.date) >= today })
        updateIfChanged(&errorMessage, error.localizedDescription)
        updateIfChanged(&isUnavailable, true)
    }

    private static func canUseSavedLocation(after error: Error) -> Bool {
        switch error as? LocationManager.LocError {
        case .denied, .restricted, .servicesDisabled: return false
        default: return true
        }
    }
    
    /// Force refresh (ignores cache)
    func forceRefresh() async {
        lastUpdated = nil
        lastRefreshAttempt = nil
        await refresh(force: true)
    }

    /// Resolve a human-readable location name for display
    private func resolveLocationName(for location: CLLocation) async -> String? {
        let geocoder = CLGeocoder()
        do {
            let placemarks = try await geocoder.reverseGeocodeLocation(location)
            guard let placemark = placemarks.first else { return nil }
            
            if let locality = placemark.locality, !locality.isEmpty {
                return locality
            }
            if let subAdmin = placemark.subAdministrativeArea, !subAdmin.isEmpty {
                return subAdmin
            }
            if let admin = placemark.administrativeArea, !admin.isEmpty {
                return admin
            }
            if let country = placemark.country, !country.isEmpty {
                return country
            }
            return nil
        } catch {
            return nil
        }
    }
    
    /// Get forecast for a specific day index (0 = today, 1 = tomorrow, 2 = day after)
    func forecast(for dayIndex: Int) -> DayForecast? {
        guard dayIndex >= 0 && dayIndex < forecasts.count else { return nil }
        return forecasts[dayIndex]
    }
    
    /// Get temperature profile for a specific day (with smart hints)
    func temperatureProfile(for dayIndex: Int) -> DayTemperatureProfile? {
        guard let forecast = forecast(for: dayIndex) else { return nil }
        return DayTemperatureProfile(from: forecast)
    }
    
    /// Get all temperature profiles
    var temperatureProfiles: [DayTemperatureProfile] {
        forecasts.map { DayTemperatureProfile(from: $0) }
    }
    
    /// Swap provider (for testing)
    func setProvider(_ newProvider: WeatherProvider) {
        provider = newProvider
    }

    private func updateIfChanged<T: Equatable>(_ target: inout T, _ newValue: T) {
        if target != newValue {
            target = newValue
        }
    }

    private func updateIfChanged<T: Equatable>(_ target: inout T?, _ newValue: T?) {
        if target != newValue {
            target = newValue
        }
    }

    private func setForecastsIfChanged(_ newForecasts: [DayForecast]) {
        guard !forecastsEqual(forecasts, newForecasts) else { return }
        forecasts = newForecasts
    }

    private func forecastsEqual(_ lhs: [DayForecast], _ rhs: [DayForecast]) -> Bool {
        guard lhs.count == rhs.count else { return false }
        for (left, right) in zip(lhs, rhs) {
            if left.date != right.date ||
                left.temperatureC != right.temperatureC ||
                left.highTempC != right.highTempC ||
                left.lowTempC != right.lowTempC ||
                left.thermalHours != right.thermalHours ||
                left.rainProbability != right.rainProbability ||
                left.condition != right.condition {
                return false
            }
        }
        return true
    }
}

/// The device's last known point. Compared with a calendar pin to see if the
/// event is somewhere else.
struct DeviceCoordinate: Equatable, Codable {
    var latitude: Double
    var longitude: Double

    private static let defaultsKey = "weather.lastDeviceCoordinate"

    static var saved: DeviceCoordinate? {
        guard let data = UserDefaults.standard.data(forKey: defaultsKey) else { return nil }
        return try? JSONDecoder().decode(DeviceCoordinate.self, from: data)
    }

    func save() {
        guard self != Self.saved, let data = try? JSONEncoder().encode(self) else { return }
        UserDefaults.standard.set(data, forKey: Self.defaultsKey)
    }

    var location: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}
