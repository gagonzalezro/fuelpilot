import CoreLocation
import XCTest

@MainActor
final class StationSelectionUITests: XCTestCase {
    private var fixtureURL: URL {
        let port = ProcessInfo.processInfo.environment["FUELPILOT_FIXTURE_PORT"] ?? "8768"
        let host = ProcessInfo.processInfo.environment["FUELPILOT_FIXTURE_HOST"] ?? "127.0.0.1"
        return URL(string: "http://\(host):\(port)")!
    }
    private var app: XCUIApplication!
    private var routes: RouteGateClient!
    private var fixtureDefaultsName = ""

    override func setUpWithError() throws {
        continueAfterFailure = false
        fixtureDefaultsName = "fuelpilot.qa." + UUID().uuidString
        routes = RouteGateClient(baseURL: fixtureURL)
        try routes.reset()
        try routes.setEmptyFuels([])
        try routes.setMismatchedFuels([])
        try routes.holdFuels([])
        try routes.setGates(["outside-1", "outside-2", "outside-3"])
    }

    override func tearDownWithError() throws {
        app?.terminate()
        app = nil
    }

    func testA01ListSelectionKeepsRecommendationAndTraceTogether() async throws {
        launchFixture()
        try await waitForState { $0["comparedCount"] as? Int == 6 }
        let recommendedID = (state["rankedIDs"] as? [String])?.first

        try tapRow("near-1")
        try await waitForState { $0["selectedID"] as? String == "near-1" && $0["routeState"] as? String == "available" }
        XCTAssertEqual((state["rankedIDs"] as? [String])?.first, recommendedID, "The recommendation stays visible when a different station is selected.")
        XCTAssertEqual(app.staticTexts["station.row.name.near-1"].label, "Fixture Near One")
        XCTAssertEqual(app.staticTexts["station.row.address.near-1"].label, "Canberra ACT · Fixture Near One")
        XCTAssertTrue(app.staticTexts["station.row.price.near-1"].label.contains("219.9 ¢/L"))
        XCTAssertEqual(state["visibleTraceStationID"] as? String, "near-1")

        try tapRow("near-2")
        try await waitForState { $0["selectedID"] as? String == "near-2" && $0["routeState"] as? String == "available" }
        XCTAssertEqual((state["rankedIDs"] as? [String])?.first, recommendedID)
        XCTAssertEqual(app.staticTexts["station.row.name.near-2"].label, "Fixture Near Two")
        XCTAssertTrue(app.staticTexts["station.row.price.near-2"].label.contains("220.9 ¢/L"))
        XCTAssertEqual(state["visibleTraceStationID"] as? String, "near-2")

        attachScreenshot("A01-list-selection")
    }

    func testRecommendationWaitsForAllCandidateRoutes() async throws {
        try routes.setGates(["cheap-1"])
        launchFixture()
        let outward = try await routes.waitForPending(stationID: "cheap-1", count: 1)
        try await waitForState { $0["comparedCount"] as? Int == 5 }
        let badge = app.descendants(matching: .any).matching(identifier: "station.recommended.cheap-1").firstMatch
        XCTAssertFalse(badge.exists)
        try scrollTo(app.staticTexts["station.row.price.cheap-1"])
        XCTAssertEqual(app.staticTexts["station.row.price.cheap-1"].label, "159.9 ¢/L")
        XCTAssertTrue(app.staticTexts["station.row.route-state.cheap-1"].label.contains("Calculando"))
        XCTAssertFalse(app.staticTexts["station.row.total.cheap-1"].exists)
        try tapRow("near-1")
        try routes.release(outward[0])
        let onward = try await routes.waitForPending(stationID: "cheap-1", count: 1)
        try routes.release(onward[0])
        try await waitForState { $0["comparedCount"] as? Int == 6 }
        try scrollTo(badge)
        XCTAssertTrue(badge.exists)
        XCTAssertTrue(app.staticTexts["station.row.total.cheap-1"].exists)
        XCTAssertEqual(state["selectedID"] as? String, "near-1")
    }

    func testSavedPricesSurviveModeChangeAndRelaunch() async throws {
        try routes.enableSavingsAudit()
        let windowTestID = UUID().uuidString
        launchFixture(routeMode: true, priceWindowTestID: windowTestID)
        try await waitForState { ($0["stationIDs"] as? [String])?.contains("audit-winner") == true }
        app.tabBars.buttons["Buscar"].tap()
        try await waitForState { $0["stationIDs"] as? [String] == [] }
        openStops()
        try await waitForState { ($0["stationIDs"] as? [String])?.contains("audit-winner") == true }
        app.terminate()
        launchFixture(routeMode: true, priceWindowTestID: windowTestID)
        try await waitForState { ($0["snapshotCount"] as? Int ?? 0) > 0 && $0["loading"] as? Bool == false }
        XCTAssertEqual(try routes.fuelRequests().map(\.url), ["/api/stations/snapshot?fuel=U91"])
    }

    func testSavedPricesRemainUsableWhenRoutingFails() async throws {
        try routes.setGates([])
        let windowTestID = UUID().uuidString
        launchFixture(routeMode: true, priceWindowTestID: windowTestID)
        try await waitForState { ($0["snapshotCount"] as? Int ?? 0) > 0 && $0["loading"] as? Bool == false }
        app.terminate()

        try routes.setMismatchedFuels(["U91"])
        launchFixture(routeMode: true, priceWindowTestID: windowTestID, routingUnavailable: true)
        openStops()
        app.buttons["Actualizar precios"].tap()
        try await waitForState {
            $0["loading"] as? Bool == false &&
            ($0["routeMessage"] as? String)?.contains("estaciones cerca del origen") == true
        }
        XCTAssertEqual(try routes.fuelRequests().map(\.fuel), ["U91", "U91"])
        XCTAssertTrue(app.descendants(matching: .any)["stops.status"].label.contains("Precios sin actualizar"))
        XCTAssertTrue(app.staticTexts["stops.price"].exists)
        XCTAssertTrue(app.staticTexts["Último precio conocido"].exists)
        XCTAssertFalse(app.staticTexts["stops.total"].exists)
        XCTAssertFalse(app.staticTexts["stops.detour"].exists)
    }

    func testA02RowSelectsOutsideStationBeforeItsRouteAndKeepsAutomaticRanking() async throws {
        launchFixture()
        try await waitForState { $0["comparedCount"] as? Int == 6 }
        let recommendedID = (state["rankedIDs"] as? [String])?.first
        try tapRow("near-1")
        try await waitForState { $0["selectedID"] as? String == "near-1" && $0["routeState"] as? String == "available" }
        let automaticBefore = state
        XCTAssertEqual(automaticBefore["visibleTraceStationID"] as? String, "near-1")

        try tapRow("outside-1")
        try await waitForState { $0["selectedID"] as? String == "outside-1" && $0["routeState"] as? String == "pending" }
        XCTAssertEqual((state["rankedIDs"] as? [String])?.first, recommendedID)
        XCTAssertEqual(app.staticTexts["station.row.name.outside-1"].label, "Fixture Outside Target")
        XCTAssertEqual(app.staticTexts["station.row.address.outside-1"].label, "Canberra ACT · Fixture Outside Target")
        XCTAssertTrue(app.staticTexts["station.row.price.outside-1"].label.contains("195.9 ¢/L"))
        XCTAssertNil(state["visibleTraceStationID"] as? String, "A's line must disappear when C becomes selected.")
        let navigation = app.buttons["station.row.navigate.outside-1"]
        try scrollTo(navigation)
        XCTAssertTrue(navigation.isEnabled)
        navigation.tap()
        let mapPayload = navigation.value as? String ?? ""
        XCTAssertTrue(mapPayload.contains("Fixture Outside Target|"), mapPayload)
        XCTAssertTrue(mapPayload.contains("-35.2809|149.14|MKLaunchOptionsDirectionsModeDriving"), mapPayload)
        XCTAssertEqual(state["routeState"] as? String, "pending")

        let first = try await routes.waitForPending(stationID: "outside-1", count: 1)
        try routes.release(first[0], distance: 500, expectedTravelTime: 40)
        let second = try await routes.waitForPending(stationID: "outside-1", count: 1)
        try routes.release(second[0], distance: 700, expectedTravelTime: 65)
        try await waitForState { $0["selectedID"] as? String == "outside-1" && $0["routeState"] as? String == "available" }

        let after = state
        XCTAssertEqual(after["automaticIDs"] as? [String], automaticBefore["automaticIDs"] as? [String])
        XCTAssertEqual(after["rankedIDs"] as? [String], automaticBefore["rankedIDs"] as? [String])
        XCTAssertEqual(after["referenceID"] as? String, automaticBefore["referenceID"] as? String)
        XCTAssertEqual(after["comparedCount"] as? Int, 6)
        XCTAssertEqual(after["visibleTraceStationID"] as? String, "outside-1")
        XCTAssertEqual((after["selectedPolylinePoints"] as? [Int])?.count, 2)
        XCTAssertTrue(app.staticTexts["station.row.route-state.outside-1"].exists)
        let rowNavigate = app.buttons["station.row.navigate.outside-1"]
        XCTAssertTrue(rowNavigate.isEnabled, "A selected station must remain navigable while its calculation is pending.")
        rowNavigate.tap()
        try await waitForState { ($0["mapPayload"] as? String ?? "").contains("Fixture Outside Target|-35.2809|149.14|") }
        attachScreenshot("A02-row-pending-and-resolved")
    }

    func testA02PinSelectsOutsideStationAndRetiresPriorLine() async throws {
        launchFixture()
        try await waitForState { $0["comparedCount"] as? Int == 6 }
        let originalRecommendation = (state["rankedIDs"] as? [String])?.first
        try tapRow("near-1")
        try await waitForState { $0["selectedID"] as? String == "near-1" && $0["routeState"] as? String == "available" }

        try scrollMapIntoView()
        let recommendedID = try XCTUnwrap((state["rankedIDs"] as? [String])?.first)
        let recommended = pin(recommendedID)
        XCTAssertTrue(recommended.waitForExistence(timeout: 5))
        XCTAssertTrue(recommended.label.hasPrefix("Estación recomendada: "))
        let group = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "station.cluster.")).firstMatch
        XCTAssertTrue(group.waitForExistence(timeout: 5))
        group.tap()
        XCTAssertTrue(app.navigationBars["Estaciones en el mapa"].waitForExistence(timeout: 5))
        let chosen = app.buttons["station.cluster.option.outside-1"]
        XCTAssertTrue(chosen.exists)
        chosen.tap()
        try await waitForState { $0["selectedID"] as? String == "outside-1" && $0["routeState"] as? String == "pending" }
        XCTAssertEqual((state["rankedIDs"] as? [String])?.first, originalRecommendation)
        XCTAssertEqual(app.staticTexts["station.row.name.outside-1"].label, "Fixture Outside Target")
        XCTAssertTrue(app.staticTexts["station.row.price.outside-1"].label.contains("195.9 ¢/L"))
        XCTAssertNil(state["visibleTraceStationID"] as? String)
        XCTAssertTrue(app.buttons["station.select.outside-1"].isSelected)

        let first = try await routes.waitForPending(stationID: "outside-1", count: 1)
        try routes.release(first[0], distance: 500, expectedTravelTime: 40)
        let second = try await routes.waitForPending(stationID: "outside-1", count: 1)
        try routes.release(second[0], distance: 700, expectedTravelTime: 65)
        try await waitForState { $0["selectedID"] as? String == "outside-1" && $0["routeState"] as? String == "available" }
        XCTAssertEqual(state["visibleTraceStationID"] as? String, "outside-1")
        attachScreenshot("A02-pin-outside-resolved")
    }

    func testA04OutOfOrderSuccessAndCancelledErrorCannotReplaceC() async throws {
        launchFixture()
        try await waitForState { $0["comparedCount"] as? Int == 6 }

        try tapRow("outside-3") // A: slow success, released last.
        try await waitForState { $0["selectedID"] as? String == "outside-3" && $0["routeState"] as? String == "pending" }
        let a = try await routes.waitForPending(stationID: "outside-3", count: 1)

        try tapRow("outside-2") // B: controlled provider error, released second.
        try await waitForState { $0["selectedID"] as? String == "outside-2" && $0["routeState"] as? String == "pending" }
        let b = try await routes.waitForPending(stationID: "outside-2", count: 1)

        try tapRow("outside-1") // C: resolve first.
        try await waitForState { $0["selectedID"] as? String == "outside-1" && $0["routeState"] as? String == "pending" }
        let cFirst = try await routes.waitForPending(stationID: "outside-1", count: 1)
        try routes.release(cFirst[0], distance: 0, expectedTravelTime: 0)
        let cSecond = try await routes.waitForPending(stationID: "outside-1", count: 1)
        try routes.release(cSecond[0], distance: 0, expectedTravelTime: 0)
        try await waitForState { $0["selectedID"] as? String == "outside-1" && $0["routeState"] as? String == "available" }

        try routes.release(b[0], fail: true)
        try routes.release(a[0], distance: 9000, expectedTravelTime: 900)
        let lateIDs = [b[0].id, a[0].id]
        try await waitForState { value in
            let resolved = (value["routeEvents"] as? [[String: String]] ?? []).compactMap { $0["requestID"] }
            return lateIDs.allSatisfy(resolved.contains)
        }
        XCTAssertEqual(state["selectedID"] as? String, "outside-1")
        XCTAssertEqual(state["routeState"] as? String, "available")
        XCTAssertEqual(state["visibleTraceStationID"] as? String, "outside-1")
        XCTAssertFalse((state["tripIDs"] as? [String] ?? []).contains("outside-2"))
        XCTAssertFalse((state["tripIDs"] as? [String] ?? []).contains("outside-3"))
        let events = state["routeEvents"] as? [[String: String]] ?? []
        let positions = [cFirst[0].id, cSecond[0].id, b[0].id, a[0].id].compactMap { id in events.firstIndex { $0["requestID"] == id } }
        XCTAssertEqual(positions.count, 4)
        XCTAssertEqual(positions, positions.sorted(), "Responses must be delivered C then B then A.")
        attachScreenshot("A04-late-responses-rejected")
    }

    func testRefreshUsesNewPriceAndDropsSelectionWhenStationDisappears() async throws {
        launchFixture()
        try await waitForState { $0["comparedCount"] as? Int == 6 }
        try tapRow("near-1")
        try await waitForState { $0["selectedID"] as? String == "near-1" && $0["routeState"] as? String == "available" }
        try tapRow("outside-1")
        let first = try await routes.waitForPending(stationID: "outside-1", count: 1)
        try routes.release(first[0], distance: 500, expectedTravelTime: 40)
        let second = try await routes.waitForPending(stationID: "outside-1", count: 1)
        try routes.release(second[0], distance: 700, expectedTravelTime: 65)
        try await waitForState { $0["selectedID"] as? String == "outside-1" && $0["routeState"] as? String == "available" }

        try routes.setSnapshotControl(priceOverrides: ["outside-1": 180.9], omitIDs: [])
        try scrollTo(app.buttons["Actualizar precios"])
        app.buttons["Actualizar precios"].tap()
        try await waitForState { $0["loading"] as? Bool == false && $0["selectedID"] as? String == "outside-1" && ($0["stationPrices"] as? [String: Double])?["outside-1"] == 180.9 }
        try scrollTo(app.staticTexts["station.row.name.outside-1"])
        XCTAssertEqual(app.staticTexts["station.row.name.outside-1"].label, "Fixture Outside Target")
        XCTAssertTrue(app.staticTexts["station.row.price.outside-1"].label.contains("180.9 ¢/L"), "Same-query refresh must resolve the explicit ID against the updated snapshot.")

        try routes.setSnapshotControl(priceOverrides: [:], omitIDs: ["outside-1"])
        try scrollTo(app.buttons["Actualizar precios"])
        app.buttons["Actualizar precios"].tap()
        try await waitForState { $0["loading"] as? Bool == false && !($0["stationIDs"] as? [String] ?? []).contains("outside-1") && $0["effectiveSelectionID"] as? String != nil && $0["routeState"] as? String == "available" }
        XCTAssertNotEqual(state["selectedID"] as? String, "outside-1")
        XCTAssertNotEqual(state["effectiveSelectionID"] as? String, "outside-1")
        XCTAssertFalse(app.staticTexts["station.row.name.outside-1"].exists)
        XCTAssertEqual(state["visibleTraceStationID"] as? String, state["effectiveSelectionID"] as? String, "Fallback selection and its trace must resolve to the same station.")
        attachScreenshot("refresh-updated-price-and-removed-selection")
    }

    func testActiveSelectedRouteFailureKeepsStationAndNavigationUsable() async throws {
        launchFixture()
        try await waitForState { $0["comparedCount"] as? Int == 6 }
        try tapRow("near-1")
        try await waitForState { $0["selectedID"] as? String == "near-1" && $0["routeState"] as? String == "available" }
        try tapRow("outside-1")
        try await waitForState { $0["selectedID"] as? String == "outside-1" && $0["routeState"] as? String == "pending" }
        XCTAssertNil(state["visibleTraceStationID"] as? String)
        let pending = try await routes.waitForPending(stationID: "outside-1", count: 1)
        try routes.release(pending[0], fail: true)
        try await waitForState { $0["selectedID"] as? String == "outside-1" && $0["routeState"] as? String == "unavailable" }
        XCTAssertEqual(app.staticTexts["station.row.name.outside-1"].label, "Fixture Outside Target")
        XCTAssertTrue(app.staticTexts["station.row.price.outside-1"].label.contains("195.9 ¢/L"))
        XCTAssertTrue(app.staticTexts["station.row.route-state.outside-1"].label.contains("No se pudo calcular la ruta de ida y vuelta"))
        XCTAssertNil(state["visibleTraceStationID"] as? String)
        let navigation = app.buttons["station.row.navigate.outside-1"]
        try scrollTo(navigation)
        navigation.tap()
        XCTAssertTrue((state["mapPayload"] as? String ?? "").contains("Fixture Outside Target|-35.2809|149.14|MKLaunchOptionsDirectionsModeDriving"))
        attachScreenshot("selected-route-failed-still-navigable")
    }

    func testRouteSavingsUsesFullCorridorAndNetCost() async throws {
        try routes.enableSavingsAudit()
        launchFixture(routeMode: true)
        openStops()
        try await waitForState { $0["comparedCount"] as? Int == 4 }
        XCTAssertEqual(state["rankedIDs"] as? [String], ["audit-winner", "audit-lowest", "audit-fast"])
        XCTAssertEqual(state["referenceID"] as? String, "audit-fast")
        XCTAssertEqual(Set(state["stationIDs"] as? [String] ?? []), Set(["audit-fast", "audit-winner", "audit-lowest", "audit-over", "audit-failed"]))
        XCTAssertTrue(app.descendants(matching: .any)["stops.selected"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["stops.selected"].label.contains("Valley Fuel"))
        XCTAssertTrue(app.staticTexts["stops.reason"].label.contains("6.24"))
        XCTAssertTrue(app.staticTexts["stops.reason"].label.contains("Quick Stop"))
        XCTAssertFalse(app.staticTexts["Rutas calculadas: 4/5 candidatas · Hay candidatas sin ruta calculada"].exists)
        let recommendedNavigation = app.buttons["stops.navigate"]
        try scrollTo(recommendedNavigation)
        recommendedNavigation.tap()
        try await waitForState { ($0["mapPayload"] as? String ?? "").contains("Valley Fuel|-35.2809|149.89|") }
        XCTAssertEqual(state["latestNavigationReferenceName"] as? String, "Quick Stop")
        let savedDifference = try XCTUnwrap(state["latestNavigationSavingAUD"] as? Double)
        let savedTotal = try XCTUnwrap(state["latestNavigationTotalAUD"] as? Double)
        let referenceTotal = try XCTUnwrap(state["latestNavigationReferenceTotalAUD"] as? Double)
        XCTAssertEqual(savedDifference, 6.24, accuracy: 0.01)
        XCTAssertEqual(referenceTotal - savedTotal, savedDifference, accuracy: 0.01)
        let over = app.buttons["stops.row.audit-over"]
        try scrollTo(over)
        XCTAssertTrue(over.label.contains("Fuera de tu límite"))
        over.tap()
        try await waitForState { $0["selectedID"] as? String == "audit-over" && $0["routeState"] as? String == "exceedsDetourLimit" }
        XCTAssertEqual((state["rankedIDs"] as? [String])?.first, "audit-winner")
        let queries = try routes.fuelRequests()
        XCTAssertTrue(queries.contains { $0.url == "/api/stations/snapshot?fuel=U91" })
        XCTAssertTrue(queries.allSatisfy { !$0.url.contains("lat=") && !$0.url.contains("lon=") })
        attachScreenshot("route-savings-audit")
    }

    func testSingleValidRouteShowsNoSavingsAmount() async throws {
        try routes.enableSavingsAudit()
        try routes.setSnapshotControl(priceOverrides: [:], omitIDs: ["audit-fast", "audit-lowest"])
        launchFixture(routeMode: true)
        openStops()
        try await waitForState { $0["comparedCount"] as? Int == 2 }
        XCTAssertTrue(app.staticTexts["stops.reason"].label.contains("Única opción elegible"))
        XCTAssertTrue(app.descendants(matching: .any)["stops.selected"].label.contains("Valley Fuel"))
        let navigation = app.buttons["stops.navigate"]
        try scrollTo(navigation)
        let priorRecordID = state["latestNavigationRecordID"] as? String ?? ""
        navigation.tap()
        try await waitForState { ($0["latestNavigationRecordID"] as? String ?? "") != priorRecordID }
        XCTAssertTrue(state["latestNavigationReferenceName"] is NSNull)
        XCTAssertTrue(state["latestNavigationSavingAUD"] is NSNull)
        XCTAssertNotNil(state["latestNavigationTotalAUD"] as? Double)
        openStops()
        XCTAssertTrue(app.staticTexts["stops.reason"].label.contains("Única opción elegible"))
    }

    func testRouteCandidateDenominatorIsDistinctFromVisibleCorridorCount() async throws {
        try routes.enableLargeCorridorAudit()
        try routes.holdFuels(["U91"])
        launchFixture(routeMode: true)
        openStops()
        _ = try await routes.waitForPendingFuel("U91")
        try await waitForState { $0["loading"] as? Bool == true && ($0["corridorCount"] as? Int) == 0 }
        XCTAssertTrue(app.staticTexts["Consultando precios…"].exists)
        XCTAssertFalse(app.staticTexts["station.list.count"].exists, "A corridor that has not been built must not be presented as zero stations.")
        attachScreenshot("route-corridor-loading-before-count")

        try routes.releaseFuel("U91")
        try await waitForState { $0["comparedCount"] as? Int == 8 && ($0["corridorCount"] as? Int) == 15 }
        XCTAssertEqual((state["candidateIDs"] as? [String] ?? []).count, 8)
        XCTAssertEqual(state["routeMessage"] as? String, "Rutas calculadas: 8/8 candidatas")
        XCTAssertEqual((state["stationIDs"] as? [String])?.count, 15)
        let coverage = app.staticTexts["station.list.compared-count"]
        try scrollTo(coverage)
        XCTAssertEqual(coverage.label, "8 de 8 preseleccionadas con costo calculado")
        XCTAssertEqual(app.staticTexts["stops.corridor.coverage"].label, "8 de 15 estaciones del corredor con coste vigente")
        XCTAssertTrue(app.staticTexts["8 preseleccionadas · 8 evaluaciones completadas"].exists)
        XCTAssertEqual(app.staticTexts["station.list.count"].label, "15")
    }

    func testCentTiePrefersFasterRouteWithSavedPrices() async throws {
        try routes.enableSavingsAudit()
        try routes.setSnapshotControl(priceOverrides: ["audit-winner": 214.56], omitIDs: ["audit-lowest"])
        launchFixture(routeMode: true)
        openStops()
        try await waitForState { $0["comparedCount"] as? Int == 3 }
        XCTAssertTrue(app.descendants(matching: .any)["stops.selected"].waitForExistence(timeout: 5))
        XCTAssertEqual(state["rankedIDs"] as? [String], ["audit-fast", "audit-winner"])
        XCTAssertTrue(app.descendants(matching: .any)["stops.selected"].label.contains("Quick Stop"))
        XCTAssertTrue(app.staticTexts["stops.reason"].label.contains("Valley Fuel"))

        openStops()
        XCTAssertTrue(app.staticTexts["stops.reason"].label.contains("Mismo costo que Valley Fuel"))
        try routes.enableSavingsAudit(stale: true)
        app.buttons["Actualizar precios"].tap()
        try await waitForState { $0["comparedCount"] as? Int == 3 && $0["loading"] as? Bool == false }
        XCTAssertTrue(app.descendants(matching: .any)["stops.status"].label.contains("Precios sin actualizar"))
        XCTAssertEqual(state["rankedIDs"] as? [String], [])
        XCTAssertTrue(app.descendants(matching: .any)["stops.selected"].exists)
        XCTAssertTrue(app.staticTexts["Último precio conocido"].exists)
        XCTAssertFalse(app.staticTexts["stops.total"].exists)
    }

    func testFuelChangeClearsPreviousRouteWhileNewPricesArePending() async throws {
        try routes.setEmptyFuels(["E10"])
        try routes.holdFuels(["E10"])
        launchFixture()
        try await waitForState { $0["comparedCount"] as? Int == 6 }
        let mapControl = app.buttons["Mapa"]
        let radius = app.buttons["search.radius"]
        let sort = app.buttons["search.sort"]
        let controlPositions = [mapControl.frame.minY, radius.frame.minY, sort.frame.minY]

        try tapFuel("E10")
        _ = try await routes.waitForPendingFuel("E10")
        try await waitForState { $0["loading"] as? Bool == true && ($0["rankedIDs"] as? [String])?.isEmpty == true }
        XCTAssertEqual(app.staticTexts["station.list.count"].label, "Consultando E10…")
        XCTAssertFalse(app.staticTexts["station.row.price.near-1"].exists)
        XCTAssertEqual([mapControl.frame.minY, radius.frame.minY, sort.frame.minY], controlPositions)
        try routes.releaseFuel("E10")
        try await waitForState { $0["loading"] as? Bool == false && ($0["stationIDs"] as? [String])?.isEmpty == true }
        XCTAssertEqual([mapControl.frame.minY, radius.frame.minY, sort.frame.minY], controlPositions)
        XCTAssertTrue(app.staticTexts["Sin estaciones"].exists)
    }

    func testRowNavigationOpensItsOwnStationWithoutChangingSelection() async throws {
        launchFixture()
        try await waitForState { $0["comparedCount"] as? Int == 6 }
        try tapRow("near-1")
        try await waitForState { $0["selectedID"] as? String == "near-1" && $0["routeState"] as? String == "available" }
        let options = app.buttons["station.options.outside-1"]
        try scrollTo(options)
        options.tap()
        let navigateRow = app.buttons["station.row.navigate.outside-1"]
        XCTAssertTrue(navigateRow.waitForExistence(timeout: 5))
        navigateRow.tap()
        try await waitForState { ($0["mapPayload"] as? String ?? "").contains("Fixture Outside Target|-35.2809|149.14|MKLaunchOptionsDirectionsModeDriving") }
        XCTAssertEqual(state["selectedID"] as? String, "near-1", "Row navigation must keep its own destination without changing the selected recommendation.")
        XCTAssertEqual(state["visibleTraceStationID"] as? String, "near-1")
        attachScreenshot("row-navigation-keeps-its-own-station")
    }

    func testMapsAdapterOpensSelectedStationInDrivingMode() async throws {
        launchFixture(captureMaps: false, resetPreferences: true)
        try await waitForState { $0["comparedCount"] as? Int == 6 }
        try tapRow("near-1")
        try await waitForState { $0["selectedID"] as? String == "near-1" && $0["routeState"] as? String == "available" }
        try tapRow("outside-1")
        try await waitForState { $0["selectedID"] as? String == "outside-1" && $0["routeState"] as? String == "pending" }
        let navigation = app.buttons["station.row.navigate.outside-1"]
        try scrollTo(navigation)
        navigation.tap()

        let maps = XCUIApplication(bundleIdentifier: "com.apple.Maps")
        XCTAssertTrue(maps.wait(for: .runningForeground, timeout: 10), "Apple Maps did not become foreground after the station CTA.")
        let notNow = maps.buttons["Not Now"]
        if notNow.waitForExistence(timeout: 3) { notNow.tap() }
        XCTAssertTrue(maps.wait(for: .runningForeground, timeout: 5))
        print("Apple Maps UI after first-run prompt: \(maps.debugDescription)")
        attachScreenshot("A13-Apple-Maps-handoff", from: maps)
    }

    func testActualMapsHandoffAndReturnToFinalDestination() async throws {
        try routes.enableSavingsAudit()
        launchFixture(captureMaps: false, routeMode: true)
        #if !targetEnvironment(simulator)
        let networkPermission = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow"]
        if networkPermission.waitForExistence(timeout: 3) { networkPermission.tap() }
        #endif
        openStops()
        try await waitForState { $0["comparedCount"] as? Int == 4 }
        let maps = XCUIApplication(bundleIdentifier: "com.apple.Maps")
        let navigate = app.buttons["stops.navigate"]
        try scrollTo(navigate)
        navigate.tap()
        XCTAssertTrue(maps.wait(for: .runningForeground, timeout: 12))
        attachScreenshot("maps-parada", from: maps)
        app.activate()
        let continueTrip = app.buttons["active-trip.continue"]
        XCTAssertTrue(continueTrip.waitForExistence(timeout: 5))
        XCTAssertTrue(continueTrip.label.contains("Fixture Final Destination"))
        try scrollTo(continueTrip)
        continueTrip.tap()
        XCTAssertTrue(maps.wait(for: .runningForeground, timeout: 12))
        attachScreenshot("maps-destino-final", from: maps)
    }

    func testLocationDeniedDoesNotQueryWithoutOrigin() async throws {
        launchFixture(locationDenied: true)
        let manualZone = app.buttons["search.manual-zone"]
        XCTAssertTrue(manualZone.waitForExistence(timeout: 5))
        XCTAssertEqual(state["originName"] as? String, "Elige una zona o usa el GPS")
        try tapFuel("E10")
        app.buttons["Actualizar precios"].tap()
        XCTAssertTrue(try routes.fuelRequests().isEmpty)
        XCTAssertTrue(app.buttons["Abrir Ajustes"].exists)

        try routes.setEmptyFuels(["E10"])
        manualZone.tap()
        let query = app.textFields["Dirección, suburbio o lugar"]
        XCTAssertTrue(query.waitForExistence(timeout: 5))
        query.tap()
        query.typeText("Origen\n")
        let result = app.buttons.containing(.staticText, identifier: "Origen de prueba").firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 5))
        result.tap()
        let changeZone = app.buttons["search.change-zone"]
        XCTAssertTrue(changeZone.waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["No encontramos estaciones con E10 en esta zona."].exists)
        changeZone.tap()
        XCTAssertTrue(query.waitForExistence(timeout: 5))
    }

    func testLocationButtonUsesDeviceCoordinatesOnFirstQuery() async throws {
        XCUIDevice.shared.location = XCUILocation(location: CLLocation(latitude: -33.87, longitude: 151.21))
        defer { XCUIDevice.shared.location = nil }
        launchFixture(fixtureOrigin: false)
        XCTAssertTrue(try routes.fuelRequests().isEmpty)
        app.buttons["search.use-location"].tap()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let allow = springboard.buttons["Allow While Using App"]
        if allow.waitForExistence(timeout: 3) { allow.tap() }
        try await waitForState { ($0["originName"] as? String)?.contains("GPS") == true }
        _ = try await routes.waitForPendingFuel("U91")
        let requests = try routes.fuelRequests()
        let first = try XCTUnwrap(requests.first)
        let components = try XCTUnwrap(URLComponents(string: "http://localhost" + first.url))
        let values = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(Double(values["lat"] ?? "") ?? 0, -33.87, accuracy: 0.001)
        XCTAssertEqual(Double(values["lon"] ?? "") ?? 0, 151.21, accuracy: 0.001)
    }

    func testE10SelectionRefreshPersistenceAndLateU91ResponseStayFuelSpecific() async throws {
        try routes.setEmptyFuels(["E10"])
        launchFixture(resetPreferences: true)
        try await waitForState { $0["fuel"] as? String == "U91" && $0["loading"] as? Bool == false }

        try routes.holdFuels(["U91"])
        try tapFuel("E10")
        try await waitForState { $0["fuel"] as? String == "E10" && $0["loading"] as? Bool == false && ($0["stationIDs"] as? [String])?.isEmpty == true }
        XCTAssertTrue(app.staticTexts["Sin estaciones"].exists, "A valid empty E10 response must remain empty.")
        XCTAssertEqual(try routes.fuelRequests().last?.fuel, "E10", "Selecting E10 must send a new E10 query.")

        try routes.setEmptyFuels([])
        app.buttons["Actualizar precios"].tap()
        try await waitForState { $0["fuel"] as? String == "E10" && $0["loading"] as? Bool == false && ($0["stationIDs"] as? [String])?.isEmpty == false }
        let prices = state["stationPrices"] as? [String: Double] ?? [:]
        let fuels = state["stationFuels"] as? [String: String] ?? [:]
        XCTAssertFalse(prices.isEmpty)
        XCTAssertTrue(fuels.values.allSatisfy { $0 == "E10" })
        XCTAssertEqual(prices["near-1"] ?? .nan, 189.9, accuracy: 0.001)
        try tapRow("near-1")
        XCTAssertEqual(app.staticTexts["station.row.price.near-1"].label, "189.9 ¢/L")
        try scrollMapIntoView()
        XCTAssertEqual(app.staticTexts["station.row.price.near-1"].label, "189.9 ¢/L", "The map detail must use the same price as the list.")
        attachScreenshot("E10-list-pin-card-prices")
        let e10RequestsBeforeRefresh = try routes.fuelRequests().filter { $0.fuel == "E10" }.count

        // The first U91 request remains held while the app switches back to E10.
        try tapFuel("U91")
        let heldU91 = try await routes.waitForPendingFuel("U91")
        try tapFuel("E10")
        try await waitForState { $0["fuel"] as? String == "E10" && $0["loading"] as? Bool == false && ($0["stationPrices"] as? [String: Double])?["near-1"] == 189.9 }
        try routes.releaseFuel("U91")
        try await waitForState { $0["fuel"] as? String == "E10" && $0["loading"] as? Bool == false }
        XCTAssertEqual(state["fuel"] as? String, "E10")
        XCTAssertEqual(state["selectedID"] as? String, "near-1")
        XCTAssertEqual((state["stationFuels"] as? [String: String] ?? [:]).values.first, "E10")
        XCTAssertNotNil(heldU91)

        app.terminate()
        app = nil
        launchFixture(resetPreferences: false)
        try await waitForState { $0["fuel"] as? String == "E10" && $0["loading"] as? Bool == false && ($0["rankedIDs"] as? [String])?.isEmpty == false }
        let relaunchedState = state
        let relaunchedSelectedID = relaunchedState["selectedID"] as? String ?? ""
        let relaunchedFuels = relaunchedState["stationFuels"] as? [String: String] ?? [:]
        XCTAssertEqual(relaunchedFuels[relaunchedSelectedID], "E10")
        XCTAssertTrue(app.staticTexts["station.row.price.\(relaunchedSelectedID)"].label.contains(relaunchedState["selectedPrice"] as? String ?? "—"), "E10 should survive app relaunch with the selected station's matching price. State: \(relaunchedState)")
        let requestsBeforeUpdate = try routes.fuelRequests().filter { $0.fuel == "E10" }.count
        app.buttons["Actualizar precios"].tap()
        try await waitForState { $0["fuel"] as? String == "E10" && $0["loading"] as? Bool == false }
        XCTAssertGreaterThan(try routes.fuelRequests().filter { $0.fuel == "E10" }.count, requestsBeforeUpdate)
        XCTAssertGreaterThan(requestsBeforeUpdate, e10RequestsBeforeRefresh)

        try routes.setMismatchedFuels(["E10"])
        app.buttons["Actualizar precios"].tap()
        try await waitForState { $0["fuel"] as? String == "E10" && $0["loading"] as? Bool == false && ($0["message"] as? String)?.contains("registros inválidos") == true }
        XCTAssertTrue((state["stationFuels"] as? [String: String] ?? [:]).values.allSatisfy { $0 == "E10" }, "A U91 payload must never enter the E10 snapshot.")
        XCTAssertFalse(app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "station.recommended.")).firstMatch.exists)
        try routes.setMismatchedFuels([])
    }

    func testSpanishRouteAndSavedAlertPresentation() async throws {
        try routes.enableSavingsAudit()
        launchFixture(routeMode: true)
        try await waitForState { $0["comparedCount"] as? Int == 4 }
        let expectedPrice = "199.0 ¢/L"
        openStops()
        XCTAssertEqual(app.staticTexts["stops.price"].label, expectedPrice)
        let save = app.buttons["station.save.audit-winner"]
        try scrollTo(save)
        if save.label.contains("Guardar estación") { save.tap() }
        let navigate = app.buttons["stops.navigate"]
        try scrollTo(navigate)
        navigate.tap()
        attachScreenshot("consistency-route")

        app.tabBars.buttons["Guardadas"].tap()
        let card = app.descendants(matching: .any)["saved.station.audit-winner"]
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        XCTAssertEqual(card.staticTexts["station.row.price.audit-winner"].label, expectedPrice)
        let remove = card.buttons["price-alert.remove.audit-winner.U91"]
        if remove.exists { remove.tap() }
        card.buttons["price-alert.add.audit-winner.U91"].tap()
        let target = app.textFields["price-alert.target"]
        XCTAssertTrue(target.waitForExistence(timeout: 5))
        target.tap()
        target.typeText("199,0")
        XCTAssertTrue(app.staticTexts[expectedPrice].exists)
        attachScreenshot("editor-aviso")
        app.buttons["price-alert.save"].tap()
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow"]
        if allow.waitForExistence(timeout: 3) { allow.tap() }
        XCTAssertTrue(card.staticTexts["U91 · Avisar a 199.0 ¢/L o menos"].waitForExistence(timeout: 5))
        XCTAssertTrue(card.buttons["price-alert.edit.audit-winner.U91"].exists)
        try scrollTo(card.buttons["station.save.audit-winner"])
        card.buttons["station.save.audit-winner"].tap()
        XCTAssertTrue(card.buttons["price-alert.edit.audit-winner.U91"].exists)
        app.terminate()
        launchFixture(routeMode: true, openAlertRule: "audit-winner|U91")
        let edit = card.buttons["price-alert.edit.audit-winner.U91"]
        XCTAssertTrue(target.waitForExistence(timeout: 5))
        XCTAssertTrue(app.navigationBars["Editar aviso"].exists)
        attachScreenshot("aviso-destino-arranque-controlado")
        XCTAssertEqual((target.value as? String)?.replacingOccurrences(of: ",", with: "."), "199.0")
        app.buttons["Cancelar"].tap()
        let review = app.buttons["price-alert.review"]
        try scrollTo(review)
        review.tap()
        let reviewResult = app.staticTexts["price-alert.review-result"]
        XCTAssertTrue(reviewResult.waitForExistence(timeout: 8))
        XCTAssertTrue(reviewResult.label.contains("completa"))
        try routes.setEmptyFuels(["U91"])
        review.tap()
        let deadline = Date().addingTimeInterval(8)
        while (!reviewResult.exists || !reviewResult.label.contains("fallida")), Date() < deadline {
            try await Task.sleep(for: .milliseconds(150))
        }
        XCTAssertTrue(reviewResult.label.contains("1 regla sin comprobar"))
        try scrollTo(edit)
        XCTAssertTrue(card.staticTexts.containing(NSPredicate(format: "label BEGINSWITH %@", "Último precio válido: 199.0 ¢/L")).firstMatch.exists)
        attachScreenshot("consistency-saved")

        let add = card.buttons["price-alert.add.audit-winner.U91"]
        try scrollTo(add)
        add.tap()
        app.buttons["price-alert.fuel"].tap()
        app.buttons["E10"].tap()
        target.tap()
        target.typeText("100")
        app.buttons["price-alert.save"].tap()
        let partialDeadline = Date().addingTimeInterval(8)
        while (!reviewResult.exists || !reviewResult.label.contains("parcial")), Date() < partialDeadline {
            try await Task.sleep(for: .milliseconds(150))
        }
        XCTAssertEqual(reviewResult.label, "Revisión parcial · 1 regla sin comprobar")
        let removeE10 = card.buttons["price-alert.remove.audit-winner.E10"]
        try scrollTo(removeE10)
        removeE10.tap()
        try scrollTo(remove)
        remove.tap()

        app.tabBars.buttons["Vehículo"].tap()
        attachScreenshot("consistency-vehicle")
        let historyDate = app.staticTexts.matching(identifier: "history.recorded-at").firstMatch
        try scrollTo(historyDate)
        XCTAssertNotNil(historyDate.label.range(of: #"^\d{2}/\d{2}/\d{4} \d{2}:\d{2}$"#, options: .regularExpression))

        app.terminate()
        launchFixture(openAlertRule: "audit-winner|U91")
        XCTAssertTrue(app.tabBars.buttons["Guardadas"].isSelected)
        XCTAssertTrue(app.staticTexts["El aviso ya no existe. Puedes consultar tus estaciones y avisos aquí."]
            .waitForExistence(timeout: 5))
        XCTAssertFalse(target.exists)
    }

    func testStopsCompareSelectedStationAndOpenMaps() async throws {
        try routes.enableSavingsAudit()
        launchFixture(routeMode: true)
        try await waitForState { $0["comparedCount"] as? Int == 4 }
        attachScreenshot("stops-before-search")

        openStops()
        let selected = app.descendants(matching: .any)["stops.selected"]
        XCTAssertTrue(selected.waitForExistence(timeout: 5))
        XCTAssertTrue(selected.label.contains("Valley Fuel"))
        XCTAssertEqual(app.staticTexts["stops.price"].label, "199.0 ¢/L")
        XCTAssertEqual(app.staticTexts["stops.total"].label, "$79.76")
        assertDecisionAccessibility()
        XCTAssertTrue(app.descendants(matching: .any)["stops.detour"].label.contains("min de desvío frente a la ruta directa"))
        XCTAssertTrue(app.staticTexts["stops.reason"].label.contains("Quick Stop"))
        attachScreenshot("stops-after-decision")
        try scrollTo(app.staticTexts["Ruta directa"])
        attachScreenshot("stops-after-map")

        let pin = app.buttons["stops.pin.audit-fast"]
        try scrollTo(pin)
        pin.tap()
        XCTAssertEqual(selected.label, "Quick Stop")
        XCTAssertEqual(app.staticTexts["stops.price"].label, "215.0 ¢/L")
        XCTAssertEqual(app.staticTexts["stops.total"].label, "$86.00")
        XCTAssertTrue(app.staticTexts["U91"].exists)
        XCTAssertTrue(app.staticTexts["stops.detour"].label.contains("0 min"))
        XCTAssertTrue(app.staticTexts["stops.reason"].label.contains("Valley Fuel") ||
                      app.staticTexts["stops.reason"].label.contains("Cut Price"))

        let navigate = app.buttons["stops.navigate"]
        try scrollTo(navigate)
        navigate.tap()
        XCTAssertTrue(app.staticTexts["Parada elegida: Quick Stop"].waitForExistence(timeout: 5))

        let alternative = app.buttons["stops.row.audit-over"]
        try scrollTo(alternative)
        XCTAssertTrue(alternative.label.contains("Fuera de tu límite"))
        alternative.tap()
        XCTAssertEqual(selected.label, "Long Interchange")
        XCTAssertEqual(app.staticTexts["stops.price"].label, "150.0 ¢/L")
        XCTAssertEqual(app.staticTexts["stops.total"].label, "$60.12")
        XCTAssertEqual(app.staticTexts["stops.detour"].label, "≈ 11 min de desvío frente a la ruta directa")
        let reason = app.staticTexts["stops.reason"]
        XCTAssertTrue(reason.label.contains("Supera tu límite"))
        XCTAssertTrue(app.staticTexts["stops.comparing"].exists)
        XCTAssertTrue(app.staticTexts["Parada elegida: Quick Stop"].exists)
        try scrollTo(navigate)
        navigate.tap()
        XCTAssertTrue(app.staticTexts["Parada elegida: Long Interchange"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["stops.comparing"].exists)
        XCTAssertTrue(app.buttons["active-trip.continue"].label.contains("Fixture Final Destination"))

        app.tabBars.buttons["Buscar"].tap()
        XCTAssertTrue((state["mapPayload"] as? String ?? "").contains("Long Interchange"))
    }

    func testStopsWithoutRouteOpensExistingPlanner() throws {
        launchFixture(locationDenied: true, fixtureOrigin: false)
        app.tabBars.buttons["Mi ruta"].tap()
        XCTAssertFalse(app.tabBars.buttons["Paradas"].exists)
        XCTAssertTrue(app.navigationBars["Mi ruta"].exists)
        for (button, query) in [("Elegir origen", "Origen"), ("Buscar destino", "Destino")] {
            app.buttons[button].tap()
            let field = app.textFields["Dirección, suburbio o lugar"]
            XCTAssertTrue(field.waitForExistence(timeout: 5))
            field.tap()
            field.typeText(query + "\n")
            let result = app.buttons.containing(.staticText, identifier: query + " de prueba").firstMatch
            XCTAssertTrue(result.waitForExistence(timeout: 5))
            if query == "Destino" { attachScreenshot("buscador-destino") }
            result.tap()
        }
        openStops()
        app.navigationBars["Paradas"].buttons["Mi ruta"].tap()
        XCTAssertTrue(app.buttons["Origen de prueba"].exists)
        XCTAssertTrue(app.buttons["Destino de prueba"].exists)
        XCTAssertTrue(app.buttons["route.compare-stops"].exists)
    }

    func testVehiclePreferencesSurviveTabNavigation() throws {
        launchFixture()
        app.tabBars.buttons["Vehículo"].tap()
        let membership = app.switches["vehicle.membership"].firstMatch
        try scrollTo(membership)
        let previous = membership.value as? String
        let toggle = membership.switches.firstMatch
        if toggle.exists {
            toggle.tap()
        } else {
            membership.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        }
        XCTAssertNotEqual(membership.value as? String, previous)
        app.tabBars.buttons["Buscar"].tap()
        app.tabBars.buttons["Vehículo"].tap()
        try scrollTo(membership)
        XCTAssertNotEqual(membership.value as? String, previous)
        XCTAssertTrue(app.staticTexts["vehicle.draft-status"].exists)
        try scrollTo(app.buttons["Guardar preferencias"])
        app.buttons["Guardar preferencias"].tap()
        XCTAssertTrue(app.tabBars.buttons["Vehículo"].isSelected)
        XCTAssertTrue(app.descendants(matching: .any)["vehicle.save-status"].exists)
        app.tabBars.buttons["Buscar"].tap()
        app.tabBars.buttons["Vehículo"].tap()
        try scrollTo(membership)
        XCTAssertNotEqual(membership.value as? String, previous)
    }

    func testStopsDistinguishFailedAndUnevaluatedStations() async throws {
        try routes.enableLargeCorridorAudit()
        launchFixture(routeMode: true)
        try await waitForState { $0["comparedCount"] as? Int == 8 }
        openStops()
        let row = app.buttons["stops.row.audit-failed"]
        try scrollTo(row)
        XCTAssertTrue(row.label.contains("Desvío sin calcular"))
        row.tap()
        XCTAssertTrue(app.staticTexts["Coste de carga · desvío sin calcular"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["stops.navigate"].exists)
    }

    func testStopsIgnorePreviousFuelAfterLateRefresh() async throws {
        try routes.enableSavingsAudit()
        launchFixture(routeMode: true)
        try await waitForState { $0["comparedCount"] as? Int == 4 }
        app.tabBars.buttons["Mi ruta"].tap()
        app.buttons["route.compare-stops"].tap()
        XCTAssertTrue(app.staticTexts["stops.price"].waitForExistence(timeout: 5))
        try routes.holdFuels(["U91", "E10"])
        app.buttons["Actualizar precios"].tap()
        _ = try await routes.waitForPendingFuel("U91")
        try await waitForState { $0["fuel"] as? String == "U91" && $0["loading"] as? Bool == true }
        let selectedDuringRefresh = app.staticTexts["stops.selected"]
        if selectedDuringRefresh.exists { XCTAssertEqual(selectedDuringRefresh.label, "Valley Fuel") }
        else { XCTAssertTrue(app.staticTexts["Última selección: Valley Fuel"].exists) }
        app.buttons["route.options"].tap()
        app.buttons["E10"].tap()
        _ = try await routes.waitForPendingFuel("E10")
        XCTAssertFalse(app.staticTexts["stops.price"].exists)
        try routes.releaseFuel("E10")
        let price = app.staticTexts["stops.price"]
        XCTAssertTrue(price.waitForExistence(timeout: 8))
        let currentPrice = price.label
        try routes.releaseFuel("U91")
        try await waitForState { $0["fuel"] as? String == "E10" && $0["comparedCount"] as? Int == 4 }
        XCTAssertEqual(app.staticTexts["stops.price.fuel"].label, "E10")
        XCTAssertEqual(price.label, "189.9 ¢/L")
        XCTAssertEqual(price.label, currentPrice)
    }

    func testStopsRefreshRetainsIdentityAndRetryRestoresComparison() async throws {
        try routes.enableSavingsAudit()
        launchFixture(routeMode: true)
        try await waitForState { $0["comparedCount"] as? Int == 4 }
        openStops()
        try routes.holdFuels(["U91"])
        app.buttons["Actualizar precios"].tap()
        try await waitForState { $0["loading"] as? Bool == true }
        XCTAssertTrue(app.descendants(matching: .any)["stops.selected"].label.contains("Valley Fuel"))
        XCTAssertTrue(app.staticTexts["stops.price"].exists)
        try routes.enableSavingsAudit(stale: true)
        try routes.releaseFuel("U91")
        let retry = app.buttons["Reintentar"]
        XCTAssertTrue(retry.waitForExistence(timeout: 8))
        try routes.holdFuels([])
        try routes.enableSavingsAudit()
        try routes.setMismatchedFuels(["U91"])
        retry.tap()
        try await waitForState { ($0["message"] as? String)?.contains("registros inválidos") == true }
        XCTAssertTrue(retry.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["stops.price"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.descendants(matching: .any)["stops.status"].label.contains("Precios sin actualizar"))
        try routes.setMismatchedFuels([])
        retry.tap()
        XCTAssertTrue(app.staticTexts["stops.price"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.descendants(matching: .any)["stops.status"].exists)
    }

    func testStopsMaximumTextAllowsNavigation() async throws {
        try routes.enableSavingsAudit(longName: true)
        launchFixture(routeMode: true, maximumText: true)
        openStops()
        XCTAssertTrue(app.staticTexts["stops.reason"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.descendants(matching: .any)["stops.selected"].label.contains("Kings Highway Eastbound"))
        XCTAssertEqual(app.staticTexts["stops.price"].label, "199.0 ¢/L")
        XCTAssertEqual(app.staticTexts["stops.price.fuel"].label, "U91")
        XCTAssertTrue(app.staticTexts["stops.price.fuel"].isHittable)
        attachScreenshot("paradas-texto-maximo")
        let navigate = app.buttons["stops.navigate"]
        try scrollTo(navigate)
        XCTAssertTrue(navigate.isHittable)
        XCTAssertGreaterThanOrEqual(navigate.frame.height, 44)
        assertDecisionAccessibility()
        try scrollTo(app.staticTexts["Ruta con parada"])
        attachScreenshot("leyenda-texto-maximo")
    }

    private func assertDecisionAccessibility() {
        let price = app.staticTexts["stops.price"]
        let fuel = app.staticTexts["stops.price.fuel"]
        let station = app.staticTexts["stops.selected"]
        XCTAssertEqual(fuel.label, "U91")
        XCTAssertLessThan(price.frame.minY, fuel.frame.minY)
        XCTAssertLessThan(fuel.frame.minY, station.frame.minY)
        XCTAssertTrue(station.isSelected)
    }

    func testStopsDistinguishEmptyCorridorAndUnavailablePrices() async throws {
        try routes.enableSavingsAudit()
        try routes.setEmptyFuels(["U91"])
        launchFixture(routeMode: true)
        try await waitForState { $0["routeMessage"] as? String == "No encontramos estaciones en el corredor." }
        openStops()
        let status = app.descendants(matching: .any)["stops.status"]
        XCTAssertTrue(status.label.contains("Sin estaciones en el corredor"))
        XCTAssertFalse(app.staticTexts["stops.price"].exists)

        try routes.enableSavingsAudit(stale: true)
        app.buttons["Actualizar precios"].tap()
        XCTAssertTrue(status.waitForExistence(timeout: 8))
        try await waitForState { $0["loading"] as? Bool == false }
        XCTAssertTrue(status.label.contains("Sin precios actualizados"))
        XCTAssertFalse(app.staticTexts["stops.price"].exists)
    }

    func testNearbyShowsSingleResultAndCanExpandRadiusFromSearch() async throws {
        try routes.setSnapshotControl(priceOverrides: [:], omitIDs: [
            "near-2", "near-3", "cheap-1", "cheap-2", "cheap-3", "outside-1", "outside-2", "outside-3"
        ])
        launchFixture()
        try await waitForState { ($0["stationIDs"] as? [String]) == ["near-1"] && $0["loading"] as? Bool == false }
        XCTAssertEqual(app.staticTexts["station.list.count"].label, "1 estación encontrada")
        XCTAssertFalse(app.descendants(matching: .any)["station.recommended.near-1"].exists)
        XCTAssertTrue(app.buttons["station.row.navigate.near-1"].exists)

        try routes.setSnapshotControl(priceOverrides: [:], omitIDs: [])
        let expand = app.buttons["search.expand-radius"]
        XCTAssertEqual(expand.label, "Ampliar a 20 km")
        try scrollTo(expand)
        expand.tap()
        try await waitForState { ($0["stationIDs"] as? [String])?.count == 9 && $0["loading"] as? Bool == false }
        XCTAssertTrue(try routes.fuelRequests().contains { $0.url.contains("radius=20") })
        XCTAssertEqual(app.staticTexts["station.list.count"].label, "9 estaciones encontradas")
        try tapRow("near-1")
        XCTAssertTrue(app.buttons["station.row.navigate.near-1"].exists)
    }

    func testNearbyLabelsExpiredPricesInListAndMapDetails() async throws {
        try routes.enableSavingsAudit(stale: true)
        launchFixture()
        try await waitForState {
            $0["loading"] as? Bool == false && ($0["stationIDs"] as? [String])?.contains("audit-winner") == true
        }
        try tapRow("audit-winner")
        let price = app.staticTexts["station.row.price.audit-winner"]
        XCTAssertEqual(price.label, "199.0 ¢/L")
        XCTAssertTrue(app.staticTexts["Último precio conocido"].exists)
        XCTAssertFalse(app.staticTexts["station.row.total.audit-winner"].exists)
        XCTAssertTrue(app.staticTexts["search.sort-status"].label.contains("distancia"))
        try scrollMapIntoView()
        XCTAssertEqual(price.label, "199.0 ¢/L")
        XCTAssertTrue(app.buttons["station.row.navigate.audit-winner"].exists)
    }

    func testPriceSortRestoresItsCriterionAfterFreshPricesReturn() async throws {
        try routes.enableSavingsAudit(stale: true)
        try routes.setSnapshotControl(priceOverrides: [:], omitIDs: ["audit-over", "audit-off", "audit-failed", "audit-members"])
        launchFixture()
        try await waitForState { $0["loading"] as? Bool == false && ($0["stationIDs"] as? [String])?.count == 3 }
        let sort = app.buttons["search.sort"]
        try scrollTo(sort)
        sort.tap()
        app.buttons["Precio por litro"].tap()
        let sortStatus = app.staticTexts["search.sort-status"]
        XCTAssertTrue(sortStatus.label.contains("Precio por litro pendiente"))
        let fast = app.staticTexts["station.row.name.audit-fast"]
        let cheap = app.staticTexts["station.row.name.audit-lowest"]
        try scrollTo(fast)
        XCTAssertLessThan(fast.frame.minY, cheap.frame.minY)

        try routes.enableSavingsAudit()
        let refresh = app.buttons["Actualizar precios"]
        try scrollTo(refresh)
        refresh.tap()
        try await waitForState { $0["loading"] as? Bool == false && $0["selectedPrice"] as? String != "—" }
        XCTAssertFalse(sortStatus.exists)
        XCTAssertTrue(sort.label.contains("Precio por litro"))
        try scrollTo(cheap)
        XCTAssertLessThan(cheap.frame.minY, fast.frame.minY)
    }

    func testNearbyStartsWithListAndRetainsSelectionAcrossMapToggle() async throws {
        launchFixture()
        try await waitForState { $0["comparedCount"] as? Int == 6 }
        XCTAssertTrue(app.buttons["Lista"].isSelected)
        XCTAssertFalse(app.descendants(matching: .any)["station.map"].exists)
        try tapRow("near-1")
        try scrollMapIntoView()
        XCTAssertTrue(app.buttons["station.select.near-1"].isSelected)
        let list = app.buttons["Lista"]
        try scrollTo(list)
        list.tap()
        XCTAssertEqual(state["selectedID"] as? String, "near-1")
        XCTAssertFalse(app.descendants(matching: .any)["station.map"].exists)
    }

    func testVehicleEditorReturnsToExistingComparison() async throws {
        try routes.enableSavingsAudit()
        launchFixture(routeMode: true)
        openStops()
        try await waitForState { $0["comparedCount"] as? Int == 4 }
        let routeEvents = state["routeEvents"] as? [[String: String]]
        app.buttons["route.options"].tap()
        app.buttons["Ajustar vehículo"].tap()
        XCTAssertTrue(app.navigationBars["Tu vehículo"].exists)
        let save = app.buttons["Guardar preferencias"]
        try scrollTo(save)
        save.tap()
        XCTAssertTrue(app.navigationBars["Paradas"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.tabBars.buttons["Mi ruta"].isSelected)
        XCTAssertTrue(app.descendants(matching: .any)["route.vehicle.saved"].exists)
        XCTAssertTrue(app.staticTexts["stops.price"].waitForExistence(timeout: 8))
        XCTAssertEqual(state["routeEvents"] as? [[String: String]], routeEvents)
    }

    func testTabsRestoreSeparateSelectionsAndFavoriteOpensStops() async throws {
        launchFixture(routeMode: true)
        let search = app.tabBars.buttons["Buscar"]
        let route = app.tabBars.buttons["Mi ruta"]
        search.tap()
        try await waitForState { $0["comparedCount"] as? Int == 6 }
        try tapRow("near-1")
        XCTAssertEqual(state["effectiveSelectionID"] as? String, "near-1")

        try routes.enableSavingsAudit()
        route.tap()
        let save = app.buttons["route.save"]
        try scrollTo(save)
        save.tap()
        let favorite = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND NOT identifier BEGINSWITH %@",
                                                       "route.favorite.", "route.favorite.edit.")).matching(NSPredicate(format: "label == %@", "Comparar paradas")).firstMatch
        try scrollTo(favorite)
        favorite.tap()
        XCTAssertTrue(app.navigationBars["Paradas"].waitForExistence(timeout: 5))
        try await waitForState { $0["comparedCount"] as? Int == 4 }

        let alternative = app.buttons["stops.row.audit-over"]
        try scrollTo(alternative)
        alternative.tap()
        let returnToAlternatives = app.buttons["stops.return-to-alternatives"]
        XCTAssertTrue(app.buttons["stops.navigate"].isHittable)
        try scrollTo(returnToAlternatives)
        returnToAlternatives.tap()
        XCTAssertTrue(alternative.isHittable)

        let routeEvents = state["routeEvents"] as? [[String: String]]
        search.tap()
        XCTAssertEqual(state["effectiveSelectionID"] as? String, "near-1")
        XCTAssertEqual(state["comparedCount"] as? Int, 6)
        route.tap()
        XCTAssertEqual(state["effectiveSelectionID"] as? String, "audit-over")
        XCTAssertEqual(state["comparedCount"] as? Int, 4)
        XCTAssertEqual(state["routeEvents"] as? [[String: String]], routeEvents)
    }

    private func openStops() {
        let route = app.tabBars.buttons["Mi ruta"]
        if !route.isSelected { route.tap() }
        if !app.navigationBars["Paradas"].exists {
            let compare = app.buttons["route.compare-stops"]
            XCTAssertTrue(compare.waitForExistence(timeout: 5))
            compare.tap()
        }
    }

    func testCommittedStopSurvivesForegroundRefreshAndMissingPrices() async throws {
        try routes.enableSavingsAudit()
        launchFixture(routeMode: true)
        openStops()
        try await waitForState { $0["comparedCount"] as? Int == 4 }

        let selected = app.staticTexts["stops.selected"]
        XCTAssertEqual(selected.label, "Valley Fuel")
        let pin = app.buttons["stops.pin.audit-fast"]
        try scrollTo(pin)
        pin.tap()
        XCTAssertEqual(selected.label, "Quick Stop")
        XCTAssertTrue(pin.isSelected)
        let row = app.buttons["stops.row.audit-fast"]
        try scrollTo(row)
        XCTAssertTrue(row.isSelected)

        let navigate = app.buttons["stops.navigate"]
        try scrollTo(navigate)
        navigate.tap()
        try await waitForState { ($0["mapPayload"] as? String ?? "").hasPrefix("Quick Stop|") }
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertEqual(selected.label, "Quick Stop")
        XCTAssertTrue(app.buttons["active-trip.continue"].label.contains("Fixture Final Destination"))

        try routes.setSnapshotControl(priceOverrides: ["audit-fast": 210], omitIDs: [])
        app.buttons["Actualizar precios"].tap()
        try await waitForState { ($0["stationPrices"] as? [String: Double])?["audit-fast"] == 210 }
        XCTAssertEqual(app.staticTexts["stops.price"].label, "210.0 ¢/L")
        XCTAssertEqual(selected.label, "Quick Stop")
        try scrollTo(pin)
        XCTAssertTrue(pin.isSelected)
        try scrollTo(row)
        XCTAssertTrue(row.isSelected)

        app.terminate()
        launchFixture(keepActiveTrip: true)
        try await waitForState { ($0["rankedIDs"] as? [String])?.first == "audit-winner" }
        XCTAssertEqual(app.staticTexts["stops.selected"].label, "Quick Stop")

        try routes.setSnapshotControl(priceOverrides: [:], omitIDs: ["audit-fast"])
        app.buttons["Actualizar precios"].tap()
        try await waitForState { state in
            (state["rankedIDs"] as? [String])?.contains("audit-winner") == true &&
                (state["stationIDs"] as? [String])?.contains("audit-fast") == false
        }
        XCTAssertEqual(selected.label, "Quick Stop")
        XCTAssertTrue(app.staticTexts["Último precio conocido"].firstMatch.exists)
        XCTAssertFalse(app.staticTexts["stops.total"].exists)

        let alternative = app.buttons["stops.row.audit-over"]
        try scrollTo(alternative)
        alternative.tap()
        XCTAssertEqual(selected.label, "Long Interchange")
        XCTAssertTrue(app.staticTexts["stops.comparing"].exists)
        try scrollTo(row)
        row.tap()
        XCTAssertEqual(selected.label, "Quick Stop")

        app.terminate()
        launchFixture(fixtureOrigin: false, keepActiveTrip: true, serviceUnavailable: true)
        XCTAssertTrue(app.staticTexts["Parada elegida: Quick Stop"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["stops.selected"].label, "Quick Stop")
        XCTAssertFalse(app.staticTexts["stops.total"].exists)
        let continueTrip = app.buttons["active-trip.continue"]
        try scrollTo(continueTrip)
        continueTrip.tap()
        try await waitForState { ($0["mapPayload"] as? String ?? "").hasPrefix("Fixture Final Destination|") }
    }

    func testActiveTripSurvivesOfflineRelaunchAndContinuesToDestination() async throws {
        try routes.enableSavingsAudit()
        launchFixture(routeMode: true)
        openStops()
        try await waitForState { $0["comparedCount"] as? Int == 4 }
        let start = app.buttons["stops.navigate"]
        try scrollTo(start)
        start.tap()
        XCTAssertTrue(app.buttons["active-trip.continue"].waitForExistence(timeout: 5))

        app.terminate()
        launchFixture(keepActiveTrip: true, serviceUnavailable: true)
        XCTAssertTrue(app.navigationBars["Paradas"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Parada elegida: Valley Fuel"].exists)
        XCTAssertTrue(app.staticTexts["Valley Fuel · Audit"].exists)
        XCTAssertEqual(app.staticTexts["active-trip.price"].label, "199.0 ¢/L")
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH %@", "Consultado el")).firstMatch.exists)
        try await waitForState { $0["loading"] as? Bool == false && ($0["rankedIDs"] as? [String]) == [] }
        let continueTrip = app.buttons["active-trip.continue"]
        XCTAssertTrue(continueTrip.label.contains("Fixture Final Destination"))
        continueTrip.tap()
        try await waitForState { ($0["mapPayload"] as? String ?? "").contains("Fixture Final Destination|-35.27|149.15|") }

        let finish = app.buttons["active-trip.finish"]
        try scrollTo(finish)
        finish.tap()
        XCTAssertFalse(continueTrip.exists)
        app.terminate()
        launchFixture(keepActiveTrip: true, serviceUnavailable: true)
        XCTAssertFalse(app.buttons["active-trip.continue"].exists)
    }

    func testEditingLitresReranksCalculatedStops() async throws {
        try routes.enableSavingsAudit()
        launchFixture(routeMode: true)
        openStops()
        try await waitForState { ($0["rankedIDs"] as? [String])?.first == "audit-winner" && $0["comparedCount"] as? Int == 4 }
        let reason = app.staticTexts["stops.reason"]
        XCTAssertTrue(reason.label.contains("Quick Stop · ≈ 2 min más que Quick Stop"))
        let originalRoutes = state["routeEvents"] as? [[String: String]]
        let originalFuelRequests = try routes.fuelRequests().count

        let edit = app.buttons["comparison.edit-litres"]
        try scrollTo(edit)
        edit.tap()
        let input = app.textFields["comparison.litres-input"]
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        input.tap()
        input.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 2) + "200")
        app.buttons["comparison.apply-litres"].tap()

        try await waitForState {
            ($0["rankedIDs"] as? [String])?.first == "audit-lowest"
                && $0["selectedID"] as? String == "audit-lowest"
        }
        XCTAssertTrue(app.staticTexts["stops.selected"].label.contains("Cut Price"))
        XCTAssertTrue(edit.label.contains("200 L"))
        XCTAssertTrue(app.buttons["stops.option.audit-lowest"].label.contains("Menor coste total"))
        XCTAssertEqual(state["routeEvents"] as? [[String: String]], originalRoutes)
        XCTAssertEqual(try routes.fuelRequests().count, originalFuelRequests)
    }

    func testComparisonCardsAndGPSReplacementKeepSameDestination() async throws {
        try routes.enableSavingsAudit()
        launchFixture(routeMode: true)
        openStops()
        try await waitForState { $0["comparedCount"] as? Int == 4 }
        for (id, category) in [("audit-winner", "Menor coste total"), ("audit-fast", "Menor desvío"), ("audit-lowest", "Menor precio por litro")] {
            let option = app.buttons["stops.option.\(id)"]
            XCTAssertTrue(option.exists)
            XCTAssertTrue(option.label.contains(category))
            XCTAssertTrue(option.label.contains("min de desvío frente a la ruta directa"))
            XCTAssertTrue(option.label.contains("Consultado el"))
        }
        let start = app.buttons["stops.navigate"]
        try scrollTo(start)
        start.tap()
        app.tabBars.buttons["Buscar"].tap()
        XCTAssertTrue(app.buttons["active-trip.continue"].waitForExistence(timeout: 5))
        let replace = app.buttons["active-trip.replace"]
        try scrollTo(replace)
        replace.tap()
        try await waitForState { state in
            (state["originName"] as? String)?.contains("GPS") == true
                && (state["rankedIDs"] as? [String]) == ["audit-lowest", "audit-fast"]
        }
        XCTAssertTrue(app.navigationBars["Paradas"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["active-trip.continue"].label.contains("Fixture Final Destination"))
        XCTAssertTrue(app.staticTexts["Parada elegida: Valley Fuel"].exists)
    }

    func testCancelledCSVExportKeepsTheHistoryActionAvailable() async throws {
        let export = try await openCSVExporter()
        let close = app.buttons.matching(NSPredicate(format: "label IN %@", ["Cancel", "Cancelar", "Close", "Cerrar"])).firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 8), app.debugDescription)
        close.tap()
        XCTAssertTrue(export.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Reintentar exportación CSV"].exists)
    }

    func testFailedCSVExportCanBeRetriedFromHistory() async throws {
        _ = try await openCSVExporter(forceFailure: true)
        let save = app.buttons.matching(NSPredicate(format: "label IN %@", ["Save", "Guardar"])).firstMatch
        let retry = app.buttons["Reintentar exportación CSV"]
        if save.waitForExistence(timeout: 3) { save.tap() }
        XCTAssertTrue(retry.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(app.staticTexts["No se pudo exportar el CSV. Puedes reintentar desde el historial."].exists)
        attachScreenshot("vehiculo-exportacion-fallida")
    }

    private func openCSVExporter(forceFailure: Bool = false) async throws -> XCUIElement {
        launchFixture(forceExportFailure: forceFailure)
        try await waitForState { $0["comparedCount"] as? Int == 6 }
        try tapRow("near-1")
        let navigate = app.buttons["station.row.navigate.near-1"]
        try scrollTo(navigate)
        navigate.tap()
        app.tabBars.buttons["Vehículo"].tap()
        let export = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Exportar ")).firstMatch
        try scrollTo(export)
        export.tap()
        return export
    }

    func testLocalAlertBannerOpensThePersistedRuleAfterUnsaving() async throws {
        try await assertAlertOpensRule(terminateBeforeTap: false)
    }

    func testLocalAlertTapOpensThePersistedRuleFromColdStart() async throws {
        #if targetEnvironment(simulator)
        try await assertAlertOpensRule(terminateBeforeTap: true)
        #else
        throw XCTSkip("Requires a disposable simulator notification centre.")
        #endif
    }

    private func assertAlertOpensRule(terminateBeforeTap: Bool) async throws {
        let stationID = terminateBeforeTap ? "near-2" : "near-1"
        let stationName = terminateBeforeTap ? "Fixture Near Two" : "Fixture Near One"
        let price = terminateBeforeTap ? "220.9" : "219.9"
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        launchFixture(delayNotification: terminateBeforeTap, useStandardFixtureDefaults: terminateBeforeTap)
        try await waitForState { $0["comparedCount"] as? Int == 6 }
        try tapRow(stationID)
        let save = app.buttons["station.save.\(stationID)"]
        try scrollTo(save)
        if save.label == "Guardar estación" { save.tap() }
        app.tabBars.buttons["Guardadas"].tap()
        let card = app.descendants(matching: .any)["saved.station.\(stationID)"]
        let remove = card.buttons["price-alert.remove.\(stationID).U91"]
        if remove.exists { remove.tap() }
        let add = card.buttons["price-alert.add.\(stationID).U91"]
        try scrollTo(add)
        add.tap()
        let target = app.textFields["price-alert.target"]
        target.tap()
        target.typeText(price.replacingOccurrences(of: ".", with: ","))
        app.buttons["price-alert.save"].tap()
        let allow = springboard.buttons["Allow"]
        if allow.waitForExistence(timeout: 2) { allow.tap() }
        let unsave = card.buttons["station.save.\(stationID)"]
        if unsave.label == "Quitar de guardadas" { unsave.tap() }

        if terminateBeforeTap {
            let reviewResult = app.staticTexts["price-alert.review-result"]
            let deadline = Date().addingTimeInterval(8)
            while (!reviewResult.exists || !reviewResult.label.contains("completa")), Date() < deadline {
                try await Task.sleep(for: .milliseconds(100))
            }
            XCTAssertTrue(reviewResult.label.contains("completa"))
            app.terminate()
            XCTAssertEqual(app.state, .notRunning)
        }

        let notification = springboard.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", stationName)).firstMatch
        if !notification.waitForExistence(timeout: terminateBeforeTap ? 10 : 2) {
            springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.005))
                .press(forDuration: 0.05, thenDragTo: springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.75)))
            if terminateBeforeTap, !notification.waitForExistence(timeout: 2) {
                springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
                    .press(forDuration: 0.05, thenDragTo: springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.28)))
            }
        }
        let delivered = notification.waitForExistence(timeout: 5)
        if terminateBeforeTap && !delivered {
            throw XCTSkip("SpringBoard did not expose the delivered local notification after termination.")
        }
        XCTAssertTrue(delivered, springboard.debugDescription)
        attachScreenshot(terminateBeforeTap ? "notificacion-arranque-en-frio" : "banner-aviso-219-9", from: springboard)
        notification.tap()
        if terminateBeforeTap, !app.wait(for: .runningForeground, timeout: 3) {
            let open = springboard.buttons.matching(NSPredicate(format: "label IN %@", ["Open", "Abrir"])).firstMatch
            if !open.exists { notification.swipeRight() }
            if open.waitForExistence(timeout: 3) { open.tap() }
            guard app.wait(for: .runningForeground, timeout: 5) else {
                throw XCTSkip("SpringBoard did not bring FuelPilot to the foreground after tapping the notification.")
            }
        }
        XCTAssertTrue(target.waitForExistence(timeout: 8))
        XCTAssertTrue(app.navigationBars["Editar aviso"].exists)
        XCTAssertEqual((target.value as? String)?.replacingOccurrences(of: ",", with: "."), price)
        XCTAssertTrue(app.staticTexts[stationName].exists)
        attachScreenshot(terminateBeforeTap ? "aviso-abierto-en-frio" : "aviso-abierto-desde-banner")
        app.buttons["Cancelar"].tap()
        try scrollTo(remove)
        remove.tap()
    }

    func testSavedRefreshUsesSavedFuelAndLeavesSearchSelectionIntact() async throws {
        launchFixture()
        try await waitForState { $0["comparedCount"] as? Int == 6 }
        try tapRow("near-1")
        let save = app.buttons["station.save.near-1"]
        try scrollTo(save)
        if save.label == "Guardar estación" { save.tap() }
        try tapFuel("E10")
        try await waitForState { $0["comparedCount"] as? Int == 6 && $0["fuel"] as? String == "E10" }
        try tapRow("near-2")
        app.tabBars.buttons["Guardadas"].tap()
        let card = app.descendants(matching: .any)["saved.station.near-1"]
        let refresh = card.buttons["saved.refresh.near-1"]
        try scrollTo(refresh)
        let before = state
        try routes.setSnapshotControl(priceOverrides: ["near-1": 197.5], omitIDs: [])
        refresh.tap()
        let price = card.staticTexts["station.row.price.near-1"]
        let deadline = Date().addingTimeInterval(8)
        while price.label != "197.5 ¢/L", Date() < deadline { try await Task.sleep(for: .milliseconds(150)) }
        XCTAssertEqual(price.label, "197.5 ¢/L")
        XCTAssertTrue(card.staticTexts["U91"].exists)
        XCTAssertEqual(state["fuel"] as? String, "E10")
        XCTAssertEqual(state["selectedID"] as? String, before["selectedID"] as? String)
        XCTAssertEqual(state["originName"] as? String, before["originName"] as? String)
        let lastURL = try XCTUnwrap(try routes.fuelRequests().last?.url)
        let components = try XCTUnwrap(URLComponents(string: "http://localhost" + lastURL))
        let query = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value) })
        XCTAssertEqual(query["fuel"] ?? nil, "U91")
        XCTAssertEqual(query["lat"] ?? nil, "-35.2814")
        XCTAssertEqual(query["lon"] ?? nil, "149.131")
        XCTAssertEqual(query["radius"] ?? nil, "1")
        attachScreenshot("guardadas-actualizacion-estacion")
        let remove = card.buttons["station.save.near-1"]
        try scrollTo(remove)
        remove.tap()
    }

    func testVehicleDirectEntryKeepsAnUnsavedDraft() throws {
        launchFixture()
        app.tabBars.buttons["Vehículo"].tap()
        let litres = app.textFields["vehicle.litres"]
        XCTAssertTrue(litres.waitForExistence(timeout: 5))
        litres.tap()
        let previous = try XCTUnwrap(litres.value as? String)
        litres.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: previous.count) + "46,5")
        app.tabBars.buttons["Buscar"].tap()
        app.tabBars.buttons["Vehículo"].tap()
        XCTAssertEqual(litres.value as? String, "46,5")
        XCTAssertEqual(app.staticTexts["vehicle.draft-status"].label, "Cambios pendientes")
        attachScreenshot("vehiculo-borrador")
        let save = app.buttons["Guardar preferencias"]
        try scrollTo(save)
        save.tap()
        XCTAssertTrue(app.descendants(matching: .any)["vehicle.save-status"].exists)
    }

    func testPlaceSearchShowsEmptyAndErrorForTheSubmittedText() throws {
        launchFixture(fixtureOrigin: false)
        app.tabBars.buttons["Mi ruta"].tap()
        app.buttons["Buscar destino"].tap()
        searchPlace("Consulta vacía")
        XCTAssertTrue(app.staticTexts["No encontramos resultados. Prueba una dirección más precisa."].waitForExistence(timeout: 5))
        let field = app.textFields["place.query"]
        field.tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: "Consulta vacía".count) + "Consulta fallida")
        app.buttons["place.search"].tap()
        XCTAssertTrue(app.staticTexts["No se pudo buscar. Comprueba tu conexión."].waitForExistence(timeout: 5))
        attachScreenshot("destino-error-buscador")
    }

    func testPlannerResumesAfterOriginSelectionAndPreservesDestinationOnCancel() throws {
        launchFixture(locationDenied: true, fixtureOrigin: false)
        app.tabBars.buttons["Mi ruta"].tap()
        app.buttons["Buscar destino"].tap()
        searchPlace("Destino")
        app.buttons["place.result.Destino de prueba"].tap()
        let compare = app.buttons["route.compare-stops"]
        XCTAssertTrue(compare.waitForExistence(timeout: 5))
        compare.tap()
        app.buttons["Cancelar"].tap()
        XCTAssertTrue(app.buttons["Destino de prueba"].exists)
        compare.tap()
        searchPlace("Origen")
        app.buttons["place.result.Origen de prueba"].tap()
        XCTAssertTrue(app.navigationBars["Paradas"].waitForExistence(timeout: 5))
    }

    func testPlaceSearchKeepsNewestQueryWhenOlderResponseArrivesLate() async throws {
        launchFixture(fixtureOrigin: false)
        app.buttons["search.choose-zone"].tap()
        searchPlace("Consulta anterior")
        let field = app.textFields["place.query"]
        field.tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: "Consulta anterior".count) + "Nueva consulta")
        app.buttons["place.search"].tap()
        let latest = app.buttons["place.result.Nueva consulta de prueba"]
        XCTAssertTrue(latest.waitForExistence(timeout: 5))
        try await Task.sleep(for: .seconds(13))
        XCTAssertTrue(latest.exists)
        XCTAssertFalse(app.buttons["place.result.Consulta anterior de prueba"].exists)
        attachScreenshot("buscador-origen")
        latest.tap()
        XCTAssertEqual(state["originName"] as? String, "Nueva consulta de prueba")
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertEqual(state["originName"] as? String, "Nueva consulta de prueba")
    }

    private func searchPlace(_ query: String) {
        let field = app.textFields["place.query"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(query)
        app.buttons["place.search"].tap()
    }

    private func launchFixture(captureMaps: Bool = true, resetPreferences: Bool = true, locationDenied: Bool = false, routeMode: Bool = false, fixtureOrigin: Bool = true, maximumText: Bool = false, priceWindowTestID: String? = nil, keepActiveTrip: Bool = false, serviceUnavailable: Bool = false, routingUnavailable: Bool = false, forceExportFailure: Bool = false,
                               delayNotification: Bool = false, useStandardFixtureDefaults: Bool = false,
                               openAlertRule: String? = nil) {
        let target = XCUIApplication()
        target.launchEnvironment["FUELPILOT_FIXTURE_MODE"] = "1"
        if forceExportFailure { target.launchEnvironment["FUELPILOT_FIXTURE_EXPORT_FAILURE"] = "1" }
        if delayNotification { target.launchEnvironment["FUELPILOT_FIXTURE_DELAY_NOTIFICATION"] = "1" }
        target.launchEnvironment["FUELPILOT_FIXTURE_OPEN_ALERT_RULE"] = openAlertRule
        if !useStandardFixtureDefaults {
            target.launchEnvironment["FUELPILOT_FIXTURE_DEFAULTS_SUITE"] = fixtureDefaultsName
        }
        target.launchEnvironment["FUELPILOT_PRICE_WINDOW_TEST"] = priceWindowTestID
        if keepActiveTrip { target.launchEnvironment["FUELPILOT_FIXTURE_KEEP_ACTIVE_TRIP"] = "1" }
        if resetPreferences { target.launchEnvironment["FUELPILOT_FIXTURE_RESET_PREFERENCES"] = "1" }
        target.launchEnvironment["FUELPILOT_FIXTURE_CAPTURE_MAPS"] = captureMaps ? "1" : "0"
        if locationDenied { target.launchEnvironment["FUELPILOT_FIXTURE_LOCATION_DENIED"] = "1" }
        if fixtureOrigin && !locationDenied { target.launchEnvironment["FUELPILOT_FIXTURE_ORIGIN"] = "1" }
        if routeMode { target.launchEnvironment["FUELPILOT_FIXTURE_ROUTE_MODE"] = "1" }
        target.launchEnvironment["FUELPILOT_FIXTURE_ROUTE_CONTROL_URL"] = routingUnavailable ? "http://127.0.0.1:1" : fixtureURL.appendingPathComponent("__debug/route").absoluteString
        target.launchEnvironment["FUELPILOT_SERVICE_URL"] = serviceUnavailable ? "http://127.0.0.1:1" : fixtureURL.absoluteString
        target.launchEnvironment["FUELPILOT_DEVELOPMENT_ACCESS_TOKEN"] = "fuelpilot-xctest-access-token-000000"
        if maximumText {
            target.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        }
        target.launch()
        app = target
    }

    private var stateElement: XCUIElement { app.staticTexts["debug.audit-state"] }
    private var state: [String: Any] {
        let text = stateElement.label
        guard let data = text.data(using: .utf8), let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return parsed
    }

    private func waitForState(timeout: TimeInterval = 15, where predicate: ([String: Any]) -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if predicate(state) { return }
            try await Task.sleep(for: .milliseconds(80))
        }
        XCTFail("Timed out waiting for app state: \(state)")
        throw XCTSkip("Unreachable after timeout failure")
    }

    private func tapRow(_ id: String) throws {
        let button = app.buttons["station.select.\(id)"]
        try scrollTo(button)
        XCTAssertTrue(button.isHittable, "Row control not hittable: \(id)")
        button.tap()
    }

    private func tapFuel(_ fuel: String) throws {
        let option = app.buttons["fuel.option.\(fuel)"]
        XCTAssertTrue(option.waitForExistence(timeout: 5), "Fuel option does not exist: \(fuel)")
        try scrollTo(option)
        if !option.isSelected { option.tap() }
    }

    private func pin(_ id: String) -> XCUIElement { app.buttons["station.pin.\(id)"] }

    private func scrollTo(_ element: XCUIElement) throws {
        let viewport = CGRect(x: 0, y: 60, width: app.frame.width, height: app.frame.height - 150)
        for _ in 0..<24 {
            guard element.exists else { dragOutsideMap(up: true); continue }
            let frame = element.frame
            if frame.intersects(viewport) && element.isHittable {
                awaitIdle(0.25)
                return
            }
            if frame.minY > viewport.maxY { dragOutsideMap(up: true) }
            else { dragOutsideMap(up: false) }
        }
        XCTFail("Could not scroll target into visible viewport: \(element.identifier), frame=\(element.frame)")
    }

    private func scrollMapIntoView() throws {
        let option = app.buttons["Mapa"]
        if option.exists, !option.isSelected {
            try scrollTo(option)
            option.tap()
        }
        let map = app.descendants(matching: .any)["station.map"]
        XCTAssertTrue(map.waitForExistence(timeout: 5), "Map element is not exposed to accessibility.")
        let viewport = CGRect(x: 0, y: 60, width: app.frame.width, height: app.frame.height - 160)
        for _ in 0..<32 {
            let frame = map.frame
            if viewport.contains(CGPoint(x: frame.midX, y: frame.midY)) {
                awaitIdle(0.4)
                return
            }
            dragOutsideMap(up: frame.midY > viewport.maxY)
        }
        XCTFail("Could not scroll map into visible viewport: frame=\(map.frame)")
    }

    private func awaitIdle(_ seconds: TimeInterval) {
        Thread.sleep(forTimeInterval: seconds)
    }

    private func dragOutsideMap(up: Bool) {
        let startY: CGFloat = up ? 0.78 : 0.38
        let endY: CGFloat = up ? 0.36 : 0.80
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: startY))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: endY)))
    }

    private func attachScreenshot(_ name: String, from target: XCUIApplication? = nil) {
        let attachment = XCTAttachment(screenshot: (target ?? app).screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

private struct PendingRoute: Decodable {
    let id: String
    let gatedStationID: String
}

private struct RouteGateClient {
    let baseURL: URL

    func reset() throws {
        _ = try request(path: "/__debug/reset", method: "POST")
    }

    func enableSavingsAudit(stale: Bool = false, longName: Bool = false) throws {
        _ = try request(path: "/__debug/savings-audit", method: "POST", body: ["stale": stale, "longName": longName])
    }

    func enableLargeCorridorAudit() throws {
        _ = try request(path: "/__debug/large-corridor-audit", method: "POST")
    }

    func setGates(_ stationIDs: [String]) throws {
        _ = try request(path: "/__debug/gates", method: "POST", body: ["stationIDs": stationIDs])
    }

    func setEmptyFuels(_ fuels: [String]) throws {
        _ = try request(path: "/__debug/empty-fuels", method: "POST", body: ["fuels": fuels])
    }

    func setMismatchedFuels(_ fuels: [String]) throws {
        _ = try request(path: "/__debug/mismatch-fuels", method: "POST", body: ["fuels": fuels])
    }

    func setSnapshotControl(priceOverrides: [String: Double], omitIDs: [String]) throws {
        _ = try request(path: "/__debug/snapshot-control", method: "POST", body: ["priceOverrides": priceOverrides, "omitIDs": omitIDs])
    }

    func holdFuels(_ fuels: [String]) throws {
        _ = try request(path: "/__debug/hold-fuel", method: "POST", body: ["fuels": fuels])
    }

    func waitForPendingFuel(_ fuel: String, timeout: TimeInterval = 10) async throws -> PendingFuelRequest {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            let requests = try request(path: "/__debug/fuel-requests", method: "GET")
            let pending = try JSONDecoder().decode([FuelQuery].self, from: requests)
            if pending.contains(where: { $0.fuel == fuel }) { return PendingFuelRequest(fuel: fuel) }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw NSError(domain: "FuelPilotUITests", code: 3, userInfo: [NSLocalizedDescriptionKey: "No pending fuel query for \(fuel)"])
    }

    func releaseFuel(_ fuel: String) throws {
        _ = try request(path: "/__debug/release-fuel", method: "POST", body: ["fuel": fuel])
    }

    func fuelRequests() throws -> [FuelQuery] {
        try JSONDecoder().decode([FuelQuery].self, from: request(path: "/__debug/fuel-requests", method: "GET"))
    }

    func waitForPending(stationID: String, count: Int, timeout: TimeInterval = 10) async throws -> [PendingRoute] {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            let data = try request(path: "/__debug/pending", method: "GET")
            let pending = try JSONDecoder().decode([PendingRoute].self, from: data).filter { $0.gatedStationID == stationID }
            if pending.count >= count { return pending }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw NSError(domain: "FuelPilotUITests", code: 1, userInfo: [NSLocalizedDescriptionKey: "No pending route for \(stationID)"])
    }

    func release(_ route: PendingRoute, distance: Double = 250, expectedTravelTime: Double = 45, fail: Bool = false) throws {
        let data = try request(path: "/__debug/release", method: "POST", body: [
            "id": route.id,
            "distance": distance,
            "expectedTravelTime": expectedTravelTime,
            "fail": fail,
        ])
        let response = try JSONDecoder().decode([String: String].self, from: data)
        XCTAssertEqual(response["released"], route.id, "Fixture did not release controlled route \(route.id): \(response)")
    }

    private func request(path: String, method: String, body: [String: Any]? = nil) throws -> Data {
        let semaphore = DispatchSemaphore(value: 0)
        var result: Result<Data, Error>!
        let path = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        var request = URLRequest(url: baseURL.appendingPathComponent(path))
        request.httpMethod = method
        if let body {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        URLSession.shared.dataTask(with: request) { data, _, error in
            if let error { result = .failure(error) }
            else { result = .success(data ?? Data()) }
            semaphore.signal()
        }.resume()
        guard semaphore.wait(timeout: .now() + 5) == .success else { throw NSError(domain: "FuelPilotUITests", code: 2) }
        return try result.get()
    }
}

private struct FuelQuery: Decodable {
    let fuel: String
    let url: String
}

private struct PendingFuelRequest {
    let fuel: String
}
