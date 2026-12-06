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
enum AppTab: String, CaseIterable { case search = "Buscar", route = "Mi ruta", saved = "Guardadas", profile = "Vehículo" }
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
enum FuelDisplay {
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

    static func reportedDate(_ value: String) -> String? {
        let timestamp = fractionalISODate.date(from: value) ?? isoDate.date(from: value)
            ?? providerDates.lazy.compactMap { $0.date(from: value) }.first
        return timestamp.map(date)
    }

    static func alertInput(_ thousandths: Int) -> String {
        let whole = thousandths / 1000
        let decimals = String(format: "%03d", thousandths % 1000)
        return "\(whole).\(decimals)"
    }

    static func litrePrice(_ dollars: Double, includesUnit: Bool = true) -> String {
        let amount = dollars.formatted(.currency(code: "AUD").precision(.fractionLength(3)).locale(Locale(identifier: "en_AU")))
        return includesUnit ? "\(amount)/L" : amount
    }
}
struct FuelSnapshot: Codable {
    let stations: [FuelStation]
    let fetchedAt: String
    let source: String
    let accessMode: String
    var stale: Bool
    let warning: String?
    let total: Int
    var retrievalDate: Date? {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.date(from: fetchedAt) ?? ISO8601DateFormatter().date(from: fetchedAt)
    }
    var isFresh: Bool { guard !stale, let d = retrievalDate else { return false }; return FuelFreshness.isUsable(retrievedAt: d, now: Date()) }
}
struct VehiclePreferences: Codable {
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
    static let shared: FuelPilotStore = {
        #if DEBUG
        if ProcessInfo.processInfo.environment["FUELPILOT_FIXTURE_MODE"] == "1" {
            let captureMaps = ProcessInfo.processInfo.environment["FUELPILOT_FIXTURE_CAPTURE_MAPS"] == "1"
            let opener: (MKMapItem, [String: Any]) -> Void = captureMaps ? { item, options in
                let coordinate = item.placemark.coordinate
                UserDefaults.standard.set([
                    "name": item.name ?? "",
                    "latitude": coordinate.latitude,
                    "longitude": coordinate.longitude,
                    "directionsMode": options[MKLaunchOptionsDirectionsModeKey] as? String ?? "",
                ], forKey: "debug.last-map-open.v1")
            } : { item, options in item.openInMaps(launchOptions: options) }
            return FuelPilotStore(routeProvider: DebugStationRouteProvider(), mapOpener: opener, capturesMapOpens: captureMaps)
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
    @Published private(set) var snapshot: FuelSnapshot?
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
    @Published var mode: SearchMode = .nearby
    @Published private(set) var origin: CLLocationCoordinate2D?
    @Published private(set) var originName = "Elige una zona o usa el GPS"
    @Published private(set) var originIsGPS = false
    private(set) var originTimestamp: Date?
    @Published var destination: MKMapItem?
    let serverURL: String
    private let routeProvider: any StationRouteProviding
    private let mapOpener: (MKMapItem, [String: Any]) -> Void
    private let capturesMapOpens: Bool
    @Published private(set) var routeCandidates: [FuelStation] = []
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
        saved = defaults.data(forKey: "saved.v2").flatMap { try? JSONDecoder().decode([FuelStation].self, from: $0) } ?? []
        do { navigationHistory = try NavigationJournal(defaults: defaults).read() }
        catch { journalError = "No se pudo leer el historial. Los datos anteriores se conservan." }
        do { let library = try routeLibrary.read(); recentRoutes = library.recents; favoriteRoutes = library.favorites }
        catch { routeLibraryError = "No se pudo leer rutas guardadas. Los datos anteriores se conservan." }
        let configuredURL = Self.configuredServiceURL()
        serverURL = configuredURL?.contains("$(") == false ? (configuredURL ?? "") : ""
        // Never keep an old ChatGPT Sites endpoint or any browser-session state.
        defaults.removeObject(forKey: "server.v2")
        #if DEBUG
        if ProcessInfo.processInfo.environment["FUELPILOT_FIXTURE_ROUTE_MODE"] == "1" {
            mode = .route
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
    var stations: [FuelStation] { (mode == .route ? corridorStations : (snapshot?.stations ?? [])).filter { !$0.membersOnly || preferences.costco } }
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
    var fresh: Bool { snapshot?.isFresh == true }
    var userMessage: String {
        if loading { return "Consultando precios…" }
        if fresh { return "Precios actualizados." }
        if snapshot != nil { return "Precios sin actualizar. Actualiza para volver a comparar." }
        guard let origin else { return "Selecciona tu zona o usa el GPS." }
        if !(-44 ... -10).contains(origin.latitude) || !(112...154).contains(origin.longitude) { return "La cobertura disponible es NSW/ACT." }
        return "No se pudieron actualizar los precios. Intenta de nuevo."
    }
    var currentRouteIsFavorite: Bool {
        guard let destination, origin != nil else { return false }
        let route = makeSavedRoute(destination)
        return favoriteRoutes.contains { $0.identityKey == route.identityKey }
    }
    var selected: FuelStation? { stations.first { $0.id == selectedID } ?? ranked.first ?? stations.first }
    var automaticCandidates: [FuelStation] {
        if mode == .route { return routeCandidates }
        let cheapest = stations.sorted { $0.priceCents < $1.priceCents }.prefix(3)
        let nearest = stations.sorted { ($0.distanceKm ?? .infinity) < ($1.distanceKm ?? .infinity) }.prefix(3)
        var seen = Set<String>()
        return (Array(cheapest) + Array(nearest)).filter { seen.insert($0.id).inserted }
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
        guard station.id != reference.id,
              let selectedTrip = trips[station.id], !selectedTrip.exceedsDetourLimit,
              let referenceTrip = trips[reference.id], !referenceTrip.exceedsDetourLimit else { return nil }
        return Int(referenceTrip.cost.totalInCents - selectedTrip.cost.totalInCents)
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
            "selectedPrice": fresh ? (selected?.price ?? "—") : "—",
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
    var alertServiceURL: URL? { baseURL }
    func selectFuel(_ fuel: FuelType) {
        var candidate = preferences
        candidate.fuel = fuel
        savePreferences(candidate)
    }
    @discardableResult
    func savePreferences(_ candidate: VehiclePreferences? = nil) -> Bool {
        let proposed = candidate ?? preferences
        guard proposed.isValid, baseURL != nil else { message = "Revisa los valores. El servicio seguro de FuelPilot no está configurado."; return false }
        preferences = proposed
        defaults.set(try? JSONEncoder().encode(preferences), forKey: "vehicle.v2")
        refresh()
        return true
    }
    func expireRecommendations() {
        guard snapshot != nil, !fresh, snapshot?.stale == false else { return }
        snapshot?.stale = true
        generation = UUID()
        selectedDetailExpanded = false
        routeTask?.cancel(); selectedRouteTask?.cancel(); selectedRouteWorkID = UUID(); pendingSelectedRouteID = nil
        trips = [:]
        routeStates = [:]
        calculating = false
        routeMessage = "Precios sin actualizar. Pulsa actualizar para volver a comparar."
    }
    func toggleSaved(_ station: FuelStation) {
        if saved.contains(where: { $0.id == station.id }) {
            saved.removeAll { $0.id == station.id }
            PriceAlertService.shared.remove(stationID: station.id)
        } else { saved.append(station) }
        defaults.set(try? JSONEncoder().encode(saved), forKey: "saved.v2")
    }
    func setOrigin(_ point: CLLocationCoordinate2D, name: String, gpsTimestamp: Date? = nil) {
        origin = point; originName = name; originTimestamp = gpsTimestamp; originIsGPS = gpsTimestamp != nil; refresh()
        if routeSearchPending { recordCurrentRouteSearch(); routeSearchPending = false }
    }
    func destinationChosenByUser() { routeSearchPending = true; if origin != nil { recordCurrentRouteSearch(); routeSearchPending = false } }
    func requestRouteComparison() { routeSearchPending = true; if origin != nil { recordCurrentRouteSearch(); routeSearchPending = false } }
    func recordCurrentRouteSearch() {
        guard mode == .route, origin != nil, let destination else { return }
        do { recentRoutes = try routeLibrary.record(makeSavedRoute(destination)); routeLibraryError = nil }
        catch { routeLibraryError = "No se pudo guardar la búsqueda. Los datos anteriores se conservan." }
    }
    func saveCurrentRoute() {
        guard mode == .route, origin != nil, let destination else { routeLibraryError = "Elige un origen y un destino antes de guardar la ruta."; return }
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
        routeSearchPending = false
        let item = MKMapItem(placemark: MKPlacemark(coordinate: CLLocationCoordinate2D(latitude: route.destinationLatitude, longitude: route.destinationLongitude))); item.name = route.destinationName; destination = item; mode = .route
        if route.originPolicy == .manual, let lat = route.originLatitude, let lon = route.originLongitude { setOrigin(CLLocationCoordinate2D(latitude: lat, longitude: lon), name: route.originName ?? "Zona seleccionada") }
        else { origin = nil; originName = "Elige una zona o usa el GPS"; originTimestamp = nil; originIsGPS = false; routeSearchPending = true; refresh() }
        if route.originPolicy == .manual { recordCurrentRouteSearch() }; return route.originPolicy == .gps
    }
    func clearDestination() { routeSearchPending = false; destination = nil; if mode == .route { mode = .nearby }; refresh() }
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
        guard let current = stations.first(where: { $0.id == station.id }) else { return }
        if explicit { selectedDetailExpanded = true }
        if selectedID == current.id, routeStates[current.id] == .pending { return }
        if let pendingID = pendingSelectedRouteID {
            selectedRouteTask?.cancel(); selectedRouteWorkID = UUID(); pendingSelectedRouteID = nil
            if routeStates[pendingID] == .pending { routeStates.removeValue(forKey: pendingID) }
        }
        selectedID = current.id
        guard fresh else { return }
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
                self.trips[current.id] = trip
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
    func refresh() {
        queryTask?.cancel(); routeTask?.cancel(); let id = UUID(); generation = id
        selectedDetailExpanded = false
        let previousSelection = selectedID
        snapshot = nil; trips = [:]; routeStates = [:]; routeCandidates = []; corridorStations = []; selectedRouteTask?.cancel(); selectedRouteWorkID = UUID(); pendingSelectedRouteID = nil; routeMessage = ""; calculating = false
        guard let origin else { selectedID = nil; message = "Selecciona tu zona o usa el GPS."; loading = false; return }
        guard (-44 ... -10).contains(origin.latitude), (112...154).contains(origin.longitude) else { selectedID = nil; message = "La cobertura actual es NSW/ACT. Elige una zona de Australia."; loading = false; return }
        guard let baseURL else { selectedID = nil; message = "El servicio seguro de FuelPilot no está configurado en esta compilación."; loading = false; return }
        var components = URLComponents(url: baseURL.appendingPathComponent(mode == .route ? "api/stations/snapshot" : "api/stations"), resolvingAgainstBaseURL: false)!
        components.queryItems = mode == .route ? [URLQueryItem(name: "fuel", value: preferences.fuel.rawValue)] : [URLQueryItem(name: "lat", value: String(origin.latitude)), URLQueryItem(name: "lon", value: String(origin.longitude)), URLQueryItem(name: "fuel", value: preferences.fuel.rawValue), URLQueryItem(name: "radius", value: String(preferences.radius))]
        let url = components.url!; let cacheKey = url.absoluteString
        let destinationKey = destination.map { "\($0.placemark.coordinate.latitude),\($0.placemark.coordinate.longitude)" } ?? "none"
        let routeOriginKey = mode == .route ? "|origin=\(origin.latitude),\(origin.longitude)" : ""
        let selectionContextKey = "\(cacheKey)|mode=\(mode.rawValue)\(routeOriginKey)|destination=\(destinationKey)"
        if defaults.string(forKey: "snapshot.selection-context.v1") != selectionContextKey { selectedID = nil }
        else { selectedID = previousSelection }
        loading = true; message = "Consultando FuelCheck…"
        queryTask = Task {
            do {
                var request = URLRequest(url: url); request.timeoutInterval = 25; request.cachePolicy = .reloadIgnoringLocalCacheData
                request.setValue("application/json", forHTTPHeaderField: "Accept")
                let (data, response) = try await AppAttestationClient.shared.data(for: request)
                try Task.checkCancellation(); guard id == generation else { return }
                guard let http = response as? HTTPURLResponse else { throw ServiceFailure("Respuesta no válida.") }
                guard http.statusCode == 200 else {
                    let body = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
                    throw ServiceFailure(body?["error"] as? String ?? "FuelCheck no está disponible. Intenta de nuevo.")
                }
                let result = try JSONDecoder().decode(FuelSnapshot.self, from: data)
                guard result.stations.allSatisfy({ $0.fuel == preferences.fuel.rawValue && $0.priceCents.isFinite && $0.priceCents > 0 && (-44 ... -10).contains($0.latitude) && (112...154).contains($0.longitude) && (mode == .route || $0.distanceKm != nil) }) else { throw ServiceFailure("El proveedor devolvió registros inválidos.") }
                if let warning = result.warning { logger.warning("Fuel snapshot warning: \(warning, privacy: .private)") }
                snapshot = result
                if let selectedID, !result.stations.contains(where: { $0.id == selectedID && (!$0.membersOnly || preferences.costco) }) { self.selectedID = nil }
                defaults.set(data, forKey: "snapshot.v2"); defaults.set(cacheKey, forKey: "snapshot.query.v2"); defaults.set(selectionContextKey, forKey: "snapshot.selection-context.v1")
                message = "\(result.stations.count) estaciones recibidas · \(result.source)" + (result.accessMode == "public-trial" ? " · acceso de prueba" : "") + (result.warning.map { " · \($0)" } ?? "")
                loading = false
                calculateRoutes()
                if let selectedID, let selectedStation = stations.first(where: { $0.id == selectedID }) { select(selectedStation, explicit: false) }
            } catch {
                guard id == generation, !Task.isCancelled else { return }
                loading = false
                if defaults.string(forKey: "snapshot.query.v2") == cacheKey, let data = defaults.data(forKey: "snapshot.v2"), var cached = try? JSONDecoder().decode(FuelSnapshot.self, from: data) { cached.stale = true; snapshot = cached }
                message = (error as? ServiceFailure)?.message ?? (error as? LocalizedError)?.errorDescription ?? "No se pudieron consultar los precios. Comprueba tu conexión."
                if snapshot != nil { message += " · Última consulta sin actualizar." }
                logger.error("Price refresh failed: \(self.message, privacy: .private)")
            }
        }
    }
    func calculateRoutes() {
        routeTask?.cancel(); trips = [:]; routeMessage = ""; calculating = false
        guard let origin else { return }
        guard fresh else { routeMessage = "Actualiza los precios antes de comparar."; return }
        guard mode != .route || destination != nil else { routeMessage = "Añade un destino para calcular el desvío."; return }
        let id = generation; let originItem = MKMapItem(placemark: MKPlacemark(coordinate: origin))
        let selectedMode = mode; let finalDestination = destination
        let selectedPreferences = preferences
        var candidates = automaticCandidates
        routeStates = Dictionary(uniqueKeysWithValues: candidates.map { ($0.id, .pending) })
        calculating = true
        routeMessage = selectedMode == .route ? "Buscando estaciones del corredor…" : "Calculando costes para estaciones candidatas…"
        routeTask = Task {
            do {
                let base: StationRouteLeg?
                if selectedMode == .route, let finalDestination { base = try await routeProvider.route(from: originItem, to: finalDestination) } else { base = nil }
                if selectedMode == .route, let base {
                    try Task.checkCancellation(); guard id == generation else { return }
                    let points = base.polyline.points()
                    let count = base.polyline.pointCount
                    guard count >= 2 else { throw ServiceFailure("No hay geometría de ruta disponible.") }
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
                    let distances = (snapshot?.stations ?? []).filter { !$0.membersOnly || selectedPreferences.costco }.compactMap { station -> (FuelStation, Double)? in
                        let metres = corridorDistance(station)
                        guard metres <= 2000 else { return nil }
                        var measuredStation = station
                        measuredStation.distanceKm = metres / 1000
                        return (measuredStation, metres)
                    }
                    let nearest = distances.sorted { $0.1 == $1.1 ? $0.0.id < $1.0.id : $0.1 < $1.1 }
                    let cheapest = distances.sorted { $0.0.priceCents == $1.0.priceCents ? $0.0.id < $1.0.id : $0.0.priceCents < $1.0.priceCents }
                    corridorStations = nearest.map { $0.0 }
                    if let selectedID, !corridorStations.contains(where: { $0.id == selectedID }) { self.selectedID = nil }
                    var seen = Set<String>()
                    candidates = (Array(cheapest.prefix(4)) + Array(nearest.prefix(4)) + nearest).filter { seen.insert($0.0.id).inserted }.prefix(8).map { $0.0 }
                    routeCandidates = candidates
                    routeStates = Dictionary(uniqueKeysWithValues: candidates.map { ($0.id, .pending) })
                    routeMessage = candidates.isEmpty ? "No encontramos estaciones en el corredor." : "Calculando costes para candidatas…"
                }
                var failures = 0
                for station in candidates {
                    try Task.checkCancellation(); guard id == generation else { return }
                    routeMessage = selectedMode == .route ? "Calculando costes para candidatas…" : "Calculando costes para estaciones candidatas…"
                    do {
                        let trip = try await calculateTrip(for: station, source: originItem, baseRoute: base, mode: selectedMode, destination: finalDestination, preferences: selectedPreferences, contextID: id)
                        try Task.checkCancellation(); guard id == generation else { return }
                        trips[station.id] = trip
                        routeStates[station.id] = trip.exceedsDetourLimit ? .exceedsDetourLimit : .available
                    } catch is CancellationError { throw CancellationError() } catch {
                        guard id == generation, !Task.isCancelled else { return }
                        if !fresh { expireRecommendations(); return }
                        failures += 1
                        routeStates[station.id] = .unavailable
                        logger.warning("Station route failed for \(station.id, privacy: .private): \(String(describing: error), privacy: .private)")
                    }
                }
                guard id == generation, !Task.isCancelled else { return }
                if !fresh { expireRecommendations(); return }
                calculating = false; if selectedID == nil { selectedID = ranked.first?.id }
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
    private func calculateTrip(for station: FuelStation) async throws -> StationTrip {
        guard let origin, fresh else { throw CancellationError() }
        guard mode != .route || destination != nil else { throw ServiceFailure("Añade un destino para calcular el desvío.") }
        let contextID = generation
        let source = MKMapItem(placemark: MKPlacemark(coordinate: origin))
        let selectedMode = mode
        let finalDestination = destination
        let selectedPreferences = preferences
        let baseRoute = selectedMode == .route ? try await routeProvider.route(from: source, to: finalDestination!) : nil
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
        let outward = try await routeProvider.route(from: source, to: station.mapItem)
        try Task.checkCancellation(); guard generation == contextID else { throw CancellationError() }
        let onward = try await routeProvider.route(from: station.mapItem, to: selectedMode == .route ? finalDestination! : source)
        try Task.checkCancellation(); guard generation == contextID else { throw CancellationError() }
        let metres = max(0, outward.distance + onward.distance - (baseRoute?.distance ?? 0))
        let seconds = max(0, outward.expectedTravelTime + onward.expectedTravelTime - (baseRoute?.expectedTravelTime ?? 0))
        let exceeds = selectedMode == .route && seconds / 60 > selectedPreferences.maxDetour
        guard let cost = FuelCost.calculate(priceCents: station.priceCents, litres: selectedPreferences.litres, consumption: selectedPreferences.consumption, metres: metres) else { throw ServiceFailure("Sin ruta") }
        return StationTrip(routes: [outward.polyline, onward.polyline], distance: metres, duration: seconds, cost: cost, exceedsDetourLimit: exceeds)
    }
    func navigate(_ station: FuelStation) {
        let current = fresh ? stations.first(where: { $0.id == station.id }) : nil
        let trip = current.flatMap { trips[$0.id] }
        let validTrip = trip.flatMap { $0.exceedsDetourLimit ? nil : $0 }
        let baseline = validTrip == nil ? nil : comparisonReference(for: station)
        let baselineTrip = baseline.flatMap { trips[$0.id] }
        let state: String
        if current == nil { state = "no_current_price" }
        else if let routeState = routeStates[station.id] { state = String(describing: routeState) }
        else { state = "not_calculated" }
        let record = NavigationRecord(
            id: UUID(), recordedAt: Date(), stationID: station.id, stationName: station.name,
            stationAddress: station.address, fuel: current?.fuel ?? preferences.fuel.rawValue,
            mode: mode.rawValue, litresPlanned: preferences.litres, consumption: preferences.consumption,
            priceCents: current?.priceCents, priceReportedAt: current?.reportedAt,
            snapshotFetchedAt: current == nil ? nil : snapshot?.fetchedAt, routeState: state,
            distanceMetres: trip?.distance, durationSeconds: trip?.duration,
            totalAUD: validTrip.map { Double($0.cost.totalInCents) / 100 },
            recommendedStationID: current == nil ? nil : ranked.first?.id,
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
        let item = station.mapItem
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
        guard fresh else { return "Precios vencidos o sin actualizar. Refresca para comparar." }
        return switch routeStates[station.id] {
        case .pending: "Calculando ruta para esta estación…"
        case .available: "Ruta calculada para esta estación."
        case .unavailable: mode == .route && destination == nil ? "Añade un destino para calcular el desvío." : "Ruta no disponible para esta estación. Puedes navegar igualmente."
        case .exceedsDetourLimit: "Desvío sobre el máximo · no elegible para la recomendación."
        case nil: routeMessage
        }
    }
    func searchPlaces(_ query: String) async throws -> [PlaceResult] {
        let request = MKLocalSearch.Request(); request.naturalLanguageQuery = query
        if let origin { request.region = MKCoordinateRegion(center: origin, latitudinalMeters: 50000, longitudinalMeters: 50000) }
        let response = try await MKLocalSearch(request: request).start()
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
