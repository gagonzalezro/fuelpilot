import assert from 'node:assert/strict';
import {shortlist,ranking,validSettings,isFresh} from '../domain.js';
const base=process.argv[2]??'http://localhost:4180';
let snapshot;
for(const fuel of ['U91','P95','P98','DL']) {
  const r=await fetch(`${base}/api/stations?lat=-35.2809&lon=149.13&fuel=${fuel}&radius=10`);
  assert.equal(r.status,200);const data=await r.json();assert.ok(isFresh(data));assert.ok(data.stations.length>0);assert.ok(data.stations.every(s=>s.fuel===fuel&&s.priceCents>0));
  console.log(`${fuel}: ${data.stations.length} real stations, retrieved ${data.fetchedAt}`);if(fuel==='U91')snapshot=data;
}
const settings=validSettings({});const candidates=shortlist(snapshot.stations,settings);const routes={};
for(const station of candidates){const points=[[149.13,-35.2809],[station.longitude,station.latitude],[149.13,-35.2809]];const r=await fetch(`${base}/api/route?${new URLSearchParams({points:JSON.stringify(points)})}`);assert.equal(r.status,200);routes[station.id]=await r.json();assert.ok(routes[station.id].distance>0);}
const ranked=ranking(candidates,routes,settings);assert.ok(ranked.length>0);assert.ok(ranked.every(r=>!r.station.membersOnly));
console.log(JSON.stringify({evaluated:ranked.length,recommended:ranked[0].station.name,fillAUD:ranked[0].cost.fill,tripFuelAUD:ranked[0].cost.travel,totalAUD:ranked[0].cost.total,routeSource:ranked[0].route.source},null,2));
