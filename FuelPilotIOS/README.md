# FuelPilot iOS

SwiftUI para iOS 17+: estaciones/precios oficiales, GPS, búsquedas MapKit, rutas, guardadas y vehículo.

## Compilar en simulador

```sh
xcodebuild -project FuelPilotIOS.xcodeproj -target FuelPilotIOS \
  -sdk iphonesimulator -configuration Debug CODE_SIGNING_ALLOWED=NO build
```

En Vehículo puedes conectar el servicio privado y abrir su inicio de sesión. Sus cookies WebKit se usan exclusivamente con el dominio correspondiente. El inicio de sesión privado en un iPhone físico está pendiente de validación.

Para desarrollo con backend local, configura `http://localhost:4180` en el simulador; desde un iPhone usa la IP LAN del Mac y el mismo puerto. La conexión LAN solo funciona mientras ambos equipos están en la misma red. No sirve para conducir lejos del Mac.

## iPhone

1. Conecta y desbloquea el dispositivo, acepta la confianza y habilita Developer Mode si Xcode lo solicita.
2. Abre el proyecto en Xcode, selecciona tu Team en Signing & Capabilities y tu iPhone como destino. La firma automática ya está habilitada.
3. Ejecuta Run. El bundle ID es `com.gustavogonzalez.fuelpilot`.
4. Conecta el servicio de precios; permite GPS o busca una zona. Selecciona combustible y estación. Verifica el destino en Apple Maps.

No hay identidad de firma válida ni iPhone disponible confirmados durante la revisión inicial. Una compilación de simulador no puede instalarse directamente en un iPhone.

## CarPlay opcional

La compilación normal no solicita un entitlement de CarPlay. Puede entregar la navegación a Apple Maps.

Para la escena propia, obtener aprobación Apple para `com.apple.developer.carplay-fueling` y perfil compatible. Compilar con:

```sh
xcodebuild -project FuelPilotIOS.xcodeproj -target FuelPilotIOS \
  -configuration Debug SDKROOT=iphoneos \
  INFOPLIST_FILE=FuelPilotIOS/Info-CarPlay.plist \
  CODE_SIGN_ENTITLEMENTS=FuelPilotIOS/Entitlements.plist \
  SWIFT_ACTIVE_COMPILATION_CONDITIONS='DEBUG CARPLAY' \
  DEVELOPMENT_TEAM='<TU_TEAM>' build
```

La lista CarPlay usa el mismo store real. No contiene fixtures. La aprobación del entitlement, la firma y el comportamiento en el coche todavía requieren validación externa.
