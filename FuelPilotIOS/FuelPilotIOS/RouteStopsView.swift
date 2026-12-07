import MapKit
import SwiftUI

struct RouteStopsView<ActiveTripPanel: View>: View {
    @ObservedObject var store: FuelPilotStore
    var preferencesSaved: Bool
    var editVehicle: () -> Void
    var showDetails: (FuelStation) -> Void
    var editLitres: () -> Void
    @Environment(\.scenePhase) private var scenePhase
    @ViewBuilder var activeTripPanel: () -> ActiveTripPanel
    @State private var previousStationName: String?
    @State private var returnToAlternativeID: String?
    @AccessibilityFocusState private var decisionFocused: Bool
    @State private var camera: MapCameraPosition = .automatic
    private let directStroke = StrokeStyle(lineWidth: 8, lineCap: .round)
    private let stopStroke = StrokeStyle(lineWidth: 3, lineCap: .round, dash: [10, 8])

    private var stopRouteVisible: Bool {
        guard let selected = store.selected else { return false }
        return store.routePriceObservation(for: selected)?.isFresh == true && store.trips[selected.id] != nil
    }

    private var hasRouteContext: Bool {
        store.mode == .route && store.destination != nil && (store.origin != nil || store.activeRouteTrip != nil)
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    activeTripPanel().id("active-fuel-trip")
                    if let error = store.activeTripError {
                        Label(error, systemImage: "exclamationmark.circle").foregroundStyle(Color.fuelCoral)
                    }
                    if preferencesSaved {
                        Label("Preferencias guardadas", systemImage: "checkmark.circle")
                            .foregroundStyle(Color.fuelMint)
                            .accessibilityIdentifier("route.vehicle.saved")
                    }
                    if hasRouteContext {
                        routeContent(proxy)
                    } else {
                        status("Prepara tu ruta", icon: "point.topleft.down.to.point.bottomright.curvepath",
                               detail: "Elige un origen y un destino para comparar paradas antes de salir.")
                    }
                }
                .frame(maxWidth: 620, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity)
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active, store.tab == .route, store.activeFuelTrip != nil {
                    proxy.scrollTo("active-fuel-trip", anchor: .top)
                }
            }
            .onChange(of: store.activeFuelTrip?.id) { _, id in
                if id != nil { proxy.scrollTo("active-fuel-trip", anchor: .top) }
            }
        }
        .onChange(of: store.selected?.name, initial: true) { _, name in
            if hasRouteContext, let name { previousStationName = name }
        }
        .onChange(of: store.destination?.placemark.coordinate.latitude) { previousStationName = nil }
        .onChange(of: store.destination?.placemark.coordinate.longitude) { previousStationName = nil }
        .onChange(of: store.origin?.latitude) { previousStationName = nil }
        .onChange(of: store.origin?.longitude) { previousStationName = nil }
        .onChange(of: store.calculating) { _, calculating in
            if !calculating, store.fresh, store.selected == nil { previousStationName = nil }
        }
        .onChange(of: store.preferences.fuel) { previousStationName = nil }
        .background(Color.fuelCanvas)
        .navigationTitle("Paradas")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if hasRouteContext {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Menu {
                        Picker("Combustible", selection: Binding(get: { store.preferences.fuel }, set: { store.selectFuel($0) })) {
                            ForEach(FuelType.allCases) { Text($0.title).tag($0) }
                        }
                        Button("Ajustar vehículo", systemImage: "car", action: editVehicle)
                            .accessibilityIdentifier("route.vehicle.edit")
                    } label: {
                        Image(systemName: "slider.horizontal.3")
                    }
                    .accessibilityLabel("Opciones de comparación")
                    .accessibilityIdentifier("route.options")
                    Button { store.refresh(forcePriceDownload: true) } label: { Image(systemName: "arrow.clockwise") }
                        .accessibilityLabel("Actualizar precios")
                        .disabled(store.loading)
                }
            }
        }
    }

    private var tripHeader: some View {
        VStack(alignment: .leading, spacing: 5) {
            Label(store.destination?.name ?? "Destino", systemImage: "flag.checkered")
                .font(.title3.bold())
            Text(store.originName)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func routeContent(_ proxy: ScrollViewProxy) -> some View {
        if store.selected == nil && (store.loading || store.calculating) {
            tripHeader
            if let previousStationName { Text("Última selección: \(previousStationName)").font(.headline) }
            ProgressView(store.loading ? "Consultando precios…" : "Buscando paradas en la ruta…")
        } else if let station = store.selected {
            decisionPanel(station).id("stop-decision")
            if let returnToAlternativeID {
                Button("Volver a las alternativas") {
                    proxy.scrollTo(returnToAlternativeID, anchor: .center)
                    self.returnToAlternativeID = nil
                }
                .frame(minHeight: 44)
                .accessibilityIdentifier("stops.return-to-alternatives")
            }
            if store.loading {
                ProgressView(store.userMessage)
            } else if !store.fresh {
                status("Precios sin actualizar", icon: "clock", detail: store.savedPriceMessage)
                Button("Reintentar") { store.refresh(forcePriceDownload: true) }.buttonStyle(.bordered)
            }
            if store.directRoute == nil, !store.loading {
                Label(store.routeMessage, systemImage: "exclamationmark.triangle")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            tripHeader
            if store.directRoute != nil { corridorCoverage }
            comparisonOptions(proxy)
            routeMap(station)
            alternatives(proxy)
        } else if !store.fresh, !store.hasComparisonPrices {
            tripHeader
            status("Sin precios actualizados", icon: "clock", detail: store.userMessage)
            if let previousStationName { Text("Última selección: \(previousStationName)").font(.headline) }
            Button("Reintentar") { store.refresh(forcePriceDownload: true) }.buttonStyle(.bordered).frame(minHeight: 44)
        } else if store.directRoute == nil {
            tripHeader
            status("Ruta no disponible", icon: "exclamationmark.triangle", detail: store.routeMessage)
            Button("Reintentar") { store.refresh(forcePriceDownload: true) }.buttonStyle(.bordered)
        } else {
            tripHeader
            status("Sin estaciones en el corredor", icon: "fuelpump",
                   detail: "Cambia la ruta o el combustible para buscar otras paradas.")
            routeMap(nil)
        }
    }

    @ViewBuilder
    private func comparisonOptions(_ proxy: ScrollViewProxy) -> some View {
        let eligible = store.ranked.compactMap { station in store.trips[station.id].map { (station, $0) } }
        let winners: [(String, FuelStation?)] = [
            ("Menor coste total", eligible.first?.0),
            ("Menor desvío", eligible.min { $0.1.duration < $1.1.duration }?.0),
            ("Menor precio por litro", eligible.min { $0.0.priceCents < $1.0.priceCents }?.0)
        ]
        let stations = winners.compactMap { $0.1 }.reduce(into: [FuelStation]()) { result, station in
            if !result.contains(where: { $0.id == station.id }) { result.append(station) }
        }
        if store.fresh, !store.calculating, !stations.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Entre las paradas evaluadas").font(.headline).accessibilityAddTraits(.isHeader)
                ForEach(stations) { station in
                    if let trip = store.trips[station.id], let date = store.snapshot?.retrievalDate {
                        let categories = winners.filter { $0.1?.id == station.id }.map { $0.0 }
                        Button {
                            returnToAlternativeID = nil
                            store.select(station)
                            proxy.scrollTo("stop-decision", anchor: .top)
                            decisionFocused = true
                        } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(categories.joined(separator: " · ")).font(.caption.bold()).foregroundStyle(Color.fuelMint)
                                Text(station.name).font(.headline)
                                Text("\(FuelDisplay.money(Double(trip.cost.totalInCents) / 100)) estimados · ≈ \(Int(ceil(trip.duration / 60))) min de desvío frente a la ruta directa")
                                    .font(.subheadline.weight(.semibold).monospacedDigit())
                                Text("\(FuelDisplay.centsPerLitre(station.priceCents)) · Consultado el \(FuelDisplay.date(date))")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .fuelCard(padding: 12)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("stops.option.\(station.id)")
                    }
                }
            }
        }
    }

    private func decisionPanel(_ station: FuelStation) -> some View {
        let observation = store.routePriceObservation(for: station)
        let fresh = observation?.isFresh == true
        let trip = fresh ? store.trips[station.id] : nil
        return VStack(alignment: .leading, spacing: 12) {
            if let active = store.activeRouteTrip, active.station.id != station.id {
                Label("Comparando otra parada", systemImage: "arrow.left.arrow.right")
                    .font(.subheadline)
                    .accessibilityIdentifier("stops.comparing")
            }
            StationPriceLabel(station: station, observation: observation, priceID: "stops.price",
                              prominent: true, showDates: false, selected: true)
            Text(station.name)
                .font(.title3.bold())
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits([.isHeader, .isSelected])
                .accessibilityIdentifier("stops.selected")
                .accessibilityFocused($decisionFocused)
            StationCostSummary(trip: trip, preferences: store.preferences,
                               currentPriceCents: fresh ? observation?.station.priceCents : nil,
                               calculating: fresh && store.routeStates[station.id] == .pending,
                               status: fresh ? detourStatus(station) : "Sin precio vigente · total no disponible.",
                               editLitres: editLitres)
            if let trip {
                Text(decisionReason(station, trip: trip))
                    .font(.subheadline.weight(.semibold))
                    .accessibilityIdentifier("stops.reason")
            }
            Text(station.address).font(.subheadline).foregroundStyle(.secondary)
            Button { store.startFuelTrip(at: station) } label: {
                Label("Abrir en Apple Maps", systemImage: "arrow.up.right")
                    .frame(minHeight: 44)
                    .multilineTextAlignment(.center)
            }
            .buttonStyle(.borderedProminent)
            .tint(Color.fuelMint)
            .foregroundStyle(Color.fuelCanvas)
            .accessibilityHint("Abre indicaciones a esta estación")
            .accessibilityIdentifier("stops.navigate")
            if let observation { StationPriceDates(observation: observation) }
            HStack {
                let saved = store.saved.contains { $0.id == station.id }
                Button {
                    store.toggleSaved(station)
                } label: {
                    Image(systemName: saved ? "heart.fill" : "heart").frame(width: 44, height: 44)
                }
                .accessibilityLabel(saved ? "Quitar de guardadas" : "Guardar estación")
                .accessibilityIdentifier("station.save.\(station.id)")

                Button {
                    showDetails(station)
                } label: {
                    Label("Ver detalles", systemImage: "chart.xyaxis.line").frame(minHeight: 44)
                }
                .accessibilityIdentifier("station.details.\(station.id)")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fuelCard(padding: 18)
        .overlay(alignment: .leading) {
            Capsule().fill(Color.fuelMint).frame(width: 3).padding(.vertical, 18).accessibilityHidden(true)
        }
    }

    private func decisionReason(_ station: FuelStation, trip: StationTrip) -> String {
        if trip.exceedsDetourLimit {
            return "Supera tu límite de \(store.preferences.maxDetour.formatted()) min de desvío."
        }
        if !store.calculating, let reference = store.comparisonReference(for: station),
           let difference = store.comparisonDifferenceCents(for: station, reference: reference),
           let referenceTrip = store.trips[reference.id] {
            let cost = FuelDisplay.comparison(difference: difference, reference: reference.name)
            let delta = trip.duration - referenceTrip.duration
            let minutes = Int(ceil(abs(delta) / 60))
            if minutes == 0 { return "\(cost) · mismo tiempo estimado que \(reference.name)" }
            return "\(cost) · ≈ \(minutes) min \(delta > 0 ? "más" : "menos") que \(reference.name)"
        }
        if !store.calculating, store.ranked.count == 1, store.ranked.first?.id == station.id {
            return "Única opción elegible evaluada."
        }
        return store.calculating ? "Comparación pendiente." : "Sin otra parada elegible para comparar."
    }

    private func detourStatus(_ station: FuelStation) -> String {
        switch store.routeStates[station.id] {
        case .pending: "Calculando el desvío…"
        case .unavailable: "No se pudo calcular el desvío."
        default: "Desvío sin calcular."
        }
    }

    private var corridorCoverage: some View {
        let corridor = store.corridorStations
        let candidates = store.routeCandidates
        let evaluated = candidates.filter {
            let state = store.routeStates[$0.id]
            return state == .available || state == .unavailable || state == .exceedsDetourLimit
        }.count
        let costed = store.fresh ? corridor.filter { store.trips[$0.id] != nil }.count : 0
        return VStack(alignment: .leading, spacing: 4) {
            Text("\(costed) de \(corridor.count) estaciones del corredor con coste vigente")
                .accessibilityIdentifier("stops.corridor.coverage")
            Text("\(candidates.count) preseleccionadas · \(evaluated) evaluaciones completadas")
            if store.calculating { ProgressView("Evaluando paradas…") }
        }
        .font(.footnote)
        .foregroundStyle(Color.fuelMuted)
    }

    private func routeMap(_ selected: FuelStation?) -> some View {
        let committed = store.committedRouteStop
        let otherPins = store.routeCandidates.filter { $0.id != selected?.id && $0.id != committed?.id }.prefix(7)
        return VStack(alignment: .leading, spacing: 8) {
            Map(position: $camera, interactionModes: [.pan, .zoom]) {
                if let base = store.directRoute {
                    MapPolyline(base).stroke(Color.fuelCanvas, lineWidth: 12)
                    MapPolyline(base).stroke(Color.fuelMint, style: directStroke)
                }
                if stopRouteVisible, let selected, let trip = store.trips[selected.id] {
                    ForEach(Array(trip.routes.enumerated()), id: \.offset) { _, leg in
                        MapPolyline(leg).stroke(Color.fuelCanvas, style: StrokeStyle(lineWidth: 5, lineCap: .round, dash: stopStroke.dash))
                        MapPolyline(leg).stroke(Color.fuelCoral, style: stopStroke)
                    }
                }
                if let origin = store.origin {
                    Marker("Origen", systemImage: "location.fill", coordinate: origin).tint(Color.fuelMint)
                }
                if let destination = store.destination {
                    Marker("Destino", systemImage: "flag.checkered", coordinate: destination.placemark.coordinate)
                        .tint(Color.fuelMint)
                }
                ForEach(otherPins) { station in
                    Annotation("", coordinate: station.coordinate) { pin(station, selected: false) }
                }
                if let committed, committed.id != selected?.id {
                    Annotation("", coordinate: committed.coordinate) { pin(committed, selected: false) }
                }
                if let selected {
                    Annotation("", coordinate: selected.coordinate) { pin(selected, selected: true) }
                }
            }
            .frame(height: 240)
            .clipShape(RoundedRectangle(cornerRadius: 18))
            .accessibilityIdentifier("stops.map")
            .onAppear { fitRoute(including: selected) }
            .onChange(of: store.directRoute.map(ObjectIdentifier.init)) { _, _ in fitRoute(including: selected) }
            .onChange(of: selected?.id) { _, _ in fitRoute(including: selected) }
            .onChange(of: selected.flatMap { store.trips[$0.id]?.routes.first }.map(ObjectIdentifier.init)) { _, _ in
                fitRoute(including: selected)
            }

            ViewThatFits(in: .horizontal) {
                HStack { legend }
                VStack(alignment: .leading) { legend }
            }
        }
        .font(.footnote)
    }

    @ViewBuilder private var legend: some View {
        if store.directRoute != nil {
            routeLegendItem("Ruta directa", color: .fuelMint, stroke: directStroke)
        }
        if stopRouteVisible {
            routeLegendItem("Ruta con parada", color: .fuelCoral, stroke: stopStroke)
        }
    }

    private func routeLegendItem(_ title: String, color: Color, stroke: StrokeStyle) -> some View {
        HStack(spacing: 8) {
            Path { path in
                path.move(to: CGPoint(x: 5, y: 6))
                path.addLine(to: CGPoint(x: 43, y: 6))
            }
            .stroke(color, style: stroke)
            .frame(width: 48, height: 12)
            .accessibilityHidden(true)
            Text(title)
        }
    }

    private func fitRoute(including station: FuelStation?) {
        guard let route = store.directRoute else { camera = .automatic; return }
        var bounds = route.boundingMapRect
        if let station {
            for leg in stopRouteVisible ? (store.trips[station.id]?.routes ?? []) : [] {
                bounds = bounds.union(leg.boundingMapRect)
            }
            let point = MKMapPoint(station.coordinate)
            bounds = bounds.union(MKMapRect(x: point.x, y: point.y, width: 1, height: 1))
        }
        camera = .rect(bounds.insetBy(dx: -max(bounds.width * 0.15, 2_000),
                                      dy: -max(bounds.height * 0.15, 2_000)))
    }

    private func pin(_ station: FuelStation, selected: Bool) -> some View {
        let committed = store.committedRouteStop?.id == station.id
        return Button { store.select(station) } label: {
            StationMarker(selected: selected, committed: committed)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("stops.pin.\(station.id)")
        .accessibilityLabel(committed ? "\(station.name), parada del viaje activo" : station.name)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func alternatives(_ proxy: ScrollViewProxy) -> some View {
        let results = store.displayStations
        let retained = store.committedRouteStop.flatMap { station in
            results.contains(where: { $0.id == station.id }) ? nil : station
        }
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(store.directRoute == nil ? "Estaciones cerca del origen" : "Estaciones del corredor").font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                Text("\(store.stations.count)").accessibilityIdentifier("station.list.count")
            }
            if store.fresh, !store.calculating, !store.automaticCandidates.isEmpty {
                let candidates = store.automaticCandidates
                Text("\(candidates.filter { store.trips[$0.id] != nil }.count) de \(candidates.count) preseleccionadas con costo calculado")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("station.list.compared-count")
            }
            ForEach((retained.map { [$0] } ?? []) + results) { station in
                let observation = store.routePriceObservation(for: station)
                let fresh = observation?.isFresh == true
                let isSelected = store.selected?.id == station.id
                Button {
                    store.select(station)
                    returnToAlternativeID = station.id
                    proxy.scrollTo("stop-decision", anchor: .top)
                    decisionFocused = true
                } label: {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(Color.fuelMint)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(station.name).font(.body.weight(.semibold))
                            if store.committedRouteStop?.id == station.id {
                                Label("Parada del viaje activo", systemImage: "flag.fill")
                            }
                            StationPriceLabel(station: station, observation: observation,
                                              priceID: "stops.row.price.\(station.id)", showFreshDates: false)
                            if fresh, let trip = store.trips[station.id] {
                                Text("Total estimado: \(FuelDisplay.money(Double(trip.cost.totalInCents) / 100))")
                                    .font(.subheadline.monospacedDigit())
                                Text("≈ \(Int(ceil(trip.duration / 60))) min frente a la ruta directa")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                Label(trip.exceedsDetourLimit ? "Fuera de tu límite" : "Dentro de tu límite",
                                      systemImage: trip.exceedsDetourLimit ? "exclamationmark.triangle" : "checkmark")
                            } else {
                                Text(fresh ? detourStatus(station) : "Sin precio vigente · total no disponible.")
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .accessibilityIdentifier("stops.row.\(station.id)")
                .id(station.id)
                Divider()
            }
        }
    }

    private func status(_ title: String, icon: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: icon).font(.title2.bold())
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("stops.status")
            Text(detail).font(.body).foregroundStyle(.secondary)
        }
    }
}

private struct StationMarker: View {
    let selected: Bool
    let committed: Bool

    var body: some View {
        Image(systemName: selected ? "checkmark" : committed ? "flag.fill" : "fuelpump.fill")
            .font(.system(size: selected ? 16 : 11, weight: .bold))
            .foregroundStyle(selected ? Color.fuelCanvas : .white)
            .frame(width: selected ? 32 : 22, height: selected ? 32 : 22)
            .background(selected ? Color.fuelMint : Color.fuelCanvas, in: Circle())
            .overlay(Circle().strokeBorder(.white, lineWidth: selected ? 2 : 1))
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
    }
}
