import assert from 'node:assert/strict';
import test from 'node:test';
import { createAPI } from '../backend/handler.ts';
import { localDevelopmentAuthorization } from '../backend/auth.ts';

test('route price feed stays authenticated, shares upstream data, and includes stations beyond local scope', async t => {
  const stations = Array.from({ length: 121 }, (_, index) => ({
    code: index + 1,
    name: index === 120 ? 'Summit Members Only' : `Road Stop ${index + 1}`,
    address: 'Test address',
    location: { latitude: -35.28, longitude: index === 120 ? 150.8 : 149.13 },
  }));
  const prices = stations.flatMap(({ code }) => [
    { stationcode: code, fueltype: 'P95', price: 211, lastupdated: '2026-12-04 12:00:00' },
    { stationcode: code, fueltype: 'U91', price: 175 + code / 10, lastupdated: '2026-12-04 12:00:00' },
  ]);
  const upstream: string[] = [];
  t.mock.method(globalThis, 'fetch', async (input: RequestInfo | URL) => {
    const address = String(input);
    upstream.push(address);
    return address.includes('/oauth/')
      ? Response.json({ access_token: 'audit-token', expires_in: 3600 })
      : Response.json({ stations, prices });
  });

  const env = { FUELCHECK_API_KEY: 'audit-key', FUELCHECK_API_SECRET: 'audit-secret' };
  const token = 'audit-fixture-token-in-module-only';
  const api = createAPI(env, localDevelopmentAuthorization(token));
  const request = (path: string, authorize = true) => new Request(`http://localhost${path}`, {
    headers: {
      'x-fuelpilot-client-ip': '192.168.10.2',
      ...(authorize ? { 'x-fuelpilot-development-token': token } : {}),
    },
  });
  const snapshotPath = '/api/stations/snapshot';
  assert.equal((await api(request(`${snapshotPath}?fuel=U91`, false))).status, 401);
  for (const query of ['fuel=U91&lat=-35', 'fuel=U91&fuel=P95', 'fuel=INVALID', '']) {
    assert.equal((await api(request(`${snapshotPath}?${query}`))).status, 400);
  }
  assert.deepEqual(upstream, []);

  const [statewide, nearby, empty] = await Promise.all([
    api(request(`${snapshotPath}?fuel=U91`)),
    api(request('/api/stations?lat=-35.28&lon=149.13&radius=5&fuel=U91')),
    api(request(`${snapshotPath}?fuel=E10`)),
  ]);
  assert.equal(statewide.status, 200);
  assert.equal(nearby.status, 200);
  assert.equal(empty.status, 200);
  const routeData = await statewide.json();
  const nearbyData = await nearby.json();
  const emptyData = await empty.json();
  assert.equal(upstream.length, 2);
  assert.equal(routeData.fetchedAt, nearbyData.fetchedAt);
  assert.equal(routeData.stale, false);
  assert.equal(routeData.stations.length, 121);
  assert.equal(nearbyData.total, 120);
  assert.equal(nearbyData.stations.length, 100);
  assert.ok(routeData.stations.every((station: { fuel: string }) => station.fuel === 'U91'));
  const distant = routeData.stations.find((station: { id: string }) => station.id === '121');
  assert.equal(distant.longitude, 150.8);
  assert.equal(distant.membersOnly, true);
  assert.equal(distant.priceCents, 187.1);
  assert.equal('distanceKm' in distant, false);
  assert.equal('radiusKm' in routeData, false);
  assert.deepEqual(emptyData.stations, []);
});
