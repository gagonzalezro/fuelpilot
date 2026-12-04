import Foundation

/// An Apple Maps handoff, not evidence that a journey or purchase occurred.
struct NavigationRecord: Codable, Identifiable, Equatable {
    let id: UUID
    let recordedAt: Date
    let stationID: String
    let stationName: String
    let stationAddress: String
    let fuel: String
    let mode: String
    let litresPlanned: Double
    let consumption: Double
    let priceCents: Double?
    let priceReportedAt: String?
    let snapshotFetchedAt: String?
    let routeState: String
    let distanceMetres: Double?
    let durationSeconds: Double?
    let totalAUD: Double?
    let recommendedStationID: String?
    let referenceName: String?
    let referenceTotalAUD: Double?
    let referenceDurationSeconds: Double?
    let savingAUD: Double?
}

struct NavigationJournal {
    static let key = "navigation-journal.v1"
    let defaults: UserDefaults

    func read() throws -> [NavigationRecord] {
        guard let data = defaults.data(forKey: Self.key) else { return [] }
        return try JSONDecoder().decode([NavigationRecord].self, from: data)
    }

    func append(_ record: NavigationRecord) throws -> [NavigationRecord] {
        var records = try read() // Never overwrite an unreadable journal.
        records.insert(record, at: 0)
        let data = try JSONEncoder().encode(records)
        defaults.set(data, forKey: Self.key)
        return records
    }

    static func csv(_ records: [NavigationRecord]) -> String {
        let headers = ["recorded_at_utc", "event", "station_id", "station_name", "station_address", "fuel", "mode", "litres_planned", "consumption_l_per_100km", "price_cents_per_litre", "price_reported_at", "snapshot_fetched_at", "route_state", "distance_metres", "duration_seconds", "estimated_total_aud", "recommended_station_id", "reference_name", "reference_total_aud", "reference_duration_seconds", "estimated_saving_aud"]
        func cell(_ value: String) -> String {
            // Prevent spreadsheet formula execution, including after leading whitespace.
            let trimmed = value.drop(while: { $0.isWhitespace })
            let safe = Double(value) == nil && ["=", "+", "-", "@"].contains(trimmed.first.map(String.init) ?? "") ? "'" + value : value
            return "\"" + safe.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        func number(_ value: Double?) -> String { value.map { String($0) } ?? "" }
        let formatter = ISO8601DateFormatter()
        let rows = records.map { record in
            [formatter.string(from: record.recordedAt), "maps_handoff_requested", record.stationID, record.stationName, record.stationAddress, record.fuel, record.mode, number(record.litresPlanned), number(record.consumption), number(record.priceCents), record.priceReportedAt ?? "", record.snapshotFetchedAt ?? "", record.routeState, number(record.distanceMetres), number(record.durationSeconds), number(record.totalAUD), record.recommendedStationID ?? "", record.referenceName ?? "", number(record.referenceTotalAUD), number(record.referenceDurationSeconds), number(record.savingAUD)].map(cell).joined(separator: ",")
        }
        return ([headers.joined(separator: ",")] + rows).joined(separator: "\r\n")
    }
}
