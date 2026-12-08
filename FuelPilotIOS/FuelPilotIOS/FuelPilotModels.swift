import Foundation
import MapKit
import OSLog
import SwiftUI

enum FuelType: String, CaseIterable, Codable, Identifiable {
    case u91 = "U91", e10 = "E10", u95 = "P95", u98 = "P98", diesel = "DL"
    var id: String { rawValue }
    var title: String { switch self { case .u91: "U91"; case .e10: "E10"; case .u95: "U95"; case .u98: "U98"; case .diesel: "Diésel" } }
}
enum SearchMode: String, CaseIterable { case nearby = "Cerca de mí", route = "En mi ruta" }
enum AppTab: String, CaseIterable { case search = "Buscar", route = "Mi ruta", saved = "Guardadas", profile = "Vehículo", stops = "Paradas" }
struct DailyFuelPrice: Codable {
    struct StationGrade: Hashable {
        let id: String
        let fuel: String
    }

    let stationID: String
    let fuel: String
    let observedAt: Date
    let priceCents: Double

    var stationGrade: StationGrade { StationGrade(id: stationID, fuel: fuel) }

    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Australia/Sydney")!
        return calendar
    }

    static func window(endingAt date: Date) -> [Date] {
        let marketCalendar = calendar
        let today = marketCalendar.startOfDay(for: date)
        return (-6...0).compactMap { marketCalendar.date(byAdding: .day, value: $0, to: today) }
    }
}

struct FuelStation: Identifiable, Codable, Equatable {
    let id: String
    let name: String
    let brand: String
    let address: String
    let latitude: Double
    let longitude: Double
    let priceCents: Double
    let fuel: String
    let reportedAt: String
    let membersOnly: Bool
    var distanceKm: Double?
    var coordinate: CLLocationCoordinate2D { .init(latitude: latitude, longitude: longitude) }
    var mapItem: MKMapItem { let item = MKMapItem(placemark: MKPlacemark(coordinate: coordinate)); item.name = name; return item }
    var price: String { FuelDisplay.litrePrice(priceCents / 100, includesUnit: false) }
}
struct ActiveFuelTrip: Codable, Identifiable {
    static let storageKey = "active-fuel-trip.v1"

    let id: UUID
    let station: FuelStation
    let destinationName: String
    let destinationLatitude: Double
    let destinationLongitude: Double
    let priceConsultedAt: Date?

    var destination: MKMapItem {
        let coordinate = CLLocationCoordinate2D(latitude: destinationLatitude, longitude: destinationLongitude)
        let item = MKMapItem(placemark: MKPlacemark(coordinate: coordinate))
        item.name = destinationName
        return item
    }
}

enum FuelDisplay {
    static func money(_ dollars: Double) -> String {
        dollars.formatted(.currency(code: "AUD").locale(Locale(identifier: "en_AU")))
    }

    static func comparison(difference: Int, reference: String) -> String {
        let amount = money(Double(abs(difference)) / 100)
        if difference > 0 { return "Ahorras \(amount) frente a \(reference)" }
        if difference < 0 { return "Cuesta \(amount) más que \(reference)" }
        return "Mismo costo que \(reference)"
    }

    static func centsPerLitre(_ cents: Double) -> String {
        guard cents.isFinite, cents > 0 else { return "Sin precio" }
        return cents.formatted(.number.precision(.fractionLength(1...2))) + " ¢/L"
    }

    private static let marketTimeZone = TimeZone(identifier: "Australia/Sydney")!
    private static let displayDate = dateFormatter("dd/MM/yyyy HH:mm")
    private static let providerDates = [
        dateFormatter("dd/MM/yyyy HH:mm:ss"),
        dateFormatter("yyyy-MM-dd HH:mm:ss")
    ]
    private static let isoDate = ISO8601DateFormatter()
    private static let fractionalISODate: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    private static func dateFormatter(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_AU")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = marketTimeZone
        formatter.dateFormat = format
        return formatter
    }

    static func date(_ date: Date) -> String { displayDate.string(from: date) }

    static func reportedTimestamp(_ value: String) -> Date? {
        return fractionalISODate.date(from: value) ?? isoDate.date(from: value)
            ?? providerDates.lazy.compactMap { $0.date(from: value) }.first
    }

    static func reportedDate(_ value: String) -> String? {
        reportedTimestamp(value).map(date)
    }

    static func litrePrice(_ dollars: Double, includesUnit: Bool = true) -> String {
        let amount = dollars.formatted(.currency(code: "AUD").precision(.fractionLength(3)).locale(Locale(identifier: "en_AU")))
        return includesUnit ? "\(amount)/L" : amount
    }
}
struct StationPriceObservation: Codable {
    let station: FuelStation
    let consultedAt: Date?
    let stale: Bool

    var isFresh: Bool {
        !stale && consultedAt.map { FuelFreshness.isUsable(retrievedAt: $0, now: .now) } == true
    }

    static func key(_ station: FuelStation) -> String { "\(station.id)|\(station.fuel)" }
}

struct FuelSnapshot: Codable {
    let stations: [FuelStation]
    let fetchedAt: String
    let source: String
    let accessMode: String
    var stale: Bool
    let warning: String?
    let total: Int
    private static let fractionalDateFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
    private static let dateFormatter = ISO8601DateFormatter()

    var retrievalDate: Date? {
        Self.fractionalDateFormatter.date(from: fetchedAt) ?? Self.dateFormatter.date(from: fetchedAt)
    }
    func observation(stationID: String, fuel: String) -> StationPriceObservation? {
        guard let station = stations.first(where: {
            $0.id == stationID && $0.fuel == fuel && $0.priceCents.isFinite && $0.priceCents > 0
        }) else { return nil }
        return StationPriceObservation(station: station, consultedAt: retrievalDate, stale: stale)
    }

    var isFresh: Bool { guard !stale, let d = retrievalDate else { return false }; return FuelFreshness.isUsable(retrievedAt: d, now: Date()) }
}
struct VehiclePreferences: Codable, Equatable {
    var fuel: FuelType = .u91
    var litres: Double = 40
    var consumption: Double = 8
    var radius: Double = 10
    var maxDetour: Double = 10
    var costco: Bool = false
    var isValid: Bool { (1...200).contains(litres) && (1...40).contains(consumption) && (1...50).contains(radius) && (1...60).contains(maxDetour) }
}
struct StationTrip {
    let routes: [MKPolyline]
    let distance: Double
    let duration: Double
    let cost: FuelCost
    let exceedsDetourLimit: Bool

    func repriced(at priceCents: Double, preferences: VehiclePreferences) -> StationTrip {
        guard let updatedCost = FuelCost.calculate(
            priceCents: priceCents, litres: preferences.litres,
            consumption: preferences.consumption, metres: distance
        ) else { return self }
        return StationTrip(routes: routes, distance: distance, duration: duration,
                           cost: updatedCost, exceedsDetourLimit: exceedsDetourLimit)
    }
}
struct StationRouteLeg {
    let distance: Double
    let expectedTravelTime: Double
    let polyline: MKPolyline
}
protocol StationRouteProviding {
    func route(from: MKMapItem, to: MKMapItem) async throws -> StationRouteLeg
}
struct AppleStationRouteProvider: StationRouteProviding {
    func route(from: MKMapItem, to: MKMapItem) async throws -> StationRouteLeg {
        let request = MKDirections.Request(); request.source = from; request.destination = to; request.transportType = .automobile
        let directions = MKDirections(request: request)
        let response = try await withTaskCancellationHandler(operation: { try await directions.calculate() }, onCancel: { directions.cancel() })
        try Task.checkCancellation()
        guard let route = response.routes.min(by: { $0.expectedTravelTime < $1.expectedTravelTime }) else { throw NSError(domain: "FuelPilot.Route", code: 1) }
        return StationRouteLeg(distance: route.distance, expectedTravelTime: route.expectedTravelTime, polyline: route.polyline)
    }
}
enum StationRouteState: Equatable {
    case pending, available, unavailable, exceedsDetourLimit
}
extension Notification.Name {
    static let fuelPilotDebugRouteResponse = Notification.Name("FuelPilotDebugRouteResponse")
}
struct PlaceResult: Identifiable {
    let id = UUID()
    let item: MKMapItem
    var title: String { item.name ?? item.placemark.title ?? "Destino" }
}

@MainActor
final class FuelPilotStore: ObservableObject {
    static var fixtureDefaults: UserDefaults {
        #if DEBUG
        if let name = ProcessInfo.processInfo.environment["FUELPILOT_FIXTURE_DEFAULTS_SUITE"],
           name.hasPrefix("fuelpilot.qa."), let isolated = UserDefaults(suiteName: name) {
            return isolated
        }
        #endif
        return .standard
    }

    static let shared: FuelPilotStore = {
        #if DEBUG
        if ProcessInfo.processInfo.environment["FUELPILOT_FIXTURE_MODE"] == "1" {
            let captureMaps = ProcessInfo.processInfo.environment["FUELPILOT_FIXTURE_CAPTURE_MAPS"] == "1"
            let opener: (MKMapItem, [String: Any]) -> Void = captureMaps ? { item, options in
                let coordinate = item.placemark.coordinate
                fixtureDefaults.set([
                    "name": item.name ?? "",
                    "latitude": coordinate.latitude,
                    "longitude": coordinate.longitude,
                    "directionsMode": options[MKLaunchOptionsDirectionsModeKey] as? String ?? "",
                ], forKey: "debug.last-map-open.v1")
            } : { item, options in item.openInMaps(launchOptions: options) }
            return FuelPilotStore(defaults: fixtureDefaults, routeProvider: DebugStationRouteProvider(), mapOpener: opener, capturesMapOpens: captureMaps)
        }
        #endif
        return FuelPilotStore()
    }()
    @Published private(set) var preferences: VehiclePreferences
    @Published private(set) var saved: [FuelStation]
    @Published private(set) var navigationHistory: [NavigationRecord] = []
    @Published private(set) var recentRoutes: [SavedRoute] = []
    @Published private(set) var favoriteRoutes: [SavedRoute] = []
    @Published private(set) var routeLibraryError: String?
    @Published private(set) var routeLibraryMessage: String?
    @Published private(set) var journalError: String?
    private struct SavedPriceSnapshot: Codable {
        let window: Date
        let snapshot: FuelSnapshot
    }

    private var visiblePriceMode: SearchMode?
    private struct ComparisonContext: Equatable {
        let origin: CLLocationCoordinate2D?
        let destination: CLLocationCoordinate2D?
        let preferences: VehiclePreferences
        let excludedStationID: String?

        func matchesStationQuery(_ other: Self) -> Bool {
            origin?.latitude == other.origin?.latitude &&
            origin?.longitude == other.origin?.longitude &&
            destination?.latitude == other.destination?.latitude &&
            destination?.longitude == other.destination?.longitude &&
            preferences.fuel == other.preferences.fuel &&
            preferences.radius == other.preferences.radius
        }

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.matchesStationQuery(rhs) &&
            lhs.preferences == rhs.preferences &&
            lhs.excludedStationID == rhs.excludedStationID
        }
    }

    private struct ComparisonState {
        let context: ComparisonContext
        let snapshot: FuelSnapshot?
        let selectedID: String?
        let explicitSelection: Bool
        let trips: [String: StationTrip]
        let routeStates: [String: StationRouteState]
        let candidates: [FuelStation]
        let directRoute: MKPolyline?
        let corridor: [FuelStation]
        let message: String
        let routeMessage: String
        let connectionUnavailable: Bool
        let interrupted: Bool
    }

    private var visibleContext: ComparisonContext?
    private var comparisons: [SearchMode: ComparisonState] = [:]
    @Published private(set) var priceConnectionUnavailable = false
    private var priceHistory: [String: [SavedPriceSnapshot]] = [:]
    private var lastPriceAttempt: [String: Date] = [:]
    // Foundation documents UserDefaults as thread-safe. Keep the Sendable
    // conformance local to the serial snapshot queue's storage operations.
    private struct SnapshotDefaults: @unchecked Sendable {
        let storage: UserDefaults
    }

    private let priceDiskQueue = DispatchQueue(label: "FuelPilot.price-snapshots", qos: .utility)
    private var nearbyCandidates: [FuelStation]?
    @Published private(set) var snapshot: FuelSnapshot? {
        didSet { nearbyCandidates = nil }
    }
    @Published private(set) var loading = false
    @Published private(set) var calculating = false
    @Published private(set) var message = "Selecciona tu zona o usa el GPS."
    @Published private(set) var routeMessage = ""
    @Published private(set) var trips: [String: StationTrip] = [:]
    @Published private(set) var routeStates: [String: StationRouteState] = [:]
    @Published private(set) var debugLastMapPayload = ""
    @Published private(set) var debugRouteEvents: [[String: String]] = []
    @Published var selectedID: String?
    @Published private(set) var selectedDetailExpanded = false
    @Published var tab: AppTab = .search
    @Published var mode: SearchMode = .nearby {
        willSet {
            if newValue != mode { rememberComparison() }
        }
    }
    @Published private(set) var origin: CLLocationCoordinate2D?
    @Published private(set) var originName = "Elige una zona o usa el GPS"
    @Published private(set) var originIsGPS = false
    private(set) var originTimestamp: Date?
    @Published var destination: MKMapItem?
    @Published private(set) var activeFuelTrip: ActiveFuelTrip?
    @Published private(set) var activeTripError: String?
    private var excludedRouteStationID: String?
    let serverURL: String
    private struct RouteLegKey: Hashable {
        let originLatitude: Double
        let originLongitude: Double
        let destinationLatitude: Double
        let destinationLongitude: Double
    }

    private var routeLegCache: [RouteLegKey: (leg: StationRouteLeg, expires: ContinuousClock.Instant)] = [:]
    private let routeProvider: any StationRouteProviding
    private let mapOpener: (MKMapItem, [String: Any]) -> Void
    private let capturesMapOpens: Bool
    @Published private(set) var routeCandidates: [FuelStation] = []
    @Published private(set) var directRoute: MKPolyline?
    @Published private(set) var corridorStations: [FuelStation] = []
    private var queryTask: Task<Void, Never>?
    private var routeTask: Task<Void, Never>?
    private var selectedRouteTask: Task<Void, Never>?
    private var pendingSelectedRouteID: String?
    private var selectedRouteWorkID = UUID()
    private var generation = UUID()
    private let defaults: UserDefaults
    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "FuelPilot", category: "FuelPilotStore")
    private var debugRouteObserver: NSObjectProtocol?
    private let routeLibrary: RouteLibraryStore
    private var routeSearchPending = false
    private static let priceTrendKey = "price-trend.v1"

    func priceTrend(for station: FuelStation, now: Date = .now) -> [DailyFuelPrice?] {
        let days = DailyFuelPrice.window(endingAt: now)
        let matching = priceObservations().filter { $0.stationID == station.id && $0.fuel == station.fuel }
        return days.map { day in
            matching.first { DailyFuelPrice.calendar.isDate($0.observedAt, inSameDayAs: day) }
        }
    }

    func recordPrice(for station: FuelStation) {
        guard let snapshot, snapshot.isFresh, let current = snapshot.stations.first(where: {
            $0.id == station.id && $0.fuel == station.fuel
        }) else { return }
        recordPrices([current], in: snapshot)
    }

    private func priceObservations() -> [DailyFuelPrice] {
        guard let data = defaults.data(forKey: Self.priceTrendKey) else { return [] }
        return (try? JSONDecoder().decode([DailyFuelPrice].self, from: data)) ?? []
    }

    private func recordPrices(_ stations: [FuelStation], in snapshot: FuelSnapshot) {
        let now = Date.now
        guard snapshot.isFresh, let observedAt = snapshot.retrievalDate, observedAt <= now,
              let oldestDay = DailyFuelPrice.window(endingAt: now).first else { return }
        let calendar = DailyFuelPrice.calendar
        var observations = priceObservations().filter { oldestDay <= $0.observedAt && $0.observedAt <= now }
        let incoming = Set(stations.map { DailyFuelPrice.StationGrade(id: $0.id, fuel: $0.fuel) })
        var newer = Set<DailyFuelPrice.StationGrade>()
        observations.removeAll { observation in
            guard incoming.contains(observation.stationGrade),
                  calendar.isDate(observation.observedAt, inSameDayAs: observedAt) else { return false }
            if observation.observedAt > observedAt {
                newer.insert(observation.stationGrade)
                return false
            }
            return true
        }
        observations.append(contentsOf: stations.lazy.map {
            DailyFuelPrice(stationID: $0.id, fuel: $0.fuel, observedAt: observedAt, priceCents: $0.priceCents)
        }.filter { !newer.contains($0.stationGrade) })
        let recent = observations.sorted { $0.observedAt > $1.observedAt }.prefix(3_000)
        if let data = try? JSONEncoder().encode(Array(recent)) {
            defaults.set(data, forKey: Self.priceTrendKey)
        }
    }

    init(defaults: UserDefaults = .standard, routeProvider: any StationRouteProviding = AppleStationRouteProvider(), mapOpener: @escaping (MKMapItem, [String: Any]) -> Void = { $0.openInMaps(launchOptions: $1) }, capturesMapOpens: Bool = false) {
        self.defaults = defaults
        routeLibrary = RouteLibraryStore(defaults: defaults)
#if DEBUG
        if ProcessInfo.processInfo.environment["FUELPILOT_FIXTURE_RESET_PREFERENCES"] == "1" {
            defaults.removeObject(forKey: "vehicle.v2")
        }
#endif
        self.routeProvider = routeProvider
        self.mapOpener = mapOpener
        self.capturesMapOpens = capturesMapOpens
        let storedPreferences = defaults.data(forKey: "vehicle.v2").flatMap { try? JSONDecoder().decode(VehiclePreferences.self, from: $0) } ?? .init()
        preferences = storedPreferences.isValid ? storedPreferences : .init()
        savedPriceObservations = defaults.data(forKey: "saved-price-observations.v1")
            .flatMap { try? JSONDecoder().decode([String: StationPriceObservation].self, from: $0) } ?? [:]
        saved = defaults.data(forKey: "saved.v2").flatMap { try? JSONDecoder().decode([FuelStation].self, from: $0) } ?? []
        do { navigationHistory = try NavigationJournal(defaults: defaults).read() }
        catch { journalError = "No se pudo leer el historial. Los datos anteriores se conservan." }
        do { let library = try routeLibrary.read(); recentRoutes = library.recents; favoriteRoutes = library.favorites }
        catch { routeLibraryError = "No se pudo leer rutas guardadas. Los datos anteriores se conservan." }
        #if DEBUG
        let environment = ProcessInfo.processInfo.environment
        if environment["FUELPILOT_FIXTURE_MODE"] == "1", environment["FUELPILOT_FIXTURE_KEEP_ACTIVE_TRIP"] != "1" {
            defaults.removeObject(forKey: ActiveFuelTrip.storageKey)
        }
        #endif
        if let data = defaults.data(forKey: ActiveFuelTrip.storageKey) {
            activeFuelTrip = try? JSONDecoder().decode(ActiveFuelTrip.self, from: data)
        }
        let configuredURL = Self.configuredServiceURL()
        serverURL = configuredURL?.contains("$(") == false ? (configuredURL ?? "") : ""
        // Never keep an old ChatGPT Sites endpoint or any browser-session state.
        defaults.removeObject(forKey: "server.v2")
        #if DEBUG
        if ProcessInfo.processInfo.environment["FUELPILOT_FIXTURE_ROUTE_MODE"] == "1" {
            mode = .route
            tab = .route
            let finalDestination = MKMapItem(placemark: MKPlacemark(coordinate: CLLocationCoordinate2D(latitude: -35.2700, longitude: 149.1500)))
            finalDestination.name = "Fixture Final Destination"
            destination = finalDestination
        }
        if ProcessInfo.processInfo.environment["FUELPILOT_FIXTURE_MODE"] == "1" {
            debugRouteObserver = NotificationCenter.default.addObserver(forName: .fuelPilotDebugRouteResponse, object: nil, queue: .main) { [weak self] notification in
                guard let event = notification.userInfo as? [String: String] else { return }
                Task { @MainActor [weak self] in self?.debugRouteEvents.append(event) }
            }
        }
        #endif
    }
    private static func configuredServiceURL() -> String? {
        #if DEBUG
        if let value = ProcessInfo.processInfo.environment["FUELPILOT_SERVICE_URL"]?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty {
            return value
        }
        #endif
        return (Bundle.main.object(forInfoDictionaryKey: "FuelPilotServiceURL") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
    var stations: [FuelStation] {
        guard visiblePriceMode == mode else { return [] }
        return (mode == .route ? corridorStations : (snapshot?.stations ?? [])).filter { !$0.membersOnly || preferences.costco }
    }
    var displayStations: [FuelStation] {
        guard fresh else { return stations }
        let results = stations
        let evaluated = results.compactMap { station in trips[station.id].map { (station, $0) } }.sorted {
            if $0.1.cost.totalInCents != $1.1.cost.totalInCents { return $0.1.cost.totalInCents < $1.1.cost.totalInCents }
            if $0.1.duration != $1.1.duration { return $0.1.duration < $1.1.duration }
            if $0.1.distance != $1.1.distance { return $0.1.distance < $1.1.distance }
            return $0.0.id < $1.0.id
        }
        return evaluated.map { $0.0 } + results.filter { trips[$0.id] == nil }
    }
    var fresh: Bool { visiblePriceMode == mode && snapshot?.isFresh == true }
    var hasComparisonPrices: Bool { visiblePriceMode == mode && snapshot?.stations.isEmpty == false }
    var savedPriceMessage: String {
        if let date = snapshot?.retrievalDate {
            return "Precios guardados · Consultados el \(FuelDisplay.date(date))"
        }
        return "Precios guardados · Fecha de consulta no disponible"
    }
    var userMessage: String {
        if priceConnectionUnavailable, !loading {
            if let date = snapshot?.retrievalDate {
                return "Sin conexión con los precios · Datos guardados del \(FuelDisplay.date(date))"
            }
            return "Sin conexión con los precios. Puedes consultar tus estaciones guardadas."
        }
        if loading {
            if let date = snapshot?.retrievalDate {
                return "Actualizando precios · Última consulta: \(FuelDisplay.date(date))"
            }
            return "Consultando precios…"
        }
        if fresh { return "Precios actualizados." }
        if hasComparisonPrices { return savedPriceMessage }
        guard let origin else { return "Selecciona tu zona o usa el GPS." }
        if !(-44 ... -10).contains(origin.latitude) || !(112...154).contains(origin.longitude) { return "La cobertura disponible es NSW/ACT." }
        return "No se pudieron actualizar los precios. Intenta de nuevo."
    }
    var currentRouteIsFavorite: Bool {
        guard let destination, origin != nil else { return false }
        let route = makeSavedRoute(destination)
        return favoriteRoutes.contains { $0.identityKey == route.identityKey }
    }
    var activeRouteTrip: ActiveFuelTrip? {
        guard mode == .route, let activeFuelTrip, let coordinate = destination?.placemark.coordinate,
              coordinate.latitude == activeFuelTrip.destinationLatitude,
              coordinate.longitude == activeFuelTrip.destinationLongitude else { return nil }
        return activeFuelTrip
    }

    var committedRouteStop: FuelStation? {
        guard let trip = activeRouteTrip, trip.station.id != excludedRouteStationID else { return nil }
        return stations.first { $0.id == trip.station.id && $0.fuel == trip.station.fuel } ?? trip.station
    }

    var selected: FuelStation? {
        let explicitOrRanked = stations.first { $0.id == selectedID }
        if let committedRouteStop {
            if selectedDetailExpanded, let explicitOrRanked { return explicitOrRanked }
            return committedRouteStop
        }
        return explicitOrRanked ?? ranked.first ?? stations.first
    }
    var automaticCandidates: [FuelStation] {
        if mode == .route { return routeCandidates }
        guard visiblePriceMode == .nearby else { return [] }
        if let nearbyCandidates { return nearbyCandidates }
        let currentStations = stations
        let cheapest = currentStations.sorted { $0.priceCents < $1.priceCents }.prefix(3)
        let nearest = currentStations.sorted { ($0.distanceKm ?? .infinity) < ($1.distanceKm ?? .infinity) }.prefix(3)
        var seen = Set<String>()
        let candidates = (Array(cheapest) + Array(nearest)).filter { seen.insert($0.id).inserted }
        nearbyCandidates = candidates
        return candidates
    }
    var ranked: [FuelStation] {
        guard fresh else { return [] }
        return automaticCandidates.filter { trips[$0.id]?.exceedsDetourLimit == false }.sorted {
            let a = trips[$0.id]!, b = trips[$1.id]!
            if mode == .nearby { return a.cost.total < b.cost.total }
            let ac = a.cost.totalInCents, bc = b.cost.totalInCents
            if ac != bc { return ac < bc }
            if a.duration != b.duration { return a.duration < b.duration }
            if a.distance != b.distance { return a.distance < b.distance }
            return $0.id < $1.id
        }
    }
    var reference: FuelStation? { ranked.min {
        let a = trips[$0.id]!, b = trips[$1.id]!
        if a.duration != b.duration { return a.duration < b.duration }
        if mode == .nearby { return false }
        let ac = a.cost.totalInCents, bc = b.cost.totalInCents
        if ac != bc { return ac < bc }
        if a.distance != b.distance { return a.distance < b.distance }
        return $0.id < $1.id
    } }
    /// Use a different eligible station for every comparison. Route mode uses the
    /// fastest alternative; nearby mode uses the lowest-total-cost alternative.
    func comparisonReference(for station: FuelStation) -> FuelStation? {
        let alternatives = ranked.filter { $0.id != station.id }
        guard !alternatives.isEmpty else { return nil }
        return alternatives.min {
            let left = trips[$0.id]!, right = trips[$1.id]!
            if mode == .route {
                if left.duration != right.duration { return left.duration < right.duration }
                if left.cost.totalInCents != right.cost.totalInCents { return left.cost.totalInCents < right.cost.totalInCents }
                if left.distance != right.distance { return left.distance < right.distance }
            } else if left.cost.totalInCents != right.cost.totalInCents {
                return left.cost.totalInCents < right.cost.totalInCents
            }
            if left.duration != right.duration { return left.duration < right.duration }
            if left.distance != right.distance { return left.distance < right.distance }
            return $0.id < $1.id
        }
    }
    func comparisonDifferenceCents(for station: FuelStation, reference: FuelStation) -> Int? {
        guard fresh, station.id != reference.id,
              let selectedTrip = trips[station.id], !selectedTrip.exceedsDetourLimit,
              let referenceTrip = trips[reference.id], !referenceTrip.exceedsDetourLimit else { return nil }
        return Int(exactly: referenceTrip.cost.totalInCents - selectedTrip.cost.totalInCents)
    }
    var debugAuditState: String {
        #if DEBUG
        let selectedTrip = selected.flatMap { trips[$0.id] }
        let latestNavigation = navigationHistory.first
        let payload: [String: Any] = [
            "selectedID": selectedID.map { $0 as Any } ?? NSNull(),
            "effectiveSelectionID": selected.map { $0.id as Any } ?? NSNull(),
            "loading": loading,
            "message": message,
            "routeMessage": routeMessage,
            "stationIDs": stations.map(\.id),
            "stationPrices": Dictionary(uniqueKeysWithValues: stations.map { ($0.id, $0.priceCents) }),
            "stationFuels": Dictionary(uniqueKeysWithValues: stations.map { ($0.id, $0.fuel) }),
            "selectedName": selected?.name ?? "",
            "selectedAddress": selected?.address ?? "",
            "originName": originName,
            "selectedPrice": fresh ? (selected.map { FuelDisplay.centsPerLitre($0.priceCents) } ?? "—") : "—",
            "fuel": preferences.fuel.rawValue,
            "automaticIDs": automaticCandidates.map(\.id),
            "tripIDs": trips.keys.sorted(),
            "rankedIDs": ranked.map(\.id),
            "referenceID": reference.map { $0.id as Any } ?? NSNull(),
            "candidateIDs": automaticCandidates.map(\.id),
            "corridorCount": mode == .route ? corridorStations.count : NSNull() as Any,
            "snapshotCount": snapshot?.stations.count ?? 0,
            "comparedCount": automaticCandidates.filter { trips[$0.id] != nil }.count,
            "navigationHistoryCount": navigationHistory.count,
            "latestNavigationRecordID": latestNavigation?.id.uuidString ?? "",
            "latestNavigationReferenceName": latestNavigation?.referenceName.map { $0 as Any } ?? NSNull(),
            "latestNavigationSavingAUD": latestNavigation?.savingAUD.map { $0 as Any } ?? NSNull(),
            "latestNavigationTotalAUD": latestNavigation?.totalAUD.map { $0 as Any } ?? NSNull(),
            "latestNavigationReferenceTotalAUD": latestNavigation?.referenceTotalAUD.map { $0 as Any } ?? NSNull(),
            "routeState": selected.flatMap { routeStates[$0.id] }.map(String.init(describing:)) ?? "none",
            "visibleTraceStationID": selectedTrip == nil ? NSNull() : (selected.map { $0.id as Any } ?? NSNull()),
            "selectedPolylinePoints": selectedTrip?.routes.map(\.pointCount) ?? [],
            "mapPayload": debugLastMapPayload,
            "routeEvents": debugRouteEvents,
        ]
        if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]), let value = String(data: data, encoding: .utf8) { return value }
        #endif
        return "{}"
    }
    var baseURL: URL? {
        guard let u = URL(string: serverURL.trimmingCharacters(in: .whitespacesAndNewlines)), let host = u.host, u.user == nil, u.password == nil, u.query == nil, u.fragment == nil else { return nil }
        let octets = host.split(separator: ".").compactMap { Int($0) }
        let sharedCarrierAddress = octets.count == 4 && octets[0] == 100 && (64...127).contains(octets[1])
        let lowercasedHost = host.lowercased()
        let privateIPv6 = host.contains(":") && (lowercasedHost.hasPrefix("fc") || lowercasedHost.hasPrefix("fd") || lowercasedHost.hasPrefix("fe80:"))
        let local = host == "localhost" || host == "127.0.0.1" || host.hasSuffix(".local") || host.hasPrefix("192.168.") || host.hasPrefix("10.") || sharedCarrierAddress || privateIPv6
        guard u.scheme == "https" || (u.scheme == "http" && local) else { return nil }
        return u
    }
    @Published private(set) var savedPriceObservations: [String: StationPriceObservation] = [:]
    @Published private(set) var savedPricesLoading: Set<String> = []
    @Published private(set) var savedPriceErrors: Set<String> = []

    func priceObservation(for station: FuelStation) -> StationPriceObservation? {
        guard hasComparisonPrices, let snapshot, station.fuel == preferences.fuel.rawValue,
              station.priceCents.isFinite, station.priceCents > 0 else { return nil }
        return StationPriceObservation(station: station, consultedAt: snapshot.retrievalDate, stale: snapshot.stale)
    }

    func activeTripPrice(for trip: ActiveFuelTrip) -> StationPriceObservation? {
        if activeRouteTrip?.id == trip.id,
           let live = stations.first(where: { $0.id == trip.station.id && $0.fuel == trip.station.fuel }),
           let observation = priceObservation(for: live), observation.isFresh {
            return observation
        }
        return trip.priceConsultedAt.map {
            StationPriceObservation(station: trip.station, consultedAt: $0, stale: true)
        }
    }

    func routePriceObservation(for station: FuelStation) -> StationPriceObservation? {
        if let live = stations.first(where: { $0.id == station.id && $0.fuel == station.fuel }) {
            if let observation = priceObservation(for: live) { return observation }
        }
        guard let trip = activeRouteTrip, trip.station.id == station.id,
              trip.station.fuel == station.fuel else { return nil }
        return activeTripPrice(for: trip)
    }

    func savedPrice(for station: FuelStation) -> StationPriceObservation? {
        let live = stations.first { $0.id == station.id && $0.fuel == station.fuel }.flatMap { priceObservation(for: $0) }
        let independent = savedPriceObservations[StationPriceObservation.key(station)]
        let best = [live, independent].compactMap { $0 }.max {
            if $0.isFresh != $1.isFresh { return !$0.isFresh }
            return ($0.consultedAt ?? .distantPast) < ($1.consultedAt ?? .distantPast)
        }
        if let best { return best }
        guard station.priceCents.isFinite, station.priceCents > 0 else { return nil }
        return StationPriceObservation(station: station, consultedAt: nil, stale: true)
    }

    func refreshSavedPrice(_ station: FuelStation) async {
        let key = StationPriceObservation.key(station)
        guard savedPricesLoading.insert(key).inserted else { return }
        defer { savedPricesLoading.remove(key) }
        savedPriceErrors.remove(key)
        do {
            let results = try await stationPriceSnapshot(near: station, fuel: station.fuel)
            guard let observation = results.observation(stationID: station.id, fuel: station.fuel),
                  observation.isFresh else { throw ServiceFailure("Sin precio vigente.") }
            if let previous = savedPrice(for: station),
               let previousDate = previous.consultedAt, let observed = observation.consultedAt,
               previousDate > observed { return }
            rememberSavedPrice(observation)
        } catch {
            if !Task.isCancelled { savedPriceErrors.insert(key) }
        }
    }

    private func rememberSavedPrice(_ observation: StationPriceObservation) {
        savedPriceObservations[StationPriceObservation.key(observation.station)] = observation
        defaults.set(try? JSONEncoder().encode(savedPriceObservations), forKey: "saved-price-observations.v1")
    }

    func stationPriceSnapshot(near station: FuelStation, fuel: String) async throws -> FuelSnapshot {
        guard let baseURL, var components = URLComponents(
            url: baseURL.appendingPathComponent("api/stations"), resolvingAgainstBaseURL: false
        ) else { throw ServiceFailure("Servicio no disponible.") }
        components.queryItems = [
            URLQueryItem(name: "lat", value: String(station.latitude)),
            URLQueryItem(name: "lon", value: String(station.longitude)),
            URLQueryItem(name: "fuel", value: fuel),
            URLQueryItem(name: "radius", value: "1")
        ]
        guard let url = components.url else { throw ServiceFailure("Consulta no válida.") }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 25)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await AppAttestationClient.shared.data(for: request)
        try Task.checkCancellation()
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw ServiceFailure("Precios no disponibles.") }
        return try JSONDecoder().decode(FuelSnapshot.self, from: data)
    }
    func selectFuel(_ fuel: FuelType) {
        guard fuel != preferences.fuel else { return }
        var candidate = preferences
        candidate.fuel = fuel
        savePreferences(candidate)
    }
    func selectSearchRadius(_ kilometres: Double) {
        guard kilometres != preferences.radius else { return }
        var candidate = preferences
        candidate.radius = kilometres
        savePreferences(candidate)
    }

    func updateFillLitres(_ litres: Double) {
        var proposed = preferences
        proposed.litres = litres
        guard proposed.isValid, proposed != preferences else { return }

        let followsWinner = !selectedDetailExpanded && selectedID == ranked.first?.id
        let prices = stations.reduce(into: [String: Double]()) { $0[$1.id] = $1.priceCents }
        var repricedTrips = trips
        for (id, trip) in trips {
            guard let price = prices[id] else { continue }
            repricedTrips[id] = trip.repriced(at: price, preferences: proposed)
        }
        preferences = proposed
        if visiblePriceMode == mode { visibleContext = comparisonContext(for: mode) }
        defaults.set(try? JSONEncoder().encode(preferences), forKey: "vehicle.v2")
        trips = repricedTrips
        if followsWinner { selectedID = calculating ? nil : ranked.first?.id }
    }

    @discardableResult
    func savePreferences(_ candidate: VehiclePreferences? = nil) -> Bool {
        let proposed = candidate ?? preferences
        guard proposed.isValid else { message = "Revisa los valores."; return false }
        guard proposed != preferences else { return true }
        var litresOnly = preferences
        litresOnly.litres = proposed.litres
        if proposed == litresOnly {
            updateFillLitres(proposed.litres)
            return true
        }
        guard baseURL != nil else { message = "El servicio seguro de FuelPilot no está configurado."; return false }
        let keepNearbySelection = mode == .nearby && visiblePriceMode == .nearby
            && preferences.fuel != proposed.fuel && preferences.radius == proposed.radius
        if preferences.costco != proposed.costco { nearbyCandidates = nil }
        preferences = proposed
        defaults.set(try? JSONEncoder().encode(preferences), forKey: "vehicle.v2")
        refresh(keepNearbySelection: keepNearbySelection)
        return true
    }
    func expireRecommendations() {
        guard snapshot != nil, !fresh, snapshot?.stale == false else { return }
        snapshot?.stale = true
    }
    func toggleSaved(_ station: FuelStation) {
        if saved.contains(where: { $0.id == station.id }) {
            saved.removeAll { $0.id == station.id }
        } else {
            saved.append(station)
            if let observation = savedPrice(for: station) { rememberSavedPrice(observation) }
        }
        defaults.set(try? JSONEncoder().encode(saved), forKey: "saved.v2")
    }
    func setOrigin(_ point: CLLocationCoordinate2D, name: String, gpsTimestamp: Date? = nil) {
        origin = point; originName = name; originTimestamp = gpsTimestamp; originIsGPS = gpsTimestamp != nil; refresh()
        if routeSearchPending { recordCurrentRouteSearch(); routeSearchPending = false }
    }
    func requestRouteComparison() { routeSearchPending = true; if origin != nil { recordCurrentRouteSearch(); routeSearchPending = false } }
    func recordCurrentRouteSearch() {
        guard mode == .route, origin != nil, let destination else { return }
        do { recentRoutes = try routeLibrary.record(makeSavedRoute(destination)); routeLibraryError = nil }
        catch { routeLibraryError = "No se pudo guardar la búsqueda. Los datos anteriores se conservan." }
    }
    func saveCurrentRoute() {
        guard origin != nil, let destination else { routeLibraryError = "Elige un origen y un destino antes de guardar la ruta."; return }
        do {
            let route = makeSavedRoute(destination)
            if !favoriteRoutes.contains(where: { $0.identityKey == route.identityKey }) { favoriteRoutes = try routeLibrary.toggleFavorite(route) }
            routeLibraryError = nil; routeLibraryMessage = "Ruta guardada en favoritos."
        }
        catch { routeLibraryError = "No se pudo guardar el favorito. Los datos anteriores se conservan." }
    }
    func toggleFavoriteRoute(_ route: SavedRoute) {
        do {
            if favoriteRoutes.contains(where: { $0.identityKey == route.identityKey }) { favoriteRoutes = try routeLibrary.toggleFavorite(route); routeLibraryMessage = "Ruta quitada de favoritos." }
            else { favoriteRoutes = try routeLibrary.toggleFavorite(route); routeLibraryMessage = "Ruta guardada en favoritos." }
            routeLibraryError = nil
        }
        catch { routeLibraryError = "No se pudo guardar el favorito. Los datos anteriores se conservan." }
    }
    func deleteRecentRoute(_ route: SavedRoute) { do { recentRoutes = try routeLibrary.deleteRecent(route.identityKey); routeLibraryError = nil } catch { routeLibraryError = "No se pudo eliminar la búsqueda. Los datos anteriores se conservan." } }
    func removeFavoriteRoute(_ route: SavedRoute) { do { favoriteRoutes = try routeLibrary.removeFavorite(route.identityKey); routeLibraryError = nil } catch { routeLibraryError = "No se pudo quitar el favorito. Los datos anteriores se conservan." } }
    func openRoute(_ route: SavedRoute) -> Bool {
        excludeRouteStation(nil)
        routeSearchPending = false
        let item = MKMapItem(placemark: MKPlacemark(coordinate: CLLocationCoordinate2D(latitude: route.destinationLatitude, longitude: route.destinationLongitude))); item.name = route.destinationName; destination = item; mode = .route
        if route.originPolicy == .manual, let lat = route.originLatitude, let lon = route.originLongitude { setOrigin(CLLocationCoordinate2D(latitude: lat, longitude: lon), name: route.originName ?? "Zona seleccionada") }
        else { origin = nil; originName = "Elige una zona o usa el GPS"; originTimestamp = nil; originIsGPS = false; routeSearchPending = true; refresh() }
        if route.originPolicy == .manual { recordCurrentRouteSearch() }; return route.originPolicy == .gps
    }
    func clearDestination() { excludeRouteStation(nil); routeSearchPending = false; destination = nil; if mode == .route { mode = .nearby }; refresh() }
    private func makeSavedRoute(_ destination: MKMapItem) -> SavedRoute {
        let coordinate = destination.placemark.coordinate
        return SavedRoute(destinationName: destination.name ?? "Destino", destinationLatitude: coordinate.latitude, destinationLongitude: coordinate.longitude, originPolicy: originIsGPS ? .gps : .manual, originName: originIsGPS ? nil : originName, originLatitude: originIsGPS ? nil : origin?.latitude, originLongitude: originIsGPS ? nil : origin?.longitude)
    }
    func invalidateGPSOrigin() {
        guard originIsGPS else { return }
        origin = nil; originName = "Elige una zona o usa el GPS"; originTimestamp = nil; originIsGPS = false; refresh()
    }
    func select(_ station: FuelStation, explicit: Bool = true) {
        // Resolve by ID against the current visible snapshot. A stale row or annotation
        // must never replace current price/coordinates with its captured values.
        guard let current = stations.first(where: { $0.id == station.id && $0.fuel == station.fuel }) else {
            if explicit, committedRouteStop?.id == station.id {
                selectedDetailExpanded = false
            }
            return
        }
        if mode == .route { recordPrice(for: current) }
        if explicit { selectedDetailExpanded = true }
        if selectedID == current.id, routeStates[current.id] == .pending { return }
        if let pendingID = pendingSelectedRouteID {
            selectedRouteTask?.cancel(); selectedRouteWorkID = UUID(); pendingSelectedRouteID = nil
            if routeStates[pendingID] == .pending { routeStates.removeValue(forKey: pendingID) }
        }
        selectedID = current.id
        guard !loading, hasComparisonPrices, mode != .route || directRoute != nil else { return }
        if trips[current.id] != nil { return }
        // Automatic ranking already owns this in-flight candidate; let it finish
        // instead of issuing a duplicate MKDirections request.
        if routeStates[current.id] == .pending { return }
        selectedRouteTask?.cancel()
        let workID = UUID(); selectedRouteWorkID = workID
        let contextID = generation
        pendingSelectedRouteID = current.id
        routeStates[current.id] = .pending
        selectedRouteTask = Task { [weak self] in
            guard let self else { return }
            do {
                let trip = try await self.calculateTrip(for: current)
                try Task.checkCancellation()
                guard self.generation == contextID, self.selectedRouteWorkID == workID,
                      self.selectedID == current.id, self.stations.contains(where: { $0.id == current.id }) else { return }
                self.trips[current.id] = trip.repriced(at: current.priceCents, preferences: self.preferences)
                self.routeStates[current.id] = trip.exceedsDetourLimit ? .exceedsDetourLimit : .available
                self.pendingSelectedRouteID = nil
            } catch {
                guard self.generation == contextID, self.selectedRouteWorkID == workID,
                      self.selectedID == current.id, !Task.isCancelled else { return }
                self.trips.removeValue(forKey: current.id)
                self.routeStates[current.id] = .unavailable
                self.pendingSelectedRouteID = nil
            }
        }
    }
    private var usesSavedPriceWindows: Bool {
        #if DEBUG
        if ProcessInfo.processInfo.environment["FUELPILOT_PRICE_WINDOW_TEST"] != nil { return true }
        #endif
        return routeProvider is AppleStationRouteProvider
    }

    private func priceHistoryKey(for baseURL: URL) -> String {
        let key = "price-windows.v1|\(baseURL.absoluteString)|\(preferences.fuel.rawValue)"
        #if DEBUG
        if let testID = ProcessInfo.processInfo.environment["FUELPILOT_PRICE_WINDOW_TEST"] { return key + "|" + testID }
        #endif
        return key
    }

    private func priceWindow(at date: Date) -> Date {
        let calendar = DailyFuelPrice.calendar
        let hour = calendar.component(.hour, from: date)
        return calendar.date(bySettingHour: (hour / 8) * 8, minute: 0, second: 0, of: date) ?? date
    }

    private func savedPrices(for key: String) async throws -> [SavedPriceSnapshot] {
        if let history = priceHistory[key] { return history }
        let storage = SnapshotDefaults(storage: defaults)
        let history: [SavedPriceSnapshot] = await withCheckedContinuation { continuation in
            priceDiskQueue.async {
                let saved = storage.storage.data(forKey: key)
                    .flatMap { try? JSONDecoder().decode([SavedPriceSnapshot].self, from: $0) } ?? []
                continuation.resume(returning: saved)
            }
        }
        try Task.checkCancellation()
        if let current = priceHistory[key] { return current }
        priceHistory[key] = history
        return history
    }

    func refreshPricesIfDue(retryingExpiredPrices: Bool = false) {
        guard usesSavedPriceWindows, !loading, origin != nil, let baseURL else { return }
        let key = priceHistoryKey(for: baseURL)
        let now = Date()
        guard priceHistory[key]?.first?.window != priceWindow(at: now) || (retryingExpiredPrices && !fresh),
              lastPriceAttempt[key].map({ now.timeIntervalSince($0) >= 300 }) ?? true else { return }
        refresh(retainVisibleResults: true)
    }

    private nonisolated static func nearbyPrices(_ statewide: FuelSnapshot, latitude: Double, longitude: Double, radius: Double) async throws -> FuelSnapshot {
        let task = Task.detached(priority: .userInitiated) {
            let origin = CLLocation(latitude: latitude, longitude: longitude)
            let matches = try statewide.stations.compactMap { station -> FuelStation? in
                try Task.checkCancellation()
                let distance = origin.distance(from: CLLocation(latitude: station.latitude, longitude: station.longitude)) / 1_000
                guard distance <= radius else { return nil }
                var nearby = station
                nearby.distanceKm = distance
                return nearby
            }.sorted {
                if $0.priceCents != $1.priceCents { return $0.priceCents < $1.priceCents }
                return ($0.distanceKm ?? .infinity) < ($1.distanceKm ?? .infinity)
            }
            return FuelSnapshot(stations: Array(matches.prefix(100)), fetchedAt: statewide.fetchedAt,
                                source: statewide.source, accessMode: statewide.accessMode, stale: statewide.stale,
                                warning: statewide.warning, total: matches.count)
        }
        return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    }

    private func comparisonContext(for mode: SearchMode) -> ComparisonContext {
        ComparisonContext(origin: origin,
                          destination: mode == .route ? destination?.placemark.coordinate : nil,
                          preferences: preferences,
                          excludedStationID: mode == .route ? excludedRouteStationID : nil)
    }

    private func rememberComparison() {
        guard visiblePriceMode == mode, let visibleContext else { return }
        comparisons[mode] = ComparisonState(
            context: visibleContext, snapshot: snapshot, selectedID: selectedID,
            explicitSelection: selectedDetailExpanded, trips: trips, routeStates: routeStates,
            candidates: routeCandidates, directRoute: directRoute, corridor: corridorStations,
            message: message, routeMessage: routeMessage,
            connectionUnavailable: priceConnectionUnavailable,
            interrupted: loading || calculating || pendingSelectedRouteID != nil
        )
    }

    func resumeComparison(_ requestedMode: SearchMode) {
        guard mode != requestedMode else { return }
        mode = requestedMode
        let context = comparisonContext(for: requestedMode)
        guard let saved = comparisons[requestedMode], saved.context == context else {
            refresh()
            return
        }
        cancelComparisonWork()
        visiblePriceMode = requestedMode
        visibleContext = context
        snapshot = saved.snapshot
        selectedID = saved.selectedID
        selectedDetailExpanded = saved.explicitSelection
        trips = saved.trips
        routeStates = saved.routeStates
        routeCandidates = saved.candidates
        directRoute = saved.directRoute
        corridorStations = saved.corridor
        message = saved.message
        routeMessage = saved.routeMessage
        priceConnectionUnavailable = saved.connectionUnavailable
        loading = false
        calculating = false
        if saved.interrupted {
            refresh(retainVisibleResults: true)
        } else {
            expireRecommendations()
            refreshPricesIfDue(retryingExpiredPrices: true)
        }
    }

    private func cancelComparisonWork() {
        queryTask?.cancel()
        routeTask?.cancel()
        selectedRouteTask?.cancel()
        generation = UUID()
        selectedRouteWorkID = UUID()
        pendingSelectedRouteID = nil
    }

    func refresh(forcePriceDownload: Bool = false, keepNearbySelection: Bool = false, retainVisibleResults: Bool = false) {
        cancelComparisonWork()
        let id = generation
        let context = comparisonContext(for: mode)
        let retainsResults = retainVisibleResults && visiblePriceMode == mode && visibleContext == context && snapshot != nil
        let sameQuery = visiblePriceMode == mode && visibleContext?.matchesStationQuery(context) == true
        let previousSelection = selectedID
        let hadExplicitSelection = selectedDetailExpanded
        selectedDetailExpanded = false
        let requestedMode = mode
        if !retainsResults {
            trips = [:]; routeStates = [:]; routeCandidates = []; routeMessage = ""
        } else {
            routeStates = routeStates.filter { $0.value != .pending }
        }
        calculating = false
        visibleContext = context
        visiblePriceMode = requestedMode
        guard let origin else { directRoute = nil; snapshot = nil; corridorStations = []; selectedID = nil; message = "Selecciona tu zona o usa el GPS."; loading = false; return }
        guard (-44 ... -10).contains(origin.latitude), (112...154).contains(origin.longitude) else { directRoute = nil; snapshot = nil; corridorStations = []; selectedID = nil; message = "La cobertura actual es NSW/ACT. Elige una zona de Australia."; loading = false; return }
        guard let baseURL else { directRoute = nil; snapshot = nil; corridorStations = []; selectedID = nil; message = "El servicio seguro de FuelPilot no está configurado en esta compilación."; loading = false; return }
        var components = URLComponents(url: baseURL.appendingPathComponent(mode == .route ? "api/stations/snapshot" : "api/stations"), resolvingAgainstBaseURL: false)!
        components.queryItems = mode == .route ? [URLQueryItem(name: "fuel", value: preferences.fuel.rawValue)] : [URLQueryItem(name: "lat", value: String(origin.latitude)), URLQueryItem(name: "lon", value: String(origin.longitude)), URLQueryItem(name: "fuel", value: preferences.fuel.rawValue), URLQueryItem(name: "radius", value: String(preferences.radius))]
        let url = components.url!; let cacheKey = url.absoluteString
        let requestedFuel = preferences.fuel.rawValue
        let radius = preferences.radius
        let useWindows = usesSavedPriceWindows
        let historyKey = priceHistoryKey(for: baseURL)
        let window = priceWindow(at: Date())
        if useWindows {
            components = URLComponents(url: baseURL.appendingPathComponent("api/stations/snapshot"), resolvingAgainstBaseURL: false)!
            components.queryItems = [URLQueryItem(name: "fuel", value: requestedFuel)]
        }
        let requestURL = components.url!
        if !sameQuery {
            directRoute = nil
            snapshot = nil
            corridorStations = []
            selectedID = keepNearbySelection ? previousSelection : nil
        } else {
            selectedID = previousSelection
        }
        selectedDetailExpanded = hadExplicitSelection && selectedID != nil
        let refreshStarted = ContinuousClock.now
        priceConnectionUnavailable = false
        loading = true; message = "Consultando FuelCheck…"
        queryTask = Task {
            do {
                let history = useWindows ? try await savedPrices(for: historyKey) : []
                try Task.checkCancellation()
                guard id == generation, requestedMode == mode else { return }
                let cached = history.first
                let recentAttempt = lastPriceAttempt[historyKey].map { Date().timeIntervalSince($0) < 300 } ?? false
                let raw: FuelSnapshot
                let currentWindowHasFreshPrices = cached.map { $0.window == window && $0.snapshot.isFresh } ?? false
                if let cached, !forcePriceDownload, currentWindowHasFreshPrices || recentAttempt {
                    var fallback = cached.snapshot
                    fallback.stale = cached.window != window || !cached.snapshot.isFresh
                    raw = fallback
                } else {
                    if let cached, requestedMode == .nearby, !retainsResults {
                        let savedNearby = try await Self.nearbyPrices(cached.snapshot, latitude: origin.latitude,
                                                                     longitude: origin.longitude, radius: radius)
                        try Task.checkCancellation()
                        guard id == generation, requestedMode == mode else { return }
                        snapshot = savedNearby
                    }
                    if useWindows { lastPriceAttempt[historyKey] = Date() }
                    do {
                        var request = URLRequest(url: requestURL); request.timeoutInterval = 25; request.cachePolicy = .reloadIgnoringLocalCacheData
                        request.setValue("application/json", forHTTPHeaderField: "Accept")
                        let requestStarted = ContinuousClock.now
                        let (data, response) = try await AppAttestationClient.shared.data(for: request)
                        let responseReceived = ContinuousClock.now
                        try Task.checkCancellation(); guard id == generation else { return }
                        guard let http = response as? HTTPURLResponse else { throw ServiceFailure("Respuesta no válida.") }
                        guard http.statusCode == 200 else {
                            let body = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
                            throw ServiceFailure(body?["error"] as? String ?? "FuelCheck no está disponible. Intenta de nuevo.")
                        }
                        let decodeStarted = ContinuousClock.now
                        let fetched = try await Task.detached(priority: .userInitiated) {
                            let snapshot = try JSONDecoder().decode(FuelSnapshot.self, from: data)
                            guard snapshot.stations.allSatisfy({ $0.fuel == requestedFuel && $0.priceCents.isFinite && $0.priceCents > 0 && (-44 ... -10).contains($0.latitude) && (112...154).contains($0.longitude) && (useWindows || requestedMode == .route || $0.distanceKm != nil) }) else {
                                throw ServiceFailure("El proveedor devolvió registros inválidos.")
                            }
                            return snapshot
                        }.value
                        try Task.checkCancellation()
                        guard id == generation, requestedMode == mode else { return }
                        logger.notice("Price snapshot mode=\(self.mode.rawValue, privacy: .public) bytes=\(data.count) request=\(String(describing: requestStarted.duration(to: responseReceived)), privacy: .public) decode=\(String(describing: decodeStarted.duration(to: .now)), privacy: .public)")
                        priceConnectionUnavailable = false
                        if let cached, !fetched.isFresh || fetched.stations.isEmpty {
                            var fallback = cached.snapshot
                            fallback.stale = true
                            raw = fallback
                        } else {
                            raw = fetched
                        }
                        if useWindows, fetched.isFresh, !fetched.stations.isEmpty {
                            let updated = Array(([SavedPriceSnapshot(window: window, snapshot: fetched)] + history).prefix(3))
                            priceHistory[historyKey] = updated
                            let storage = SnapshotDefaults(storage: defaults)
                            priceDiskQueue.async {
                                if let data = try? JSONEncoder().encode(updated) { storage.storage.set(data, forKey: historyKey) }
                            }
                        }
                    } catch {
                        try Task.checkCancellation()
                        if let failure = error as? URLError {
                            priceConnectionUnavailable = Self.isPriceConnectionFailure(failure)
                        }
                        guard let cached else { throw error }
                        var fallback = cached.snapshot
                        fallback.stale = true
                        raw = fallback
                        logger.error("Price window download failed; using saved prices")
                    }
                }
                var result = useWindows && requestedMode == .nearby
                    ? try await Self.nearbyPrices(raw, latitude: origin.latitude, longitude: origin.longitude, radius: radius)
                    : raw
                try Task.checkCancellation()
                guard id == generation, requestedMode == mode else { return }
                if useWindows, !result.isFresh { result.stale = true }
                if let warning = result.warning { logger.warning("Fuel snapshot warning: \(warning, privacy: .private)") }
                corridorStations = []
                snapshot = result
                if mode == .nearby { recordPrices(result.stations, in: result) }
                reconcileSelectedStation(with: result)
                if result.isFresh {
                    let storage = SnapshotDefaults(storage: defaults)
                    let snapshotToSave = result
                    priceDiskQueue.async {
                        if let data = try? JSONEncoder().encode(snapshotToSave) {
                            storage.storage.set(data, forKey: "snapshot.v2")
                            storage.storage.set(cacheKey, forKey: "snapshot.query.v2")
                        }
                    }
                }
                message = "\(result.stations.count) estaciones recibidas · \(result.source)" + (result.accessMode == "public-trial" ? " · acceso de prueba" : "") + (result.warning.map { " · \($0)" } ?? "")
                loading = false
                logger.notice("Prices ready after \(String(describing: refreshStarted.duration(to: .now)), privacy: .public)")
                calculateRoutes()
                if let selectedID, let selectedStation = stations.first(where: { $0.id == selectedID }) { select(selectedStation, explicit: false) }
            } catch {
                guard id == generation, !Task.isCancelled else { return }
                let storage = SnapshotDefaults(storage: defaults)
                let fallback: FuelSnapshot? = await withCheckedContinuation { continuation in
                    priceDiskQueue.async {
                        let cached = storage.storage.string(forKey: "snapshot.query.v2") == cacheKey
                            ? storage.storage.data(forKey: "snapshot.v2").flatMap { try? JSONDecoder().decode(FuelSnapshot.self, from: $0) }
                            : nil
                        continuation.resume(returning: cached)
                    }
                }
                guard id == generation, !Task.isCancelled else { return }
                loading = false
                if let fallback { snapshot = fallback }
                if var previous = snapshot {
                    previous.stale = true
                    snapshot = previous
                    reconcileSelectedStation(with: previous)
                }
                message = (error as? ServiceFailure)?.message ?? (error as? LocalizedError)?.errorDescription ?? "No se pudieron consultar los precios. Comprueba tu conexión."
                if snapshot != nil { message += " · Última consulta sin actualizar." }
                calculateRoutes()
                logger.error("Price refresh failed: \(self.message, privacy: .private)")
            }
        }
    }
    private func reconcileSelectedStation(with snapshot: FuelSnapshot) {
        guard let selectedID,
              !snapshot.stations.contains(where: { $0.id == selectedID && (!$0.membersOnly || preferences.costco) }) else { return }
        self.selectedID = nil
        selectedDetailExpanded = false
    }

    private static func isPriceConnectionFailure(_ error: URLError) -> Bool {
        switch error.code {
        case .notConnectedToInternet, .networkConnectionLost, .timedOut, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed:
            return true
        default:
            return false
        }
    }

    func calculateRoutes() {
        if directRoute != nil { directRoute = nil }
        routeTask?.cancel(); trips = [:]; routeMessage = ""; calculating = false
        guard let origin else { return }
        guard !loading else { return }
        guard snapshot != nil else { routeMessage = "Actualiza los precios antes de comparar."; return }
        guard mode != .route || destination != nil else { routeMessage = "Añade un destino para calcular el desvío."; return }
        let id = generation; let originItem = MKMapItem(placemark: MKPlacemark(coordinate: origin))
        let selectedMode = mode; let finalDestination = destination
        let selectedPreferences = preferences
        var candidates = automaticCandidates
        routeStates = Dictionary(uniqueKeysWithValues: candidates.map { ($0.id, .pending) })
        calculating = true
        routeMessage = selectedMode == .route ? "Buscando estaciones del corredor…" : "Calculando costes para estaciones candidatas…"
        let comparisonStarted = ContinuousClock.now
        routeTask = Task {
            do {
                let base: StationRouteLeg?
                if selectedMode == .route, let finalDestination {
                    do {
                        base = try await routeLeg(from: originItem, to: finalDestination)
                    } catch {
                        try Task.checkCancellation()
                        guard id == generation, let snapshot else { return }
                        let nearby = try await Self.nearbyPrices(snapshot, latitude: origin.latitude,
                                                                 longitude: origin.longitude, radius: selectedPreferences.radius)
                        try Task.checkCancellation()
                        guard id == generation else { return }
                        corridorStations = nearby.stations.filter { $0.id != excludedRouteStationID }
                        calculating = false
                        routeMessage = "No se pudo calcular la ruta. Se muestran estaciones cerca del origen."
                        return
                    }
                } else {
                    base = nil
                }
                if selectedMode == .route, let base {
                    try Task.checkCancellation(); guard id == generation else { return }
                    let count = base.polyline.pointCount
                    guard count >= 2 else { throw ServiceFailure("No hay geometría de ruta disponible.") }
                    let points = Array(UnsafeBufferPointer(start: base.polyline.points(), count: count))
                    let excludedID = excludedRouteStationID
                    let eligibleStations = (snapshot?.stations ?? []).filter {
                        $0.id != excludedID && (!$0.membersOnly || selectedPreferences.costco)
                    }
                    directRoute = base.polyline
                    let corridorStarted = ContinuousClock.now
                    let corridorTask = Task.detached(priority: .userInitiated) {
                        func corridorDistance(_ station: FuelStation) -> Double {
                            let point = MKMapPoint(station.coordinate)
                            var nearest = Double.infinity
                            for index in 0..<(count - 1) {
                                let a = points[index], b = points[index + 1]
                                let dx = b.x - a.x, dy = b.y - a.y
                                let length = dx * dx + dy * dy
                                let t = length == 0 ? 0 : max(0, min(1, ((point.x - a.x) * dx + (point.y - a.y) * dy) / length))
                                nearest = min(nearest, point.distance(to: MKMapPoint(x: a.x + t * dx, y: a.y + t * dy)))
                            }
                            return nearest
                        }
                        let distances = try eligibleStations.compactMap { station -> (FuelStation, Double)? in
                            try Task.checkCancellation()
                            let metres = corridorDistance(station)
                            guard metres <= 2000 else { return nil }
                            var measuredStation = station
                            measuredStation.distanceKm = metres / 1000
                            return (measuredStation, metres)
                        }
                        let nearest = distances.sorted { $0.1 == $1.1 ? $0.0.id < $1.0.id : $0.1 < $1.1 }
                        let cheapest = distances.sorted { $0.0.priceCents == $1.0.priceCents ? $0.0.id < $1.0.id : $0.0.priceCents < $1.0.priceCents }
                        return (nearest, cheapest)
                    }
                    let (nearest, cheapest) = try await withTaskCancellationHandler {
                        try await corridorTask.value
                    } onCancel: {
                        corridorTask.cancel()
                    }
                    try Task.checkCancellation()
                    guard id == generation else { return }
                    logger.notice("Corridor input=\(eligibleStations.count) matches=\(nearest.count) filter=\(String(describing: corridorStarted.duration(to: .now)), privacy: .public)")
                    corridorStations = nearest.map { $0.0 }
                    if let selectedID, !corridorStations.contains(where: { $0.id == selectedID }) {
                        self.selectedID = nil
                        selectedDetailExpanded = false
                    }
                    var seen = Set<String>()
                    candidates = (Array(cheapest.prefix(4)) + Array(nearest.prefix(4)) + nearest).filter { seen.insert($0.0.id).inserted }.prefix(8).map { $0.0 }
                    routeCandidates = candidates
                    routeStates = Dictionary(uniqueKeysWithValues: candidates.map { ($0.id, .pending) })
                    routeMessage = candidates.isEmpty ? "No encontramos estaciones en el corredor." : "Calculando costes para candidatas…"
                }
                var failures = 0
                var remaining = candidates.makeIterator()
                try await withThrowingTaskGroup(of: (FuelStation, StationTrip?).self) { group in
                    func enqueueNext() {
                        guard let station = remaining.next() else { return }
                        group.addTask { @MainActor in
                            do {
                                let trip = try await self.calculateTrip(for: station, source: originItem, baseRoute: base, mode: selectedMode, destination: finalDestination, preferences: selectedPreferences, contextID: id)
                                return (station, trip)
                            } catch is CancellationError {
                                throw CancellationError()
                            } catch {
                                self.logger.warning("Station route failed for \(station.id, privacy: .private): \(String(describing: error), privacy: .private)")
                                return (station, nil)
                            }
                        }
                    }
                    enqueueNext()
                    enqueueNext()
                    for try await (station, trip) in group {
                        let stationID = station.id
                        try Task.checkCancellation()
                        guard id == generation else {
                            group.cancelAll()
                            return
                        }
                        if let trip {
                            if !candidates.contains(where: { trips[$0.id] != nil }) {
                                logger.notice("First candidate cost ready after \(String(describing: comparisonStarted.duration(to: .now)), privacy: .public)")
                            }
                            trips[stationID] = trip.repriced(at: station.priceCents, preferences: preferences)
                            routeStates[stationID] = trip.exceedsDetourLimit ? .exceedsDetourLimit : .available
                        } else {
                            failures += 1
                            routeStates[stationID] = .unavailable
                        }
                        enqueueNext()
                    }
                }
                guard id == generation, !Task.isCancelled else { return }
                calculating = false
                if selectedID == nil { selectedID = ranked.first?.id }
                if let committed = committedRouteStop, selected?.id == committed.id,
                   routeStates[committed.id] == nil, routePriceObservation(for: committed)?.isFresh == true {
                    select(committed, explicit: false)
                }
                logger.notice("Candidate comparison finished after \(String(describing: comparisonStarted.duration(to: .now)), privacy: .public)")
                let compared = candidates.filter { trips[$0.id] != nil }.count
                if selectedMode == .route && candidates.isEmpty {
                    routeMessage = "No encontramos estaciones en el corredor."
                } else {
                    routeMessage = "Rutas calculadas: \(compared)/\(candidates.count) candidatas"
                    if failures > 0 { routeMessage += " · Hay candidatas sin ruta calculada" }
                    if selectedMode == .route && ranked.isEmpty { routeMessage += " · Ninguna parada elegible" }
                }
            } catch {
                guard id == generation, !Task.isCancelled else { return }
                for station in candidates where routeStates[station.id] == .pending { routeStates[station.id] = .unavailable }
                calculating = false; routeMessage = "No se pudo completar la comparación. Puedes abrir la estación en Apple Maps."
                logger.error("Route comparison failed: \(String(describing: error), privacy: .private)")
            }
        }
    }
    private func routeLeg(from source: MKMapItem, to destination: MKMapItem) async throws -> StationRouteLeg {
        try Task.checkCancellation()
        guard routeProvider is AppleStationRouteProvider else {
            return try await routeProvider.route(from: source, to: destination)
        }
        // All cached legs use the provider's current automobile routing configuration.
        let origin = source.placemark.coordinate
        let end = destination.placemark.coordinate
        let key = RouteLegKey(originLatitude: origin.latitude, originLongitude: origin.longitude,
                              destinationLatitude: end.latitude, destinationLongitude: end.longitude)
        if let cached = routeLegCache[key], cached.expires > .now {
            logger.debug("MapKit route leg reused")
            return cached.leg
        }
        logger.debug("MapKit route leg requested")
        let leg = try await routeProvider.route(from: source, to: destination)
        try Task.checkCancellation()
        let now = ContinuousClock.now
        routeLegCache = routeLegCache.filter { $0.value.expires > now }
        if routeLegCache.count >= 96, let oldest = routeLegCache.min(by: { $0.value.expires < $1.value.expires }) {
            routeLegCache.removeValue(forKey: oldest.key)
        }
        routeLegCache[key] = (leg, now.advanced(by: .seconds(90)))
        return leg
    }

    private func calculateTrip(for station: FuelStation) async throws -> StationTrip {
        guard let origin, hasComparisonPrices else { throw CancellationError() }
        guard mode != .route || destination != nil else { throw ServiceFailure("Añade un destino para calcular el desvío.") }
        let contextID = generation
        let source = MKMapItem(placemark: MKPlacemark(coordinate: origin))
        let selectedMode = mode
        let finalDestination = destination
        let selectedPreferences = preferences
        let baseRoute = selectedMode == .route ? try await routeLeg(from: source, to: finalDestination!) : nil
        try Task.checkCancellation(); guard generation == contextID else { throw CancellationError() }
        return try await calculateTrip(
            for: station,
            source: source,
            baseRoute: baseRoute,
            mode: selectedMode,
            destination: finalDestination,
            preferences: selectedPreferences,
            contextID: contextID
        )
    }
    private func calculateTrip(for station: FuelStation, source: MKMapItem, baseRoute: StationRouteLeg?, mode selectedMode: SearchMode, destination finalDestination: MKMapItem?, preferences selectedPreferences: VehiclePreferences, contextID: UUID) async throws -> StationTrip {
        guard selectedMode != .route || finalDestination != nil else { throw ServiceFailure("Añade un destino para calcular el desvío.") }
        let outward = try await routeLeg(from: source, to: station.mapItem)
        try Task.checkCancellation(); guard generation == contextID else { throw CancellationError() }
        let onward = try await routeLeg(from: station.mapItem, to: selectedMode == .route ? finalDestination! : source)
        try Task.checkCancellation(); guard generation == contextID else { throw CancellationError() }
        let metres = max(0, outward.distance + onward.distance - (baseRoute?.distance ?? 0))
        let seconds = max(0, outward.expectedTravelTime + onward.expectedTravelTime - (baseRoute?.expectedTravelTime ?? 0))
        let exceeds = selectedMode == .route && seconds / 60 > selectedPreferences.maxDetour
        guard let cost = FuelCost.calculate(priceCents: station.priceCents, litres: selectedPreferences.litres, consumption: selectedPreferences.consumption, metres: metres) else { throw ServiceFailure("Sin ruta") }
        return StationTrip(routes: [outward.polyline, onward.polyline], distance: metres, duration: seconds, cost: cost, exceedsDetourLimit: exceeds)
    }
    func navigate(_ station: FuelStation, fromSavedList: Bool = false) {
        let observation = fromSavedList
            ? savedPrice(for: station)
            : stations.first { $0.id == station.id && $0.fuel == station.fuel }.flatMap { priceObservation(for: $0) }
        let current = observation?.isFresh == true ? observation?.station : nil
        let trip = fromSavedList ? nil : current.flatMap { trips[$0.id] }
        let validTrip = trip.flatMap { $0.exceedsDetourLimit ? nil : $0 }
        let baseline = validTrip == nil ? nil : comparisonReference(for: station)
        let baselineTrip = baseline.flatMap { trips[$0.id] }
        let state: String
        if current == nil { state = "no_current_price" }
        else if !fromSavedList, let routeState = routeStates[station.id] { state = String(describing: routeState) }
        else { state = "not_calculated" }
        let record = NavigationRecord(
            id: UUID(), recordedAt: Date(), stationID: station.id, stationName: station.name,
            stationAddress: station.address, fuel: station.fuel,
            mode: mode.rawValue, litresPlanned: preferences.litres, consumption: preferences.consumption,
            priceCents: current?.priceCents, priceReportedAt: current?.reportedAt,
            snapshotFetchedAt: current == nil ? nil : observation?.consultedAt.map { ISO8601DateFormatter().string(from: $0) }, routeState: state,
            distanceMetres: trip?.distance, durationSeconds: trip?.duration,
            totalAUD: validTrip.map { Double($0.cost.totalInCents) / 100 },
            recommendedStationID: current == nil || fromSavedList ? nil : ranked.first?.id,
            referenceName: baseline?.name,
            referenceTotalAUD: baselineTrip.map { Double($0.cost.totalInCents) / 100 },
            referenceDurationSeconds: baselineTrip?.duration,
            savingAUD: baseline.flatMap { reference in comparisonDifferenceCents(for: station, reference: reference).map { Double($0) / 100 } }
        )
        do { navigationHistory = try NavigationJournal(defaults: defaults).append(record); journalError = nil }
        catch {
            journalError = "No se pudo guardar esta navegación. Los registros anteriores se conservan."
            logger.error("Navigation record could not be saved: \(String(describing: error), privacy: .private)")
        }
        openDrivingDirections(to: station.mapItem)
    }

    func excludeRouteStation(_ stationID: String?) {
        excludedRouteStationID = stationID
    }

    func startFuelTrip(at station: FuelStation) {
        guard mode == .route, let destination else { return }
        let current = fresh ? stations.first { $0.id == station.id && $0.fuel == station.fuel } : nil
        if current == nil, let trip = activeRouteTrip,
           trip.station.id == station.id, trip.station.fuel == station.fuel {
            navigate(trip.station)
            return
        }
        let coordinate = destination.placemark.coordinate
        let trip = ActiveFuelTrip(
            id: UUID(), station: current ?? station, destinationName: destination.name ?? "Destino",
            destinationLatitude: coordinate.latitude, destinationLongitude: coordinate.longitude,
            priceConsultedAt: current == nil ? nil : snapshot?.retrievalDate
        )
        do {
            defaults.set(try JSONEncoder().encode(trip), forKey: ActiveFuelTrip.storageKey)
            activeFuelTrip = trip
            excludedRouteStationID = nil
            selectedID = station.id
            selectedDetailExpanded = false
            activeTripError = nil
            navigate(trip.station)
        } catch {
            activeTripError = "No se pudo guardar el viaje. Intenta de nuevo."
        }
    }

    func finishFuelTrip() {
        defaults.removeObject(forKey: ActiveFuelTrip.storageKey)
        activeFuelTrip = nil
        activeTripError = nil
    }

    func openDrivingDirections(to item: MKMapItem) {
        let options: [String: Any] = [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeDriving]
        mapOpener(item, options)
        #if DEBUG
        if capturesMapOpens, let payload = defaults.dictionary(forKey: "debug.last-map-open.v1") {
            debugLastMapPayload = "\(payload["name"] ?? "")|\(payload["latitude"] ?? "")|\(payload["longitude"] ?? "")|\(payload["directionsMode"] ?? "")"
        }
        #endif
    }
    func navigateSelected() {
        guard let station = selected else { return }
        navigate(station)
    }
    func routeMessage(for station: FuelStation) -> String {
        guard hasComparisonPrices else { return "No hay precios guardados para comparar." }
        return switch routeStates[station.id] {
        case .pending: "Calculando ruta para esta estación…"
        case .available: "Ruta calculada para esta estación."
        case .unavailable: mode == .route && destination == nil ? "Añade un destino para calcular el desvío." : "Ruta no disponible para esta estación. Puedes navegar igualmente."
        case .exceedsDetourLimit: "Desvío sobre el máximo · no elegible para la recomendación."
        case nil: routeMessage
        }
    }
    func searchPlaces(_ query: String) async throws -> [PlaceResult] {
        #if DEBUG
        if ProcessInfo.processInfo.environment["FUELPILOT_FIXTURE_MODE"] == "1" {
            if query == "Consulta anterior" {
                await Task.detached { try? await Task.sleep(for: .seconds(12)) }.value
            }
            if query == "Consulta vacía" { return [] }
            if query == "Consulta fallida" { throw URLError(.notConnectedToInternet) }
            let coordinate = query == "Origen" ? CLLocationCoordinate2D(latitude: -35.2809, longitude: 149.13) :
                CLLocationCoordinate2D(latitude: -35.27, longitude: 149.15)
            let place = MKMapItem(placemark: MKPlacemark(coordinate: coordinate))
            place.name = query + " de prueba"
            return [PlaceResult(item: place)]
        }
        #endif
        let request = MKLocalSearch.Request(); request.naturalLanguageQuery = query
        if let origin { request.region = MKCoordinateRegion(center: origin, latitudinalMeters: 50000, longitudinalMeters: 50000) }
        let search = MKLocalSearch(request: request)
        let response = try await search.start()
        try Task.checkCancellation()
        return response.mapItems.map { PlaceResult(item: $0) }
    }
}
private struct ServiceFailure: Error { let message: String; init(_ message: String) { self.message = message } }

#if DEBUG
/// Deterministic route adapter enabled only when a Debug app is launched with
/// FUELPILOT_FIXTURE_MODE=1. Optional JSON response controls are keyed by target longitude.
private struct DebugStationRouteProvider: StationRouteProviding {
    private struct ControlledResponse: Decodable {
        let distance: Double
        let expectedTravelTime: Double
        let coordinates: [[Double]]
    }
    private struct GateEnvelope: Decodable { let distance: Double; let expectedTravelTime: Double; let coordinates: [[Double]] }
    func route(from: MKMapItem, to: MKMapItem) async throws -> StationRouteLeg {
        let destination = to.placemark.coordinate
        if let endpoint = ProcessInfo.processInfo.environment["FUELPILOT_FIXTURE_ROUTE_CONTROL_URL"],
           let url = Self.routeURL(endpoint, from: from.placemark.coordinate, to: destination) {
            // The callback task is intentionally not attached to caller cancellation.
            // Tests can release a stale request later and prove the store rejects it.
            let sourceLatitude = from.placemark.coordinate.latitude
            let sourceLongitude = from.placemark.coordinate.longitude
            let (data, _) = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<(Data, URLResponse), Error>) in
                URLSession.shared.dataTask(with: url) { data, response, error in
                    let http = response as? HTTPURLResponse
                    NotificationCenter.default.post(name: .fuelPilotDebugRouteResponse, object: nil, userInfo: [
                        "requestID": http?.value(forHTTPHeaderField: "x-route-id") ?? "",
                        "status": String(http?.statusCode ?? -1),
                        "fromLatitude": String(format: "%.4f", sourceLatitude),
                        "fromLongitude": String(format: "%.4f", sourceLongitude),
                        "toLatitude": String(format: "%.4f", destination.latitude),
                        "toLongitude": String(format: "%.4f", destination.longitude),
                    ])
                    if let error { continuation.resume(throwing: error); return }
                    guard let http, (200..<300).contains(http.statusCode), let data else {
                        continuation.resume(throwing: NSError(domain: "FuelPilot.DebugRoute", code: http?.statusCode ?? 2)); return
                    }
                    continuation.resume(returning: (data, http))
                }.resume()
            }
            let controlled = try JSONDecoder().decode(ControlledResponse.self, from: data)
            let coordinates = controlled.coordinates.map { CLLocationCoordinate2D(latitude: $0[0], longitude: $0[1]) }
            var points = coordinates
            return StationRouteLeg(distance: controlled.distance, expectedTravelTime: controlled.expectedTravelTime, polyline: MKPolyline(coordinates: &points, count: points.count))
        }
        if let raw = ProcessInfo.processInfo.environment["FUELPILOT_FIXTURE_ROUTE_BEHAVIOUR"],
           let data = raw.data(using: .utf8),
           let controls = try? JSONDecoder().decode([String: GateEnvelope].self, from: data),
           let control = controls[String(format: "%.4f", destination.longitude)] {
            let coordinates = control.coordinates.map { CLLocationCoordinate2D(latitude: $0[0], longitude: $0[1]) }
            var points = coordinates
            return StationRouteLeg(distance: control.distance, expectedTravelTime: control.expectedTravelTime, polyline: MKPolyline(coordinates: &points, count: points.count))
        }
        let source = from.placemark.coordinate
        let metres = Self.distance(source, destination) * 1.3
        let midpoint = CLLocationCoordinate2D(latitude: (source.latitude + destination.latitude) / 2, longitude: (source.longitude + destination.longitude) / 2)
        var points = [source, midpoint, destination]
        let polyline = MKPolyline(coordinates: &points, count: points.count)
        return StationRouteLeg(distance: metres, expectedTravelTime: metres / 13.9, polyline: polyline)
    }
    private static func routeURL(_ endpoint: String, from: CLLocationCoordinate2D, to: CLLocationCoordinate2D) -> URL? {
        guard var components = URLComponents(string: endpoint) else { return nil }
        components.queryItems = [
            URLQueryItem(name: "fromLat", value: String(format: "%.6f", from.latitude)),
            URLQueryItem(name: "fromLon", value: String(format: "%.6f", from.longitude)),
            URLQueryItem(name: "toLat", value: String(format: "%.6f", to.latitude)),
            URLQueryItem(name: "toLon", value: String(format: "%.6f", to.longitude)),
        ]
        return components.url
    }
    private static func distance(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
        let radius = 6_371_000.0
        let p1 = a.latitude * .pi / 180, p2 = b.latitude * .pi / 180
        let dp = (b.latitude - a.latitude) * .pi / 180, dl = (b.longitude - a.longitude) * .pi / 180
        let h = sin(dp / 2) * sin(dp / 2) + cos(p1) * cos(p2) * sin(dl / 2) * sin(dl / 2)
        return radius * 2 * atan2(sqrt(h), sqrt(1 - h))
    }
}
#endif
