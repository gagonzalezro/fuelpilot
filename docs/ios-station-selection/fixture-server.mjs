// Local-only deterministic station fixture for simulator runs.
// Run: node docs/ios-station-selection/fixture-server.mjs
import { createServer } from 'node:http';

const stations = [
  ['near-1', 'Fixture Near One', -35.2814, 149.1310, 219.9, 0.2],
  ['near-2', 'Fixture Near Two', -35.2798, 149.1322, 220.9, 0.3],
  ['near-3', 'Fixture Near Three', -35.2824, 149.1287, 221.9, 0.3],
  ['cheap-1', 'Fixture Cheap One', -35.2809, 149.3000, 159.9, 15.3],
  ['cheap-2', 'Fixture Cheap Two', -35.1100, 149.1300, 160.9, 19.0],
  ['cheap-3', 'Fixture Cheap Three', -35.4500, 149.1300, 161.9, 18.8],
  ['outside-1', 'Fixture Outside Target', -35.2809, 149.1400, 195.9, 0.9],
  ['outside-2', 'Fixture Outside Eight', -35.3150, 149.1300, 185.9, 3.8],
  ['outside-3', 'Fixture Outside Nine', -35.3300, 149.1300, 205.9, 5.5],
].map(([id, name, latitude, longitude, priceCents, distanceKm]) => ({
  id, name, brand: 'FuelPilot Fixture', address: `Canberra ACT · ${name}`, latitude, longitude,
  priceCents, fuel: 'U91', reportedAt: '2026-11-16T00:00:00.000Z', membersOnly: false, distanceKm,
}));

const e10Prices = [189.9, 190.9, 191.9, 169.9, 170.9, 171.9, 199.9, 189.9, 209.9];
const savingsStations = [
  ['audit-fast', 'Quick Stop', -35.2809, 149.32, 215, 0, 0],
  ['audit-winner', 'Valley Fuel', -35.2809, 149.89, 199, 1000, 120],
  ['audit-lowest', 'Cut Price', -35.2809, 149.70, 190, 27000, 600],
  ['audit-over', 'Long Interchange', -35.2809, 149.45, 150, 1000, 601],
  // Keep the intentionally failing route visible in the corridor, but outside the initial cheapest/nearest eight.
  ['audit-failed', 'Unavailable Stop', -35.2970, 149.52, 160, 0, 0],
  ['audit-off', 'Outside Corridor', -35.3400, 149.60, 110, 0, 0],
  ['audit-members', 'Members Stop', -35.2809, 149.60, 130, 0, 0],
].map(([id, name, latitude, longitude, priceCents, extraMetres, extraSeconds]) => ({
  id, name, latitude, longitude, priceCents, extraMetres, extraSeconds, fuel: 'U91',
  brand: 'Audit Fuel', address: `${name} · Audit`, reportedAt: '2026-12-04T00:00:00Z',
  membersOnly: id === 'audit-members', distanceKm: (longitude - 149.13) * 90,
}));
const largeCorridorStations = Array.from({ length: 10 }, (_, index) => {
  const number = index + 1;
  return {
    id: `audit-extra-${String(number).padStart(2, '0')}`,
    name: `Corridor Stop ${number}`,
    latitude: -35.2809,
    longitude: 149.35 + number * 0.05,
    priceCents: 170 + number,
    extraMetres: 0,
    extraSeconds: 0,
    fuel: 'U91',
    brand: 'Audit Fuel',
    address: `Corridor Stop ${number} · Audit`,
    reportedAt: '2026-12-04T00:00:00Z',
    membersOnly: false,
    distanceKm: (0.22 + number * 0.05) * 90,
  };
});
let savingsAudit = false;
let auditStale = false;
let auditLongName = false;
let largeCorridorAudit = false;
let overlapPins = false;
const overlapPinCoordinate = { latitude: -35.2809, longitude: 149.17 };
const activeStations = () => largeCorridorAudit
  ? [...savingsStations.map(station => station.id === 'audit-failed' ? { ...station, priceCents: 999 } : station), ...largeCorridorStations]
  : savingsAudit ? savingsStations : stations;
const emptyFuelTypes = new Set();
const mismatchedFuelTypes = new Set();
const heldFuelTypes = new Set();
const omittedStationIDs = new Set();
const priceOverrides = new Map();
const pendingFuelRequests = new Map();
const fuelRequests = [];
function snapshotFor(fuel, radiusKm) {
  const source = activeStations();
  const values = fuel === 'E10'
    ? source.map((station, index) => ({ ...station, priceCents: e10Prices[index], fuel: 'E10' }))
    : source.map(station => ({ ...station }));
  const visibleValues = values.filter(station => !omittedStationIDs.has(station.id)).map(station => ({
    ...station,
    ...(auditLongName && station.id === 'audit-winner' ? { name: 'Valley Fuel Service Centre · Kings Highway Eastbound' } : {}),
    ...(overlapPins && ['audit-fast', 'audit-winner'].includes(station.id) ? overlapPinCoordinate : {}),
    priceCents: priceOverrides.get(station.id) ?? station.priceCents,
    ...(radiusKm === undefined ? { distanceKm: undefined } : {}),
  }));
  return {
    stations: emptyFuelTypes.has(fuel) ? [] : visibleValues, fetchedAt: new Date().toISOString(),
    source: 'FuelPilot local fixture', accessMode: 'fixture', stale: savingsAudit && auditStale, warning: null,
    radiusKm, total: emptyFuelTypes.has(fuel) ? 0 : visibleValues.length,
  };
}

const pendingRoutes = new Map();
let nextRouteId = 1;
let gatedStations = new Set();

function readJSON(request) {
  return new Promise((resolve, reject) => {
    let body = '';
    request.on('data', chunk => { body += chunk; });
    request.on('end', () => { try { resolve(body ? JSON.parse(body) : {}); } catch (error) { reject(error); } });
    request.on('error', reject);
  });
}

function sendJSON(response, status, value, headers = {}) {
  response.writeHead(status, { 'content-type': 'application/json', 'cache-control': 'no-store', ...headers }).end(JSON.stringify(value));
}

function stationAt(latitude, longitude) {
  if (overlapPins && Math.abs(latitude - overlapPinCoordinate.latitude) < 0.00001 && Math.abs(longitude - overlapPinCoordinate.longitude) < 0.00001) {
    return activeStations().find(station => station.id === 'audit-winner');
  }
  return activeStations().find(station => Math.abs(station.latitude - latitude) < 0.00001 && Math.abs(station.longitude - longitude) < 0.00001);
}

const server = createServer(async (request, response) => {
  const url = new URL(request.url ?? '/', 'http://127.0.0.1:8765');
  if (request.method === 'POST' && url.pathname === '/__debug/reset') {
    for (const { response: held } of pendingRoutes.values()) held.destroy();
    for (const { response: held } of pendingFuelRequests.values()) held.destroy();
    pendingRoutes.clear();
    pendingFuelRequests.clear();
    gatedStations.clear();
    heldFuelTypes.clear();
    emptyFuelTypes.clear();
    mismatchedFuelTypes.clear();
    omittedStationIDs.clear();
    priceOverrides.clear();
    fuelRequests.length = 0;
    savingsAudit = false;
    auditStale = false;
    auditLongName = false;
    largeCorridorAudit = false;
    overlapPins = false;
    nextRouteId = 1;
    sendJSON(response, 200, { reset: true });
    return;
  }
  if (request.method === 'POST' && url.pathname === '/__debug/savings-audit') {
    const options = await readJSON(request);
    savingsAudit = true;
    auditStale = options.stale === true;
    auditLongName = options.longName === true;
    sendJSON(response, 200, { enabled: true });
    return;
  }
  if (request.method === 'POST' && url.pathname === '/__debug/overlap-pins') {
    const options = await readJSON(request);
    overlapPins = options.enabled === true;
    sendJSON(response, 200, { overlapPins });
    return;
  }
  if (request.method === 'POST' && url.pathname === '/__debug/large-corridor-audit') {
    largeCorridorAudit = true;
    savingsAudit = true;
    sendJSON(response, 200, { enabled: true, visibleCorridorStations: 15, routeCandidates: 8 });
    return;
  }
  if (request.method === 'GET' && url.pathname === '/__debug/pending') {
    sendJSON(response, 200, [...pendingRoutes].map(([id, route]) => ({ id, from: route.from, to: route.to, gatedStationID: route.gatedStationID })));
    return;
  }
  if (request.method === 'GET' && url.pathname === '/__debug/fuel-requests') {
    sendJSON(response, 200, fuelRequests);
    return;
  }
  if (request.method === 'POST' && url.pathname === '/__debug/hold-fuel') {
    const body = await readJSON(request);
    heldFuelTypes.clear();
    for (const fuel of body.fuels ?? []) heldFuelTypes.add(fuel);
    sendJSON(response, 200, { heldFuelTypes: [...heldFuelTypes] });
    return;
  }
  if (request.method === 'POST' && url.pathname === '/__debug/release-fuel') {
    const body = await readJSON(request);
    const held = pendingFuelRequests.get(body.fuel);
    if (!held) { sendJSON(response, 404, { error: 'No held fuel request' }); return; }
    pendingFuelRequests.delete(body.fuel);
    heldFuelTypes.delete(body.fuel);
    sendJSON(held.response, 200, snapshotFor(body.fuel, held.radiusKm));
    sendJSON(response, 200, { released: body.fuel });
    return;
  }
  if (request.method === 'POST' && url.pathname === '/__debug/empty-fuels') {
    const body = await readJSON(request);
    emptyFuelTypes.clear();
    for (const fuel of body.fuels ?? []) emptyFuelTypes.add(fuel);
    sendJSON(response, 200, { emptyFuelTypes: [...emptyFuelTypes] });
    return;
  }
  if (request.method === 'POST' && url.pathname === '/__debug/mismatch-fuels') {
    const body = await readJSON(request);
    mismatchedFuelTypes.clear();
    for (const fuel of body.fuels ?? []) mismatchedFuelTypes.add(fuel);
    sendJSON(response, 200, { mismatchedFuelTypes: [...mismatchedFuelTypes] });
    return;
  }
  if (request.method === 'POST' && url.pathname === '/__debug/snapshot-control') {
    const body = await readJSON(request);
    omittedStationIDs.clear();
    priceOverrides.clear();
    for (const id of body.omitIDs ?? []) omittedStationIDs.add(id);
    for (const [id, priceCents] of Object.entries(body.priceOverrides ?? {})) priceOverrides.set(id, Number(priceCents));
    sendJSON(response, 200, { omittedStationIDs: [...omittedStationIDs], priceOverrides: Object.fromEntries(priceOverrides) });
    return;
  }
  if (request.method === 'POST' && url.pathname === '/__debug/gates') {
    const body = await readJSON(request);
    gatedStations = new Set(body.stationIDs ?? []);
    sendJSON(response, 200, { gatedStationIDs: [...gatedStations] });
    return;
  }
  if (request.method === 'POST' && url.pathname === '/__debug/release') {
    const body = await readJSON(request);
    const held = pendingRoutes.get(body.id);
    if (!held) { sendJSON(response, 404, { error: 'Unknown pending route' }); return; }
    pendingRoutes.delete(body.id);
    console.log(`released ${body.id}: ${body.fail ? 'failure' : 'success'}`);
    const routeHeader = { 'x-route-id': body.id };
    if (body.fail) sendJSON(held.response, 503, { error: 'Controlled fixture route failure' }, routeHeader);
    else sendJSON(held.response, 200, { distance: body.distance ?? 250, expectedTravelTime: body.expectedTravelTime ?? 45, coordinates: held.coordinates }, routeHeader);
    sendJSON(response, 200, { released: body.id });
    return;
  }
  if (request.method === 'GET' && url.pathname === '/__debug/route') {
    const fromCoordinate = { latitude: Number(url.searchParams.get('fromLat')), longitude: Number(url.searchParams.get('fromLon')) };
    const toCoordinate = { latitude: Number(url.searchParams.get('toLat')), longitude: Number(url.searchParams.get('toLon')) };
    const fromStation = stationAt(fromCoordinate.latitude, fromCoordinate.longitude);
    const toStation = stationAt(toCoordinate.latitude, toCoordinate.longitude);
    const gatedStationID = [fromStation?.id, toStation?.id].find(id => id && gatedStations.has(id));
    const midpoint = [(fromCoordinate.latitude + toCoordinate.latitude) / 2, (fromCoordinate.longitude + toCoordinate.longitude) / 2];
    const coordinates = [[fromCoordinate.latitude, fromCoordinate.longitude], midpoint, [toCoordinate.latitude, toCoordinate.longitude]];
    if (gatedStationID) {
      const id = `route-${nextRouteId++}`;
      pendingRoutes.set(id, { response, from: fromStation?.id ?? 'origin', to: toStation?.id ?? 'origin', gatedStationID, coordinates });
      console.log(`held ${id}: ${fromStation?.id ?? 'origin'} -> ${toStation?.id ?? 'origin'}`);
      response.setHeader('x-route-id', id);
      request.on('close', () => { /* Keep the continuation so cancellation can be ignored deliberately. */ });
      return;
    }
    const id = `route-${nextRouteId++}`;
    if (savingsAudit) {
      const headers = { 'x-route-id': id };
      const station = fromStation ?? toStation;
      if (station?.id === 'audit-failed') {
        sendJSON(response, 503, { error: 'Audit route failure' }, headers);
      } else if (station) {
        sendJSON(response, 200, {
          distance: 75000 + (toStation ? station.extraMetres : 0),
          expectedTravelTime: 3600 + (toStation ? station.extraSeconds : 0),
          // The winning stop shares the approach, leaves the corridor and rejoins it.
          coordinates: station.id === 'audit-winner' && toStation
            ? [coordinates[0], [-35.2809, 149.40], [-35.2350, 149.60],
              [-35.2809, 149.78], coordinates.at(-1)]
            : coordinates,
        }, headers);
      } else {
        sendJSON(response, 200, { distance: 150000, expectedTravelTime: 7200,
          coordinates: [[fromCoordinate.latitude, fromCoordinate.longitude], [-35.2809, 149.93], [toCoordinate.latitude, toCoordinate.longitude]],
        }, headers);
      }
      return;
    }
    const distance = Math.max(1, Math.round(Math.abs(toCoordinate.latitude - fromCoordinate.latitude) * 111000 + Math.abs(toCoordinate.longitude - fromCoordinate.longitude) * 90000));
    sendJSON(response, 200, { distance, expectedTravelTime: distance / 13.9, coordinates }, { 'x-route-id': id });
    return;
  }
  if (request.method !== 'GET' || !['/api/stations', '/api/stations/snapshot'].includes(url.pathname)) {
    response.writeHead(404).end('Not found');
    return;
  }
  const fuel = url.searchParams.get('fuel') ?? 'U91';
  const radiusKm = url.pathname.endsWith('/snapshot') ? undefined : Number(url.searchParams.get('radius') ?? 10);
  fuelRequests.push({ fuel, url: url.pathname + url.search, requestedAt: new Date().toISOString() });
  if (heldFuelTypes.has(fuel)) {
    pendingFuelRequests.set(fuel, { response, radiusKm });
    console.log(`held ${fuel} station query`);
    return;
  }
  const snapshot = snapshotFor(fuel, radiusKm);
  if (mismatchedFuelTypes.has(fuel)) {
    snapshot.stations = snapshot.stations.map(station => ({ ...station, fuel: fuel === 'E10' ? 'U91' : 'E10' }));
  }
  sendJSON(response, 200, snapshot);
});

const fixturePort = Number(process.env.FUELPILOT_FIXTURE_PORT ?? 8765);
const fixtureHost = process.env.FUELPILOT_FIXTURE_HOST ?? '127.0.0.1';
server.listen(fixturePort, fixtureHost, () => console.log(`Fixture API listening at http://${fixtureHost}:${fixturePort}`));
