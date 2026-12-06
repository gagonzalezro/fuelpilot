import CarPlay
import Combine
import MapKit
import UIKit

@MainActor
final class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate {
    private var controller: CPInterfaceController?
    private var updates: AnyCancellable?
    private let store = FuelPilotStore.shared
    func templateApplicationScene(_ scene: CPTemplateApplicationScene, didConnect interfaceController: CPInterfaceController) {
        controller = interfaceController
        updates = store.objectWillChange.debounce(for: .milliseconds(500), scheduler: RunLoop.main).sink { [weak self] _ in self?.render() }
        render(); store.refresh()
    }
    func templateApplicationScene(_ scene: CPTemplateApplicationScene, didDisconnectInterfaceController interfaceController: CPInterfaceController) { updates = nil; controller = nil }
    private func render() {
        let candidates = store.ranked.isEmpty ? store.stations.sorted { $0.priceCents < $1.priceCents } : store.ranked
        var items = candidates.prefix(10).map { station in
            let item = CPListItem(text: "\(station.name) · \(store.fresh ? station.price + "/L" : "sin precio actual")", detailText: "\(store.preferences.fuel.title) · \(station.address)")
            item.handler = { [weak self] _, completion in self?.store.navigate(station); completion() }
            return item
        }
        if items.isEmpty { let item = CPListItem(text: "Abre FuelPilot en el iPhone", detailText: store.userMessage); item.isEnabled = false; items = [item] }
        let section = CPListSection(items: items, header: store.fresh ? "FuelCheck · \(store.originName)" : "Sin precios actualizados", sectionIndexTitle: nil)
        controller?.setRootTemplate(CPListTemplate(title: "FuelPilot", sections: [section]), animated: false, completion: nil)
    }
}
