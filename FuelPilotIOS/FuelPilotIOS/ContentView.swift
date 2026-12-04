import Combine
import MapKit
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @StateObject private var store = FuelPilotStore.shared
    @StateObject private var location = LocationManager()
    @State private var position: MapCameraPosition = .region(.init(center: .init(latitude: -35.2809, longitude: 149.13), latitudinalMeters: 20000, longitudinalMeters: 20000))
    @State private var placePurpose: PlacePurpose?
    @State private var waitingForGPS = false
    @State private var vehicleDraft = VehiclePreferences()
    @State private var exportHistory = false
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
        .onAppear { if store.snapshot == nil && !store.loading { store.refresh() } }
        .onChange(of: store.mode) { _, _ in store.refresh() }
        .onChange(of: location.location) { _, value in
            guard waitingForGPS, let value else { return }; waitingForGPS = false
            store.setOrigin(value.coordinate, name: "Ubicación actual · GPS")
            position = .region(.init(center: value.coordinate, latitudinalMeters: 20000, longitudinalMeters: 20000))
        }
        .onChange(of: location.authorizationStatus) { _, status in if status == .denied || status == .restricted { waitingForGPS = false } }
        .onChange(of: location.lastError?.localizedDescription) { _, error in if error != nil { waitingForGPS = false } }
        .onReceive(timer) { _ in store.expireRecommendations() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { store.expireRecommendations() }
        }
        .onChange(of: store.tab) { _, tab in
            if tab == .profile { vehicleDraft = store.preferences }
        }
        .sheet(item: $placePurpose) { purpose in
            PlaceSearchSheet(store: store, title: purpose == .origin ? "Buscar zona" : "Buscar destino") { item in
                if purpose == .origin { store.setOrigin(item.placemark.coordinate, name: item.name ?? "Zona seleccionada"); position = .region(.init(center: item.placemark.coordinate, latitudinalMeters: 20000, longitudinalMeters: 20000)) }
                else { store.destination = item; if store.mode != .route { store.mode = .route } else { store.refresh() }; store.tab = .search }
            }
        }
        .fileExporter(isPresented: $exportHistory, document: JournalCSVDocument(text: NavigationJournal.csv(store.navigationHistory)), contentType: .commaSeparatedText, defaultFilename: "fuelpilot-navegaciones") { _ in }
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
                    HStack { Button { waitingForGPS = location.authorizationStatus != .denied && location.authorizationStatus != .restricted; location.requestPermission(); if let value = location.usableLocation { waitingForGPS = false; store.setOrigin(value.coordinate, name: "Ubicación actual · GPS"); position = .region(.init(center: value.coordinate, latitudinalMeters: 20000, longitudinalMeters: 20000)) } } label: { Label("Usar GPS", systemImage: "location") }.buttonStyle(.bordered); Button("Buscar zona") { placePurpose = .origin } }
                    Text(waitingForGPS ? "Obteniendo ubicación…" : store.originName).font(.caption).foregroundStyle(Color.fuelMuted)
                    if location.authorizationStatus == .denied || location.authorizationStatus == .restricted { Text("Ubicación no autorizada. Actívala en Ajustes o busca una zona.").font(.caption).foregroundStyle(Color.fuelCoral) }
                    if location.lastError != nil { Text("GPS no disponible. Puedes buscar una zona manualmente.").font(.caption).foregroundStyle(Color.fuelCoral) }
                    Picker("Combustible", selection: Binding(get: { store.preferences.fuel }, set: { store.selectFuel($0) })) { ForEach(FuelType.allCases) { Text($0.title).tag($0).accessibilityIdentifier("fuel.option.\($0.rawValue)") } }.pickerStyle(.segmented).accessibilityIdentifier("fuel.selector")
                    Picker("Búsqueda", selection: $store.mode) { ForEach(SearchMode.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
                    if store.mode == .route { Button { placePurpose = .destination } label: { Label(store.destination?.name ?? "Añadir destino", systemImage: "mappin.and.ellipse") }; Text("Estaciones a hasta 50 km de la salida · máximo \(Int(store.preferences.maxDetour)) min de desvío.").font(.caption).foregroundStyle(Color.fuelMuted) }
                    HStack(alignment: .top) { if store.loading { ProgressView() }; Text(store.message).font(.caption).foregroundStyle(Color.fuelMuted) }
                    if let station = store.selected { recommendation(station) }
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
        let reference = store.reference
        let referenceTrip = reference.flatMap { store.trips[$0.id] }
        let saving = (reference.flatMap { store.trips[$0.id]?.cost.total } ?? trip?.cost.total ?? 0) - (trip?.cost.total ?? 0)
        return VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 8) { Text(store.ranked.first?.id == station.id && store.fresh ? "MENOR COSTE ENTRE LAS EVALUADAS" : "ESTACIÓN SELECCIONADA").font(.system(size: 9, design: .monospaced)).foregroundStyle(Color.fuelMint); Text(station.name).font(.title3.bold()).accessibilityIdentifier("station.card.name"); Text(station.address).font(.caption).foregroundStyle(Color.fuelMuted).accessibilityIdentifier("station.card.address") }
                Spacer(); saveButton(station)
            }
            HStack(alignment: .bottom) {
                (Text(store.fresh ? station.price : "—").font(.system(size: 40, weight: .semibold, design: .rounded)) + Text("/L").font(.caption)).accessibilityIdentifier("station.card.price")
                Spacer()
                VStack(alignment: .trailing) { Text(referenceTrip != nil && saving < 0 ? "COSTE EXTRA ESTIMADO" : "AHORRO ESTIMADO").font(.system(size: 8, design: .monospaced)); Text(store.fresh && trip != nil && trip?.exceedsDetourLimit == false && referenceTrip != nil ? money(abs(saving)) : "—").font(.title2.bold()).foregroundStyle(Color.fuelMint).accessibilityIdentifier("station.card.saving"); Text("para \(Int(store.preferences.litres)) litros").font(.caption2) }.foregroundStyle(Color.fuelMuted)
            }
            if let trip { Text("\(Int(ceil(trip.duration / 60))) min \(store.mode == .route ? "extra" : "ida y vuelta") · \(String(format: "%.1f", trip.distance / 1000)) km").font(.caption).foregroundStyle(Color.fuelMuted).accessibilityIdentifier("station.card.route-summary") }
            if store.fresh, let trip, !trip.exceedsDetourLimit, let reference, let referenceTrip {
                let difference = referenceTrip.cost.total - trip.cost.total
                let minuteDifference = Int((trip.duration - referenceTrip.duration) / 60)
                let costText = difference >= 0 ? "Ahorras \(money(difference))" : "Cuesta \(money(-difference)) más"
                let timeText = minuteDifference > 0 ? "\(minuteDifference) min más" : minuteDifference < 0 ? "\(-minuteDifference) min menos" : "menos de 1 min de diferencia"
                Text("\(costText) · \(timeText) frente a \(reference.name), la opción más rápida evaluada.")
                    .font(.caption).foregroundStyle(Color.fuelMuted).accessibilityIdentifier("station.card.comparison")
            }
            HStack { if store.routeStates[station.id] == .pending { ProgressView().accessibilityLabel("Calculando ruta") }; Text(store.routeMessage(for: station)).font(.caption2).foregroundStyle(Color.fuelMuted).accessibilityIdentifier("station.route-state"); Spacer(); Button { store.navigateSelected() } label: { Label("Navegar", systemImage: "arrow.up.right").font(.subheadline.bold()) }.buttonStyle(.borderedProminent).tint(Color.fuelCoral).foregroundStyle(Color.fuelCanvas).accessibilityIdentifier("station.navigate").accessibilityValue(store.debugLastMapPayload) }
            DisclosureGroup("¿Cómo se compara?") {
                VStack(alignment: .leading, spacing: 10) {
                    if let trip, store.fresh { Text("Carga: \(money(trip.cost.fill)). Combustible del desplazamiento: \(money(trip.cost.travel)). Total: \(money(trip.cost.total))."); Text("Comparación con \(reference?.name ?? "la opción de menor desplazamiento") entre las estaciones evaluadas.") }
                    Text(store.mode == .nearby ? "Supone ida y vuelta al punto de salida." : "Se resta la distancia y el tiempo de la ruta directa al destino.")
                    Text("Hasta seis opciones: tres más baratas y tres más cercanas. No incluye peajes, descuentos ni el valor de tu tiempo.")
                }.font(.caption).foregroundStyle(Color.fuelMuted).padding(.top, 10)
            }.font(.caption)
        }.padding(20).background(RoundedRectangle(cornerRadius: 22).fill(Color.fuelPanel)).overlay(RoundedRectangle(cornerRadius: 22).stroke(Color.fuelMint.opacity(0.25)))
    }
    private var map: some View {
        Map(position: $position) {
            UserAnnotation()
            Annotation(store.originName, coordinate: store.origin) { Image(systemName: "location.circle.fill").foregroundStyle(.blue).font(.title) }
            if let destination = store.destination { Marker(destination.name ?? "Destino", coordinate: destination.placemark.coordinate).tint(Color.fuelCoral) }
            ForEach(store.stations) { station in Annotation(station.name, coordinate: station.coordinate) { Button { store.select(station) } label: { Text(store.fresh ? station.price : "—").font(.system(size: 11, weight: .bold, design: .monospaced)).foregroundStyle(Color.fuelCanvas).padding(8).background(store.selected?.id == station.id ? Color.fuelMint : Color.white).clipShape(RoundedRectangle(cornerRadius: 9)) }.accessibilityLabel("Seleccionar \(station.name)").accessibilityIdentifier("station.pin.\(station.id)").accessibilityValue(store.fresh ? station.price : "—").accessibilityAddTraits(store.selected?.id == station.id ? .isSelected : []) } }
            if let id = store.selected?.id, let trip = store.trips[id] { ForEach(Array(trip.routes.enumerated()), id: \.offset) { _, route in MapPolyline(route).stroke(Color.fuelCoral, lineWidth: 4) } }
        }.mapControls { MapCompass(); MapUserLocationButton() }.frame(height: 270).clipShape(RoundedRectangle(cornerRadius: 20)).accessibilityIdentifier("station.map")
    }
    private func stationRow(_ station: FuelStation, cached: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) { VStack(alignment: .leading, spacing: 5) { Text(station.name).font(.subheadline.bold()); Text(station.address).font(.caption2).foregroundStyle(Color.fuelMuted) }; Spacer(); Text(!cached && store.fresh ? station.price : "—").font(.system(.subheadline, design: .monospaced)).accessibilityIdentifier("station.row.price.\(station.id)") }
            Text(cached ? "Consulta su zona para actualizar el precio" : "\(String(format: "%.1f", station.distanceKm)) km en línea recta · \(station.membersOnly ? "Requiere membresía · " : "")último cambio: \(station.reportedAt)").font(.system(size: 10)).foregroundStyle(Color.fuelMuted)
            HStack { Button(cached ? "Buscar en esta zona" : "Seleccionar") { if cached { store.setOrigin(station.coordinate, name: station.name); store.tab = .search } else { store.select(station) } }.font(.caption).accessibilityIdentifier("station.select.\(station.id)").accessibilityValue(store.selected?.id == station.id && !cached ? "Seleccionada" : ""); Spacer(); saveButton(station); Button("Navegar ↗") { store.navigate(station) }.font(.caption).foregroundStyle(Color.fuelCoral).accessibilityIdentifier("station.row.navigate.\(station.id)") }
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
                Button("Comparar estaciones en esta ruta") { if store.mode != .route { store.mode = .route } else { store.refresh() }; store.tab = .search }
                Button("Navegar al destino final") { destination.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeDriving]) }
                Button("Quitar destino", role: .destructive) { store.destination = nil; store.mode = .nearby }
            }
            Text("La navegación a la estación se abre en Apple Maps. Tras repostar, puedes continuar al destino final desde aquí.").font(.caption).foregroundStyle(Color.fuelMuted)
        }.padding(20) }.background(Color.fuelCanvas).navigationTitle("Mi ruta").navigationBarTitleDisplayMode(.inline) }
    }
    private var savedPage: some View {
        NavigationStack { ScrollView { VStack(spacing: 14) { if store.saved.isEmpty { ContentUnavailableView("Tus paradas favoritas", systemImage: "heart", description: Text("Guarda una estación desde la búsqueda.")) }; ForEach(store.saved) { station in let current = store.stations.first { $0.id == station.id }; stationRow(current ?? station, cached: current == nil) } }.padding(20) }.background(Color.fuelCanvas).navigationTitle("Guardadas") }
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
