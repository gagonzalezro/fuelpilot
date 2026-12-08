import { z } from 'zod';

export const fuelSchema = z.enum(['U91', 'P95', 'P98', 'DL', 'PDL', 'E10']);
export const searchSchema = z.object({
  lat: z.coerce.number().min(-44).max(-10), lon: z.coerce.number().min(112).max(154),
  radius: z.coerce.number().min(1).max(50).default(10), fuel: fuelSchema.default('U91'),
});
export type Search = z.infer<typeof searchSchema>;
export type Env = { FUELCHECK_API_KEY?: string; FUELCHECK_API_SECRET?: string; FUELCHECK_PUBLIC_TRIAL?: string };
export class ServiceError extends Error {
  status: number;
  constructor(message: string, status = 503) { super(message); this.status = status; }
}
const stationCodeSchema = z.union([z.string().refine(value => value.trim().length > 0), z.number().finite()]);
const stationSchema = z.object({code: stationCodeSchema, name: z.string().min(1), brand: z.string().default(''), address: z.string().min(1), location: z.object({latitude: z.number().min(-90).max(90), longitude: z.number().min(-180).max(180)})});
const priceSchema = z.object({stationcode: stationCodeSchema, fueltype: z.string(), price: z.number().positive().max(1000), priceunit: z.string().optional(), lastupdated: z.string().min(1)});
const responseSchema = z.object({stations: z.array(z.unknown()), prices: z.array(z.unknown())});
// Provider timestamps lack a verified timezone. Allow all UTC offsets plus five minutes of clock skew.
const futureToleranceMs = (14 * 60 + 5) * 60_000;
type PricedStation = {id: string; name: string; brand: string; address: string; latitude: number; longitude: number; priceCents: number; fuel: string; reportedAt: string; membersOnly: boolean};
export type Station = PricedStation & {distanceKm: number};
type PriceSnapshot = {stations: PricedStation[]; fetchedAt: string; source: string; accessMode: string; stale: boolean; warning: string | null; total: number};
export type Snapshot = PriceSnapshot & {stations: Station[]; radiusKm: number};

export function distanceKm(a: number, b: number, c: number, d: number) {
  const rad = Math.PI / 180; const h = Math.sin((c-a)*rad/2)**2 + Math.cos(a*rad)*Math.cos(c*rad)*Math.sin((d-b)*rad/2)**2;
  return 6371 * 2 * Math.atan2(Math.sqrt(h), Math.sqrt(Math.max(0, 1-h)));
}
function reportedOrder(value: string): number | null {
  const iso = /^(\d{4})-(\d{2})-(\d{2}) (\d{2}):(\d{2}):(\d{2})$/.exec(value);
  const local = /^(\d{2})\/(\d{2})\/(\d{4}) (\d{2}):(\d{2}):(\d{2})$/.exec(value);
  if (!iso && !local) return null;
  const parts = iso ? [iso[1], iso[2], iso[3], iso[4], iso[5], iso[6]] : [local![3], local![2], local![1], local![4], local![5], local![6]];
  const [year, month, day, hour, minute, second] = parts.map(Number);
  if (year < 1 || month < 1 || month > 12 || day < 1 || hour > 23 || minute > 59 || second > 59) return null;
  const date = new Date(0);
  date.setUTCFullYear(year, month - 1, day);
  date.setUTCHours(hour, minute, second, 0);
  if (date.getUTCFullYear() !== year || date.getUTCMonth() !== month - 1 || date.getUTCDate() !== day) return null;
  return date.getTime();
}
function normalizePrices(raw: unknown, fuel: Search['fuel'], observedAt: number): {stations: PricedStation[]; rejected: number} {
  const payload = responseSchema.parse(raw);
  const prices = new Map<string, z.infer<typeof priceSchema>>();
  let rejected = 0;
  for (const row of payload.prices) {
    const parsed = priceSchema.safeParse(row);
    if (!parsed.success) { rejected++; continue; }
    const p = parsed.data;
    const timestamp = reportedOrder(p.lastupdated);
    if (timestamp === null || timestamp > observedAt + futureToleranceMs) { rejected++; continue; }
    if (p.fueltype !== fuel || (p.priceunit && p.priceunit !== 'litre')) continue;
    const old = prices.get(String(p.stationcode));
    if (!old || timestamp > reportedOrder(old.lastupdated)!) prices.set(String(p.stationcode), p);
  }
  const seen = new Set<string>(); const stations: PricedStation[] = [];
  for (const row of payload.stations) {
    const parsed = stationSchema.safeParse(row);
    if (!parsed.success) { rejected++; continue; }
    const s = parsed.data; const p = prices.get(String(s.code));
    if (!p || seen.has(String(s.code))) continue;
    seen.add(String(s.code));
    stations.push({id: String(s.code), name:s.name,brand:s.brand,address:s.address,latitude:s.location.latitude,longitude:s.location.longitude,priceCents:p.price,fuel,reportedAt:p.lastupdated,membersOnly:/costco|members?\s*only/i.test(s.name+' '+s.brand)});
  }
  return {stations, rejected};
}

function withinRadius(stations: PricedStation[], query: Search): Station[] {
  return stations.map(station => ({ ...station, distanceKm: distanceKm(query.lat, query.lon, station.latitude, station.longitude) }))
    .filter(station => station.distanceKm <= query.radius)
    .sort((a, b) => a.priceCents - b.priceCents || a.distanceKm - b.distanceKm);
}

export function normalize(raw: unknown, query: Search, observedAt = Date.now()): {stations: Station[]; rejected: number} {
  const {stations, rejected} = normalizePrices(raw, query.fuel, observedAt);
  return {stations: withinRadius(stations, query), rejected};
}

// A single statewide snapshot serves every fuel and location. GPS coordinates never go to FuelCheck.
// Cached retrieval time is retained on failure; stale data must not drive recommendations.
export function createFuelService(env: Env, fetcher: typeof fetch = fetch, now = Date.now) {
  let credentials: {key:string; secret:string} | undefined;
  let token: {value:string; expires:number} | undefined;
  let snapshot: {raw:unknown; time:number} | undefined;
  let pending: Promise<void> | undefined;
  let retryAfter = 0;
  const calls: number[] = [];
  const trial = !(env.FUELCHECK_API_KEY && env.FUELCHECK_API_SECRET);
  async function upstream(url: string, options: RequestInit = {}) {
    const t = now(); while (calls.length && calls[0] <= t-60000) calls.shift();
    if (calls.length >= 4) throw new ServiceError('Límite temporal de FuelCheck. Vuelve a intentar en un minuto.', 429);
    calls.push(t);
    const r = await fetcher(url, {...options, signal: AbortSignal.timeout(18000)});
    if (!r.ok) throw new ServiceError(r.status === 429 ? 'FuelCheck alcanzó su límite temporal. Intenta en un minuto.' : 'FuelCheck no está disponible ahora.', r.status === 429 ? 429 : 503);
    return r;
  }
  async function getCredentials() {
    if (credentials) return credentials;
    if (!trial) return credentials = {key:env.FUELCHECK_API_KEY!, secret:env.FUELCHECK_API_SECRET!};
    if (env.FUELCHECK_PUBLIC_TRIAL !== 'true') throw new ServiceError('Falta configurar el acceso a FuelCheck.');
    // Explicit public trial offered by API NSW, not credentials extracted from a private application.
    const html = await (await fetcher('https://api.nsw.gov.au/Product/Index/22', {signal:AbortSignal.timeout(15000)})).text();
    const basic = html.match(/Basic ([A-Za-z0-9+/=]+)/)?.[1];
    if (!basic) throw new ServiceError('El acceso de prueba cambió. Configura una cuenta propia de API NSW.');
    const [key,secret] = atob(basic).split(':');
    if (!key || !secret) throw new ServiceError('Acceso de prueba no disponible.');
    return credentials = {key,secret};
  }
  async function refresh() {
    const c = await getCredentials();
    if (!token || token.expires <= now()) {
      const response = await upstream('https://api.onegov.nsw.gov.au/oauth/client_credential/accesstoken?grant_type=client_credentials', {headers:{Authorization:`Basic ${btoa(c.key+':'+c.secret)}`, 'Content-Type':'application/json'}});
      const t = z.object({access_token:z.string().min(1),expires_in:z.coerce.number().positive()}).parse(await response.json());
      token = {value:t.access_token, expires:now()+Math.max(0,t.expires_in-60)*1000};
    }
    const d = new Date(now());
    const stamp = `${String(d.getUTCDate()).padStart(2,'0')}/${String(d.getUTCMonth()+1).padStart(2,'0')}/${d.getUTCFullYear()} ${d.toISOString().slice(11,19)}`;
    try {
      const response = await upstream('https://api.onegov.nsw.gov.au/FuelPriceCheck/v1/fuel/prices', {headers:{Authorization:`Bearer ${token.value}`,apikey:c.key,transactionid:crypto.randomUUID(),requesttimestamp:stamp,'Content-Type':'application/json'}});
      const raw = responseSchema.parse(await response.json());
      if (!raw.stations.length || !raw.prices.length) throw new ServiceError('FuelCheck respondió sin datos.');
      const time = now();
      if (!fuelSchema.options.some(fuel => normalizePrices(raw, fuel, time).stations.length > 0)) {
        throw new ServiceError('FuelCheck respondió sin precios válidos.');
      }
      snapshot={raw,time}; retryAfter=0;
    } catch (error) { token=undefined; throw error; }
  }
  async function prices(fuel: Search['fuel']): Promise<PriceSnapshot> {
      let warning: string | null = null;
      if (!snapshot || now()-snapshot.time >= 15*60000) {
        if (now() < retryAfter) {
          if (!snapshot) throw new ServiceError('FuelCheck no está disponible. Intenta en un minuto.');
          warning='No se pudieron actualizar los precios.';
        } else {
          try {
            pending ??= refresh().finally(()=>{pending=undefined;});
            await pending;
          } catch(error) {
            retryAfter=now()+60000;
            if (!snapshot) throw error;
            warning='No se pudieron actualizar los precios.';
          }
        }
      }
      if (!snapshot) throw new ServiceError('Sin precios disponibles.');
      const stale=now()-snapshot.time >= 15*60000;
      const normalized=normalizePrices(snapshot.raw,fuel,snapshot.time);
      if (normalized.rejected) warning=[warning,'Se omitieron registros inválidos del proveedor.'].filter(Boolean).join(' ');
      return {stations:normalized.stations,total:normalized.stations.length,fetchedAt:new Date(snapshot.time).toISOString(),source:'FuelCheck NSW / ACT',accessMode:trial?'public-trial':'subscribed',stale,warning};
  }
  return {
    prices,
    async search(query: Search): Promise<Snapshot> {
      const snapshot = await prices(query.fuel);
      const stations = withinRadius(snapshot.stations, query);
      return {...snapshot, stations:stations.slice(0,100), total:stations.length, radiusKm:query.radius};
    },
  };
}
