import { z } from 'zod';
import { ServiceError } from './fuelcheck.ts';
const point = z.tuple([z.number().min(112).max(154), z.number().min(-44).max(-10)]);
export const routeSchema = z.array(point).min(2).max(3);
const responseSchema = z.object({code:z.literal('Ok'), routes:z.array(z.object({distance:z.number().nonnegative(), duration:z.number().nonnegative(), geometry:z.object({type:z.literal('LineString'),coordinates:z.array(z.tuple([z.number(),z.number()]))})})).min(1)});
type RouteResponse = z.infer<typeof responseSchema>;
let queue = Promise.resolve(); let next = 0;
const cache = new Map<string,{at:number;data:RouteResponse}>();
async function limitedFetch(url:string) {
  const hit=cache.get(url); if(hit && Date.now()-hit.at<3600000) return hit.data;
  const previous=queue;
  let release!:()=>void; queue=new Promise<void>(r=>{release=r;});
  await previous;
  try {
    const hit=cache.get(url); if(hit && Date.now()-hit.at<3600000) return hit.data;
    await new Promise(r=>setTimeout(r,Math.max(0,next-Date.now())));
    next=Date.now()+1100;
    const r=await fetch(url,{headers:{'User-Agent':'FuelPilot/0.2 personal fuel trip planner','Accept':'application/json'},signal:AbortSignal.timeout(15000)});
    if(!r.ok) throw new ServiceError('El servicio de mapas no está disponible ahora.');
    const parsed=responseSchema.safeParse(await r.json());
    if(!parsed.success) throw new ServiceError('No se encontró una ruta en automóvil.');
    const data=parsed.data;
    if(cache.size>=100) cache.delete(cache.keys().next().value!);
    cache.set(url,{at:Date.now(),data}); return data;
  } finally {release();}
}
export async function route(points:z.infer<typeof routeSchema>) {
  const data=await limitedFetch(`https://routing.openstreetmap.de/routed-car/route/v1/driving/${points.map(p=>p.join(',')).join(';')}?overview=simplified&geometries=geojson&steps=false`);
  return {...data.routes[0],source:'OSRM / OpenStreetMap',traffic:false};
}
