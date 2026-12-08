import test from 'node:test';
import assert from 'node:assert/strict';
import { normalize, searchSchema } from '../backend/fuelcheck.ts';
import { createAPI } from '../backend/handler.ts';
import { unsafeTestAuthorization } from '../backend/auth.ts';
// @ts-expect-error Browser domain is intentionally JavaScript.
import { evaluate, validSettings } from '../domain.js';

const query = searchSchema.parse({lat:-35.28, lon:149.13, radius:10, fuel:'U91'});
const station = {code:1, name:'Test', address:'Canberra', location:{latitude:-35.28, longitude:149.13}};
const price = (lastupdated:string, amount:number) => ({stationcode:1, fueltype:'U91', price:amount, lastupdated});

test('fuzz API boundaries reject invalid route inputs without throwing', async () => {
  const api = createAPI({}, unsafeTestAuthorization());
  const corpus: unknown[] = [null, true, '', {}, [], [1,2], [[149,-35]], [[149,-35],[149,91]], [[null,-35],[149,-35]], [[149,-35],[149,-35],[149,-35],[149,-35]]];
  for (const input of corpus) {
    const url = new URL('http://localhost/api/route');
    url.searchParams.set('points', JSON.stringify(input));
    const result = await api(new Request(url));
    assert.equal(result.status, 400, JSON.stringify(input));
  }
});

test('fuzz malformed provider dates cannot replace a valid newer price', () => {
  for (const invalid of ['z', 'not-a-date', '99/99/9999 99:99:99', '9999-99-99']) {
    const result = normalize({stations:[station], prices:[price('2026-09-01 12:00:00', 200), price(invalid, 100)]}, query);
    assert.equal(result.stations[0]?.priceCents, 200, `invalid timestamp ${invalid}`);
  }
});

test('provider dates validate calendar boundaries and compare supported formats consistently', () => {
  for (const invalid of ['2026-02-29 12:00:00', '31/04/2026 12:00:00', '2026-01-01 24:00:00', '2026-01-01T12:00:00Z']) {
    const result = normalize({stations:[station], prices:[price(invalid, 100)]}, query);
    assert.equal(result.stations.length, 0, invalid);
    assert.equal(result.rejected, 1);
  }
  const result = normalize({stations:[station], prices:[price('29/02/2024 12:00:00', 200), price('2024-03-01 00:00:00', 190)]}, query);
  assert.equal(result.stations[0]?.priceCents, 190);
});

test('fuzz finite route distances do not produce infinite displayed cost', () => {
  const settings = validSettings({litres:50, consumption:10});
  for (const distance of [0, 1, 1e6, 1e100, Number.MAX_VALUE]) {
    const result = evaluate({priceCents:200}, {distance, duration:60}, settings);
    assert.ok(result === null || Number.isFinite(result.total), `distance ${distance}, total ${result?.total}`);
  }
});

test('seeded fuzz rejects malformed provider prices without fabricating results', () => {
  let seed = 0x20261208;
  const next = () => { seed = (Math.imul(seed, 1664525) + 1013904223) >>> 0; return seed; };
  const invalid: unknown[] = [null, undefined, '', '200', -1, 0, 1001, NaN, Infinity, {}, []];
  for (let i = 0; i < 1000; i++) {
    const candidate = invalid[next() % invalid.length];
    const result = normalize({stations:[station], prices:[{...price('2026-09-01 12:00:00', 200), price:candidate}]}, query);
    assert.equal(result.stations.length, 0, `seed 0x20261208 iteration ${i}`);
    assert.equal(result.rejected, 1);
  }
});
