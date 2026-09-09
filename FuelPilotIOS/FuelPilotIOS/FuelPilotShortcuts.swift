import AppIntents

struct FindFuelIntent: AppIntent {
    static let title: LocalizedStringResource = "Buscar combustible barato"
    static let description = IntentDescription("Encuentra la mejor estación de servicio cerca de ti.")
    static var openAppWhenRun: Bool = true

    func perform() async throws -> some IntentResult & ProvidesDialog {
        .result(dialog: "He abierto FuelPilot para buscar la mejor estación cerca de ti.")
    }
}

struct FuelPilotShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: FindFuelIntent(), phrases: [
            "Busca combustible barato en \(.applicationName)",
            "Busca una estación en \(.applicationName)"
        ], shortTitle: "Buscar combustible", systemImageName: "fuelpump")
    }
}
