# Baseline efectivo

Estado inicial, capturado antes de editar para esta corrección:

- HEAD: `1132905b600c6eaca47d02d58ae53161c7db0603` (`main`).
- Xcode: 27.0 (build 27A266a).
- Scheme / app: `FuelPilotIOS` / `com.gustavogonzalez.fuelpilot`.
- Simulador de referencia: iPhone 17 Pro, iOS 26.5, UDID `FCEFB6A6-5911-400E-A6A7-309E3ACD49C6`.
- El workspace ya estaba sucio. Archivos modificados al inicio: `.env.example`, `.gitignore`, `FuelPilotIOS/FuelPilotIOS.xcodeproj/project.pbxproj`, `FuelPilotIOS/FuelPilotIOS.xcodeproj/xcshareddata/xcschemes/FuelPilotIOS.xcscheme`, `FuelPilotIOS/FuelPilotIOS/ContentView.swift`, `FuelPilotIOS/FuelPilotIOS/FuelPilotModels.swift`, `FuelPilotIOS/FuelPilotIOS/Info.plist`, `FuelPilotIOS/README.md`, `Package.swift`, `README.md`, `app.js`, `backend/handler.ts`, `backend/server.ts`, `backend/worker.ts`, `package-lock.json`, `package.json`, `scripts/verify-live.mjs`, `tests/fuelcheck.test.ts`.
- Archivos nuevos al inicio: `.dockerignore`, `.swiftpm/`, `Dockerfile`, `FuelPilotIOS/FuelPilotIOS/AppAttest.entitlements`, `FuelPilotIOS/FuelPilotIOS/AppAttestation.swift`, `backend/app-attest.ts`, `backend/auth.ts`, `docs/ios-station-selection/`, `docs/navigation-provider-evaluation.md`, `tests/app-attest.test.ts`.
- Antes de esta corrección guardé en `/tmp/fuelpilot-local-baseline.diff` el diff inicial de los cuatro archivos con cambios iOS relevantes. No se reinició ni se limpió el workspace.
- Build del baseline efectivo: `xcodebuild ... -derivedDataPath /tmp/fuelpilot-baseline-dd ... build`, resultado `BUILD SUCCEEDED`; log: [baseline-build.log](evidence/baseline-build.log).
- La configuración existente de distribución y App Attest se mantuvo como estaba al inicio. Los cambios previos de otros archivos se dejaron intactos.

El baseline no es solo el commit HEAD: es HEAD más los cambios locales enumerados arriba y los archivos nuevos preexistentes.
