import Combine
import MapKit
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @StateObject private var store = FuelPilotStore.shared
    @StateObject private var priceAlerts = PriceAlertService.shared
    @StateObject private var location = LocationManager()
    @State private var position: MapCameraPosition = .automatic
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
                VStack(alignment: .leading, spacing: 20) {
                    HStack { (Text("fuel") + Text("pilot").foregroundColor(Color.fuelCoral)).font(.system(size: 26, weight: .heavy, design: .rounded)); Spacer(); Button { store.refresh() } label: { Image(systemName: "arrow.clockwise").frame(width: 44, height: 44) }.disabled(store.loading).accessibilityLabel("Actualizar precios") }
                    #if DEBUG
                    Text(store.debugAuditState).font(.system(size: 1)).frame(width: 1, height: 1).opacity(0.01).accessibilityIdentifier("debug.audit-state").accessibilityHidden(false)
                    #endif
                    Text("Tu próxima\nbuena parada.").font(.system(size: 40, weight: .bold, design: .rounded)).tracking(-1.5)
                    HStack { Button { location.start() } label: { Label("Usar GPS", systemImage: "location") }.buttonStyle(.bordered); Button("Buscar zona") { placePurpose = .origin }; if location.authorizationStatus == .denied { Button("Abrir Ajustes") { location.openSettings() } } }
                    Text(location.waiting ? "Obteniendo ubicación…" : store.originName).font(.caption).foregroundStyle(Color.fuelMuted)
                    if let error = location.lastError { Text(error).font(.caption).foregroundStyle(Color.fuelCoral) }
                    Picker("Combustible", selection: Binding(get: { store.preferences.fuel }, set: { store.selectFuel($0) })) { ForEach(FuelType.allCases) { Text($0.title).tag($0).accessibilityIdentifier("fuel.option.\($0.rawValue)") } }.pickerStyle(.segmented).accessibilityIdentifier("fuel.selector")
                    Picker("Búsqueda", selection: $store.mode) { ForEach(SearchMode.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
                    if store.mode == .route { Button { placePurpose = .destination } label: { Label(store.destination?.name ?? "Añadir destino", systemImage: "mappin.and.ellipse") }; Text("Corredor de 2 km a cada lado de la ruta · máximo \(Int(store.preferences.maxDetour)) min de desvío.").font(.caption).foregroundStyle(Color.fuelMuted) }
                    HStack(alignment: .top) { if store.loading { ProgressView() }; Text(store.message).font(.caption).foregroundStyle(Color.fuelMuted) }
                    if store.mode == .route {
                        HStack { if store.calculating { ProgressView() }; Text(store.routeMessage).font(.caption).foregroundStyle(Color.fuelMuted) }
                        if !store.calculating, store.fresh, let station = store.ranked.first { recommendation(station) }
                    } else if let station = store.selected { recommendation(station) }
                    else if !store.loading { ContentUnavailableView("Sin estaciones", systemImage: "fuelpump", description: Text("Prueba otra zona, otro combustible o un radio mayor.")) }
                    map
                    HStack { Text("Compara estaciones").font(.title3.bold()); Spacer(); Text("\(store.stations.count)").foregroundStyle(Color.fuelMuted) }
                    ForEach(store.stations) { station in stationRow(station, cached: false) }
                    sourceNote
                }.padding(20)
            }.background(Color.fuelCanvas).toolbar(.hidden, for: .navigationBar).refreshable { store.refresh() }
        }
    }
    private func recommendation(_ station: FuelStation) -> some View {
        let trip = store.trips[station.id]
        let reference = store.ranked.first
        let referenceTrip = reference.flatMap { store.trips[$0.id] }
        let saving = trip.flatMap { selected in referenceTrip.map { reference in
            (reference.cost.totalInCents - selected.cost.totalInCents) / 100
        } } ?? 0
        return VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 8) { Text(store.ranked.first?.id == station.id && store.fresh ? "MENOR COSTE ENTRE LAS EVALUADAS" : "ESTACIÓN SELECCIONADA").font(.system(size: 9, design: .monospaced)).foregroundStyle(Color.fuelMint); Text(station.name).font(.title3.bold()).accessibilityIdentifier("station.card.name"); Text(station.address).font(.caption).foregroundStyle(Color.fuelMuted).accessibilityIdentifier("station.card.address") }
                Spacer(); saveButton(station)
            }
            HStack(alignment: .bottom) {
                (Text(store.fresh ? station.price : "—").font(.system(size: 40, weight: .semibold, design: .rounded)) + Text("/L").font(.caption)).accessibilityIdentifier("station.card.price")
                Spacer()
                if store.mode != .route || store.ranked.count > 1 { VStack(alignment: .trailing) { Text(referenceTrip != nil && saving < 0 ? "COSTE EXTRA ESTIMADO" : "AHORRO ESTIMADO").font(.system(size: 8, design: .monospaced)); Text(store.fresh && trip != nil && trip?.exceedsDetourLimit == false && referenceTrip != nil ? money(abs(saving)) : "—").font(.title2.bold()).foregroundStyle(Color.fuelMint).accessibilityIdentifier("station.card.saving"); Text("para \(Int(store.preferences.litres)) litros").font(.caption2) }.foregroundStyle(Color.fuelMuted) }
            }
            if store.mode == .route && store.ranked.count == 1 { Text("Única opción válida entre las estaciones evaluadas.").font(.caption) }
            if let trip { Text("\(Int(ceil(trip.duration / 60))) min \(store.mode == .route ? "extra" : "ida y vuelta") · \(String(format: "%.1f", trip.distance / 1000)) km").font(.caption).foregroundStyle(Color.fuelMuted).accessibilityIdentifier("station.card.route-summary") }
            if store.fresh, let trip, !trip.exceedsDetourLimit, let reference {
                let costText = station.id == reference.id ? "Es la recomendada" : saving == 0 ? "Mismo coste que \(reference.name)" : saving > 0 ? "Ahorras \(money(saving)) frente a \(reference.name)" : "Cuesta \(money(-saving)) más que \(reference.name)"
                Text(costText).font(.caption).foregroundStyle(Color.fuelMuted).accessibilityIdentifier("station.card.comparison")
                if let fastest = store.reference, fastest.id != reference.id, fastest.id != station.id, let fastestTrip = store.trips[fastest.id] {
                    let minuteDifference = Int((trip.duration - fastestTrip.duration) / 60)
                    let timeText = minuteDifference > 0 ? "\(minuteDifference) min más" : minuteDifference < 0 ? "\(-minuteDifference) min menos" : "menos de 1 min de diferencia"
                    let fastestSaving = (fastestTrip.cost.totalInCents - trip.cost.totalInCents) / 100
                    let fastestCost = fastestSaving > 0 ? "ahorras \(money(fastestSaving))" : fastestSaving < 0 ? "cuesta \(money(-fastestSaving)) más" : "mismo coste"
                    Text("Frente a la opción más rápida (\(fastest.name)): \(fastestCost) · \(timeText).")
                        .font(.caption2).foregroundStyle(Color.fuelMuted).accessibilityIdentifier("station.card.fast-comparison")
                }
            }
            HStack { if store.routeStates[station.id] == .pending { ProgressView().accessibilityLabel("Calculando ruta") }; Text(store.routeMessage(for: station)).font(.caption2).foregroundStyle(Color.fuelMuted).accessibilityIdentifier("station.route-state"); Spacer(); Button { store.navigate(station) } label: { Label("Navegar", systemImage: "arrow.up.right").font(.subheadline.bold()) }.buttonStyle(.borderedProminent).tint(Color.fuelCoral).foregroundStyle(Color.fuelCanvas).accessibilityIdentifier("station.navigate").accessibilityValue(store.debugLastMapPayload) }
            DisclosureGroup("¿Cómo se compara?") {
                VStack(alignment: .leading, spacing: 10) {
                    if let trip, store.fresh { Text("Carga: \(money(trip.cost.fill)). Combustible del desplazamiento: \(money(trip.cost.travel)). Total: \(money(trip.cost.total))."); Text("Comparación con \(reference?.name ?? "la opción de menor desplazamiento") entre las estaciones evaluadas.") }
                    Text(store.mode == .nearby ? "Supone ida y vuelta al punto de salida." : "Se resta la distancia y el tiempo de la ruta directa al destino.")
                    Text(store.mode == .route ? "Hasta ocho estaciones: cuatro de menor precio y cuatro más cercanas al corredor. No incluye peajes, descuentos ni el valor de tu tiempo." : "Hasta seis opciones: tres más baratas y tres más cercanas. No incluye peajes, descuentos ni el valor de tu tiempo.")
                }.font(.caption).foregroundStyle(Color.fuelMuted).padding(.top, 10)
            }.font(.caption)
        }.padding(20).background(RoundedRectangle(cornerRadius: 22).fill(Color.fuelPanel)).overlay(RoundedRectangle(cornerRadius: 22).stroke(Color.fuelMint.opacity(0.25)))
    }
    private func selectedStationDetail(_ station: FuelStation) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("ESTACIÓN SELECCIONADA").font(.system(size: 9, design: .monospaced)).foregroundStyle(Color.fuelMint)
            Text(station.name).font(.title3.bold()).accessibilityIdentifier("station.selected.name")
            Text(station.address).font(.caption).foregroundStyle(Color.fuelMuted)
            if store.calculating {
                Text("Comparación en curso. Espera a que terminen las rutas evaluadas.").font(.caption).accessibilityIdentifier("station.selected.state")
            } else if let trip = store.trips[station.id], store.fresh, !trip.exceedsDetourLimit {
                Text("\(money(trip.cost.total)) total · \(Int(store.preferences.litres)) L · \(String(format: "%.1f", trip.distance / 1000)) km · \(Int(ceil(trip.duration / 60))) min \(store.mode == .route ? "extra" : "ida y vuelta")")
                    .font(.subheadline).accessibilityIdentifier("station.selected.trip")
                if let recommendation = store.ranked.first, let base = store.trips[recommendation.id] {
                    let diff = base.cost.totalInCents - trip.cost.totalInCents
                    Text(station.id == recommendation.id ? "Es la recomendada" : diff > 0 ? "Ahorras \(money(Double(diff) / 100)) frente a \(recommendation.name)" : diff < 0 ? "Cuesta \(money(Double(-diff) / 100)) más que \(recommendation.name)" : "Mismo coste que \(recommendation.name)")
                        .font(.caption).accessibilityIdentifier("station.selected.comparison")
                } else { Text("Sin recomendación automática para comparar.").font(.caption) }
                if let faster = store.reference, faster.id != station.id, faster.id != store.ranked.first?.id, let fastTrip = store.trips[faster.id] {
                    let difference = trip.cost.totalInCents - fastTrip.cost.totalInCents
                    Text("Frente a la opción más rápida (\(faster.name)): \(difference > 0 ? "cuesta \(money(Double(difference) / 100)) más" : difference < 0 ? "ahorras \(money(Double(-difference) / 100))" : "mismo coste").")
                        .font(.caption2).foregroundStyle(Color.fuelMuted)
                }
            } else { Text(store.routeMessage(for: station)).font(.caption).accessibilityIdentifier("station.selected.state") }
            HStack { if store.routeStates[station.id] == .pending { ProgressView() }; Spacer(); Button("Navegar a esta estación ↗") { store.navigate(station) }.accessibilityIdentifier("station.selected.navigate") }
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading).background(Color.fuelPanel).clipShape(RoundedRectangle(cornerRadius: 18))
    }
    private var map: some View {
        Map(position: $position) {
            if let origin = store.origin { Annotation(store.originName, coordinate: origin) { Image(systemName: "location.circle.fill").foregroundStyle(.blue).font(.title) } }
            if let destination = store.destination { Marker(destination.name ?? "Destino", coordinate: destination.placemark.coordinate).tint(Color.fuelCoral) }
            ForEach(store.stations) { station in Annotation(station.name, coordinate: station.coordinate) { Button { store.select(station) } label: { Text(store.fresh ? station.price : "—").font(.system(size: 11, weight: .bold, design: .monospaced)).foregroundStyle(Color.fuelCanvas).padding(8).background(store.selected?.id == station.id ? Color.fuelMint : Color.white).clipShape(RoundedRectangle(cornerRadius: 9)) }.accessibilityLabel("Seleccionar \(station.name)").accessibilityIdentifier("station.pin.\(station.id)").accessibilityValue(store.fresh ? station.price : "—").accessibilityAddTraits(store.selected?.id == station.id ? .isSelected : []) } }
            if let id = store.selected?.id, let trip = store.trips[id] { ForEach(Array(trip.routes.enumerated()), id: \.offset) { _, route in MapPolyline(route).stroke(Color.fuelCoral, lineWidth: 4) } }
        }.mapControls { MapCompass() }.frame(height: 270).clipShape(RoundedRectangle(cornerRadius: 20)).accessibilityIdentifier("station.map")
    }
    private func stationRow(_ station: FuelStation, cached: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) { VStack(alignment: .leading, spacing: 5) { Text(station.name).font(.subheadline.bold()); Text(station.address).font(.caption2).foregroundStyle(Color.fuelMuted) }; Spacer(); Text(!cached && store.fresh ? station.price : "—").font(.system(.subheadline, design: .monospaced)).accessibilityIdentifier("station.row.price.\(station.id)") }
            let distanceLabel = station.distanceKm.map { distance in
                "\(String(format: "%.1f", distance)) km \(store.mode == .route ? "de la ruta" : "en línea recta") · "
            } ?? ""
            Text(cached ? "Consulta su zona para actualizar el precio" : "\(distanceLabel)\(station.membersOnly ? "Requiere membresía · " : "")último cambio: \(station.reportedAt)").font(.system(size: 10)).foregroundStyle(Color.fuelMuted)
            if !cached, store.tab == .search, store.selectedDetailExpanded, store.selected?.id == station.id { selectedStationDetail(station) }
            HStack { Button(cached ? "Buscar en esta zona" : "Seleccionar") { if cached { applyOrigin(station.coordinate, name: station.name); store.tab = .search } else { store.select(station) } }.font(.caption).accessibilityIdentifier("station.select.\(station.id)").accessibilityValue(store.selected?.id == station.id && !cached ? "Seleccionada" : ""); Spacer(); saveButton(station); Button("Navegar ↗") { store.navigate(station) }.font(.caption).foregroundStyle(Color.fuelCoral).accessibilityIdentifier("station.row.navigate.\(station.id)") }
        }.padding(14).background(Color.fuelPanel).clipShape(RoundedRectangle(cornerRadius: 15)).overlay(RoundedRectangle(cornerRadius: 15).stroke(store.selected?.id == station.id ? Color.fuelMint.opacity(0.5) : Color.clear))
    }
    private func saveButton(_ station: FuelStation) -> some View {
        let saved = store.saved.contains { $0.id == station.id }
        return Button { store.toggleSaved(station) } label: { Image(systemName: saved ? "heart.fill" : "heart").frame(width: 44, height: 44) }.accessibilityLabel(saved ? "Quitar de guardadas" : "Guardar estación")
    }
    private var routePage: some View {
        NavigationStack { ScrollView { VStack(alignment: .leading, spacing: 20) {
            Text("¿A dónde vas?").font(.largeTitle.bold()); Text(store.originName).foregroundStyle(Color.fuelMuted)
            Button { placePurpose = .destination } label: { Label(store.destination?.name ?? "Buscar destino", systemImage: "magnifyingglass") }.buttonStyle(.borderedProminent).foregroundStyle(Color.fuelCanvas)
            Text("Compara el coste de repostar en tu trayecto. Se calcula la ruta directa y el recorrido pasando por cada estación.").font(.subheadline).foregroundStyle(Color.fuelMuted)
            if let destination = store.destination {
                Button("Comparar estaciones en esta ruta") { if store.mode != .route { store.mode = .route } else { store.refresh() }; store.requestRouteComparison(); store.tab = .search }.accessibilityIdentifier("route.compare")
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
                    Button { reopen(route) } label: { VStack(alignment: .leading) { Text(route.destinationName); Text("Desde \(originLabel(route)) · \(route.lastSearchedAt.formatted(date: .abbreviated, time: .shortened))").font(.caption2).foregroundStyle(Color.fuelMuted) } }.accessibilityIdentifier("route.recent.\(route.identityKey)")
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
                VStack(alignment: .leading, spacing: 8) {
                    stationRow(current ?? station, cached: current == nil)
                    ForEach(priceAlerts.rules.filter { $0.station.id == station.id }) { rule in
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("\(rule.fuel): avisar a \(PriceAlertService.priceText(rule.targetTenths)) c/L o menos").font(.caption.bold())
                                if let price = rule.lastPriceTenths, let date = rule.lastPriceAt {
                                    Text("Último precio válido: \(PriceAlertService.priceText(price)) c/L · \(date.formatted(date: .abbreviated, time: .shortened))").font(.caption2).foregroundStyle(Color.fuelMuted)
                                } else { Text("Aún sin precio válido").font(.caption2).foregroundStyle(Color.fuelMuted) }
                            }
                            Spacer()
                            Button("Editar") { beginAlert(station, fuel: rule.fuel, target: PriceAlertService.priceText(rule.targetTenths), editing: true) }.accessibilityIdentifier("price-alert.edit.\(station.id).\(rule.fuel)")
                            Button("Eliminar", role: .destructive) { priceAlerts.remove(stationID: station.id, fuel: rule.fuel) }.accessibilityIdentifier("price-alert.remove.\(station.id).\(rule.fuel)")
                        }.padding(.horizontal, 12)
                    }
                    Button { beginAlert(station, fuel: store.preferences.fuel.rawValue, target: "") } label: { Label("Añadir aviso", systemImage: "bell.badge") }.font(.caption).accessibilityIdentifier("price-alert.add.\(station.id).\(store.preferences.fuel.rawValue)")
                }
            }
        }.padding(20) }.background(Color.fuelCanvas).navigationTitle("Guardadas") }
    }
    private var priceAlertEditor: some View {
        NavigationStack {
            Form {
                if let alertStation { Section("Estación") { Text(alertStation.name); Text(alertStation.address).font(.caption) } }
                Section("Precio objetivo") {
                    Picker("Combustible", selection: $alertFuel) { ForEach(FuelType.allCases) { Text($0.title).tag($0.rawValue) } }.disabled(editingAlert)
                    TextField("Ej. 175,0", text: $alertTarget).keyboardType(.decimalPad).accessibilityIdentifier("price-alert.target")
                    Text("Precio en centavos por litro. Usa coma o punto decimal.").font(.caption)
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
        guard normalized.range(of: #"^[0-9]+(?:\.[0-9])?$"#, options: .regularExpression) != nil else { return nil }
        let parts = normalized.split(separator: ".", omittingEmptySubsequences: false)
        guard let whole = Int(parts[0]) else { return nil }
        let (baseTenths, overflow) = whole.multipliedReportingOverflow(by: 10)
        guard !overflow else { return nil }
        let fraction = parts.count == 2 ? Int(parts[1]) ?? 0 : 0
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
                Section("Tu vehículo") {
                    Stepper("Carga: \(Int(vehicleDraft.litres)) L", value: $vehicleDraft.litres, in: 1...200)
                    Stepper("Consumo: \(String(format: "%.1f", vehicleDraft.consumption)) L/100 km", value: $vehicleDraft.consumption, in: 1...40, step: 0.1)
                    Stepper("Radio: \(Int(vehicleDraft.radius)) km", value: $vehicleDraft.radius, in: 1...50)
                    Stepper("Desvío: hasta \(Int(vehicleDraft.maxDetour)) min", value: $vehicleDraft.maxDetour, in: 1...60)
                    Toggle("Tengo membresía de Costco", isOn: $vehicleDraft.costco)
                    Button("Guardar preferencias") {
                        if store.savePreferences(vehicleDraft) { store.tab = .search }
                    }
                }
                Section("Servicio de precios") {
                    Label("Conexión segura del dispositivo", systemImage: "checkmark.shield")
                    Text(store.message).font(.caption).foregroundStyle(.secondary)
                    Text("FuelPilot valida esta instalación con Apple App Attest. No usa ChatGPT Sites ni pide una cuenta. Las credenciales de FuelCheck se mantienen solo en el servidor.").font(.caption)
                }
                Section("Historial automático") {
                    Text("Se registra cada vez que abres una estación en Apple Maps. No confirma que hayas viajado o cargado combustible.").font(.caption)
                    if let error = store.journalError { Text(error).font(.caption).foregroundStyle(.red) }
                    if store.navigationHistory.isEmpty { Text("Aún no hay navegaciones registradas.").foregroundStyle(.secondary) }
                    else {
                        Button("Exportar \(store.navigationHistory.count) registros en CSV") { exportHistory = true }
                        ForEach(store.navigationHistory.prefix(10)) { entry in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(entry.stationName)
                                Text(entry.recordedAt, style: .date).font(.caption).foregroundStyle(.secondary)
                                if let saving = entry.savingAUD { Text("Diferencia estimada: \(money(saving)) · referencia: \(entry.referenceName ?? "—")").font(.caption) }
                                else { Text("Comparación no disponible al navegar").font(.caption).foregroundStyle(.secondary) }
                            }
                        }
                    }
                }
                Section("Datos y privacidad") {
                    Link("Fuente: FuelCheck NSW/ACT", destination: URL(string: "https://www.fuelcheck.nsw.gov.au/app")!)
                    Text("Preferencias, guardadas e historial de navegaciones quedan en este dispositivo. El historial incluye estación y cálculos disponibles, no rastrea tu ubicación. El servicio recibe tu zona para buscar precios. Apple Maps procesa las rutas.").font(.caption)
                    Text("Confirma el precio en el surtidor y elige tu parada antes de conducir. CarPlay propio requiere aprobación de Apple.").font(.caption)
                }
            }.navigationTitle("Tu vehículo")
        }
    }
    private var sourceNote: some View {
        VStack(spacing: 8) { Link("Fuente: FuelCheck NSW / ACT ↗", destination: URL(string: "https://www.fuelcheck.nsw.gov.au/app")!); if let date = store.snapshot?.retrievalDate { Text("Consultado \(date.formatted(date: .abbreviated, time: .shortened))\(store.fresh ? "" : " · SIN ACTUALIZAR")") }; Text("Elige tu parada antes de conducir.") }.font(.caption2).foregroundStyle(Color.fuelMuted).frame(maxWidth: .infinity).padding(.vertical)
    }
    private func money(_ n: Double) -> String { n.formatted(.currency(code: "AUD")) }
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
