import Combine
import MapKit
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @StateObject private var store = FuelPilotStore.shared
    @StateObject private var priceAlerts = PriceAlertService.shared
    @StateObject private var location = LocationManager()
    @State private var position: MapCameraPosition = .automatic
    @State private var mapCameraRevision = 0
    @State private var placePurpose: PlacePurpose?
    @State private var didStartLocation = false
    @State private var vehicleDraft = VehiclePreferences()
    @State private var exportHistory = false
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
        .background(Color.fuelCanvas.ignoresSafeArea())
        .tint(Color.fuelMint)
        .onAppear { if !didStartLocation { didStartLocation = true; location.start() } }
        .onChange(of: store.mode) { _, _ in store.refresh() }
        .onChange(of: location.location) { _, value in
            guard let value else { return }
            applyOrigin(value.coordinate, name: location.approximate ? "Ubicación aproximada · GPS" : "Ubicación actual · GPS", gpsTimestamp: value.timestamp)
        }
        .onChange(of: location.authorizationStatus) { _, status in
            if status != .authorizedWhenInUse && status != .authorizedAlways { if store.originIsGPS { store.invalidateGPSOrigin(); position = .automatic } }
        }
        .onReceive(timer) { _ in store.expireRecommendations() }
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
            } else if phase == .background { location.cancel() }
        }
        .onChange(of: store.tab) { _, tab in
            if tab == .profile { vehicleDraft = store.preferences }
        }
        .sheet(item: $placePurpose) { purpose in
            PlaceSearchSheet(store: store, title: purpose == .origin ? "Buscar zona" : "Buscar destino") { item in
                if purpose == .origin { applyOrigin(item.placemark.coordinate, name: item.name ?? "Zona seleccionada") }
                else { store.destination = item; if store.mode != .route { store.mode = .route } else { store.refresh() }; store.destinationChosenByUser(); store.tab = .search }
            }
        }
        .fileExporter(isPresented: $exportHistory, document: JournalCSVDocument(text: NavigationJournal.csv(store.navigationHistory)), contentType: .commaSeparatedText, defaultFilename: "fuelpilot-navegaciones") { _ in }
        .sheet(isPresented: Binding(get: { alertStation != nil }, set: { if !$0 { alertStation = nil } })) { priceAlertEditor }
    }
    private func applyOrigin(_ coordinate: CLLocationCoordinate2D, name: String, gpsTimestamp: Date? = nil) {
        if gpsTimestamp == nil { location.cancel() }
        store.setOrigin(coordinate, name: name, gpsTimestamp: gpsTimestamp)
        position = .region(.init(center: coordinate, latitudinalMeters: 20000, longitudinalMeters: 20000))
    }
    private var search: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 11) {
                    HStack { (Text("fuel") + Text("pilot").foregroundColor(Color.fuelCoral)).font(.system(size: 26, weight: .heavy, design: .rounded)); Spacer(); Button { store.refresh() } label: { Image(systemName: "arrow.clockwise").frame(width: 44, height: 44) }.disabled(store.loading).accessibilityLabel("Actualizar precios") }
                    #if DEBUG
                    Text(store.debugAuditState).font(.system(size: 1)).frame(width: 1, height: 1).opacity(0.01).accessibilityIdentifier("debug.audit-state").accessibilityHidden(false)
                    #endif
                    HStack { Button { location.start() } label: { Label("Usar GPS", systemImage: "location") }.buttonStyle(.bordered); Button("Buscar zona") { placePurpose = .origin }; if location.authorizationStatus == .denied { Button("Abrir Ajustes") { location.openSettings() } } }
                    Text(location.waiting ? "Obteniendo ubicación…" : store.originName).font(.caption).foregroundStyle(Color.fuelMuted)
                    if let error = location.lastError { Text(error).font(.caption).foregroundStyle(Color.fuelCoral) }
                    Picker("Combustible", selection: Binding(get: { store.preferences.fuel }, set: { store.selectFuel($0) })) { ForEach(FuelType.allCases) { Text($0.title).tag($0).accessibilityIdentifier("fuel.option.\($0.rawValue)") } }.pickerStyle(.segmented).accessibilityIdentifier("fuel.selector")
                    Picker("Búsqueda", selection: $store.mode) { ForEach(SearchMode.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
                    if store.mode == .route { Button { placePurpose = .destination } label: { Label(store.destination?.name ?? "Añadir destino", systemImage: "mappin.and.ellipse") } }
                    if !store.fresh || store.loading {
                        HStack(alignment: .top) { if store.loading { ProgressView() }; Text(store.userMessage).font(.caption).foregroundStyle(Color.fuelMuted) }
                    }
                    if store.mode == .route && store.calculating {
                        ProgressView("Buscando paradas en tu ruta…")
                    }
                    if !store.calculating, store.fresh, let station = store.ranked.first { recommendation(station) }
                    else if store.mode == .route && store.destination == nil {
                        Text("Añade un destino para comparar paradas.").font(.caption).foregroundStyle(Color.fuelMuted)
                    }
                    else if !store.loading && !store.calculating && store.fresh {
                        if store.stations.isEmpty {
                            ContentUnavailableView("Sin estaciones", systemImage: "fuelpump", description: Text("Prueba otra zona u otro combustible."))
                        } else {
                            ContentUnavailableView("Sin rutas disponibles", systemImage: "fuelpump", description: Text("Prueba otra zona, otro combustible o un radio mayor."))
                        }
                    }
                    map
                    HStack {
                        Text(store.mode == .route ? "Estaciones en el corredor" : "Estaciones cercanas").font(.title3.bold())
                        Spacer()
                        if store.mode == .route && store.stations.isEmpty && (store.loading || store.calculating) {
                            Text("Calculando…").foregroundStyle(Color.fuelMuted)
                        } else {
                            Text("\(store.stations.count)").foregroundStyle(Color.fuelMuted).accessibilityIdentifier("station.list.count")
                        }
                    }
                    if store.mode == .route, store.fresh, !store.calculating, !store.automaticCandidates.isEmpty {
                        let candidates = store.automaticCandidates
                        Text("\(candidates.filter { store.trips[$0.id] != nil }.count) de \(candidates.count) preseleccionadas con costo calculado")
                            .font(.caption).foregroundStyle(Color.fuelMuted)
                            .accessibilityIdentifier("station.list.compared-count")
                    }
                    ForEach(store.displayStations) { station in stationRow(station, cached: false) }
                    sourceNote
                }.padding(20)
            }.background(Color.fuelCanvas).toolbar(.hidden, for: .navigationBar).refreshable { store.refresh() }
        }
    }
    private func recommendation(_ station: FuelStation) -> some View {
        let trip = store.trips[station.id]
        let reference = store.comparisonReference(for: station)
        let savingCents = reference.flatMap { store.comparisonDifferenceCents(for: station, reference: $0) }
        return VStack(alignment: .leading, spacing: 11) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 8) { Text(store.ranked.first?.id == station.id && store.fresh ? "MENOR COSTO ENTRE LAS EVALUADAS" : "ESTACIÓN SELECCIONADA").font(.system(size: 9, design: .monospaced)).foregroundStyle(Color.fuelMint); Text(station.name).font(.title3.bold()).accessibilityIdentifier("station.card.name"); Text(station.address).font(.caption).foregroundStyle(Color.fuelMuted).accessibilityIdentifier("station.card.address") }
                Spacer(); saveButton(station)
            }
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 3) {
                    let fillOnlyEstimate = FuelCost.calculate(priceCents: station.priceCents, litres: store.preferences.litres, consumption: store.preferences.consumption, metres: 0)?.fill
                    let estimatedTotal = trip.map { Double($0.cost.totalInCents) / 100 } ?? fillOnlyEstimate
                    Text(store.fresh ? (estimatedTotal.map(money) ?? "—") : "—")
                        .font(.system(size: 34, weight: .semibold, design: .rounded)).accessibilityIdentifier("station.card.total")
                    Text(trip.map { $0.exceedsDetourLimit ? "TOTAL ESTIMADO · FUERA DEL LÍMITE" : "TOTAL ESTIMADO · \(Int(store.preferences.litres)) L" } ?? "CARGA ESTIMADA · RUTA NO CALCULADA")
                        .font(.system(size: 8, design: .monospaced)).foregroundStyle(Color.fuelMuted)
                    Text(store.fresh ? "\(station.price) por litro" : "Precio no actualizado")
                        .font(.caption2).foregroundStyle(Color.fuelMuted).accessibilityIdentifier("station.card.price")
                }
                Spacer()
            }
            if store.mode == .route && store.ranked.count == 1 { Text("Única opción válida entre las estaciones evaluadas.").font(.caption) }
            if let trip { Text("\(Int(ceil(trip.duration / 60))) min \(store.mode == .route ? "extra" : "ida y vuelta") · \(String(format: "%.1f", trip.distance / 1000)) km").font(.caption).foregroundStyle(Color.fuelMuted).accessibilityIdentifier("station.card.route-summary") }
            if store.fresh, let trip, !trip.exceedsDetourLimit, let reference, let savingCents {
                let saving = Double(savingCents) / 100
                let costText = saving == 0 ? "Mismo costo que \(reference.name)" : saving > 0 ? "Ahorras \(money(saving)) frente a \(reference.name)" : "Cuesta \(money(-saving)) más que \(reference.name)"
                Text(costText).font(.caption).foregroundStyle(Color.fuelMuted).accessibilityIdentifier("station.card.saving")
            }
            HStack { Spacer(); Button { store.navigate(station) } label: { Label("Navegar", systemImage: "arrow.up.right").font(.subheadline.bold()) }.buttonStyle(.borderedProminent).tint(Color.fuelCoral).foregroundStyle(Color.fuelCanvas).accessibilityIdentifier("station.navigate").accessibilityValue(store.debugLastMapPayload) }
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
                    } else if reference != nil { Text("La comparación estará lista cuando termine el cálculo.") }
                    else { Text("No hay otra estación elegible para comparar.") }
                    Text(store.mode == .nearby ? "Supone ida y vuelta al punto de salida." : "Se resta la distancia y el tiempo de la ruta directa al destino.")
                    Text(store.mode == .route ? "Hasta ocho estaciones: cuatro de menor precio y cuatro más cercanas al corredor. No incluye peajes, descuentos ni el valor de tu tiempo." : "Hasta seis opciones: tres más baratas y tres más cercanas. No incluye peajes, descuentos ni el valor de tu tiempo.")
                }.font(.caption).foregroundStyle(Color.fuelMuted).padding(.top, 10)
            }.font(.caption)
        }.padding(20).background(RoundedRectangle(cornerRadius: 22).fill(Color.fuelPanel)).overlay(RoundedRectangle(cornerRadius: 22).stroke(Color.fuelMint.opacity(0.25)))
    }
    private var map: some View {
        MapReader { proxy in
            let _ = mapCameraRevision
            ZStack(alignment: .topLeading) {
                Map(position: $position) {
                    if let origin = store.origin { Annotation(store.originName, coordinate: origin) { Image(systemName: "location.circle.fill").foregroundStyle(.blue).font(.title) } }
                    if let destination = store.destination { Marker(destination.name ?? "Destino", coordinate: destination.placemark.coordinate).tint(Color.fuelCoral) }
                    ForEach(store.stations.filter { $0.id != store.ranked.first?.id }) { station in
                        Annotation(station.name, coordinate: station.coordinate) {
                            Button { store.select(station) } label: {
                                Text(store.fresh ? station.price : "—").font(.system(size: 11, weight: .bold, design: .monospaced))
                                    .foregroundStyle(Color.fuelCanvas).padding(8)
                                    .background(store.selected?.id == station.id ? Color.fuelMint : Color.white)
                                    .clipShape(RoundedRectangle(cornerRadius: 9))
                            }
                            .accessibilityLabel("Seleccionar \(station.name)")
                            .accessibilityIdentifier("station.pin.\(station.id)")
                            .accessibilityValue(store.fresh ? station.price : "—")
                            .accessibilityAddTraits(store.selected?.id == station.id ? .isSelected : [])
                        }
                    }
                    if let recommended = store.ranked.first,
                       proxy.convert(recommended.coordinate, to: .named("fuelpilot-map-space")) == nil {
                        Annotation(recommended.name, coordinate: recommended.coordinate) {
                            recommendedPin(recommended)
                        }
                    }
                    if let id = store.selected?.id, let trip = store.trips[id] { ForEach(Array(trip.routes.enumerated()), id: \.offset) { _, route in MapPolyline(route).stroke(Color.fuelCoral, lineWidth: 4) } }
                }
                .mapControls { MapCompass() }
                .accessibilityIdentifier("station.map")
                .onMapCameraChange(frequency: .continuous) { _ in mapCameraRevision &+= 1 }
                if let recommended = store.ranked.first,
                   let point = proxy.convert(recommended.coordinate, to: .named("fuelpilot-map-space")) {
                    recommendedPin(recommended)
                        .position(point).zIndex(10)
                }
            }
            .coordinateSpace(name: "fuelpilot-map-space")
            .frame(height: 270)
            .clipShape(RoundedRectangle(cornerRadius: 20))
        }
    }
    private func recommendedPin(_ station: FuelStation) -> some View {
        Button { store.select(station) } label: {
            Text(store.fresh ? station.price : "—").font(.system(size: 11, weight: .heavy, design: .monospaced))
                .foregroundStyle(Color.fuelCanvas).padding(10).background(Color.fuelCoral)
                .clipShape(RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.white, lineWidth: 2))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Estación recomendada: \(station.name)")
        .accessibilityIdentifier("station.pin.\(station.id)")
        .accessibilityValue(store.fresh ? station.price : "—")
        .accessibilityAddTraits(store.selected?.id == station.id ? .isSelected : [])
    }
    private func stationRow(_ station: FuelStation, cached: Bool, inSaved: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) { VStack(alignment: .leading, spacing: 5) { Text(station.name).font(.subheadline.bold()).accessibilityIdentifier("station.row.name.\(station.id)"); Text(station.address).font(.caption2).foregroundStyle(Color.fuelMuted).accessibilityIdentifier("station.row.address.\(station.id)") }; Spacer(); Text(!cached && store.fresh ? station.price : "—").font(.system(.subheadline, design: .monospaced)).accessibilityIdentifier("station.row.price.\(station.id)") }
            let distanceLabel = station.distanceKm.map { distance in
                "\(String(format: "%.1f", distance)) km \(store.mode == .route ? "de la ruta" : "en línea recta") · "
            } ?? ""
            let reported = FuelDisplay.reportedDate(station.reportedAt)
            Text(cached ? "Consulta su zona para actualizar el precio" : "\(distanceLabel)\(station.membersOnly ? "Requiere membresía · " : "")último cambio: \(reported ?? "fecha no disponible")")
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
                            let amount = money(Double(abs(difference)) / 100)
                            Text(difference > 0 ? "Ahorras \(amount) frente a \(reference.name)" : difference < 0 ? "Cuesta \(amount) más que \(reference.name)" : "Mismo costo que \(reference.name)")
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
                    if cached { applyOrigin(station.coordinate, name: station.name); store.tab = .search }
                    else { store.select(station) }
                }
                .font(.caption)
                .accessibilityIdentifier("station.select.\(station.id)")
                .accessibilityAddTraits(selected ? .isSelected : [])
                Spacer()
                saveButton(station)
                if inSaved || store.calculating || store.ranked.first?.id != station.id {
                    Button("Navegar ↗") { store.navigate(station) }
                        .font(.caption).foregroundStyle(Color.fuelCoral)
                        .accessibilityIdentifier("station.row.navigate.\(station.id)")
                        .accessibilityValue(store.debugLastMapPayload)
                }
            }
            if inSaved {
                Divider()
                stationAlerts(station)
            }
        }.padding(14).background(Color.fuelPanel).clipShape(RoundedRectangle(cornerRadius: 15)).overlay(RoundedRectangle(cornerRadius: 15).stroke(store.selected?.id == station.id ? Color.fuelMint.opacity(0.5) : Color.clear))
    }
    private func saveButton(_ station: FuelStation) -> some View {
        let saved = store.saved.contains { $0.id == station.id }
        return Button { store.toggleSaved(station) } label: { Image(systemName: saved ? "heart.fill" : "heart").frame(width: 44, height: 44) }.accessibilityLabel(saved ? "Quitar de guardadas" : "Guardar estación").accessibilityIdentifier("station.save.\(station.id)")
    }
    private var routePage: some View {
        NavigationStack { ScrollView { VStack(alignment: .leading, spacing: 20) {
            Text("¿A dónde vas?").font(.largeTitle.bold()); Text(store.originName).foregroundStyle(Color.fuelMuted)
            Button { placePurpose = .destination } label: { Label(store.destination?.name ?? "Buscar destino", systemImage: "magnifyingglass") }.buttonStyle(.bordered)
            Text("Compara el costo de repostar en tu trayecto. Se calcula la ruta directa y el recorrido pasando por cada estación.").font(.subheadline).foregroundStyle(Color.fuelMuted)
            if let destination = store.destination {
                Button {
                    if store.mode != .route { store.mode = .route } else { store.refresh() }
                    store.requestRouteComparison()
                    store.tab = .search
                } label: {
                    Label("Comparar", systemImage: "arrow.triangle.branch")
                        .bold().frame(maxWidth: .infinity, minHeight: 30)
                }
                .buttonStyle(.borderedProminent)
                .foregroundStyle(Color.fuelCanvas)
                .accessibilityIdentifier("route.compare")
                Button(store.currentRouteIsFavorite ? "Ruta guardada ✓" : "Guardar ruta") { store.saveCurrentRoute() }.accessibilityIdentifier("route.save")
                if let message = store.routeLibraryMessage { Text(message).font(.caption).foregroundStyle(Color.fuelMint).accessibilityIdentifier("route.library.confirmation") }
                Button("Navegar al destino final") { destination.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeDriving]) }
                Button("Quitar destino", role: .destructive) { store.clearDestination() }
            }
            routeLibrarySection
            Text("La navegación a la estación se abre en Apple Maps. Tras repostar, puedes continuar al destino final desde aquí.").font(.caption).foregroundStyle(Color.fuelMuted)
        }.padding(20) }.background(Color.fuelCanvas).navigationTitle("Mi ruta").navigationBarTitleDisplayMode(.inline) }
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
        if needsGPS { location.start() }
        else if let origin = store.origin { position = .region(.init(center: origin, latitudinalMeters: 20000, longitudinalMeters: 20000)) }
        store.tab = .search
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
                Text("\(FuelType(rawValue: rule.fuel)?.title ?? rule.fuel) · Avisar a \(FuelDisplay.litrePrice(Double(rule.targetTenths) / 1000)) o menos")
                    .font(.caption.bold())
                if let price = rule.lastPriceTenths, let date = rule.lastPriceAt {
                    Text("Último precio válido: \(FuelDisplay.litrePrice(Double(price) / 1000)) · \(FuelDisplay.date(date))")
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
                    Text("Precio en dólares australianos por litro. Usa hasta tres decimales.").font(.caption)
                    if let station = alertStation, !editingAlert, priceAlerts.rule(stationID: station.id, fuel: alertFuel) != nil { Text("Ya existe un aviso para este combustible. Elige otro o edita el aviso guardado.").font(.caption).foregroundStyle(.orange) }
                }
            }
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
    private var profile: some View {
        NavigationStack {
            Form {
                Section("Preferencias") {
                    Stepper("Carga: \(Int(vehicleDraft.litres)) L", value: $vehicleDraft.litres, in: 1...200)
                    Stepper("Consumo: \(String(format: "%.1f", vehicleDraft.consumption)) L/100 km", value: $vehicleDraft.consumption, in: 1...40, step: 0.1)
                    Stepper("Radio: \(Int(vehicleDraft.radius)) km", value: $vehicleDraft.radius, in: 1...50)
                    Stepper("Desvío: hasta \(Int(vehicleDraft.maxDetour)) min", value: $vehicleDraft.maxDetour, in: 1...60)
                    Toggle("Tengo membresía de Costco", isOn: $vehicleDraft.costco)
                    Button("Guardar preferencias") {
                        if store.savePreferences(vehicleDraft) { store.tab = .search }
                    }
                }.listRowBackground(Color.fuelPanel)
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
            .scrollContentBackground(.hidden)
            .background(Color.fuelCanvas)
            .navigationTitle("Tu vehículo")
        }
    }
    private var sourceNote: some View {
        VStack(spacing: 8) { Link("Fuente: FuelCheck NSW / ACT ↗", destination: URL(string: "https://www.fuelcheck.nsw.gov.au/app")!); if let date = store.snapshot?.retrievalDate { Text("Consultado \(FuelDisplay.date(date))\(store.fresh ? "" : " · SIN ACTUALIZAR")") }; Text("Elige tu parada antes de conducir.") }.font(.caption2).foregroundStyle(Color.fuelMuted).frame(maxWidth: .infinity).padding(.vertical)
    }
    private func money(_ n: Double) -> String { n.formatted(.currency(code: "AUD").locale(Locale(identifier: "en_AU"))) }
}
private struct JournalCSVDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.commaSeparatedText] }
    let text: String
    init(text: String) { self.text = text }
    init(configuration: ReadConfiguration) throws { text = String(decoding: configuration.file.regularFileContents ?? Data(), as: UTF8.self) }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: Data(text.utf8)) }
}
private enum PlacePurpose: String, Identifiable { case origin, destination; var id: String { rawValue } }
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
        NavigationStack { List { TextField("Dirección, suburbio o lugar", text: $query).submitLabel(.search).onSubmit(search); Button("Buscar", action: search).disabled(query.trimmingCharacters(in: .whitespaces).count < 3 || loading); if loading { ProgressView() }; if !error.isEmpty { Text(error).foregroundStyle(.secondary) }; ForEach(results) { result in Button { onSelect(result.item); dismiss() } label: { VStack(alignment: .leading) { Text(result.title); Text(result.item.placemark.title ?? "").font(.caption).foregroundStyle(.secondary) } } } }.navigationTitle(title).toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } } } }
    }
    private func search() { guard query.trimmingCharacters(in: .whitespaces).count >= 3, !loading else { return }; loading = true; results = []; error = ""; Task { do { results = try await store.searchPlaces(query); if results.isEmpty { error = "No encontramos resultados. Prueba una dirección más precisa." } } catch { self.error = "No se pudo buscar. Comprueba tu conexión." }; loading = false } }
}
extension Color {
    static let fuelCanvas = Color(red: 0.063, green: 0.09, blue: 0.098)
    static let fuelPanel = Color(red: 0.09, green: 0.129, blue: 0.141)
    static let fuelMint = Color(red: 0.72, green: 0.95, blue: 0.61)
    static let fuelCoral = Color(red: 1, green: 0.475, blue: 0.365)
    static let fuelMuted = Color(red: 0.65, green: 0.71, blue: 0.68)
}
