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
    @State private var vehicleDraft: VehicleDraft?
    @State private var exportError: String?
    @State private var exportHistory = false
    @StateObject private var replacementLocation = LocationManager()
    @State private var replacementTripID: UUID?
    @State private var replacementError: String?
    @State private var routePath: [RouteScreen] = []
    @State private var nearbyPresentation: NearbyPresentation = .list
    @State private var vehicleSaveMessage: String?
    @State private var vehicleSaveFailed = false
    @State private var routePreferencesSaved = false
    @State private var compareSavedRouteWhenOriginArrives = false
    @State private var editSavedRouteRequest = UUID()

    private enum RouteScreen: Hashable { case stops, vehicle }
    private enum NearbyPresentation: String, CaseIterable { case list = "Lista", map = "Mapa" }
    @State private var nearbySort: NearbySort = .total
    @State private var nearbyPinRegion: MKCoordinateRegion?
    @State private var openPinGroup: NearbyPinGroup?
    @ScaledMetric(relativeTo: .caption2) private var pinCollisionWidth = 88.0
    @ScaledMetric(relativeTo: .caption2) private var pinCollisionHeight = 48.0

    private struct NearbyPinGroup: Identifiable {
        var stations: [FuelStation]
        var id: String { stations[0].id }
        var coordinate: CLLocationCoordinate2D { stations[0].coordinate }
    }
    private enum NearbySort: String, CaseIterable {
        case total = "Coste total"
        case price = "Precio por litro"
        case distance = "Distancia"
    }
    private let nearbyRadii = [5.0, 10.0, 20.0, 35.0, 50.0]

    @State private var editingFillLitres = false
    @State private var detailStation: FuelStation?
    @State private var missingOpenedAlert = false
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
        .onChange(of: priceAlerts.openedRuleID, initial: true) { openNotificationRule() }
        .onAppear {
            guard !didStartLocation else { return }
            didStartLocation = true
            if let trip = store.activeFuelTrip {
                store.destination = trip.destination
                store.mode = .route
                if store.tab != .saved { store.tab = .route }
                routePath = [.stops]
            }
            #if DEBUG
            if ProcessInfo.processInfo.environment["FUELPILOT_FIXTURE_ORIGIN"] == "1" { location.start() }
            #endif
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
                if (location.authorizationStatus == .authorizedAlways || location.authorizationStatus == .authorizedWhenInUse),
                   !location.waiting, store.originIsGPS,
                   store.originTimestamp.map({ Date().timeIntervalSince($0) > 60 }) ?? true {
                    store.invalidateGPSOrigin()
                    position = .automatic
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
        .onChange(of: store.preferences) { old, new in
            if let draft = vehicleDraft {
                let rebased = draft.rebased(from: VehicleDraft(old), onto: VehicleDraft(new))
                vehicleDraft = rebased == VehicleDraft(new) ? nil : rebased
            }
        }
        .onChange(of: store.tab) { _, tab in
            if tab != .route, replacementLocation.waiting {
                replacementLocation.cancel()
                replacementError = "Se interrumpió la búsqueda de ubicación. Puedes volver a intentarlo."
            }
            if tab != .route { compareSavedRouteWhenOriginArrives = false }
            if tab == .search { store.resumeComparison(.nearby) }
            if tab == .route, routePath.contains(.stops) { store.resumeComparison(.route) }
        }
        .sheet(item: $placePurpose, onDismiss: openNotificationRule) { purpose in
            PlaceSearchSheet(store: store, title: purpose == .destination ? "Buscar destino" : "Buscar zona") { item in
                switch purpose {
                case .origin:
                    applyOrigin(item.placemark.coordinate, name: item.name ?? "Zona seleccionada")
                case .comparisonOrigin:
                    prepareComparison()
                    store.requestRouteComparison()
                    applyOrigin(item.placemark.coordinate, name: item.name ?? "Zona seleccionada")
                    routePath.append(.stops)
                case .destination:
                    store.destination = item
                case .replacementOrigin:
                    guard let trip = replacementTrip else { return }
                    replan(trip, from: item.placemark.coordinate, name: item.name ?? "Zona seleccionada")
                }
            }
        }
        .fileExporter(isPresented: $exportHistory,
                      document: JournalCSVDocument(text: NavigationJournal.csv(store.navigationHistory)),
                      contentTypes: [.commaSeparatedText], defaultFilename: "fuelpilot-navegaciones") { result in
            if case let .failure(error) = result,
               !((error as NSError).domain == NSCocoaErrorDomain && (error as NSError).code == NSUserCancelledError) {
                exportError = "No se pudo exportar el CSV. Puedes reintentar desde el historial."
            }
        } onCancellation: {}
        .sheet(isPresented: Binding(get: { alertStation != nil }, set: { if !$0 { alertStation = nil } })) { priceAlertEditor }
        .sheet(item: $detailStation, onDismiss: openNotificationRule) { station in
            stationDetails(station)
        }
        .sheet(item: $openPinGroup, onDismiss: openNotificationRule) { group in
            NavigationStack {
                let memberIDs = Set(group.stations.map(\.id))
                List(sortedNearbyStations.filter { memberIDs.contains($0.id) }) { station in
                    Button {
                        store.select(station)
                        openPinGroup = nil
                    } label: {
                        HStack {
                            Text(station.name)
                            Spacer()
                            Text(nearbyPrice(for: station))
                        }
                    }
                    .accessibilityIdentifier("station.cluster.option.\(station.id)")
                    .accessibilityAddTraits(station.id == store.selected?.id ? .isSelected : [])
                }
                .navigationTitle("Estaciones en el mapa")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cerrar") { openPinGroup = nil }
                    }
                }
            }
        }
        .sheet(isPresented: $editingFillLitres, onDismiss: openNotificationRule) {
            FillLitresEditor(litres: store.preferences.litres, save: store.updateFillLitres)
        }
    }
    private func applyOrigin(_ coordinate: CLLocationCoordinate2D, name: String, gpsTimestamp: Date? = nil) {
        if gpsTimestamp == nil { location.cancel() }
        if store.origin?.latitude != coordinate.latitude || store.origin?.longitude != coordinate.longitude {
            didFrameNearbyMap = false
            position = .region(.init(center: coordinate, latitudinalMeters: 20000, longitudinalMeters: 20000))
        }
        store.setOrigin(coordinate, name: name, gpsTimestamp: gpsTimestamp)
        if compareSavedRouteWhenOriginArrives, store.tab == .route, store.mode == .route {
            compareSavedRouteWhenOriginArrives = false
            routePath = [.stops]
        }
    }
    private var search: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 11) {
                        HStack { (Text("fuel") + Text("pilot").foregroundColor(Color.fuelCoral)).font(.system(size: 26, weight: .heavy, design: .rounded)); Spacer(); Button { store.refresh() } label: { Image(systemName: "arrow.clockwise").frame(width: 44, height: 44) }.disabled(store.loading).accessibilityLabel("Actualizar precios") }
                        activeTripPanel.id("nearby-active-trip")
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
                            ViewThatFits(in: .horizontal) {
                                HStack { locationChoices }
                                VStack(alignment: .leading) { locationChoices }
                            }
                        }
                        Text(location.waiting ? "Obteniendo ubicación…" : store.originName).font(.caption).foregroundStyle(Color.fuelMuted)
                        if let error = location.lastError { Text(error).font(.caption).foregroundStyle(Color.fuelCoral) }
                        Picker("Combustible", selection: Binding(get: { store.preferences.fuel }, set: { store.selectFuel($0) })) { ForEach(FuelType.allCases) { Text($0.title).tag($0).accessibilityIdentifier("fuel.option.\($0.rawValue)") } }.pickerStyle(.segmented).accessibilityIdentifier("fuel.selector")
                        nearbyControls
                        nearbyStatus
                        if nearbyPresentation == .map {
                            map
                                .onAppear(perform: frameNearbyMap)
                                .onChange(of: store.stations.count) { frameNearbyMap() }
                            if let station = store.selected { nearbyStationRow(station, recommended: station.id == nearbyRecommendationID) }
                        }
                        if store.fresh, store.stations.isEmpty, !store.loading {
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
                        if nearbyPresentation == .list {
                            let recommendationID = nearbyRecommendationID
                            LazyVStack(alignment: .leading, spacing: 11) {
                                ForEach(sortedNearbyStations) { station in
                                    nearbyStationRow(station, recommended: station.id == recommendationID)
                                }
                            }
                        }
                        sourceNote
                    }.padding(20)
                }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active, store.tab == .search, store.activeFuelTrip != nil {
                        proxy.scrollTo("nearby-active-trip", anchor: .top)
                    }
                }
            }
            .background(Color.fuelCanvas)
            .toolbar(.hidden, for: .navigationBar)
            .refreshable { store.refresh() }
        }
    }
    @ViewBuilder private var locationChoices: some View {
        Button { location.start() } label: {
            Label("Usar mi ubicación", systemImage: "location").frame(minHeight: 44)
        }
        .buttonStyle(.bordered)
        .disabled(location.waiting)
        .accessibilityIdentifier("search.use-location")
        Button("Buscar una zona") { placePurpose = .origin }
            .frame(minHeight: 44)
            .accessibilityIdentifier("search.choose-zone")
    }

    private var sortedNearbyStations: [FuelStation] {
        let stations = store.stations
        switch effectiveNearbySort {
        case .total: return store.displayStations
        case .price: return stations.sorted { ($0.priceCents, $0.id) < ($1.priceCents, $1.id) }
        case .distance: return stations.sorted { ($0.distanceKm ?? .infinity) < ($1.distanceKm ?? .infinity) }
        }
    }

    private var effectiveNearbySort: NearbySort {
        guard store.fresh else { return .distance }
        if nearbySort == .total, !store.stations.contains(where: { store.trips[$0.id] != nil }) {
            return .distance
        }
        return nearbySort
    }

    private func changeNearbyRadius(to radius: Double) {
        didFrameNearbyMap = false
        store.selectSearchRadius(radius)
    }

    private var nearbyRecommendationID: String? {
        guard store.fresh, !store.loading, !store.calculating, store.stations.count > 1 else { return nil }
        return store.ranked.first?.id
    }

    private var nearbyControls: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Estaciones cercanas").font(.title2.bold()).accessibilityAddTraits(.isHeader)
            ViewThatFits(in: .horizontal) {
                HStack { radiusMenu(store.preferences.radius); Spacer(); sortMenu }
                VStack(alignment: .leading, spacing: 0) { radiusMenu(store.preferences.radius); sortMenu }
            }
            .font(.subheadline)
            Picker("Vista de estaciones", selection: $nearbyPresentation) {
                ForEach(NearbyPresentation.allCases, id: \.self) { presentation in
                    Text(presentation.rawValue).tag(presentation)
                }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("station.presentation")
            if effectiveNearbySort != nearbySort, !store.stations.isEmpty {
                Text("Orden actual: distancia · \(nearbySort.rawValue) pendiente. " +
                     (store.fresh ? "Aún no hay totales calculados." : "Faltan precios vigentes."))
                    .font(.caption).foregroundStyle(Color.fuelMuted)
                    .accessibilityIdentifier("search.sort-status")
            } else if effectiveNearbySort == .total, store.stations.contains(where: { store.trips[$0.id] == nil }) {
                Text("Coste total primero · estaciones sin cálculo al final.")
                    .font(.caption).foregroundStyle(Color.fuelMuted)
            }
        }
    }

    private var nearbyStatus: some View {
        let count = store.stations.count
        let status: String
        if store.loading { status = "Consultando \(store.preferences.fuel.title)…" }
        else if store.origin == nil { status = "Elige una zona" }
        else if count == 0 && !store.fresh { status = store.userMessage }
        else if count == 1 { status = "1 estación encontrada" }
        else { status = "\(count) estaciones encontradas" }

        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                if store.loading { ProgressView().controlSize(.small) }
                Text(status).accessibilityIdentifier("station.list.count")
            }
            .font(.subheadline)
            .frame(minHeight: 28, alignment: .leading)
            if count > 0, !store.fresh, !store.loading {
                Text(store.userMessage).font(.footnote).foregroundStyle(.secondary)
            }
            if store.priceConnectionUnavailable && !store.loading && count == 0 {
                Button("Ver estaciones guardadas") { store.tab = .saved }
                    .frame(minHeight: 44)
            }
            if count <= 1, store.fresh, !store.loading,
               let widerRadius = nearbyRadii.first(where: { $0 > store.preferences.radius }) {
                Button("Ampliar a \(Int(widerRadius)) km") { changeNearbyRadius(to: widerRadius) }
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("search.expand-radius")
            }
        }
    }

    private func radiusMenu(_ radius: Double) -> some View {
        Menu {
            ForEach(nearbyRadii, id: \.self) { value in
                Button {
                    changeNearbyRadius(to: value)
                } label: {
                    Label("\(Int(value)) km", systemImage: radius == value ? "checkmark" : "circle")
                }
            }
        } label: {
            Label("Radio: \(Int(radius)) km", systemImage: "scope").frame(minHeight: 44)
        }
        .accessibilityIdentifier("search.radius")
    }

    private var sortMenu: some View {
        Menu {
            Picker("Ordenar por", selection: $nearbySort) {
                ForEach(NearbySort.allCases, id: \.self) { sort in
                    Text(sort.rawValue).tag(sort)
                }
            }
        } label: {
            Label(nearbySort.rawValue, systemImage: "arrow.up.arrow.down").frame(minHeight: 44)
        }
        .accessibilityLabel("Ordenar por \(nearbySort.rawValue)")
        .accessibilityIdentifier("search.sort")
    }

    private func nearbyPrice(for station: FuelStation) -> String {
        store.fresh && station.fuel == store.preferences.fuel.rawValue
            ? FuelDisplay.centsPerLitre(station.priceCents) : "—"
    }

    private func nearbyStationRow(_ station: FuelStation, recommended: Bool) -> some View {
        let observation = store.priceObservation(for: station)
        let selected = store.selected?.id == station.id
        let trip = observation?.isFresh == true ? store.trips[station.id] : nil
        return VStack(alignment: .leading, spacing: 8) {
            Button { store.select(station) } label: {
                VStack(alignment: .leading, spacing: 5) {
                    if recommended {
                        Label("Menor coste entre las evaluadas", systemImage: "star.fill")
                            .font(.caption.bold()).foregroundStyle(Color.fuelMint)
                            .accessibilityIdentifier("station.recommended.\(station.id)")
                    }
                    Text(station.name).font(.headline)
                        .accessibilityIdentifier("station.row.name.\(station.id)")
                    StationPriceLabel(station: station, observation: observation,
                                      priceID: "station.row.price.\(station.id)", showFreshDates: selected)
                    Text(station.address).font(.caption).foregroundStyle(Color.fuelMuted)
                        .accessibilityIdentifier("station.row.address.\(station.id)")
                    if let distance = station.distanceKm {
                        Text("\(distance.formatted(.number.precision(.fractionLength(1)))) km en línea recta")
                            .font(.caption).foregroundStyle(Color.fuelMuted)
                    }
                    if let trip {
                        Text("Total estimado: \(money(Double(trip.cost.totalInCents) / 100))")
                            .font(.subheadline.bold()).accessibilityIdentifier("station.row.total.\(station.id)")
                        Text("\(Int(ceil(trip.duration / 60))) min ida y vuelta · \(String(format: "%.1f", trip.distance / 1000)) km")
                            .font(.caption).foregroundStyle(Color.fuelMuted)
                            .accessibilityIdentifier("station.row.route-state.\(station.id)")
                        if selected, let reference = store.comparisonReference(for: station),
                           let difference = store.comparisonDifferenceCents(for: station, reference: reference) {
                            Text(FuelDisplay.comparison(difference: difference, reference: reference.name))
                                .font(.caption).accessibilityIdentifier("station.selected.comparison")
                        }
                    } else {
                        Text(nearbyCalculationStatus(station, fresh: observation?.isFresh == true))
                            .font(.caption).foregroundStyle(Color.fuelMuted)
                            .accessibilityIdentifier("station.row.route-state.\(station.id)")
                    }
                    if selected {
                        Label("Seleccionada", systemImage: "checkmark.circle.fill")
                            .font(.caption).foregroundStyle(Color.fuelMint)
                            .accessibilityHidden(true)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
                .multilineTextAlignment(.leading)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("station.select.\(station.id)")
            .accessibilityAddTraits(selected ? .isSelected : [])
            if selected {
                Button {
                    store.navigate(station)
                } label: {
                    Label("Abrir en Apple Maps", systemImage: "arrow.up.right").frame(minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .foregroundStyle(Color.fuelCanvas)
                .accessibilityIdentifier("station.row.navigate.\(station.id)")
                .accessibilityValue(store.debugLastMapPayload)
            }
            HStack {
                if selected { saveButton(station) }
                Menu {
                    if !selected {
                        Button("Abrir en Apple Maps") { store.navigate(station) }
                            .accessibilityIdentifier("station.row.navigate.\(station.id)")
                        let saved = store.saved.contains { $0.id == station.id }
                        Button(saved ? "Quitar de guardadas" : "Guardar estación") { store.toggleSaved(station) }
                    }
                    Button("Cambiar litros") { editingFillLitres = true }
                    Button("Ver detalles") { showStationDetails(station) }
                        .accessibilityIdentifier("station.details.\(station.id)")
                } label: {
                    Image(systemName: "ellipsis.circle").frame(width: 44, height: 44)
                }
                .accessibilityLabel("Opciones de \(station.name)")
                .accessibilityIdentifier("station.options.\(station.id)")
            }
        }
        .font(.subheadline)
        .frame(maxWidth: .infinity, alignment: .leading)
        .fuelCard(padding: 14)
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(selected ? Color.fuelMint.opacity(0.5) : Color.clear))
    }

    private func nearbyCalculationStatus(_ station: FuelStation, fresh: Bool) -> String {
        guard fresh else { return "Sin precio vigente · total no disponible." }
        switch store.routeStates[station.id] {
        case .pending: return "Calculando ida y vuelta…"
        case .unavailable: return "No se pudo calcular la ruta de ida y vuelta."
        default: return "Sin evaluar · selecciona la estación para calcular ida y vuelta."
        }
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
        nearbyPinRegion = region
        didFrameNearbyMap = true
    }

    private func pinsOverlap(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D, in size: CGSize) -> Bool {
        guard let region = nearbyPinRegion, size.width > 0, size.height > 0 else { return false }
        let longitudePerPoint = region.span.longitudeDelta / Double(size.width)
        let latitudePerPoint = region.span.latitudeDelta / Double(size.height)
        return abs(a.longitude - b.longitude) <= longitudePerPoint * pinCollisionWidth
            && abs(a.latitude - b.latitude) <= latitudePerPoint * pinCollisionHeight
    }

    private func nearbyPinGroups(in size: CGSize) -> [NearbyPinGroup] {
        var groups: [NearbyPinGroup] = []
        for station in store.stations {
            if let index = groups.firstIndex(where: { pinsOverlap($0.coordinate, station.coordinate, in: size) }) {
                groups[index].stations.append(station)
            } else {
                groups.append(NearbyPinGroup(stations: [station]))
            }
        }
        return groups
    }

    private var map: some View {
        let selectedID = store.selected?.id
        let selectedTrip = store.fresh ? selectedID.flatMap { store.trips[$0] } : nil
        let recommendationID = nearbyRecommendationID
        return GeometryReader { geometry in
            let groups = nearbyPinGroups(in: geometry.size)
            Map(position: $position, interactionModes: [.pan, .zoom]) {
                if let origin = store.origin,
                   !groups.contains(where: { pinsOverlap($0.coordinate, origin, in: geometry.size) }) {
                    Annotation(store.originName, coordinate: origin) {
                        Image(systemName: "location.circle.fill").foregroundStyle(.blue).font(.title)
                    }
                }
                if let selectedTrip {
                    ForEach(Array(selectedTrip.routes.enumerated()), id: \.offset) { _, route in
                        MapPolyline(route).stroke(Color.fuelCoral, lineWidth: 4)
                    }
                }
                ForEach(groups) { group in
                    Annotation(group.stations.count > 1 ? "Estaciones" : group.stations[0].name,
                               coordinate: group.coordinate, anchor: .center) {
                        if group.stations.count > 1 {
                            Button { openPinGroup = group } label: {
                                Label("\(group.stations.count)", systemImage: "fuelpump")
                                    .font(.caption.bold())
                                    .frame(minWidth: 44, minHeight: 44)
                                    .padding(.horizontal, 4)
                                    .background(Color.fuelCanvas, in: Capsule())
                                    .overlay(Capsule().strokeBorder(group.stations.contains { $0.id == selectedID } ? Color.fuelMint : .white))
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("\(group.stations.count) estaciones agrupadas")
                            .accessibilityIdentifier("station.cluster.\(group.id)")
                        } else if let station = group.stations.first {
                            searchPin(station, recommended: station.id == recommendationID, selected: station.id == selectedID)
                        }
                    }
                }
            }
            .onMapCameraChange(frequency: .onEnd) { context in nearbyPinRegion = context.region }
            .accessibilityIdentifier("station.map")
        }
        .frame(height: 270)
        .clipShape(RoundedRectangle(cornerRadius: 20))
    }

    private func searchPin(_ station: FuelStation, recommended: Bool, selected: Bool) -> some View {
        Button { store.select(station) } label: {
            HStack(spacing: 2) {
                if selected { Image(systemName: "checkmark") }
                Text(nearbyPrice(for: station))
            }
            .font(.caption2.bold().monospacedDigit())
            .foregroundStyle(selected ? Color.fuelCanvas : .white)
            .padding(.horizontal, 5)
            .frame(minWidth: 44, minHeight: 24)
            .background(selected ? Color.fuelMint : Color.fuelCanvas, in: Capsule())
            .overlay(Capsule().strokeBorder(.white, lineWidth: recommended ? 2 : 1))
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(recommended ? "Estación recomendada: \(station.name)" : "Seleccionar \(station.name)")
        .accessibilityIdentifier("station.pin.\(station.id)")
        .accessibilityValue(nearbyPrice(for: station))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
    private func savedStationCard(_ station: FuelStation) -> some View {
        let key = StationPriceObservation.key(station)
        return VStack(alignment: .leading, spacing: 10) {
            Text(station.name).font(.headline)
            Text(station.address).font(.caption).foregroundStyle(Color.fuelMuted)
            TimelineView(.periodic(from: .now, by: 30)) { _ in
                StationPriceLabel(station: station, observation: store.savedPrice(for: station),
                                  priceID: "station.row.price.\(station.id)")
            }
            if store.savedPricesLoading.contains(key) {
                ProgressView("Consultando esta estación…")
            }
            if store.savedPriceErrors.contains(key) {
                Text("No se pudo actualizar esta estación. Puedes reintentar.").foregroundStyle(Color.fuelCoral)
            }
            Button("Actualizar \(FuelType(rawValue: station.fuel)?.title ?? station.fuel)") {
                Task { await store.refreshSavedPrice(station) }
            }
            .frame(minHeight: 44)
            .disabled(store.savedPricesLoading.contains(key))
            .accessibilityIdentifier("saved.refresh.\(station.id)")
            Button("Abrir en Apple Maps") { store.navigate(station, fromSavedList: true) }
                .frame(minHeight: 44)
                .accessibilityIdentifier("station.row.navigate.\(station.id)")
                .accessibilityValue(store.debugLastMapPayload)
            saveButton(station)
            Divider()
            stationAlerts(station)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fuelCard(padding: 14)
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
        NavigationStack(path: $routePath) { ScrollViewReader { proxy in
            ScrollView { VStack(alignment: .leading, spacing: 20) {
            activeTripPanel
            Text("¿A dónde vas?").font(.largeTitle.bold()).id("route-planner-start")
            Button { placePurpose = .origin } label: { Label(store.origin == nil ? "Elegir origen" : store.originName, systemImage: "location").frame(minHeight: 44) }
            if store.origin == nil, location.authorizationStatus != .denied, location.authorizationStatus != .restricted {
                Button { location.start() } label: { Label("Usar GPS", systemImage: "location").frame(minHeight: 44) }
                    .disabled(location.waiting)
                if location.waiting { ProgressView("Obteniendo ubicación…") }
            }
            Button {
                compareSavedRouteWhenOriginArrives = false
                placePurpose = .destination
            } label: {
                Label(store.destination?.name ?? "Buscar destino", systemImage: "magnifyingglass")
            }
            .buttonStyle(.bordered)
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
                Button("Navegar al destino final") { store.openDrivingDirections(to: destination) }
                Button("Quitar destino", role: .destructive) { store.clearDestination() }
            }
            routeLibrarySection
            Text("La navegación a la estación se abre en Apple Maps. Tras repostar, puedes continuar al destino final desde aquí.").font(.caption).foregroundStyle(Color.fuelMuted)
        }.padding(20) }
            .onChange(of: editSavedRouteRequest) { proxy.scrollTo("route-planner-start", anchor: .top) }
        }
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
                            routePath.append(.vehicle)
                        },
                        showDetails: showStationDetails,
                        editLitres: { editingFillLitres = true },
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
                StationPriceLabel(
                    station: trip.station,
                    observation: store.activeTripPrice(for: trip),
                    priceID: "active-trip.price"
                )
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
        store.tab = .route
    }

    private func compareStops() {
        compareSavedRouteWhenOriginArrives = false
        guard store.origin != nil else { placePurpose = .comparisonOrigin; return }
        prepareComparison()
        store.refresh()
        store.requestRouteComparison()
        routePath.append(.stops)
    }

    private func prepareComparison() {
        routePreferencesSaved = false
        store.excludeRouteStation(nil)
        store.mode = .route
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
            ForEach(store.favoriteRoutes) { route in
                VStack(alignment: .leading, spacing: 4) {
                    Text(route.destinationName).font(.headline)
                    Text("Desde \(originLabel(route))").font(.caption).foregroundStyle(Color.fuelMuted)
                    Button("Comparar paradas") { reopen(route, compare: true) }
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("route.favorite.\(route.identityKey)")
                        .accessibilityHint(route.destinationName)
                    Button("Editar ruta") { reopen(route) }
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("route.favorite.edit.\(route.identityKey)")
                    Button("Quitar de favoritos") { store.removeFavoriteRoute(route) }
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("route.remove-favorite.\(route.identityKey)")
                }
            }
        }
    }
    private func originLabel(_ route: SavedRoute) -> String { route.originPolicy == .gps ? "Mi ubicación" : (route.originName ?? "Origen manual") }

    private func reopen(_ route: SavedRoute, compare: Bool = false) {
        location.cancel()
        compareSavedRouteWhenOriginArrives = false
        routePreferencesSaved = false
        let needsGPS = store.openRoute(route)
        if !compare || needsGPS { editSavedRouteRequest = UUID() }
        if needsGPS {
            compareSavedRouteWhenOriginArrives = compare
            location.start()
        } else if let origin = store.origin {
            didFrameNearbyMap = false
            position = .region(.init(center: origin, latitudinalMeters: 20000, longitudinalMeters: 20000))
            if compare { routePath = [.stops] }
        }
    }
    private var savedPage: some View {
        let savedIDs = Set(store.saved.map(\.id))
        let unsavedWithAlerts = priceAlerts.rules.reduce(into: [FuelStation]()) { stations, rule in
            if !savedIDs.contains(rule.station.id), !stations.contains(where: { $0.id == rule.station.id }) {
                stations.append(rule.station)
            }
        }
        return NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Avisos de precio").font(.headline)
                    Button("Revisar avisos", systemImage: "arrow.clockwise") { priceAlerts.review() }
                        .frame(minHeight: 44)
                        .disabled(priceAlerts.isReviewing)
                        .accessibilityIdentifier("price-alert.review")
                    Text(priceAlerts.status).font(.caption).foregroundStyle(Color.fuelMuted)
                    if priceAlerts.isReviewing {
                        ProgressView("Revisando precios…")
                    } else if let result = priceAlerts.reviewResult {
                        Text(result).font(.subheadline).accessibilityIdentifier("price-alert.review-result")
                    }
                    if let date = priceAlerts.rules.compactMap(\.lastPriceAt).max() {
                        Text("Último precio válido obtenido el \(FuelDisplay.date(date))")
                            .font(.caption).foregroundStyle(Color.fuelMuted)
                    }
                    if missingOpenedAlert {
                        Text("El aviso ya no existe. Puedes consultar tus estaciones y avisos aquí.")
                            .font(.subheadline)
                    }
                    if store.saved.isEmpty && unsavedWithAlerts.isEmpty {
                        ContentUnavailableView("Tus paradas favoritas", systemImage: "heart",
                                               description: Text("Guarda una estación desde la búsqueda."))
                    }
                    ForEach(store.saved + unsavedWithAlerts) { station in
                        savedStationCard(station)
                            .accessibilityElement(children: .contain)
                            .accessibilityIdentifier("saved.station.\(station.id)")
                    }
                }
                .padding(20).frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Color.fuelCanvas).navigationTitle("Guardadas")
        }
    }

    private func openNotificationRule() {
        guard let id = priceAlerts.openedRuleID else { return }
        if placePurpose != nil || detailStation != nil || openPinGroup != nil || editingFillLitres {
            placePurpose = nil
            detailStation = nil
            openPinGroup = nil
            editingFillLitres = false
            return
        }
        priceAlerts.openedRuleID = nil
        guard let rule = priceAlerts.rules.first(where: { $0.id == id }) else {
            alertStation = nil
            missingOpenedAlert = true
            return
        }
        missingOpenedAlert = false
        beginAlert(rule.station, fuel: rule.fuel, target: PriceAlertThreshold.centsInput(rule.targetTenths), editing: true)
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
                    Button("Editar") { beginAlert(rule.station, fuel: rule.fuel, target: PriceAlertThreshold.centsInput(rule.targetTenths), editing: true) }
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
                    Picker("Combustible", selection: $alertFuel) {
                        ForEach(FuelType.allCases) { Text($0.title).tag($0.rawValue) }
                    }
                    .disabled(editingAlert)
                    .accessibilityIdentifier("price-alert.fuel")
                    TextField("Precio objetivo en ¢/L", text: $alertTarget).keyboardType(.decimalPad).accessibilityIdentifier("price-alert.target")
                    Text("¢/L · Ej. 175,0").font(.caption)
                    if let target = parsedTargetTenths {
                        Text(FuelDisplay.centsPerLitre(Double(target) / 10)).font(.headline.monospacedDigit())
                    } else if !alertTarget.isEmpty {
                        Label("Introduce un precio mayor que cero con hasta un decimal.", systemImage: "exclamationmark.triangle")
                    }
                    Text("Usa coma o punto decimal.").font(.caption)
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
        PriceAlertThreshold.parseCents(alertTarget)
    }
    private var canSaveAlert: Bool {
        guard parsedTargetTenths != nil else { return false }
        if editingAlert, let station = alertStation { return priceAlerts.rule(stationID: station.id, fuel: alertFuel) != nil }
        return alertStation.map { priceAlerts.rule(stationID: $0.id, fuel: alertFuel) == nil } ?? false
    }
    private func beginAlert(_ station: FuelStation, fuel: String, target: String, editing: Bool = false) {
        alertFuel = fuel; alertTarget = target; editingAlert = editing; alertStation = station
    }
    private func saveAlert() {
        guard canSaveAlert, let station = alertStation, let targetTenths = parsedTargetTenths else { return }
        let selectedFuel = alertFuel
        alertStation = nil
        Task { await priceAlerts.upsert(station: station, fuel: selectedFuel, targetTenths: targetTenths) }
    }
    private struct VehicleDraft: Equatable {
        var litres: String
        var consumption: String
        var radius: String
        var detour: String
        var membership: Bool

        init(_ preferences: VehiclePreferences) {
            let style = FloatingPointFormatStyle<Double>.number.grouping(.never).precision(.fractionLength(0...16))
            litres = preferences.litres.formatted(style)
            consumption = preferences.consumption.formatted(style)
            radius = preferences.radius.formatted(style)
            detour = preferences.maxDetour.formatted(style)
            membership = preferences.costco
        }

        func rebased(from old: Self, onto new: Self) -> Self {
            var draft = new
            for field in [\Self.litres, \Self.consumption, \Self.radius, \Self.detour] where self[keyPath: field] != old[keyPath: field] {
                draft[keyPath: field] = self[keyPath: field]
            }
            if membership != old.membership { draft.membership = membership }
            return draft
        }

        func applying(to current: VehiclePreferences) -> VehiclePreferences? {
            func number(_ text: String) -> Double? {
                Double(text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "."))
            }
            guard let litres = number(litres), let consumption = number(consumption),
                  let radius = number(radius), let detour = number(detour) else { return nil }
            let baseline = VehicleDraft(current)
            var result = current
            if self.litres != baseline.litres { result.litres = litres }
            if self.consumption != baseline.consumption { result.consumption = consumption }
            if self.radius != baseline.radius { result.radius = radius }
            if self.detour != baseline.detour { result.maxDetour = detour }
            result.costco = membership
            return result.isValid ? result : nil
        }
    }

    private func vehicleField<Value>(_ key: WritableKeyPath<VehicleDraft, Value>) -> Binding<Value> {
        Binding {
            (vehicleDraft ?? VehicleDraft(store.preferences))[keyPath: key]
        } set: { value in
            let baseline = VehicleDraft(store.preferences)
            var draft = vehicleDraft ?? baseline
            draft[keyPath: key] = value
            vehicleDraft = draft == baseline ? nil : draft
            vehicleSaveMessage = nil
        }
    }

    private func vehicleSettings(returnToComparison: Bool) -> some View {
        let candidate = (vehicleDraft ?? VehicleDraft(store.preferences)).applying(to: store.preferences)
        return Section("Preferencias") {
            vehicleNumber("Carga · L", field: \.litres, id: "litres", range: "1–200")
            vehicleNumber("Consumo · L/100 km", field: \.consumption, id: "consumption", range: "1–40")
            vehicleNumber("Radio · km", field: \.radius, id: "radius", range: "1–50")
            vehicleNumber("Desvío máximo · min", field: \.detour, id: "detour", range: "1–60")
            Toggle("Tengo membresía de Costco", isOn: vehicleField(\.membership))
                .accessibilityIdentifier("vehicle.membership")
            if vehicleDraft != nil {
                Text(candidate == nil ? "Revisa los valores y sus rangos." : "Cambios pendientes")
                    .font(.subheadline)
                    .accessibilityIdentifier("vehicle.draft-status")
            }
            Button("Guardar preferencias") {
                guard let candidate else { return }
                vehicleSaveFailed = !store.savePreferences(candidate)
                if !vehicleSaveFailed { vehicleDraft = nil }
                vehicleSaveMessage = vehicleSaveFailed ? store.message : "Preferencias guardadas"
                if returnToComparison, !vehicleSaveFailed {
                    routePreferencesSaved = true
                    routePath.removeLast()
                }
            }
            .frame(minHeight: 44)
            .disabled(candidate == nil)
            if let vehicleSaveMessage {
                Label(vehicleSaveMessage, systemImage: vehicleSaveFailed ? "exclamationmark.circle" : "checkmark.circle")
                    .foregroundStyle(vehicleSaveFailed ? Color.fuelCoral : Color.fuelMint)
                    .accessibilityIdentifier("vehicle.save-status")
            }
        }
        .listRowBackground(Color.fuelPanel)
    }

    private func vehicleNumber(_ title: String, field: WritableKeyPath<VehicleDraft, String>,
                               id: String, range: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.subheadline)
            TextField(title, text: vehicleField(field), prompt: Text(range))
                .keyboardType(.decimalPad)
                .accessibilityLabel(title)
                .accessibilityIdentifier("vehicle.\(id)")
        }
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
                        if let exportError { Text(exportError).foregroundStyle(Color.fuelCoral) }
                        Button(exportError == nil ? "Exportar \(store.navigationHistory.count) registros en CSV" : "Reintentar exportación CSV") {
                            exportError = nil
                            exportHistory = true
                        }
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
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        #if DEBUG
        if ProcessInfo.processInfo.environment["FUELPILOT_FIXTURE_EXPORT_FAILURE"] == "1" {
            throw CocoaError(.fileWriteNoPermission)
        }
        #endif
        return FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}
private enum PlacePurpose: String, Identifiable { case origin, destination, replacementOrigin, comparisonOrigin; var id: String { rawValue } }
struct StationPriceLabel: View {
    let station: FuelStation
    let observation: StationPriceObservation?
    let priceID: String
    var prominent = false
    var showFreshDates = true
    var showDates = true
    var selected = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let observation {
                if !observation.isFresh {
                    Text("Último precio conocido").font(.subheadline.weight(.semibold))
                }
                Text(FuelDisplay.centsPerLitre(observation.station.priceCents))
                    .font(prominent ? .fuelPrice : .title3.bold().monospacedDigit())
                    .accessibilityIdentifier(priceID)
            } else {
                Text("Sin precio").font(.headline).accessibilityIdentifier(priceID)
            }
            HStack {
                Text((FuelType(rawValue: station.fuel)?.title ?? station.fuel) + (station.membersOnly ? " · Solo socios" : ""))
                    .font(.subheadline.weight(.semibold))
                    .accessibilityIdentifier("\(priceID).fuel")
                if selected {
                    Spacer()
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Color.fuelMint)
                        .accessibilityHidden(true)
                }
            }
            if showDates, let observation, showFreshDates || !observation.isFresh {
                StationPriceDates(observation: observation)
            }
        }
        .font(.caption)
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct StationPriceDates: View {
    let observation: StationPriceObservation

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let date = observation.consultedAt {
                Text("Consultado el \(FuelDisplay.date(date))")
            }
            if let reported = FuelDisplay.reportedDate(observation.station.reportedAt) {
                Text("Reportado por la estación el \(reported)")
            }
        }
        .font(.caption)
        .foregroundStyle(Color.fuelMuted)
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct StationCostSummary: View {
    let trip: StationTrip?
    let preferences: VehiclePreferences
    let currentPriceCents: Double?
    let calculating: Bool
    let status: String
    let editLitres: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let trip {
                Text(FuelDisplay.money(Double(trip.cost.totalInCents) / 100))
                    .font(.title2.bold().monospacedDigit())
                    .accessibilityIdentifier("stops.total")
                Text("Total estimado con desvío")
                Text("≈ \(Int(ceil(trip.duration / 60))) min de desvío frente a la ruta directa")
                    .font(.headline.monospacedDigit())
                    .accessibilityIdentifier("stops.detour")
            } else {
                if let currentPriceCents, !calculating,
                   let cost = FuelCost.calculate(priceCents: currentPriceCents, litres: preferences.litres,
                                                consumption: preferences.consumption, metres: 0) {
                    Text(FuelDisplay.money(cost.fill))
                        .font(.title2.bold().monospacedDigit())
                    Text("Coste de carga · desvío sin calcular")
                }
                if calculating { ProgressView(status) }
                else { Text(status).font(.subheadline).foregroundStyle(Color.fuelMuted) }
            }
            if currentPriceCents != nil {
                Button(action: editLitres) {
                    Label("\(preferences.litres.formatted()) L · Cambiar litros", systemImage: "pencil")
                        .font(.subheadline.weight(.semibold))
                        .frame(minHeight: 44, alignment: .leading)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.fuelMint)
                .accessibilityIdentifier("comparison.edit-litres")
            }
        }
    }
}

private struct FillLitresEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var input: String
    let save: (Double) -> Void

    init(litres: Double, save: @escaping (Double) -> Void) {
        _input = State(initialValue: litres.formatted(.number.grouping(.never)))
        self.save = save
    }

    private var validLitres: Double? {
        guard let litres = Double(input.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".")), (1...200).contains(litres) else { return nil }
        return litres
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Litros", text: $input)
                        .keyboardType(.decimalPad)
                        .accessibilityIdentifier("comparison.litres-input")
                } footer: {
                    Text("Entre 1 y 200 L. Se guardará para tus próximas comparaciones.")
                }
            }
            .fuelFormSurface()
            .navigationTitle("Litros a cargar")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancelar") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Aplicar") {
                        guard let validLitres else { return }
                        save(validLitres)
                        dismiss()
                    }
                    .disabled(validLitres == nil)
                    .accessibilityIdentifier("comparison.apply-litres")
                }
            }
        }
        .tint(Color.fuelMint)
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
    @State private var submittedQuery: String?
    @State private var searchTask: Task<Void, Never>?
    @FocusState private var editing: Bool

    var body: some View {
        NavigationStack {
            List {
                TextField("Dirección, suburbio o lugar", text: $query)
                    .focused($editing)
                    .submitLabel(.search)
                    .onSubmit(search)
                    .accessibilityIdentifier("place.query")
                Button("Buscar", action: search)
                    .frame(minHeight: 44)
                    .disabled(query.trimmingCharacters(in: .whitespacesAndNewlines).count < 3)
                    .accessibilityIdentifier("place.search")
                if submittedQuery == query {
                    if loading { ProgressView("Buscando lugares…") }
                    if !error.isEmpty { Text(error).foregroundStyle(Color.fuelMuted) }
                    ForEach(results) { result in
                        Button {
                            onSelect(result.item)
                            dismiss()
                        } label: {
                            VStack(alignment: .leading) {
                                Text(result.title).foregroundStyle(Color.fuelMint)
                                Text(result.item.placemark.title ?? "").font(.caption).foregroundStyle(Color.fuelMuted)
                            }
                            .frame(minHeight: 44, alignment: .leading)
                        }
                        .listRowBackground(Color.fuelPanel)
                        .accessibilityIdentifier("place.result.\(result.title)")
                    }
                }
            }
            .fuelFormSurface()
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } } }
        }
        .tint(Color.fuelMint)
        .onChange(of: query) { cancelSearch() }
        .onDisappear { cancelSearch() }
    }

    private func cancelSearch() {
        searchTask?.cancel()
        submittedQuery = nil
        results = []
        error = ""
        loading = false
    }

    private func search() {
        let queryText = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard queryText.count >= 3 else { return }
        cancelSearch()
        submittedQuery = query
        editing = false
        loading = true
        searchTask = Task {
            do {
                let found = try await store.searchPlaces(queryText)
                guard !Task.isCancelled else { return }
                results = found
                if found.isEmpty { error = "No encontramos resultados. Prueba una dirección más precisa." }
            } catch {
                guard !Task.isCancelled else { return }
                self.error = "No se pudo buscar. Comprueba tu conexión."
            }
            loading = false
        }
    }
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
