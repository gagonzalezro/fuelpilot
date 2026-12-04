import Foundation
import Testing
@testable import FuelMath

private func record(name: String = "Station", price: Double? = 215.9) -> NavigationRecord {
    NavigationRecord(id: UUID(), recordedAt: Date(timeIntervalSince1970: 0), stationID: "1", stationName: name, stationAddress: "1 Test St", fuel: "U91", mode: "Cerca de mí", litresPlanned: 40, consumption: 8, priceCents: price, priceReportedAt: nil, snapshotFetchedAt: nil, routeState: "available", distanceMetres: 1000, durationSeconds: 120, totalAUD: 87, recommendedStationID: "1", referenceName: "Other", referenceTotalAUD: 88, referenceDurationSeconds: 90, savingAUD: 1)
}

@Test func navigationJournalPersistsAndKeepsOrder() throws {
    let suite = "fuelpilot-journal-test-\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let journal = NavigationJournal(defaults: defaults)
    let first = record(), second = record(name: "Second", price: nil)
    _ = try journal.append(first)
    _ = try journal.append(second)
    #expect(try journal.read() == [second, first])
    #expect(try NavigationJournal(defaults: defaults).read().first?.priceCents == nil)
}

@Test func journalDoesNotOverwriteUnreadableData() throws {
    let suite = "fuelpilot-journal-corrupt-\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let original = Data("unreadable".utf8)
    defaults.set(original, forKey: NavigationJournal.key)
    #expect(throws: (any Error).self) { try NavigationJournal(defaults: defaults).append(record()) }
    #expect(defaults.data(forKey: NavigationJournal.key) == original)
}

@Test func csvEscapesQuotesAndSpreadsheetFormulas() {
    let csv = NavigationJournal.csv([record(name: "=SUM(1,2) \"station\"")])
    #expect(csv.contains("\"'=SUM(1,2) \"\"station\"\"\""))
    #expect(csv.contains("maps_handoff_requested"))
}
