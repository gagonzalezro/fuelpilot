import Foundation

public enum RouteOriginPolicy: String, Codable, Sendable { case manual, gps }

public struct SavedRoute: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var destinationName: String
    public var destinationLatitude: Double
    public var destinationLongitude: Double
    public var originPolicy: RouteOriginPolicy
    public var originName: String?
    public var originLatitude: Double?
    public var originLongitude: Double?
    public var lastSearchedAt: Date
    public init(destinationName: String, destinationLatitude: Double, destinationLongitude: Double, originPolicy: RouteOriginPolicy, originName: String? = nil, originLatitude: Double? = nil, originLongitude: Double? = nil, lastSearchedAt: Date = Date()) {
        self.destinationName = destinationName; self.destinationLatitude = destinationLatitude; self.destinationLongitude = destinationLongitude
        self.originPolicy = originPolicy; self.originName = originPolicy == .manual ? originName : nil
        self.originLatitude = originPolicy == .manual ? originLatitude : nil; self.originLongitude = originPolicy == .manual ? originLongitude : nil
        self.lastSearchedAt = lastSearchedAt
        self.id = Self.identity(destinationLatitude, destinationLongitude, originPolicy, originLatitude, originLongitude)
    }
    public var identityKey: String { Self.identity(destinationLatitude, destinationLongitude, originPolicy, originLatitude, originLongitude) }
    private static func identity(_ dlat: Double, _ dlon: Double, _ policy: RouteOriginPolicy, _ olat: Double?, _ olon: Double?) -> String {
        let dest = String(format: "%.5f,%.5f", dlat, dlon)
        let origin = policy == .gps ? "gps" : String(format: "%.5f,%.5f", olat ?? 0, olon ?? 0)
        return "\(policy.rawValue)|\(origin)|\(dest)"
    }
}

private struct RouteLibraryDocument: Codable { var version = 1; var recents: [SavedRoute] = []; var favorites: [SavedRoute] = [] }

/// Local, versioned route metadata only. It intentionally stores no prices or route results.
public struct RouteLibraryStore {
    private let defaults: UserDefaults
    private let key: String
    public init(defaults: UserDefaults = .standard, key: String = "route-library.v1") { self.defaults = defaults; self.key = key }
    public func read() throws -> (recents: [SavedRoute], favorites: [SavedRoute]) {
        guard let data = defaults.data(forKey: key) else { return ([], []) }
        let document = try JSONDecoder().decode(RouteLibraryDocument.self, from: data)
        guard document.version == 1 else { throw CocoaError(.coderReadCorrupt) }
        return (document.recents, document.favorites)
    }
    public func record(_ route: SavedRoute) throws -> [SavedRoute] {
        var doc = try document(); var updated = route; updated.lastSearchedAt = Date()
        doc.recents.removeAll { $0.identityKey == route.identityKey }; doc.recents.insert(updated, at: 0); doc.recents = Array(doc.recents.prefix(25))
        try write(doc); return doc.recents
    }
    public func toggleFavorite(_ route: SavedRoute) throws -> [SavedRoute] {
        var doc = try document()
        if doc.favorites.contains(where: { $0.identityKey == route.identityKey }) { doc.favorites.removeAll { $0.identityKey == route.identityKey } }
        else { doc.favorites.insert(route, at: 0) }
        try write(doc); return doc.favorites
    }
    public func deleteRecent(_ id: String) throws -> [SavedRoute] { var doc = try document(); doc.recents.removeAll { $0.identityKey == id || $0.id == id }; try write(doc); return doc.recents }
    public func removeFavorite(_ id: String) throws -> [SavedRoute] { var doc = try document(); doc.favorites.removeAll { $0.identityKey == id || $0.id == id }; try write(doc); return doc.favorites }
    private func document() throws -> RouteLibraryDocument {
        guard let data = defaults.data(forKey: key) else { return RouteLibraryDocument() }
        let doc = try JSONDecoder().decode(RouteLibraryDocument.self, from: data)
        guard doc.version == 1 else { throw CocoaError(.coderReadCorrupt) }; return doc
    }
    private func write(_ document: RouteLibraryDocument) throws {
        let data = try JSONEncoder().encode(document)
        // UserDefaults.set is atomic at the defaults-domain level and leaves existing bytes intact if encoding fails.
        defaults.set(data, forKey: key)
    }
}
