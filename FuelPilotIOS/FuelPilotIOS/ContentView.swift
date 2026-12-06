import Combine
import MapKit
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @StateObject private var store = FuelPilotStore.shared
    @StateObject private var priceAlerts = PriceAlertService.shared
    @StateObject private var location = LocationManager()
    @State private var position: MapCameraPosition = .automatic
    @State private var didFrameNearbyMap = false
    @State private var placePurpose: PlacePurpose?
    @State private var didStartLocation = false
    @State private var vehicleDraft = VehiclePreferences()
    @State private var exportHistory = false
    @StateObject private var replacementLocation = LocationManager()
    @State private var replacementTripID: UUID?
    @State private var replacementError: String?
    @State private var routePath: [RouteScreen] = []
    @State private var nearbyPresentation: NearbyPresentation = .list
    @State private var vehicleSaveMessage: String?
    @State private var vehicleSaveFailed = false
    @State private var routePreferencesSaved = false

    private enum RouteScreen: Hashable { case stops, vehicle }
    private enum NearbyPresentation: String, CaseIterable { case list = "Lista", map = "Mapa" }
    @State private var detailStation: FuelStation?
    @State private var alertStation: FuelStation?
    @State private var alertFuel: String = "U91"
    @State private var alertTarget: String = ""
    @State private var editingAlert = false
    @Environment(\.scenePhase) private var scenePhase
    private let timer = Timer.publish(every: 30, on: .main, in: .common).autoconnect()
    var body: some View {
        TabView(selection: $store.tab) {
            search.tag(AppTab.search).tabItem { Label("Buscar", systemImage: "fuelpump") }
            routePage.tag(AppTab.route).tabItem { Label("Mi ruta", systemImage: "arrow.triangle.turn.up.right.diamond") }
            savedPage.tag(AppTab.saved).tabItem { Label("Guardadas", systemImage: "heart") }
            profile.tag(AppTab.profile).tabItem { Label("Vehículo", systemImage: "car") }
        }
        #if DEBUG
        .overlay(alignment: .topLeading) {
            if ProcessInfo.processInfo.environment["FUELPILOT_FIXTURE_MODE"] == "1" {
                Text(store.debugAuditState).font(.system(size: 1)).frame(width: 1, height: 1).opacity(0.01)
                    .accessibilityIdentifier("debug.audit-state").accessibilityHidden(false)
                    .allowsHitTesting(false)
            }
        }
        #endif
        .background(Color.fuelCanvas.ignoresSafeArea())
        .tint(Color.fuelMint)
        .onAppear {
            guard !didStartLocation else { return }
            didStartLocation = true
            if let trip = store.activeFuelTrip {
                store.destination = trip.destination
                store.mode = .route
                store.tab = .route
                routePath = [.stops]
            }
            location.start()
        }
        .onChange(of: replacementLocation.location) { _, value in
            guard let value, let trip = replacementTrip else { return }
            let name = replacementLocation.approximate ? "Ubicación aproximada · GPS" : "Ubicación actual · GPS"
            replan(trip, from: value.coordinate, name: name, timestamp: value.timestamp)
        }
        .onChange(of: replacementLocation.lastError) { _, error in
            if let error, replacementTrip != nil { replacementError = error }
        }
        .onChange(of: location.location) { _, value in
            guard let value else { return }
            applyOrigin(value.coordinate, name: location.approximate ? "Ubicación aproximada · GPS" : "Ubicación actual · GPS", gpsTimestamp: value.timestamp)
        }
        .onChange(of: location.authorizationStatus) { _, status in
            if status != .authorizedWhenInUse && status != .authorizedAlways { if store.originIsGPS { store.invalidateGPSOrigin(); position = .automatic } }
        }
        .onReceive(timer) { _ in
            store.expireRecommendations()
            if scenePhase == .active { store.refreshPricesIfDue() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                store.expireRecommendations(); location.checkAuthorization()
                priceAlerts.review()
                if location.authorizationStatus != .authorizedWhenInUse && location.authorizationStatus != .authorizedAlways && store.originIsGPS { store.invalidateGPSOrigin(); position = .automatic }
                if location.authorizationStatus == .denied || location.authorizationStatus == .restricted {
                    // Keep a manually selected origin when permission is unavailable.
                } else if !location.waiting && (store.origin == nil || (store.originIsGPS && (store.originTimestamp.map { Date().timeIntervalSince($0) > 60 } ?? true))) {
                    if store.originIsGPS { store.invalidateGPSOrigin(); position = .automatic }
                    location.start()
                }
            } else if phase == .background {
                location.cancel()
                if replacementLocation.waiting {
                    replacementLocation.cancel()
                    replacementError = "Se interrumpió la búsqueda de ubicación. Puedes volver a intentarlo."
                }
            }
        }
        .onChange(of: store.tab) { _, tab in
            if tab != .route, replacementLocation.waiting {
                replacementLocation.cancel()
                replacementError = "Se interrumpió la búsqueda de ubicación. Puedes volver a intentarlo."
            }
            if tab == .search { activateMode(.nearby) }
            if tab == .route, routePath.contains(.stops) { activateMode(.route) }
            if tab == .profile { prepareVehicleEditor() }
        }
        .sheet(item: $placePurpose) { purpose in
            PlaceSearchSheet(store: store, title: purpose == .destination ? "Buscar destino" : "Buscar zona") { item in
                switch purpose {
                case .origin:
                    applyOrigin(item.placemark.coordinate, name: item.name ?? "Zona seleccionada")
                case .destination:
                    store.destination = item
                case .replacementOrigin:
                    guard let trip = replacementTrip else { return }
                    replan(trip, from: item.placemark.coordinate, name: item.name ?? "Zona seleccionada")
                }
            }
        }
        .fileExporter(isPresented: $exportHistory, document: JournalCSVDocument(text: NavigationJournal.csv(store.navigationHistory)), contentType: .commaSeparatedText, defaultFilename: "fuelpilot-navegaciones") { _ in }
        .sheet(isPresented: Binding(get: { alertStation != nil }, set: { if !$0 { alertStation = nil } })) { priceAlertEditor }
        .sheet(item: $detailStation) { station in
            stationDetails(station)
        }
    }
    private func applyOrigin(_ coordinate: CLLocationCoordinate2D, name: String, gpsTimestamp: Date? = nil) {
        if gpsTimestamp == nil { location.cancel() }
        if store.origin?.latitude != coordinate.latitude || store.origin?.longitude != coordinate.longitude {
            didFrameNearbyMap = false
            position = .region(.init(center: coordinate, latitudinalMeters: 20000, longitudinalMeters: 20000))
        }
        store.setOrigin(coordinate, name: name, gpsTimestamp: gpsTimestamp)
    }
    private var search: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 11) {
                    HStack { (Text("fuel") + Text("pilot").foregroundColor(Color.fuelCoral)).font(.system(size: 26, weight: .heavy, design: .rounded)); Spacer(); Button { store.refresh() } label: { Image(systemName: "arrow.clockwise").frame(width: 44, height: 44) }.disabled(store.loading).accessibilityLabel("Actualizar precios") }
                    if location.authorizationStatus == .denied || location.authorizationStatus == .restricted {
                        Text("No se puede usar tu ubicación. Busca una zona manualmente.")
                            .font(.subheadline)
                        Button("Buscar zona manualmente") { placePurpose = .origin }
                            .buttonStyle(.borderedProminent)
                            .accessibilityIdentifier("search.manual-zone")
                        if location.authorizationStatus == .denied {
                            Button("Abrir Ajustes") { location.openSettings() }
                        }
                    } else {
                        HStack {
                            Button { location.start() } label: { Label("Usar GPS", systemImage: "location") }
                                .buttonStyle(.bordered)
                            Button("Buscar zona") { placePurpose = .origin }
                        }
                    }
                    Text(location.waiting ? "Obteniendo ubicación…" : store.originName).font(.caption).foregroundStyle(Color.fuelMuted)
                    if let error = location.lastError { Text(error).font(.caption).foregroundStyle(Color.fuelCoral) }
                    Picker("Combustible", selection: Binding(get: { store.preferences.fuel }, set: { store.selectFuel($0) })) { ForEach(FuelType.allCases) { Text($0.title).tag($0).accessibilityIdentifier("fuel.option.\($0.rawValue)") } }.pickerStyle(.segmented).accessibilityIdentifier("fuel.selector")
                    if !store.fresh || store.loading || store.priceConnectionUnavailable {
                        HStack(alignment: .top) { if store.loading { ProgressView() }; Text(store.userMessage).font(.caption).foregroundStyle(Color.fuelMuted) }
                    }
                    if store.priceConnectionUnavailable && !store.loading && store.stations.isEmpty {
                        Button("Ver estaciones guardadas") { store.tab = .saved }
                            .font(.subheadline)
                    }
                    if store.fresh {
                        let winner = store.calculating ? nil : store.ranked.first
                        if let station = winner ?? store.automaticCandidates.first ?? store.stations.first {
                            recommendation(station, recommended: winner != nil)
                        } else if !store.loading && !store.calculating {
                            ContentUnavailableView {
                                Label("Sin estaciones", systemImage: "fuelpump")
                            } description: {
                                Text("No encontramos estaciones con \(store.preferences.fuel.title) en esta zona.")
                            } actions: {
                                Button("Cambiar zona") { placePurpose = .origin }
                                    .buttonStyle(.bordered)
                                    .accessibilityIdentifier("search.change-zone")
                            }
                        }
                    }
                    HStack {
                        Text("Estaciones cercanas").font(.title3.bold())
                        Spacer()
                        Text("\(store.stations.count)").foregroundStyle(Color.fuelMuted)
                            .accessibilityIdentifier("station.list.count")
                    }
                    Picker("Vista de estaciones", selection: $nearbyPresentation) {
                        ForEach(NearbyPresentation.allCases, id: \.self) { presentation in
                            Text(presentation.rawValue).tag(presentation)
                        }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("station.presentation")
                    if nearbyPresentation == .map {
                        map
                            .onAppear(perform: frameNearbyMap)
                            .onChange(of: store.stations.count) { frameNearbyMap() }
                        if let station = store.selected { stationRow(station, cached: false) }
                    } else {
                        LazyVStack(alignment: .leading, spacing: 11) {
                            ForEach(store.displayStations) { station in stationRow(station, cached: false) }
                        }
                    }
                    sourceNote
                }.padding(20)
            }.background(Color.fuelCanvas).toolbar(.hidden, for: .navigationBar).refreshable { store.refresh() }
        }
    }
    private func recommendation(_ station: FuelStation, recommended: Bool) -> some View {
        let trip = recommended ? store.trips[station.id] : nil
        let reference = recommended ? store.comparisonReference(for: station) : nil
        let savingCents = reference.flatMap { store.comparisonDifferenceCents(for: station, reference: $0) }
        let calculating = store.calculating || store.routeStates[station.id] == .pending
        return VStack(alignment: .leading, spacing: 11) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 8) {
                    if recommended {
                        Text("Menor costo entre las evaluadas").font(.caption.bold()).foregroundStyle(Color.fuelMint)
                    }
                    Text(station.name).font(.title3.bold()).accessibilityIdentifier("station.card.name")
                    Text(station.address).font(.caption).foregroundStyle(Color.fuelMuted)
                        .accessibilityIdentifier("station.card.address")
                }
                Spacer()
                saveButton(station)
            }
            StationCostSummary(
                station: station, trip: trip, preferences: store.preferences,
                price: FuelDisplay.centsPerLitre(station.priceCents),
                onRoute: store.mode == .route, calculating: calculating,
                totalID: "station.card.total", priceID: "station.card.price", timeID: "station.card.route-summary"
            )
            if let reference, let savingCents {
                Text(FuelDisplay.comparison(difference: savingCents, reference: reference.name))
                    .font(.subheadline.weight(.semibold)).accessibilityIdentifier("station.card.saving")
            } else if recommended && store.mode == .route {
                Text("Única opción válida entre las estaciones evaluadas.").font(.caption)
            }
            if !recommended && !calculating {
                Button("Cambiar zona") { placePurpose = .origin }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("search.change-zone")
            }
            HStack { Spacer(); Button { store.navigate(station) } label: { Label("Abrir en Apple Maps", systemImage: "arrow.up.right").font(.subheadline.bold()).frame(minHeight: 44) }.buttonStyle(.borderedProminent).tint(Color.fuelMint).foregroundStyle(Color.fuelCanvas).accessibilityIdentifier("station.navigate").accessibilityValue(store.debugLastMapPayload) }
            DisclosureGroup("¿Cómo se compara?") {
                VStack(alignment: .leading, spacing: 10) {
                    if store.mode == .route {
                        Text("Corredor de 2 km a cada lado de la ruta · máximo \(Int(store.preferences.maxDetour)) min de desvío.")
                    }
                    if let trip, store.fresh {
                        Text("Carga: \(money(trip.cost.fill)). Combustible del desplazamiento: \(money(trip.cost.travel)). Total: \(money(Double(trip.cost.totalInCents) / 100)).")
                    }
                    if let reference, savingCents != nil {
                        Text(store.mode == .route
                             ? "Referencia: \(reference.name), la alternativa elegible con menor duración (la más rápida)."
                             : "Referencia: \(reference.name), la alternativa elegible de menor costo.")
                    } else if calculating { Text("La comparación estará lista cuando termine el cálculo.") }
                    else if !recommended { Text("La comparación requiere un recorrido calculado.") }
                    else { Text("No hay otra estación elegible para comparar.") }
                    Text(store.mode == .nearby ? "Supone ida y vuelta al punto de salida." : "Se resta la distancia y el tiempo de la ruta directa al destino.")
                    Text(store.mode == .route ? "Hasta ocho estaciones: cuatro de menor precio y cuatro más cercanas al corredor. No incluye peajes, descuentos ni el valor de tu tiempo." : "Hasta seis opciones: tres más baratas y tres más cercanas. No incluye peajes, descuentos ni el valor de tu tiempo.")
                }.font(.caption).foregroundStyle(Color.fuelMuted).padding(.top, 10)
            }.font(.caption)
        }.fuelCard(padding: 20).overlay(RoundedRectangle(cornerRadius: 18).stroke(Color.fuelMint.opacity(0.25)))
    }
    private func frameNearbyMap() {
        guard !didFrameNearbyMap, store.mode == .nearby, let origin = store.origin,
              !store.stations.isEmpty else { return }
        var region = MKCoordinateRegion(center: origin, latitudinalMeters: 20000, longitudinalMeters: 20000)
        for station in store.stations {
            let latitudeSpan = abs(station.latitude - origin.latitude) * 2.4
            let longitudeSpan = abs(station.longitude - origin.longitude) * 2.4
            region.span.latitudeDelta = max(region.span.latitudeDelta, latitudeSpan)
            region.span.longitudeDelta = max(region.span.longitudeDelta, longitudeSpan)
        }
        position = .region(region)
        didFrameNearbyMap = true
    }

    private var map: some View {
        let recommended = store.ranked.first
        let selectedID = store.selected?.id
        let stations = store.stations.filter { $0.id != recommended?.id }
        let selectedTrip = selectedID.flatMap { store.trips[$0] }
        return Map(position: $position) {
            if let origin = store.origin {
                Annotation(store.originName, coordinate: origin) {
                    Image(systemName: "location.circle.fill").foregroundStyle(.blue).font(.title)
                }
            }
            if let selectedTrip {
                ForEach(Array(selectedTrip.routes.enumerated()), id: \.offset) { _, route in
                    MapPolyline(route).stroke(Color.fuelCoral, lineWidth: 4)
                }
            }
            ForEach(stations) { station in
                Annotation(station.name, coordinate: station.coordinate) {
                    searchPin(station, recommended: false, selected: station.id == selectedID)
                }
            }
            if let recommended {
                Annotation(recommended.name, coordinate: recommended.coordinate) {
                    searchPin(recommended, recommended: true, selected: recommended.id == selectedID)
                }
            }
        }
        .mapControls { MapCompass() }
        .accessibilityIdentifier("station.map")
        .frame(height: 270)
        .clipShape(RoundedRectangle(cornerRadius: 20))
    }
    private func searchPin(_ station: FuelStation, recommended: Bool, selected: Bool) -> some View {
        return Button { store.select(station) } label: {
            HStack(spacing: 2) {
                if selected { Image(systemName: "checkmark") }
                Text(store.fresh ? FuelDisplay.centsPerLitre(station.priceCents) : "—")
            }
            .font(.caption2.bold().monospacedDigit())
            .foregroundStyle(selected ? Color.fuelCanvas : .white)
            .padding(.horizontal, 5)
            .frame(minWidth: 44, minHeight: 24)
            .background(selected ? Color.fuelMint : Color.fuelCanvas, in: Capsule())
            .overlay(Capsule().strokeBorder(.white, lineWidth: recommended ? 2 : 1))
            .contentShape(.interaction, Rectangle().inset(by: -10))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(recommended ? "Estación recomendada: \(station.name)" : "Seleccionar \(station.name)")
        .accessibilityIdentifier("station.pin.\(station.id)")
        .accessibilityValue(store.fresh ? FuelDisplay.centsPerLitre(station.priceCents) : "—")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
    private func stationRow(_ station: FuelStation, cached: Bool, inSaved: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) { VStack(alignment: .leading, spacing: 5) { Text(station.name).font(.subheadline.bold()).accessibilityIdentifier("station.row.name.\(station.id)"); Text(station.address).font(.caption2).foregroundStyle(Color.fuelMuted).accessibilityIdentifier("station.row.address.\(station.id)") }; Spacer(); Text(!cached ? FuelDisplay.centsPerLitre(station.priceCents) : "—").font(.system(.subheadline, design: .monospaced)).accessibilityIdentifier("station.row.price.\(station.id)") }
            let distanceLabel = station.distanceKm.map { distance in
                "\(String(format: "%.1f", distance)) km \(store.mode == .route ? "de la ruta" : "en línea recta") · "
            } ?? ""
            let reported = FuelDisplay.reportedDate(station.reportedAt)
            Text(cached ? "Sin precio vigente para \(store.preferences.fuel.title). Consulta su zona." : "\(store.preferences.fuel.title) · \(store.fresh ? "" : "Precio vencido · ")\(distanceLabel)\(station.membersOnly ? "Requiere membresía · " : "")último cambio: \(reported ?? "fecha no disponible")")
                .font(.caption2).foregroundStyle(Color.fuelMuted)
                .accessibilityIdentifier("station.row.reported.\(station.id)")
            if !cached, store.fresh {
                if let trip = store.trips[station.id] {
                    Text("Total estimado: \(money(Double(trip.cost.totalInCents) / 100))")
                        .font(.caption.bold()).accessibilityIdentifier("station.row.total.\(station.id)")
                    if trip.exceedsDetourLimit {
                        Text("No elegible · supera el límite de desvío.").font(.caption2).foregroundStyle(Color.fuelCoral)
                            .accessibilityIdentifier("station.row.route-state.\(station.id)")
                    } else {
                        Text("\(Int(ceil(trip.duration / 60))) min \(store.mode == .route ? "extra" : "ida y vuelta") · \(String(format: "%.1f", trip.distance / 1000)) km")
                            .font(.caption2).foregroundStyle(Color.fuelMuted).accessibilityIdentifier("station.row.route-state.\(station.id)")
                        if store.selected?.id == station.id,
                           let reference = store.comparisonReference(for: station),
                           let difference = store.comparisonDifferenceCents(for: station, reference: reference) {
                            Text(FuelDisplay.comparison(difference: difference, reference: reference.name))
                                .font(.caption2).accessibilityIdentifier("station.selected.comparison")
                        }
                    }
                } else if store.routeStates[station.id] == .unavailable {
                    Text("Ruta no disponible · no se calculó el total.").font(.caption2).foregroundStyle(Color.fuelMuted)
                        .accessibilityIdentifier("station.row.route-state.\(station.id)")
                } else if store.routeStates[station.id] == .pending {
                    Text("Calculando costo total…").font(.caption2).foregroundStyle(Color.fuelMuted)
                        .accessibilityIdentifier("station.row.route-state.\(station.id)")
                } else {
                    Text("Sin evaluar · no hay total calculado.").font(.caption2).foregroundStyle(Color.fuelMuted)
                        .accessibilityIdentifier("station.row.route-state.\(station.id)")
                }
            }
            HStack {
                let selected = !cached && store.selected?.id == station.id
                Button(cached ? "Buscar en esta zona" : selected ? "Seleccionada" : "Seleccionar") {
                    if cached { store.mode = .nearby; applyOrigin(station.coordinate, name: station.name); store.tab = .search }
                    else { store.select(station) }
                }
                .font(.caption)
                .accessibilityIdentifier("station.select.\(station.id)")
                .accessibilityAddTraits(selected ? .isSelected : [])
                Spacer()
                saveButton(station)
                if inSaved || store.calculating || store.ranked.first?.id != station.id {
                    Button { store.navigate(station) } label: { Text("Abrir en Apple Maps").frame(minHeight: 44) }
                        .font(.caption).foregroundStyle(Color.fuelMint)
                        .accessibilityIdentifier("station.row.navigate.\(station.id)")
                        .accessibilityValue(store.debugLastMapPayload)
                }
            }
            if !cached {
                Button {
                    showStationDetails(station)
                } label: {
                    Label("Ver detalles", systemImage: "chart.xyaxis.line")
                        .font(.caption)
                        .frame(minHeight: 44)
                }
                .accessibilityHint("Abre la tendencia de precios de \(station.name)")
                .accessibilityIdentifier("station.details.\(station.id)")
            }
            if inSaved {
                Divider()
                stationAlerts(station)
            }
        }.fuelCard(padding: 14).overlay(RoundedRectangle(cornerRadius: 18).stroke(store.selected?.id == station.id ? Color.fuelMint.opacity(0.5) : Color.clear))
    }
    private func stationDetails(_ station: FuelStation) -> some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(station.name).font(.title3.bold())
                        Text(station.address).font(.caption).foregroundStyle(Color.fuelMuted)
                    }
                    PriceTrend(
                        fuel: FuelType(rawValue: station.fuel)?.title ?? station.fuel,
                        prices: store.priceTrend(for: station)
                    )
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
            }
            .background(Color.fuelCanvas.ignoresSafeArea())
            .navigationTitle("Detalles de la estación")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Cerrar") { detailStation = nil }
                }
            }
        }
        .tint(Color.fuelMint)
        .presentationDragIndicator(.visible)
    }

    private func showStationDetails(_ station: FuelStation) {
        store.recordPrice(for: station)
        detailStation = station
    }

    private func saveButton(_ station: FuelStation) -> some View {
        let saved = store.saved.contains { $0.id == station.id }
        return Button { store.toggleSaved(station) } label: { Image(systemName: saved ? "heart.fill" : "heart").frame(width: 44, height: 44) }.accessibilityLabel(saved ? "Quitar de guardadas" : "Guardar estación").accessibilityIdentifier("station.save.\(station.id)")
    }
    private var routePage: some View {
        NavigationStack(path: $routePath) { ScrollView { VStack(alignment: .leading, spacing: 20) {
            activeTripPanel
            Text("¿A dónde vas?").font(.largeTitle.bold()); Button { placePurpose = .origin } label: { Label(store.origin == nil ? "Elegir origen" : store.originName, systemImage: "location").frame(minHeight: 44) }
            if store.origin == nil, location.authorizationStatus != .denied, location.authorizationStatus != .restricted {
                Button { location.start() } label: { Label("Usar GPS", systemImage: "location").frame(minHeight: 44) }
                    .disabled(location.waiting)
                if location.waiting { ProgressView("Obteniendo ubicación…") }
            }
            Button { placePurpose = .destination } label: { Label(store.destination?.name ?? "Buscar destino", systemImage: "magnifyingglass") }.buttonStyle(.bordered)
            Text("Compara el costo de repostar en tu trayecto. Se calcula la ruta directa y el recorrido pasando por cada estación.").font(.subheadline).foregroundStyle(Color.fuelMuted)
            if let destination = store.destination {
                Button(action: compareStops) {
                    Label("Comparar paradas", systemImage: "fuelpump")
                        .bold().frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .foregroundStyle(Color.fuelCanvas)
                .accessibilityIdentifier("route.compare-stops")
                Button(store.currentRouteIsFavorite ? "Ruta guardada ✓" : "Guardar ruta") { store.saveCurrentRoute() }.accessibilityIdentifier("route.save")
                if let message = store.routeLibraryMessage { Text(message).font(.caption).foregroundStyle(Color.fuelMint).accessibilityIdentifier("route.library.confirmation") }
                Button("Navegar al destino final") { destination.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeDriving]) }
                Button("Quitar destino", role: .destructive) { store.clearDestination() }
            }
            routeLibrarySection
            Text("La navegación a la estación se abre en Apple Maps. Tras repostar, puedes continuar al destino final desde aquí.").font(.caption).foregroundStyle(Color.fuelMuted)
        }.padding(20) }
            .background(Color.fuelCanvas)
            .navigationTitle("Mi ruta")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: RouteScreen.self) { screen in
                switch screen {
                case .stops:
                    RouteStopsView(
                        store: store, preferencesSaved: routePreferencesSaved,
                        editVehicle: {
                            routePreferencesSaved = false
                            prepareVehicleEditor()
                            routePath.append(.vehicle)
                        },
                        showDetails: showStationDetails,
                        activeTripPanel: { activeTripPanel }
                    )
                case .vehicle:
                    Form { vehicleSettings(returnToComparison: true) }
                        .fuelFormSurface()
                        .navigationTitle("Tu vehículo")
                }
            }
        }
    }

    private var replacementTrip: ActiveFuelTrip? {
        guard let trip = store.activeFuelTrip, trip.id == replacementTripID else { return nil }
        return trip
    }

    @ViewBuilder
    private var activeTripPanel: some View {
        if let trip = store.activeFuelTrip {
            VStack(alignment: .leading, spacing: 8) {
                Label("Viaje activo", systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                    .font(.headline)
                Text("Parada elegida: \(trip.station.name)").font(.subheadline.bold())
                Text(trip.station.address).font(.subheadline)
                if let date = trip.priceConsultedAt {
                    let fuel = FuelType(rawValue: trip.station.fuel)?.title ?? trip.station.fuel
                    Text("Precio consultado el \(FuelDisplay.date(date)): \(FuelDisplay.centsPerLitre(trip.station.priceCents)) · \(fuel)")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    Text("Sin precio confirmado al guardar la parada.").font(.footnote).foregroundStyle(.secondary)
                }
                Button {
                    store.openDrivingDirections(to: trip.destination)
                } label: {
                    Label("Continuar a \(trip.destinationName)", systemImage: "arrow.up.right")
                        .frame(minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .foregroundStyle(Color.fuelCanvas)
                .accessibilityIdentifier("active-trip.continue")

                Button("Buscar otra parada") {
                    replacementTripID = trip.id
                    replacementLocation.start()
                    replacementError = replacementLocation.lastError
                }
                .frame(minHeight: 44)
                .disabled(replacementLocation.waiting)
                .accessibilityIdentifier("active-trip.replace")

                if replacementLocation.waiting {
                    ProgressView("Obteniendo tu ubicación…")
                }
                if replacementTrip != nil, let replacementError {
                    Text(replacementError).font(.footnote)
                    Button("Elegir ubicación manualmente") { placePurpose = .replacementOrigin }
                        .frame(minHeight: 44)
                }
                Button("Finalizar viaje") {
                    replacementLocation.cancel()
                    replacementTripID = nil
                    replacementError = nil
                    store.finishFuelTrip()
                }
                .frame(minHeight: 44)
                .accessibilityIdentifier("active-trip.finish")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .fuelCard(padding: 16)
        }
    }

    private func replan(_ trip: ActiveFuelTrip, from coordinate: CLLocationCoordinate2D, name: String, timestamp: Date? = nil) {
        replacementLocation.cancel()
        replacementTripID = nil
        replacementError = nil
        location.cancel()
        store.destination = trip.destination
        store.mode = .route
        store.selectedID = nil
        store.excludeRouteStation(trip.station.id)
        applyOrigin(coordinate, name: name, gpsTimestamp: timestamp)
        store.requestRouteComparison()
        if routePath.last != .stops { routePath = [.stops] }
    }

    private func activateMode(_ mode: SearchMode) {
        guard store.mode != mode else { return }
        store.mode = mode
        store.refresh()
    }

    private func compareStops() {
        guard store.origin != nil else { placePurpose = .origin; return }
        routePreferencesSaved = false
        store.excludeRouteStation(nil)
        store.mode = .route
        store.refresh()
        store.requestRouteComparison()
        routePath.append(.stops)
    }
    private var routeLibrarySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let error = store.routeLibraryError { Text(error).font(.caption).foregroundStyle(.red).accessibilityIdentifier("route.library.error") }
            Text("Búsquedas recientes").font(.headline)
            if store.recentRoutes.isEmpty { Text("Aún no hay búsquedas guardadas.").font(.caption).foregroundStyle(Color.fuelMuted) }
            ForEach(store.recentRoutes) { route in
                HStack {
                    Button { reopen(route) } label: { VStack(alignment: .leading) { Text(route.destinationName); Text("Desde \(originLabel(route)) · \(FuelDisplay.date(route.lastSearchedAt))").font(.caption2).foregroundStyle(Color.fuelMuted) } }.accessibilityIdentifier("route.recent.\(route.identityKey)")
                    Spacer(); if store.favoriteRoutes.contains(where: { $0.identityKey == route.identityKey }) { Button("Quitar de favoritos") { store.removeFavoriteRoute(route) }.accessibilityIdentifier("route.favorite.remove.\(route.identityKey)") } else { Button("Guardar") { store.toggleFavoriteRoute(route) }.accessibilityIdentifier("route.favorite.add.\(route.identityKey)") }; Button("Eliminar", role: .destructive) { store.deleteRecentRoute(route) }.accessibilityIdentifier("route.delete-recent.\(route.identityKey)")
                }
            }
            Text("Rutas favoritas").font(.headline).padding(.top, 6)
            if store.favoriteRoutes.isEmpty { Text("Guarda una ruta desde el itinerario activo o una búsqueda reciente.").font(.caption).foregroundStyle(Color.fuelMuted) }
            ForEach(store.favoriteRoutes) { route in HStack { Button { reopen(route) } label: { VStack(alignment: .leading) { Text(route.destinationName); Text("Desde \(originLabel(route))").font(.caption2).foregroundStyle(Color.fuelMuted) } }.accessibilityIdentifier("route.favorite.\(route.identityKey)"); Spacer(); Button("Quitar") { store.removeFavoriteRoute(route) }.accessibilityIdentifier("route.remove-favorite.\(route.identityKey)") } }
        }
    }
    private func originLabel(_ route: SavedRoute) -> String { route.originPolicy == .gps ? "Mi ubicación" : (route.originName ?? "Origen manual") }

    private func reopen(_ route: SavedRoute) {
        location.cancel()
        let needsGPS = store.openRoute(route)
        if needsGPS {
            location.start()
        } else if let origin = store.origin {
            didFrameNearbyMap = false
            position = .region(.init(center: origin, latitudinalMeters: 20000, longitudinalMeters: 20000))
        }
    }
    private var savedPage: some View {
        NavigationStack { ScrollView { VStack(alignment: .leading, spacing: 14) {
            HStack { Text("Avisos de precio").font(.headline); Spacer(); Button { priceAlerts.review() } label: { Label("Revisar precios", systemImage: "arrow.clockwise") }.disabled(priceAlerts.isReviewing).accessibilityIdentifier("price-alert.review") }
            Text(priceAlerts.status).font(.caption).foregroundStyle(Color.fuelMuted)
            if priceAlerts.isReviewing { ProgressView("Revisando precios…") }
            if store.saved.isEmpty { ContentUnavailableView("Tus paradas favoritas", systemImage: "heart", description: Text("Guarda una estación desde la búsqueda.")) }
            ForEach(store.saved) { station in
                let current = store.stations.first { $0.id == station.id }
                stationRow(current ?? station, cached: current == nil, inSaved: true)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("saved.station.\(station.id)")
            }
        }.padding(20).frame(maxWidth: .infinity, alignment: .leading) }
            .background(Color.fuelCanvas).navigationTitle("Guardadas")
        }
    }
    @ViewBuilder private func stationAlerts(_ station: FuelStation) -> some View {
        ForEach(priceAlerts.rules.filter { $0.station.id == station.id }) { rule in
            VStack(alignment: .leading, spacing: 4) {
                Text("\(FuelType(rawValue: rule.fuel)?.title ?? rule.fuel) · Avisar a \(FuelDisplay.centsPerLitre(Double(rule.targetTenths) / 10)) o menos")
                    .font(.caption.bold())
                if let price = rule.lastPriceTenths, let date = rule.lastPriceAt {
                    Text("Último precio válido: \(FuelDisplay.centsPerLitre(Double(price) / 10)) · \(FuelDisplay.date(date))")
                        .font(.caption2).foregroundStyle(Color.fuelMuted)
                } else {
                    Text("Aún sin precio válido").font(.caption2).foregroundStyle(Color.fuelMuted)
                }
                HStack {
                    Button("Editar") { beginAlert(station, fuel: rule.fuel, target: FuelDisplay.alertInput(rule.targetTenths), editing: true) }
                        .accessibilityIdentifier("price-alert.edit.\(station.id).\(rule.fuel)")
                    Button("Eliminar", role: .destructive) { priceAlerts.remove(stationID: station.id, fuel: rule.fuel) }
                        .accessibilityIdentifier("price-alert.remove.\(station.id).\(rule.fuel)")
                }.font(.caption).buttonStyle(.bordered)
            }
        }
        Button { beginAlert(station, fuel: store.preferences.fuel.rawValue, target: "") } label: {
            Label("Añadir aviso", systemImage: "bell.badge")
        }
        .font(.caption).buttonStyle(.bordered)
        .accessibilityIdentifier("price-alert.add.\(station.id).\(store.preferences.fuel.rawValue)")
    }
    private var priceAlertEditor: some View {
        NavigationStack {
            Form {
                if let alertStation { Section("Estación") { Text(alertStation.name); Text(alertStation.address).font(.caption) } }
                Section("Precio objetivo") {
                    Picker("Combustible", selection: $alertFuel) { ForEach(FuelType.allCases) { Text($0.title).tag($0.rawValue) } }.disabled(editingAlert)
                    TextField("Ej. 1.750", text: $alertTarget).keyboardType(.decimalPad).accessibilityIdentifier("price-alert.target")
                    if let target = parsedTargetTenths {
                        Text(FuelDisplay.centsPerLitre(Double(target) / 10)).font(.headline.monospacedDigit())
                    } else if !alertTarget.isEmpty {
                        Label("Introduce un precio mayor que cero con hasta tres decimales.", systemImage: "exclamationmark.triangle")
                    }
                    Text("Precio en dólares australianos por litro. Usa hasta tres decimales.").font(.caption)
                    if let station = alertStation, !editingAlert, priceAlerts.rule(stationID: station.id, fuel: alertFuel) != nil { Text("Ya existe un aviso para este combustible. Elige otro o edita el aviso guardado.").font(.caption).foregroundStyle(.orange) }
                }
            }
            .fuelFormSurface()
            .navigationTitle(editingAlert ? "Editar aviso" : "Nuevo aviso")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { alertStation = nil } }
                ToolbarItem(placement: .confirmationAction) { Button("Guardar") { saveAlert() }.disabled(!canSaveAlert).accessibilityIdentifier("price-alert.save") }
            }
        }
    }
    private var parsedTargetTenths: Int? {
        let normalized = alertTarget.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
        guard normalized.range(of: #"^[0-9]+(?:\.[0-9]{1,3})?$"#, options: .regularExpression) != nil else { return nil }
        let parts = normalized.split(separator: ".", omittingEmptySubsequences: false)
        guard let whole = Int(parts[0]) else { return nil }
        let (baseTenths, overflow) = whole.multipliedReportingOverflow(by: 1000)
        guard !overflow else { return nil }
        let decimals = parts.count == 2 ? String(parts[1]) : ""
        let fraction = Int(decimals.padding(toLength: 3, withPad: "0", startingAt: 0)) ?? 0
        let (tenths, additionOverflow) = baseTenths.addingReportingOverflow(fraction)
        guard !additionOverflow, tenths > 0 else { return nil }
        return tenths
    }
    private var canSaveAlert: Bool {
        guard parsedTargetTenths != nil else { return false }
        if editingAlert, let station = alertStation { return priceAlerts.rule(stationID: station.id, fuel: alertFuel) != nil }
        return alertStation.map { priceAlerts.rule(stationID: $0.id, fuel: alertFuel) == nil } ?? false
    }
    private func beginAlert(_ station: FuelStation, fuel: String, target: String, editing: Bool = false) {
        alertStation = station; alertFuel = fuel; alertTarget = target; editingAlert = editing
    }
    private func saveAlert() {
        guard canSaveAlert, let station = alertStation, let targetTenths = parsedTargetTenths else { return }
        let selectedFuel = alertFuel
        alertStation = nil
        Task { await priceAlerts.upsert(station: station, fuel: selectedFuel, targetTenths: targetTenths) }
    }
    private func prepareVehicleEditor() {
        vehicleDraft = store.preferences
        vehicleSaveMessage = nil
    }

    private func vehicleSettings(returnToComparison: Bool) -> some View {
        Section("Preferencias") {
            Stepper("Carga: \(Int(vehicleDraft.litres)) L", value: $vehicleDraft.litres, in: 1...200)
            Stepper("Consumo: \(String(format: "%.1f", vehicleDraft.consumption)) L/100 km", value: $vehicleDraft.consumption, in: 1...40, step: 0.1)
            Stepper("Radio: \(Int(vehicleDraft.radius)) km", value: $vehicleDraft.radius, in: 1...50)
            Stepper("Desvío: hasta \(Int(vehicleDraft.maxDetour)) min", value: $vehicleDraft.maxDetour, in: 1...60)
            Toggle("Tengo membresía de Costco", isOn: $vehicleDraft.costco)
                .accessibilityIdentifier("vehicle.membership")
            Button("Guardar preferencias") {
                vehicleSaveFailed = !store.savePreferences(vehicleDraft)
                vehicleSaveMessage = vehicleSaveFailed ? store.message : "Preferencias guardadas"
                if returnToComparison, !vehicleSaveFailed {
                    routePreferencesSaved = true
                    routePath.removeLast()
                }
            }
            if let vehicleSaveMessage {
                Label(vehicleSaveMessage, systemImage: vehicleSaveFailed ? "exclamationmark.circle" : "checkmark.circle")
                    .foregroundStyle(vehicleSaveFailed ? Color.fuelCoral : Color.fuelMint)
                    .accessibilityIdentifier("vehicle.save-status")
            }
        }
        .listRowBackground(Color.fuelPanel)
        .onChange(of: vehicleDraft) { vehicleSaveMessage = nil }
    }

    private var profile: some View {
        NavigationStack {
            Form {
                vehicleSettings(returnToComparison: false)
                Section("Servicio de precios") {
                    Label("Precios de FuelCheck", systemImage: "fuelpump")
                    Text(store.userMessage).font(.caption).foregroundStyle(.secondary)
                }.listRowBackground(Color.fuelPanel)
                Section("Historial automático") {
                    Text("Se registra cada vez que abres una estación en Apple Maps. No confirma que hayas viajado o cargado combustible.").font(.caption)
                    if let error = store.journalError { Text(error).font(.caption).foregroundStyle(.red) }
                    if store.navigationHistory.isEmpty { Text("Aún no hay navegaciones registradas.").foregroundStyle(.secondary) }
                    else {
                        Button("Exportar \(store.navigationHistory.count) registros en CSV") { exportHistory = true }
                        ForEach(store.navigationHistory.prefix(10)) { entry in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(entry.stationName)
                                Text(FuelDisplay.date(entry.recordedAt)).font(.caption).foregroundStyle(Color.fuelMuted)
                                    .accessibilityIdentifier("history.recorded-at")
                                if let saving = entry.savingAUD { Text("Diferencia estimada frente a \(entry.referenceName ?? "otra estación"): \(money(saving))").font(.caption) }
                                else if ["not_calculated", "pending", "unavailable"].contains(entry.routeState) { Text("La ruta no se había calculado al abrir Maps; no se guardó una diferencia estimada.").font(.caption).foregroundStyle(.secondary) }
                                else if entry.routeState == "no_current_price" { Text("El precio no estaba actualizado al abrir Maps.").font(.caption).foregroundStyle(.secondary) }
                                else if entry.routeState == "exceedsDetourLimit" { Text("El desvío superaba el límite; no se guardó una comparación.").font(.caption).foregroundStyle(.secondary) }
                                else if entry.totalAUD != nil && entry.referenceName == nil { Text("No había otra estación elegible para comparar al abrir Maps.").font(.caption).foregroundStyle(.secondary) }
                                else { Text("No había datos suficientes para una comparación al abrir Maps.").font(.caption).foregroundStyle(.secondary) }
                            }
                        }
                    }
                }.listRowBackground(Color.fuelPanel)
                Section("Datos y privacidad") {
                    Link("Fuente: FuelCheck NSW/ACT", destination: URL(string: "https://www.fuelcheck.nsw.gov.au/app")!)
                    Text("Preferencias, guardadas e historial de navegaciones quedan en este dispositivo. El historial incluye estación y cálculos disponibles, no rastrea tu ubicación. El servicio recibe tu zona para buscar precios. Apple Maps procesa las rutas.").font(.caption)
                    Text("Confirma el precio en el surtidor y elige tu parada antes de conducir. CarPlay propio requiere aprobación de Apple.").font(.caption)
                }
                .listRowBackground(Color.fuelPanel)
            }
            .fuelFormSurface()
            .navigationTitle("Tu vehículo")
        }
    }
    private var sourceNote: some View {
        VStack(spacing: 8) { Link("Fuente: FuelCheck NSW / ACT ↗", destination: URL(string: "https://www.fuelcheck.nsw.gov.au/app")!); if let date = store.snapshot?.retrievalDate { Text("Consultado \(FuelDisplay.date(date))\(store.fresh ? "" : " · SIN ACTUALIZAR")") }; Text("Elige tu parada antes de conducir.") }.font(.caption2).foregroundStyle(Color.fuelMuted).frame(maxWidth: .infinity).padding(.vertical)
    }
    private func money(_ n: Double) -> String { FuelDisplay.money(n) }
}
private struct JournalCSVDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.commaSeparatedText] }
    let text: String
    init(text: String) { self.text = text }
    init(configuration: ReadConfiguration) throws { text = String(decoding: configuration.file.regularFileContents ?? Data(), as: UTF8.self) }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: Data(text.utf8)) }
}
private enum PlacePurpose: String, Identifiable { case origin, destination, replacementOrigin; var id: String { rawValue } }
struct StationCostSummary: View {
    let station: FuelStation
    let trip: StationTrip?
    let preferences: VehiclePreferences
    let price: String?
    let onRoute: Bool
    let calculating: Bool
    let totalID: String
    let priceID: String
    let timeID: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let trip {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        amount(FuelDisplay.money(Double(trip.cost.totalInCents) / 100))
                        duration(trip)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        amount(FuelDisplay.money(Double(trip.cost.totalInCents) / 100))
                        duration(trip)
                    }
                }
                Text(onRoute ? "Total estimado con desvío" : "Total estimado con ida y vuelta")
                    .font(.subheadline)
            } else if price != nil, !calculating,
                      let cost = FuelCost.calculate(priceCents: station.priceCents, litres: preferences.litres,
                                                    consumption: preferences.consumption, metres: 0) {
                amount(FuelDisplay.money(cost.fill))
                Text("Coste de carga · desvío sin calcular")
                    .font(.subheadline)
            }
            if let price {
                priceDetails(price)
            } else {
                Text("Sin precio").accessibilityIdentifier(priceID)
            }
            if calculating && trip == nil {
                ProgressView("Calculando el desvío…")
                    .accessibilityIdentifier("station.detour.progress")
            }
        }
    }

    private func amount(_ text: String) -> some View {
        Text(text).font(.largeTitle.bold().monospacedDigit()).accessibilityIdentifier(totalID)
    }

    private func duration(_ trip: StationTrip) -> some View {
        Text("≈ \(Int(ceil(trip.duration / 60))) min \(onRoute ? "extra" : "ida y vuelta")")
            .font(.headline.monospacedDigit())
            .accessibilityIdentifier(timeID)
    }

    private func priceDetails(_ price: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(price).accessibilityIdentifier(priceID)
            Text("\(preferences.litres.formatted()) L · \(preferences.fuel.title)\(station.membersOnly ? " · Solo socios" : "")")
        }
        .font(.subheadline)
        .foregroundStyle(Color.fuelMuted)
    }
}

private struct PlaceSearchSheet: View {
    @ObservedObject var store: FuelPilotStore
    let title: String
    let onSelect: (MKMapItem) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var results: [PlaceResult] = []
    @State private var error = ""
    @State private var loading = false
    var body: some View {
        NavigationStack { List { TextField("Dirección, suburbio o lugar", text: $query).submitLabel(.search).onSubmit(search); Button("Buscar", action: search).frame(minHeight: 44).accessibilityIdentifier("place-search.submit").disabled(query.trimmingCharacters(in: .whitespaces).count < 3 || loading); if loading { ProgressView("Buscando lugares…") }; if !error.isEmpty { Text(error).foregroundStyle(.secondary) }; ForEach(results) { result in Button { onSelect(result.item); dismiss() } label: { VStack(alignment: .leading) { Text(result.title); Text(result.item.placemark.title ?? "").font(.caption).foregroundStyle(.secondary) } } } }.fuelFormSurface().navigationTitle(title).navigationBarTitleDisplayMode(.inline).toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } } } }
    }
    private func search() { guard query.trimmingCharacters(in: .whitespaces).count >= 3, !loading else { return }; loading = true; results = []; error = ""; Task { do { results = try await store.searchPlaces(query); if results.isEmpty { error = "No encontramos resultados. Prueba una dirección más precisa." } } catch { self.error = "No se pudo buscar. Comprueba tu conexión." }; loading = false } }
}
extension Font {
    static var fuelPrice: Font { .largeTitle.weight(.heavy).monospacedDigit() }
}

extension View {
    func fuelCard(padding amount: CGFloat) -> some View {
        padding(amount).background(Color.fuelPanel, in: RoundedRectangle(cornerRadius: 18))
    }
}

private extension View {
    func fuelFormSurface() -> some View {
        scrollContentBackground(.hidden).background(Color.fuelCanvas).scrollDismissesKeyboard(.interactively)
    }
}

extension Color {
    static let fuelCanvas = Color(red: 0.063, green: 0.09, blue: 0.098)
    static let fuelPanel = Color(red: 0.09, green: 0.129, blue: 0.141)
    static let fuelMint = Color(red: 0.72, green: 0.95, blue: 0.61)
    static let fuelCoral = Color(red: 1, green: 0.475, blue: 0.365)
    static let fuelMuted = Color(red: 0.65, green: 0.71, blue: 0.68)
}

private struct PriceTrend: View {
    let fuel: String
    let prices: [DailyFuelPrice?]

    var body: some View {
        let values = prices.compactMap { $0?.priceCents }
        VStack(alignment: .leading, spacing: 10) {
            Text("Tendencia de precios")
                .font(.subheadline.bold())
                .accessibilityAddTraits(.isHeader)
            Text("\(fuel) · Últimos 7 días")
                .font(.caption)
                .foregroundStyle(Color.fuelMuted)

            if let low = values.min(), let high = values.max(), let latest = values.last {
                Text("Último registro: \(FuelDisplay.centsPerLitre(latest))")
                    .font(.subheadline.weight(.semibold).monospacedDigit())

                Canvas { context, size in
                    let inset: CGFloat = 4
                    let daySpacing = max(0, size.width - 2 * inset) / 6
                    var line = Path()
                    var previous: CGPoint?
                    for (index, price) in prices.enumerated() {
                        guard let price else {
                            previous = nil
                            continue
                        }
                        let fraction = high > low ? (price.priceCents - low) / (high - low) : 0.5
                        let point = CGPoint(
                            x: inset + CGFloat(index) * daySpacing,
                            y: inset + (1 - fraction) * (size.height - 2 * inset)
                        )
                        if let previous {
                            line.move(to: previous)
                            line.addLine(to: point)
                        }
                        previous = point
                        let dot = Path(ellipseIn: CGRect(x: point.x - 2.5, y: point.y - 2.5, width: 5, height: 5))
                        context.fill(dot, with: .color(.fuelMint))
                    }
                    context.stroke(line, with: .color(.fuelMint), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                }
                .frame(height: 42)
                .accessibilityLabel("Precios registrados por día")
                .accessibilityValue(accessiblePrices)

                HStack {
                    Text("Hace 6 días")
                    Spacer()
                    Text("Hoy")
                }
                .font(.caption2)
                .foregroundStyle(Color.fuelMuted)
                .accessibilityHidden(true)

                if low != high {
                    Text("Mín. \(FuelDisplay.centsPerLitre(low)) · Máx. \(FuelDisplay.centsPerLitre(high))")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(Color.fuelMuted)
                }

                if values.count < prices.count {
                    Text("Días sin registro: \(prices.count - values.count)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(Color.fuelMuted)
                }
            } else {
                Text("Aún no hay precios registrados para este combustible.")
                    .font(.caption)
                    .foregroundStyle(Color.fuelMuted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fuelCard(padding: 14)
        .accessibilityIdentifier("station.price-trend")
    }

    private var accessiblePrices: String {
        prices.enumerated().compactMap { index, price in
            guard let price else { return nil }
            let daysAgo = prices.count - 1 - index
            let day = daysAgo == 0 ? "Hoy" : daysAgo == 1 ? "Ayer" : "Hace \(daysAgo) días"
            return "\(day), \(FuelDisplay.centsPerLitre(price.priceCents))"
        }.joined(separator: ". ")
    }
}
