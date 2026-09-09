import Foundation
import MapKit
import SwiftUI
import WebKit

enum FuelType: String, CaseIterable, Codable, Identifiable {
    case u91 = "U91", u95 = "P95", u98 = "P98", diesel = "DL"
    var id: String { rawValue }
    var title: String { switch self { case .u91: "U91"; case .u95: "U95"; case .u98: "U98"; case .diesel: "Diesel" } }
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
    let distanceKm: Double
    var coordinate: CLLocationCoordinate2D { .init(latitude: latitude, longitude: longitude) }
    var mapItem: MKMapItem { let item = MKMapItem(placemark: MKPlacemark(coordinate: coordinate)); item.name = name; return item }
    var price: String { String(format: "$%.3f", priceCents / 100) }
}
struct FuelSnapshot: Codable {
    let stations: [FuelStation]
    let fetchedAt: String
    let source: String
    let accessMode: String
    var stale: Bool
    let warning: String?
    let radiusKm: Double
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
    let routes: [MKRoute]
    let distance: Double
    let duration: Double
    let cost: FuelCost
}
struct PlaceResult: Identifiable {
    let id = UUID()
    let item: MKMapItem
    var title: String { item.name ?? item.placemark.title ?? "Destino" }
}

@MainActor
final class FuelPilotStore: ObservableObject {
    static let shared = FuelPilotStore()
    @Published private(set) var preferences: VehiclePreferences
    @Published private(set) var saved: [FuelStation]
    @Published private(set) var snapshot: FuelSnapshot?
    @Published private(set) var loading = false
    @Published private(set) var calculating = false
    @Published private(set) var message = "Selecciona tu zona o usa el GPS."
    @Published private(set) var routeMessage = ""
    @Published private(set) var trips: [String: StationTrip] = [:]
    @Published var selectedID: String?
    @Published var tab: AppTab = .search
    @Published var mode: SearchMode = .nearby
    @Published var origin = CLLocationCoordinate2D(latitude: -35.2809, longitude: 149.13)
    @Published var originName = "Canberra Civic · zona seleccionada"
    @Published var destination: MKMapItem?
    @Published var serverURL: String
    @Published var showSignIn = false
    private var queryTask: Task<Void, Never>?
    private var routeTask: Task<Void, Never>?
    private var generation = UUID()
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let storedPreferences = defaults.data(forKey: "vehicle.v2").flatMap { try? JSONDecoder().decode(VehiclePreferences.self, from: $0) } ?? .init()
        preferences = storedPreferences.isValid ? storedPreferences : .init()
        saved = defaults.data(forKey: "saved.v2").flatMap { try? JSONDecoder().decode([FuelStation].self, from: $0) } ?? []
        serverURL = defaults.string(forKey: "server.v2") ?? "https://fuelpilot-gus.gagonzalezro.chatgpt.site"
    }
    var stations: [FuelStation] { (snapshot?.stations ?? []).filter { !$0.membersOnly || preferences.costco } }
    var fresh: Bool { snapshot?.isFresh == true }
    var selected: FuelStation? { stations.first { $0.id == selectedID } ?? ranked.first ?? stations.first }
    var ranked: [FuelStation] {
        guard fresh else { return [] }
        return stations.filter { trips[$0.id] != nil }.sorted { trips[$0.id]!.cost.total < trips[$1.id]!.cost.total }
    }
    var reference: FuelStation? { ranked.min { trips[$0.id]!.duration < trips[$1.id]!.duration } }
    var baseURL: URL? {
        guard let u = URL(string: serverURL.trimmingCharacters(in: .whitespacesAndNewlines)), let host = u.host, u.user == nil, u.password == nil, u.query == nil, u.fragment == nil else { return nil }
        let local = host == "localhost" || host == "127.0.0.1" || host.hasSuffix(".local") || host.hasPrefix("192.168.") || host.hasPrefix("10.")
        guard u.scheme == "https" || (u.scheme == "http" && local) else { return nil }
        return u
    }
    func selectFuel(_ fuel: FuelType) {
        var candidate = preferences
        candidate.fuel = fuel
        savePreferences(candidate)
    }
    @discardableResult
    func savePreferences(_ candidate: VehiclePreferences? = nil) -> Bool {
        let proposed = candidate ?? preferences
        guard proposed.isValid, baseURL != nil else { message = "Revisa los valores y la dirección HTTPS del servicio."; return false }
        preferences = proposed
        defaults.set(try? JSONEncoder().encode(preferences), forKey: "vehicle.v2")
        defaults.set(serverURL, forKey: "server.v2")
        refresh()
        return true
    }
    func expireRecommendations() {
        guard snapshot != nil, !fresh, snapshot?.stale == false else { return }
        snapshot?.stale = true
        routeTask?.cancel()
        trips = [:]
        calculating = false
        routeMessage = "Precios sin actualizar. Pulsa actualizar para volver a comparar."
    }
    func toggleSaved(_ station: FuelStation) {
        if saved.contains(where: { $0.id == station.id }) { saved.removeAll { $0.id == station.id } } else { saved.append(station) }
        defaults.set(try? JSONEncoder().encode(saved), forKey: "saved.v2")
    }
    func setOrigin(_ point: CLLocationCoordinate2D, name: String) {
        origin = point; originName = name; refresh()
    }
    func select(_ station: FuelStation) { selectedID = station.id }
    func refresh() {
        queryTask?.cancel(); routeTask?.cancel(); let id = UUID(); generation = id
        snapshot = nil; trips = [:]; selectedID = nil; routeMessage = ""; calculating = false
        guard (-44 ... -10).contains(origin.latitude), (112...154).contains(origin.longitude) else { message = "La cobertura actual es NSW/ACT. Elige una zona de Australia."; loading = false; return }
        guard let baseURL else { message = "Configura una dirección HTTPS válida en Vehículo."; loading = false; return }
        var components = URLComponents(url: baseURL.appendingPathComponent("api/stations"), resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "lat", value: String(origin.latitude)), URLQueryItem(name: "lon", value: String(origin.longitude)), URLQueryItem(name: "fuel", value: preferences.fuel.rawValue), URLQueryItem(name: "radius", value: String(mode == .route ? 50 : preferences.radius))]
        let url = components.url!; let cacheKey = url.absoluteString
        loading = true; message = "Consultando FuelCheck…"
        queryTask = Task {
            do {
                var request = URLRequest(url: url); request.timeoutInterval = 25; request.cachePolicy = .reloadIgnoringLocalCacheData
                let cookies = await WKWebsiteDataStore.default().httpCookieStore.allCookies()
                let applicable = cookies.filter { cookie in
                    let domain = cookie.domain.hasPrefix(".") ? String(cookie.domain.dropFirst()) : cookie.domain
                    return url.host == domain || url.host?.hasSuffix("." + domain) == true
                }
                request.allHTTPHeaderFields = HTTPCookie.requestHeaderFields(with: applicable)
                let (data, response) = try await URLSession.shared.data(for: request)
                try Task.checkCancellation(); guard id == generation else { return }
                guard let http = response as? HTTPURLResponse else { throw ServiceFailure("Respuesta no válida.") }
                if http.mimeType?.contains("html") == true || http.statusCode == 401 || http.statusCode == 403 {
                    showSignIn = true; throw ServiceFailure("Inicia sesión en tu sitio privado para consultar los precios.")
                }
                guard http.statusCode == 200 else {
                    let body = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
                    throw ServiceFailure(body?["error"] as? String ?? "FuelCheck no está disponible. Intenta de nuevo.")
                }
                let result = try JSONDecoder().decode(FuelSnapshot.self, from: data)
                guard result.stations.allSatisfy({ $0.fuel == preferences.fuel.rawValue && $0.priceCents.isFinite && $0.priceCents > 0 && (-44 ... -10).contains($0.latitude) && (112...154).contains($0.longitude) }) else { throw ServiceFailure("El proveedor devolvió registros inválidos.") }
                snapshot = result; defaults.set(data, forKey: "snapshot.v2"); defaults.set(cacheKey, forKey: "snapshot.query.v2")
                message = "\(stations.count) estaciones · \(result.source)" + (result.accessMode == "public-trial" ? " · acceso de prueba" : "") + (result.warning.map { " · \($0)" } ?? "")
                loading = false; calculateRoutes()
            } catch {
                guard id == generation, !Task.isCancelled else { return }
                loading = false
                if defaults.string(forKey: "snapshot.query.v2") == cacheKey, let data = defaults.data(forKey: "snapshot.v2"), var cached = try? JSONDecoder().decode(FuelSnapshot.self, from: data) { cached.stale = true; snapshot = cached }
                message = (error as? ServiceFailure)?.message ?? "No se pudieron consultar los precios. Comprueba tu conexión."
                if snapshot != nil { message += " · Última consulta sin actualizar." }
            }
        }
    }
    func calculateRoutes() {
        routeTask?.cancel(); trips = [:]; routeMessage = ""; calculating = false
        guard fresh else { routeMessage = "Actualiza los precios antes de comparar."; return }
        guard mode != .route || destination != nil else { routeMessage = "Añade un destino para calcular el desvío."; return }
        let id = generation; let originItem = MKMapItem(placemark: MKPlacemark(coordinate: origin))
        let selectedMode = mode; let finalDestination = destination
        let cheap = stations.sorted { $0.priceCents < $1.priceCents }.prefix(3)
        let near = stations.sorted { $0.distanceKm < $1.distanceKm }.prefix(3)
        var seen = Set<String>(); let candidates = (Array(cheap) + Array(near)).filter { seen.insert($0.id).inserted }
        calculating = true
        routeTask = Task {
            do {
                let base: MKRoute?
                if selectedMode == .route, let finalDestination { base = try await drivingRoute(from: originItem, to: finalDestination) } else { base = nil }
                var failures = 0
                for (index, station) in candidates.enumerated() {
                    try Task.checkCancellation(); guard id == generation else { return }
                    routeMessage = "Comparando rutas \(index + 1)/\(candidates.count)…"
                    do {
                        let outward = try await drivingRoute(from: originItem, to: station.mapItem)
                        let onward = try await drivingRoute(from: station.mapItem, to: selectedMode == .route ? finalDestination! : originItem)
                        try Task.checkCancellation(); guard id == generation else { return }
                        let metres = max(0, outward.distance + onward.distance - (base?.distance ?? 0))
                        let seconds = max(0, outward.expectedTravelTime + onward.expectedTravelTime - (base?.expectedTravelTime ?? 0))
                        if selectedMode == .route && seconds / 60 > preferences.maxDetour { continue }
                        guard let cost = FuelCost.calculate(priceCents: station.priceCents, litres: preferences.litres, consumption: preferences.consumption, metres: metres) else { continue }
                        trips[station.id] = StationTrip(routes: [outward, onward], distance: metres, duration: seconds, cost: cost)
                    } catch is CancellationError { throw CancellationError() } catch { failures += 1 }
                }
                guard id == generation, !Task.isCancelled else { return }
                calculating = false; if selectedID == nil { selectedID = ranked.first?.id }
                routeMessage = "\(trips.count) opciones comparadas" + (failures > 0 ? " · \(failures) rutas no disponibles" : "")
            } catch {
                guard id == generation, !Task.isCancelled else { return }
                calculating = false; routeMessage = "No se pudo calcular la ruta. Puedes abrir la estación en Apple Maps."
            }
        }
    }
    private func drivingRoute(from: MKMapItem, to: MKMapItem) async throws -> MKRoute {
        let request = MKDirections.Request(); request.source = from; request.destination = to; request.transportType = .automobile
        let directions = MKDirections(request: request)
        let response = try await withTaskCancellationHandler(operation: { try await directions.calculate() }, onCancel: { directions.cancel() })
        try Task.checkCancellation()
        guard let route = response.routes.min(by: { $0.expectedTravelTime < $1.expectedTravelTime }) else { throw ServiceFailure("Sin ruta") }
        return route
    }
    func navigate(_ station: FuelStation) { station.mapItem.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeDriving]) }
    func searchPlaces(_ query: String) async throws -> [PlaceResult] {
        let request = MKLocalSearch.Request(); request.naturalLanguageQuery = query
        request.region = MKCoordinateRegion(center: origin, latitudinalMeters: 50000, longitudinalMeters: 50000)
        let response = try await MKLocalSearch(request: request).start()
        return response.mapItems.map { PlaceResult(item: $0) }
    }
}
private struct ServiceFailure: Error { let message: String; init(_ message: String) { self.message = message } }
