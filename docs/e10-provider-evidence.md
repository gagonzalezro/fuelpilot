# E10 provider code evidence

Checked 16 November 2026. FuelPilot's provider-facing value for E10 is exactly `E10`; no alias to U91 is used.

- The live NSW Government FuelCheck web app accepts `fuelTypeCode=E10` on its own price-trend route: <https://www.fuelcheck.nsw.gov.au/app/FuelPrice/Trend?fuelTypeCode=E10>. This is direct provider-owned evidence of the application code. The route is also indexed by the provider; its response is client-rendered and contains no server-rendered text.
- NSW's current official open-data entry says FuelCheck supports searching by fuel type including E10, and identifies the NSW Department of Customer Service as maintainer: <https://opendata.prod.transport.nsw.gov.au/data/dataset/fuelcheck>.
- API.NSW documents the FuelPriceCheck v1/v2 prices feed and explains the reference-data `fueltypes[].code` field: <https://api.nsw.gov.au/Documentation/GenerateHar/22>.

The older 2016 API technical-spec PDF lists launch ethanol codes E94/E105 rather than today's E10, so it is not used to infer the current code. FuelCheck's live app route establishes the exact current app-facing code. The existing `/api/stations` contract accepts `E10`, and FuelPilot forwards that same string as its `fuel` query and filters provider records where `fueltype === query.fuel`.

No authenticated FuelCheck API request was made during this check; therefore current upstream E10 station availability and price rows are **Not verified** against the real feed. Simulator/API integration evidence in this change uses a controlled fixture only.
