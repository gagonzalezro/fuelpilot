import { route, routeSchema } from './maps.ts';
import { createFuelService, searchSchema, fuelSchema, ServiceError } from './fuelcheck.ts';
import type { Env } from './fuelcheck.ts';
import type { APIAuthorization } from './auth.ts';
import { unavailableAuthorization } from './auth.ts';

export function createAPI(env: Env, authorization: APIAuthorization = unavailableAuthorization()) {
  const service=createFuelService(env);
  return async (request: Request): Promise<Response> => {
    const url=new URL(request.url);
    const headers={'Content-Type':'application/json; charset=utf-8','Cache-Control':'no-store','X-Content-Type-Options':'nosniff'};
    if (url.pathname === '/api/health') return Response.json({status:'ok'},{headers});
    const bootstrap=await authorization.handleBootstrap(request);
    if (bootstrap) return Response.json(bootstrap.body,{status:bootstrap.status,headers});
    if (!url.pathname.startsWith('/api/')) return Response.json({error:'No encontrado.'},{status:404,headers});
    const rejected=await authorization.authorize(request);
    if (rejected) return Response.json({error:rejected.error},{status:rejected.status,headers});
    if (request.method !== 'GET') return Response.json({error:'Método no permitido.'},{status:405,headers});
    if (url.pathname === '/api/route') {
      try {
        let raw:unknown; try { raw=JSON.parse(url.searchParams.get('points')??'null'); } catch { return Response.json({error:'Coordenadas inválidas.'},{status:400,headers}); }
        const parsed=routeSchema.safeParse(raw);
        if(!parsed.success) return Response.json({error:'Coordenadas inválidas.'},{status:400,headers});
        return Response.json(await route(parsed.data),{headers});
      } catch(error) {return Response.json({error:error instanceof ServiceError?error.message:'Mapas no disponibles.'},{status:503,headers});}
    }
    if (url.pathname === '/api/stations/snapshot') {
      const entries = [...url.searchParams.entries()];
      const fuel = fuelSchema.safeParse(url.searchParams.get('fuel'));
      if (entries.length !== 1 || entries[0][0] !== 'fuel' || !fuel.success) return Response.json({error:'Usa un combustible válido.'},{status:400,headers});
      try { return Response.json(await service.prices(fuel.data), {headers}); }
      catch(error) { return Response.json({error:error instanceof ServiceError?error.message:'No se pudieron consultar los precios.'},{status:error instanceof ServiceError?error.status:503,headers}); }
    }
    if (url.pathname !== '/api/stations') return Response.json({error:'No encontrado.'},{status:404,headers});
    const query=searchSchema.safeParse(Object.fromEntries(url.searchParams));
    if (!query.success) return Response.json({error:'Usa coordenadas de Australia, un radio de 1–50 km y un combustible válido.'},{status:400,headers});
    try { return Response.json(await service.search(query.data), {headers}); }
    catch(error) { return Response.json({error:error instanceof ServiceError?error.message:'No se pudieron consultar los precios. Intenta de nuevo.'},{status:error instanceof ServiceError?error.status:503,headers}); }
  };
}
