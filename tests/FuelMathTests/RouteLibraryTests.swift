import XCTest
@testable import FuelMath

final class RouteLibraryTests: XCTestCase {
    private func defaults() -> UserDefaults {
        let suite = "RouteLibraryTests.\(UUID().uuidString)"
        let value = UserDefaults(suiteName: suite)!
        value.removePersistentDomain(forName: suite)
        return value
    }
    func testRecentDeduplicatesAtFiveDecimalsAndKeepsOnlyTwentyFive() throws {
        let db = defaults(), library = RouteLibraryStore(defaults: db)
        let first = SavedRoute(destinationName: "A", destinationLatitude: -35.123451, destinationLongitude: 149.123451, originPolicy: .manual, originName: "Home", originLatitude: -35.2, originLongitude: 149.1)
        _ = try library.record(first)
        _ = try library.record(SavedRoute(destinationName: "A updated", destinationLatitude: -35.123452, destinationLongitude: 149.123452, originPolicy: .manual, originName: "Home", originLatitude: -35.200001, originLongitude: 149.100001))
        XCTAssertEqual(try library.read().recents.count, 1)
        XCTAssertEqual(try library.read().recents.first?.destinationName, "A updated")
        for index in 0..<30 { _ = try library.record(SavedRoute(destinationName: "D\(index)", destinationLatitude: -35 + Double(index) / 100, destinationLongitude: 149, originPolicy: .manual, originLatitude: -35.2, originLongitude: 149.1)) }
        XCTAssertEqual(try library.read().recents.count, 25)
    }
    func testGPSRouteStoresNoOriginCoordinatesAndFavoriteIsIndependentOfRecent() throws {
        let library = RouteLibraryStore(defaults: defaults())
        let route = SavedRoute(destinationName: "City", destinationLatitude: -35.28, destinationLongitude: 149.13, originPolicy: .gps, originName: "secret", originLatitude: -35.3, originLongitude: 149.0)
        XCTAssertNil(route.originName); XCTAssertNil(route.originLatitude); XCTAssertNil(route.originLongitude)
        _ = try library.record(route); _ = try library.toggleFavorite(route)
        _ = try library.deleteRecent(route.identityKey)
        XCTAssertTrue(try library.read().recents.isEmpty)
        XCTAssertEqual(try library.read().favorites, [route])
        _ = try library.toggleFavorite(route)
        XCTAssertTrue(try library.read().favorites.isEmpty)
    }
}
