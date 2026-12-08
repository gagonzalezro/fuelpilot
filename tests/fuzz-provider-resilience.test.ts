import test from 'node:test';
import assert from 'node:assert/strict';
import { createFuelService, normalize, searchSchema } from '../backend/fuelcheck.ts';

const now = Date.parse('2026-12-08T00:00:00Z');
const query = searchSchema.parse({lat:-35.28, lon:149.13, radius:10, fuel:'U91'});
const station = {code:'1', name:'Test', address:'Canberra', location:{latitude:-35.28, longitude:149.13}};
const price = (lastupdated:string, amount:number) => ({stationcode:'1', fueltype:'U91', price:amount, lastupdated});

test('fuzz invalid station identifiers must not join unrelated records', () => {
  for (const id of ['', ' ', '\t', '\n']) {
    const result = normalize({stations:[{...station, code:id}], prices:[{...price('08/12/2026 00:00:00', 199), stationcode:id}]}, query);
    assert.equal(result.stations.length, 0, `invalid code ${JSON.stringify(id)}`);
  }
});

test('future provider dates cannot override a current observation', async () => {
  const fetcher: typeof fetch = async (url) => String(url).includes('oauth')
    ? Response.json({access_token:'test', expires_in:3600})
    : Response.json({stations:[station], prices:[price('08/12/2026 00:00:00', 199), price('01/01/2099 00:00:00', 100)]});
  const service = createFuelService({FUELCHECK_API_KEY:'test', FUELCHECK_API_SECRET:'test'}, fetcher, () => now);
  const result = await service.search(query);
  assert.equal(result.stations[0]?.priceCents, 199);
  assert.match(result.warning ?? '', /inválidos/);
});

test('malformed refresh must not replace last usable snapshot with fresh empty results', async () => {
  let time = now;
  let invalid = false;
  const fetcher: typeof fetch = async (url) => String(url).includes('oauth')
    ? Response.json({access_token:'test', expires_in:3600})
    : Response.json(invalid ? {stations:[{}], prices:[{}]} : {stations:[station], prices:[price('08/12/2026 00:00:00', 199)]});
  const service = createFuelService({FUELCHECK_API_KEY:'test', FUELCHECK_API_SECRET:'test'}, fetcher, () => time);
  const original = await service.search(query);
  assert.equal(original.stations.length, 1);
  time += 16 * 60_000;
  invalid = true;
  const result = await service.search(query);
  assert.equal(result.stale, true);
  assert.equal(result.stations.length, 1);
  assert.equal(result.fetchedAt, original.fetchedAt);
  assert.match(result.warning ?? '', /actualizar/);
});

test('future timestamp tolerance is bounded using the observation clock', () => {
  for (const [date, accepted] of [['08/12/2026 14:05:00', true], ['08/12/2026 14:05:01', false]] as const) {
    const result = normalize({stations:[station], prices:[price(date, 199)]}, query, now);
    assert.equal(result.stations.length, Number(accepted));
  }
});

test('a valid snapshot for another fuel is accepted and an absent fuel stays empty', async () => {
  const fetcher: typeof fetch = async url => String(url).includes('oauth')
    ? Response.json({access_token:'test', expires_in:3600})
    : Response.json({stations:[station], prices:[{...price('08/12/2026 00:00:00', 199), fueltype:'P95'}]});
  const service = createFuelService({FUELCHECK_API_KEY:'test', FUELCHECK_API_SECRET:'test'}, fetcher, () => now);
  const missing = await service.search(query);
  assert.equal(missing.stale, false);
  assert.equal(missing.stations.length, 0);
  assert.equal((await service.search({...query, fuel:'P95'})).stations.length, 1);
});

test('a corrupt initial snapshot fails rather than becoming fresh empty data', async () => {
  const fetcher: typeof fetch = async url => String(url).includes('oauth')
    ? Response.json({access_token:'test', expires_in:3600})
    : Response.json({stations:[{}], prices:[{}]});
  const service = createFuelService({FUELCHECK_API_KEY:'test', FUELCHECK_API_SECRET:'test'}, fetcher, () => now);
  await assert.rejects(() => service.search(query), /sin precios válidos/);
});
