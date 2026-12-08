import test from 'node:test';
import assert from 'node:assert/strict';
import { route } from '../backend/maps.ts';
// @ts-expect-error Browser domain is intentionally dependency-free JavaScript.
import { validSettings } from '../domain.js';

test('fuzz corrupted persisted settings never prevent web startup', () => {
  const corpus = [
    '{"fuel":{"toString":null}}',
    '{"litres":{"valueOf":null,"toString":null}}',
    '{"radius":{"valueOf":null,"toString":null}}',
  ];
  for (const saved of corpus) {
    assert.doesNotThrow(() => validSettings(JSON.parse(saved)), `saved settings: ${saved}`);
  }
  assert.deepEqual(validSettings(null), {fuel:'U91',litres:40,consumption:8,radius:10,maxDetour:10,costco:false});
  assert.deepEqual(validSettings({fuel:{toString:null}, litres:{valueOf:null,toString:null}, radius:[], consumption:true}),
    {fuel:'U91',litres:40,consumption:8,radius:10,maxDetour:10,costco:false});
  assert.equal(validSettings({litres:'55',fuel:'P95'}).litres, 55);
  assert.equal(validSettings({litres:'55',fuel:'P95'}).fuel, 'P95');
});

test('invalid map response is not cached after provider recovers', async () => {
  const original = globalThis.fetch;
  let calls = 0;
  globalThis.fetch = async () => {
    calls++;
    return Response.json(calls === 1 ? {code:'Error'} : {
      code:'Ok', routes:[{distance:1000,duration:120,geometry:{type:'LineString',coordinates:[[149.11,-35.22],[149.12,-35.23]]}}],
    });
  };
  try {
    const points: [[number,number],[number,number]] = [[149.11,-35.22],[149.12,-35.23]];
    await assert.rejects(() => route(points));
    const recovered = await route(points);
    assert.equal(recovered.distance, 1000);
    assert.equal(calls, 2);
    assert.equal((await route(points)).distance, 1000);
    assert.equal(calls, 2, 'valid response is cached');
  } finally { globalThis.fetch = original; }
});
