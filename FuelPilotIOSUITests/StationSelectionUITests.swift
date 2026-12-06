import XCTest

@MainActor
final class StationSelectionUITests: XCTestCase {
    private let fixtureURL = URL(string: "http://127.0.0.1:8768")!
    private var app: XCUIApplication!
    private var routes: RouteGateClient!

    override func setUpWithError() throws {
        continueAfterFailure = false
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
        let recommendedName = cardName

        try tapRow("near-1")
        try await waitForState { $0["selectedID"] as? String == "near-1" && $0["routeState"] as? String == "available" }
        XCTAssertEqual(cardName, recommendedName, "The recommendation stays visible when a different station is selected.")
        XCTAssertEqual(app.staticTexts["station.row.name.near-1"].label, "Fixture Near One")
        XCTAssertEqual(app.staticTexts["station.row.address.near-1"].label, "Canberra ACT · Fixture Near One")
        XCTAssertTrue(app.staticTexts["station.row.price.near-1"].label.contains("$2.199"))
        XCTAssertEqual(state["visibleTraceStationID"] as? String, "near-1")

        try tapRow("near-2")
        try await waitForState { $0["selectedID"] as? String == "near-2" && $0["routeState"] as? String == "available" }
        XCTAssertEqual(cardName, recommendedName)
        XCTAssertEqual(app.staticTexts["station.row.name.near-2"].label, "Fixture Near Two")
        XCTAssertTrue(app.staticTexts["station.row.price.near-2"].label.contains("$2.209"))
        XCTAssertEqual(state["visibleTraceStationID"] as? String, "near-2")

        attachScreenshot("A01-list-selection")
    }

    func testA02RowSelectsOutsideStationBeforeItsRouteAndKeepsAutomaticRanking() async throws {
        launchFixture()
        try await waitForState { $0["comparedCount"] as? Int == 6 }
        let recommendedName = cardName
        try tapRow("near-1")
        try await waitForState { $0["selectedID"] as? String == "near-1" && $0["routeState"] as? String == "available" }
        let automaticBefore = state
        XCTAssertEqual(automaticBefore["visibleTraceStationID"] as? String, "near-1")

        try tapRow("outside-1")
        try await waitForState { $0["selectedID"] as? String == "outside-1" && $0["routeState"] as? String == "pending" }
        XCTAssertEqual(cardName, recommendedName)
        XCTAssertEqual(app.staticTexts["station.row.name.outside-1"].label, "Fixture Outside Target")
        XCTAssertEqual(app.staticTexts["station.row.address.outside-1"].label, "Canberra ACT · Fixture Outside Target")
        XCTAssertTrue(app.staticTexts["station.row.price.outside-1"].label.contains("$1.959"))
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
        XCTAssertTrue(app.staticTexts["station.card.route-summary"].exists)
        let rowNavigate = app.buttons["station.row.navigate.outside-1"]
        XCTAssertTrue(rowNavigate.isEnabled, "A selected station must remain navigable while its calculation is pending.")
        rowNavigate.tap()
        try await waitForState { ($0["mapPayload"] as? String ?? "").contains("Fixture Outside Target|-35.2809|149.14|") }
        attachScreenshot("A02-row-pending-and-resolved")
    }

    func testA02PinSelectsOutsideStationAndRetiresPriorLine() async throws {
        launchFixture()
        try await waitForState { $0["comparedCount"] as? Int == 6 }
        let recommendedName = cardName
        try tapRow("near-1")
        try await waitForState { $0["selectedID"] as? String == "near-1" && $0["routeState"] as? String == "available" }

        try scrollMapIntoView()
        let recommendedID = try XCTUnwrap((state["rankedIDs"] as? [String])?.first)
        XCTAssertTrue(pin(recommendedID).label.hasPrefix("Estación recomendada: "))
        try tapPin("outside-1")
        try await waitForState { $0["selectedID"] as? String == "outside-1" && $0["routeState"] as? String == "pending" }
        XCTAssertEqual(cardName, recommendedName)
        XCTAssertEqual(app.staticTexts["station.row.name.outside-1"].label, "Fixture Outside Target")
        XCTAssertTrue(app.staticTexts["station.row.price.outside-1"].label.contains("$1.959"))
        XCTAssertNil(state["visibleTraceStationID"] as? String)
        XCTAssertTrue(pin("outside-1").isSelected)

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
        app.buttons["Actualizar precios"].tap()
        try await waitForState { $0["loading"] as? Bool == false && $0["selectedID"] as? String == "outside-1" && ($0["stationPrices"] as? [String: Double])?["outside-1"] == 180.9 }
        XCTAssertEqual(app.staticTexts["station.row.name.outside-1"].label, "Fixture Outside Target")
        XCTAssertTrue(app.staticTexts["station.row.price.outside-1"].label.contains("$1.809"), "Same-query refresh must resolve the explicit ID against the updated snapshot.")

        try routes.setSnapshotControl(priceOverrides: [:], omitIDs: ["outside-1"])
        app.buttons["Actualizar precios"].tap()
        try await waitForState { $0["loading"] as? Bool == false && !($0["stationIDs"] as? [String] ?? []).contains("outside-1") && $0["effectiveSelectionID"] as? String != nil && $0["routeState"] as? String == "available" }
        XCTAssertNotEqual(state["selectedID"] as? String, "outside-1")
        XCTAssertNotEqual(state["effectiveSelectionID"] as? String, "outside-1")
        XCTAssertNotEqual(cardName, "Fixture Outside Target")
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
        XCTAssertTrue(app.staticTexts["station.row.price.outside-1"].label.contains("$1.959"))
        XCTAssertTrue(app.staticTexts["station.row.route-state.outside-1"].label.contains("Ruta no disponible"))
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
        try await waitForState { $0["comparedCount"] as? Int == 4 }
        XCTAssertEqual(state["rankedIDs"] as? [String], ["audit-winner", "audit-lowest", "audit-fast"])
        XCTAssertEqual(state["referenceID"] as? String, "audit-fast")
        XCTAssertEqual(Set(state["stationIDs"] as? [String] ?? []), Set(["audit-fast", "audit-winner", "audit-lowest", "audit-over", "audit-failed"]))
        XCTAssertTrue(app.staticTexts["station.card.name"].waitForExistence(timeout: 5))
        XCTAssertEqual(cardName, "Valley Fuel")
        XCTAssertTrue(app.staticTexts["station.card.total"].exists)
        XCTAssertTrue(app.staticTexts["station.card.saving"].label.contains("6.24"))
        XCTAssertTrue(app.staticTexts["station.card.saving"].label.contains("Quick Stop"))
        XCTAssertFalse(app.staticTexts["Rutas calculadas: 4/5 candidatas · Hay candidatas sin ruta calculada"].exists)
        let recommendedNavigation = app.buttons["station.navigate"]
        XCTAssertTrue(recommendedNavigation.isHittable)
        XCTAssertLessThan(recommendedNavigation.frame.maxY, app.tabBars.firstMatch.frame.minY)
        XCTAssertFalse(app.buttons["station.row.navigate.audit-winner"].exists)
        let evaluated = ["audit-winner", "audit-lowest", "audit-fast", "audit-over"].map {
            app.staticTexts["station.row.total.\($0)"]
        }.sorted { $0.frame.minY < $1.frame.minY }
        let totals = try evaluated.map { try XCTUnwrap(currencyValue($0.label.replacingOccurrences(of: "Total estimado: ", with: ""))) }
        XCTAssertEqual(totals, totals.sorted())
        let unevaluated = app.staticTexts["station.row.route-state.audit-failed"]
        XCTAssertTrue(unevaluated.label.contains("no se calculó el total"))
        XCTAssertGreaterThan(unevaluated.frame.minY, try XCTUnwrap(evaluated.last).frame.maxY)
        attachScreenshot("route-recommendation-total-and-comparison")

        try tapRow("audit-over")
        try await waitForState { $0["selectedID"] as? String == "audit-over" && $0["routeState"] as? String == "exceedsDetourLimit" }
        XCTAssertEqual(cardName, "Valley Fuel")
        let navigation = app.buttons["station.navigate"]
        try scrollTo(navigation)
        let priorRecordID = state["latestNavigationRecordID"] as? String ?? ""
        navigation.tap()
        try await waitForState { ($0["mapPayload"] as? String ?? "").contains("Valley Fuel|-35.2809|149.89|") && ($0["latestNavigationRecordID"] as? String ?? "") != priorRecordID }
        XCTAssertEqual(state["latestNavigationReferenceName"] as? String, "Quick Stop")
        let savedDifference = try XCTUnwrap(state["latestNavigationSavingAUD"] as? Double)
        let savedTotal = try XCTUnwrap(state["latestNavigationTotalAUD"] as? Double)
        let referenceTotal = try XCTUnwrap(state["latestNavigationReferenceTotalAUD"] as? Double)
        XCTAssertEqual(savedDifference, 6.24, accuracy: 0.01)
        XCTAssertEqual(referenceTotal - savedTotal, savedDifference, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(currencyValue(app.staticTexts["station.card.total"].label)), savedTotal, accuracy: 0.01)
        let queries = try routes.fuelRequests()
        XCTAssertTrue(queries.contains { $0.url == "/api/stations/snapshot?fuel=U91" })
        XCTAssertTrue(queries.allSatisfy { !$0.url.contains("lat=") && !$0.url.contains("lon=") })
        attachScreenshot("route-savings-audit")
    }

    func testSingleValidRouteShowsNoSavingsAmount() async throws {
        try routes.enableSavingsAudit()
        try routes.setSnapshotControl(priceOverrides: [:], omitIDs: ["audit-fast", "audit-lowest"])
        launchFixture(routeMode: true)
        try await waitForState { $0["comparedCount"] as? Int == 2 }
        XCTAssertTrue(app.staticTexts["Única opción válida entre las estaciones evaluadas."].waitForExistence(timeout: 5))
        XCTAssertEqual(cardName, "Valley Fuel")
        XCTAssertFalse(app.staticTexts["station.card.saving"].exists)
        let navigation = app.buttons["station.navigate"]
        try scrollTo(navigation)
        let priorRecordID = state["latestNavigationRecordID"] as? String ?? ""
        navigation.tap()
        try await waitForState { ($0["latestNavigationRecordID"] as? String ?? "") != priorRecordID }
        XCTAssertTrue(state["latestNavigationReferenceName"] is NSNull)
        XCTAssertTrue(state["latestNavigationSavingAUD"] is NSNull)
        XCTAssertNotNil(state["latestNavigationTotalAUD"] as? Double)
    }

    func testRouteCandidateDenominatorIsDistinctFromVisibleCorridorCount() async throws {
        try routes.enableLargeCorridorAudit()
        try routes.holdFuels(["U91"])
        launchFixture(routeMode: true)
        _ = try await routes.waitForPendingFuel("U91")
        try await waitForState { $0["loading"] as? Bool == true && ($0["corridorCount"] as? Int) == 0 }
        XCTAssertTrue(app.staticTexts["Calculando…"].exists)
        XCTAssertFalse(app.staticTexts["0"].exists, "A corridor that has not been built must not be presented as zero stations.")
        attachScreenshot("route-corridor-loading-before-count")

        try routes.releaseFuel("U91")
        try await waitForState { $0["comparedCount"] as? Int == 8 && ($0["corridorCount"] as? Int) == 15 }
        XCTAssertEqual((state["candidateIDs"] as? [String] ?? []).count, 8)
        XCTAssertEqual(state["routeMessage"] as? String, "Rutas calculadas: 8/8 candidatas")
        XCTAssertEqual((state["stationIDs"] as? [String])?.count, 15)
        let coverage = app.staticTexts["station.list.compared-count"]
        try scrollTo(coverage)
        XCTAssertEqual(coverage.label, "8 de 8 preseleccionadas con costo calculado")
        XCTAssertEqual(app.staticTexts["station.list.count"].label, "15")
    }

    func testCentTiePrefersFasterRouteAndStalePricesRemoveRecommendation() async throws {
        try routes.enableSavingsAudit()
        try routes.setSnapshotControl(priceOverrides: ["audit-winner": 214.56], omitIDs: ["audit-lowest"])
        launchFixture(routeMode: true)
        try await waitForState { $0["comparedCount"] as? Int == 3 }
        XCTAssertTrue(app.staticTexts["station.card.name"].waitForExistence(timeout: 5))
        XCTAssertEqual(state["rankedIDs"] as? [String], ["audit-fast", "audit-winner"])
        XCTAssertEqual(cardName, "Quick Stop")
        XCTAssertTrue(app.staticTexts["station.card.saving"].label.contains("Valley Fuel"))

        try routes.enableSavingsAudit(stale: true)
        app.buttons["Actualizar precios"].tap()
        XCTAssertTrue(app.staticTexts["Precios sin actualizar. Actualiza para volver a comparar."].waitForExistence(timeout: 8))
        XCTAssertEqual(state["rankedIDs"] as? [String], [])
        XCTAssertFalse(app.staticTexts["station.card.name"].exists)
    }

    func testFuelChangeClearsPreviousRouteWhileNewPricesArePending() async throws {
        try routes.enableSavingsAudit()
        try routes.setEmptyFuels(["E10"])
        try routes.holdFuels(["E10"])
        launchFixture(routeMode: true)
        XCTAssertTrue(app.staticTexts["station.card.name"].waitForExistence(timeout: 10))
        XCTAssertEqual(cardName, "Valley Fuel")

        try tapFuel("E10")
        _ = try await routes.waitForPendingFuel("E10")
        try await waitForState { $0["loading"] as? Bool == true && ($0["rankedIDs"] as? [String])?.isEmpty == true }
        XCTAssertFalse(app.staticTexts["station.card.name"].exists)
        try routes.releaseFuel("E10")
        try await waitForState { $0["loading"] as? Bool == false && ($0["stationIDs"] as? [String])?.isEmpty == true }
        XCTAssertFalse(app.staticTexts["station.card.saving"].exists)
    }

    func testRowNavigationOpensItsOwnStationWithoutChangingSelection() async throws {
        launchFixture()
        try await waitForState { $0["comparedCount"] as? Int == 6 }
        try tapRow("near-1")
        try await waitForState { $0["selectedID"] as? String == "near-1" && $0["routeState"] as? String == "available" }
        let navigateRow = app.buttons["station.row.navigate.outside-1"]
        try scrollTo(navigateRow)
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

    func testLocationDeniedDoesNotQueryWithoutOrigin() async throws {
        launchFixture(locationDenied: true)
        XCTAssertTrue(app.staticTexts["Ubicación no autorizada."].waitForExistence(timeout: 5))
        XCTAssertEqual(state["originName"] as? String, "Elige una zona o usa el GPS")
        app.buttons["Usar GPS"].tap()
        try tapFuel("E10")
        app.buttons["Actualizar precios"].tap()
        try await Task.sleep(for: .seconds(1))
        XCTAssertTrue(try routes.fuelRequests().isEmpty)
        XCTAssertTrue(app.buttons["Buscar zona"].exists)
        XCTAssertTrue(app.buttons["Abrir Ajustes"].exists)
    }

    func testAutomaticLocationUsesDeviceCoordinatesOnFirstQuery() async throws {
        launchFixture(fixtureOrigin: false)
        try await waitForState { ($0["originName"] as? String)?.contains("GPS") == true }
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
        XCTAssertEqual(app.staticTexts["station.row.price.near-1"].label, "$1.899")
        try scrollMapIntoView()
        XCTAssertEqual(pin("near-1").value as? String, "$1.899", "The map pin must show the same E10 price as the list.")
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
        XCTAssertFalse(app.staticTexts["station.card.price"].exists, "A rejected cross-fuel response must not show a recommendation price.")
        try routes.setMismatchedFuels([])
    }

    func testSpanishRouteAndSavedAlertPresentation() async throws {
        try routes.enableSavingsAudit()
        launchFixture(routeMode: true)
        try await waitForState { $0["comparedCount"] as? Int == 4 }
        let save = app.buttons["station.save.audit-winner"].firstMatch
        if save.label == "Guardar estación" { save.tap() }
        XCTAssertEqual(app.staticTexts["station.row.reported.audit-winner"].label.components(separatedBy: "último cambio: ").last, "04/12/2026 11:00")
        app.buttons["station.navigate"].tap()
        attachScreenshot("consistency-search")

        app.tabBars.buttons["Mi ruta"].tap()
        let compare = app.buttons["route.compare"]
        XCTAssertTrue(compare.waitForExistence(timeout: 5))
        XCTAssertEqual(compare.label, "Comparar")
        XCTAssertTrue(compare.isHittable)
        attachScreenshot("consistency-route")
        compare.tap()
        try await waitForState { $0["comparedCount"] as? Int == 4 }

        app.tabBars.buttons["Guardadas"].tap()
        let card = app.descendants(matching: .any)["saved.station.audit-winner"]
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        let remove = card.buttons["price-alert.remove.audit-winner.U91"]
        if remove.exists { remove.tap() }
        card.buttons["price-alert.add.audit-winner.U91"].tap()
        let target = app.textFields["price-alert.target"]
        XCTAssertTrue(target.waitForExistence(timeout: 5))
        target.tap()
        target.typeText("1,750")
        app.buttons["price-alert.save"].tap()
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow"]
        if allow.waitForExistence(timeout: 3) { allow.tap() }
        XCTAssertTrue(card.staticTexts["U91 · Avisar a $1.750/L o menos"].waitForExistence(timeout: 5))
        XCTAssertTrue(card.buttons["price-alert.edit.audit-winner.U91"].exists)
        attachScreenshot("consistency-saved")
        remove.tap()

        app.tabBars.buttons["Vehículo"].tap()
        attachScreenshot("consistency-vehicle")
        let historyDate = app.staticTexts.matching(identifier: "history.recorded-at").firstMatch
        try scrollTo(historyDate)
        XCTAssertNotNil(historyDate.label.range(of: #"^\d{2}/\d{2}/\d{4} \d{2}:\d{2}$"#, options: .regularExpression))
    }

    private func launchFixture(captureMaps: Bool = true, resetPreferences: Bool = true, locationDenied: Bool = false, routeMode: Bool = false, fixtureOrigin: Bool = true) {
        let target = XCUIApplication()
        target.launchEnvironment["FUELPILOT_FIXTURE_MODE"] = "1"
        if resetPreferences { target.launchEnvironment["FUELPILOT_FIXTURE_RESET_PREFERENCES"] = "1" }
        target.launchEnvironment["FUELPILOT_FIXTURE_CAPTURE_MAPS"] = captureMaps ? "1" : "0"
        if locationDenied { target.launchEnvironment["FUELPILOT_FIXTURE_LOCATION_DENIED"] = "1" }
        if fixtureOrigin && !locationDenied { target.launchEnvironment["FUELPILOT_FIXTURE_ORIGIN"] = "1" }
        if routeMode { target.launchEnvironment["FUELPILOT_FIXTURE_ROUTE_MODE"] = "1" }
        target.launchEnvironment["FUELPILOT_FIXTURE_ROUTE_CONTROL_URL"] = fixtureURL.appendingPathComponent("__debug/route").absoluteString
        target.launchEnvironment["FUELPILOT_SERVICE_URL"] = fixtureURL.absoluteString
        target.launchEnvironment["FUELPILOT_DEVELOPMENT_ACCESS_TOKEN"] = "fuelpilot-xctest-access-token-000000"
        target.launch()
        app = target
    }

    private var stateElement: XCUIElement { app.staticTexts["debug.audit-state"] }
    private var state: [String: Any] {
        let text = stateElement.label
        guard let data = text.data(using: .utf8), let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return parsed
    }
    private var cardName: String { app.staticTexts["station.card.name"].label }
    private var cardAddress: String { app.staticTexts["station.card.address"].label }
    private var cardPrice: String { app.descendants(matching: .any)["station.card.price"].label }

    private func currencyValue(_ label: String) -> Double? {
        Double(label.filter { $0.isNumber || $0 == "." })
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

    private func tapPin(_ id: String) throws {
        try scrollMapIntoView()
        let button = app.buttons["station.pin.\(id)"]
        XCTAssertTrue(button.waitForExistence(timeout: 8), "Pin not exposed to accessibility: \(id)")
        XCTAssertTrue(button.isHittable, "Pin not hittable: \(id)")
        button.tap()
    }

    private func pin(_ id: String) -> XCUIElement { app.buttons["station.pin.\(id)"] }

    private func scrollTo(_ element: XCUIElement) throws {
        let viewport = CGRect(x: 0, y: 60, width: app.frame.width, height: app.frame.height - 150)
        for _ in 0..<24 {
            let frame = element.frame
            if element.exists && frame.intersects(viewport) && element.isHittable {
                awaitIdle(0.25)
                return
            }
            if !element.exists || frame.minY > viewport.maxY { dragOutsideMap(up: true) }
            else { dragOutsideMap(up: false) }
        }
        XCTFail("Could not scroll target into visible viewport: \(element.identifier), frame=\(element.frame)")
    }

    private func scrollMapIntoView() throws {
        let map = app.descendants(matching: .any)["station.map"]
        XCTAssertTrue(map.waitForExistence(timeout: 5), "Map element is not exposed to accessibility.")
        let viewport = CGRect(x: 0, y: 60, width: app.frame.width, height: app.frame.height - 150)
        for _ in 0..<24 {
            let frame = map.frame
            if frame.intersects(viewport) && map.isHittable {
                awaitIdle(0.4)
                return
            }
            dragOutsideMap(up: frame.minY > viewport.maxY)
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

    func enableSavingsAudit(stale: Bool = false) throws {
        _ = try request(path: "/__debug/savings-audit", method: "POST", body: ["stale": stale])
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
