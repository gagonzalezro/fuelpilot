# iOS price alert delivery limits

FuelPilot evaluates saved-station alerts in the app and schedules local notifications. A foreground review runs when the app returns to the foreground, when a rule is saved, and when the driver taps **Revisar precios**. iOS may also grant the registered `BGAppRefreshTask` time to review while the app is suspended.

Background refresh is opportunistic. A simulator or test harness can invoke the refresh handler and verify app logic, but that does not prove iOS will schedule it on time or deliver a notification on a physical iPhone. Physical delivery still depends on notification permission, network access, App Attest, and iOS background scheduling. Independent monitoring while the app is not run requires a server scheduler, persistent subscriptions, and APNs.
