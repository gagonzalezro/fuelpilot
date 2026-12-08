// Pure deterministic calculations shared by the browser and regression tests.
export const fuelLabels = {U91:'U91',P95:'U95',P98:'U98',DL:'Diesel',PDL:'Diesel premium',E10:'E10'};
export function validSettings(input={}) {
  if (!input || typeof input !== 'object' || Array.isArray(input)) input={};
  const bounded=(v,min,max,fallback)=>{
    if (typeof v !== 'number' && typeof v !== 'string') return fallback;
    const number=Number(v);
    return Number.isFinite(number) && number>=min && number<=max?number:fallback;
  };
  return {fuel:typeof input.fuel==='string' && Object.hasOwn(fuelLabels,input.fuel)?input.fuel:'U91',litres:bounded(input.litres,1,200,40),consumption:bounded(input.consumption,1,40,8),radius:bounded(input.radius,1,50,10),maxDetour:bounded(input.maxDetour,1,60,10),costco:input.costco===true};
}
export function isFresh(snapshot,now=Date.now()) {
  const age=now-Date.parse(snapshot?.fetchedAt);
  return snapshot && !snapshot.stale && Number.isFinite(age) && age>=-60000 && age<15*60000;
}
export function shortlist(stations,settings) {
  const eligible=stations.filter(s=>!s.membersOnly || settings.costco);
  const cheap=[...eligible].sort((a,b)=>a.priceCents-b.priceCents).slice(0,3);
  const near=[...eligible].sort((a,b)=>a.distanceKm-b.distanceKm).slice(0,3);
  return [...new Map([...cheap,...near].map(s=>[s.id,s])).values()];
}
export function evaluate(station,trip,settings) {
  if (!trip || !Number.isFinite(trip.distance) || trip.distance<0 || !Number.isFinite(trip.duration) || trip.duration<0 || !Number.isFinite(station.priceCents) || station.priceCents<=0) return null;
  const fill=station.priceCents/100*settings.litres;
  const travel=trip.distance/1000*settings.consumption/100*station.priceCents/100;
  return {fill,travel,total:fill+travel,minutes:trip.duration/60};
}
export function ranking(stations,routes,settings,mode='nearby',baseline=null) {
  const evaluated=stations.filter(s=>!s.membersOnly || settings.costco).flatMap(station=>{
    const route=routes[station.id]; if(!route || (mode==='route' && !baseline))return [];
    const extra=mode==='route'?{distance:Math.max(0,route.distance-baseline.distance),duration:Math.max(0,route.duration-baseline.duration)}:route;
    const cost=evaluate(station,extra,settings);
    if(!cost || (mode==='route' && cost.minutes>settings.maxDetour))return [];
    return [{station,route,cost}];
  });
  return evaluated.sort((a,b)=>a.cost.total-b.cost.total || a.cost.minutes-b.cost.minutes);
}
export function mapsURL(station) {
  const q=new URLSearchParams({daddr:`${station.latitude},${station.longitude}`,q:station.name,dirflg:'d'});
  return `https://maps.apple.com/?${q}`;
}
