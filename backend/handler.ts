import { route, routeSchema } from './maps.ts';
import { createFuelService, searchSchema, ServiceError } from './fuelcheck.ts';
import type { Env } from './fuelcheck.ts';
export function createAPI(env: Env) {
  const service=createFuelService(env);
  return async (request: Request): Promise<Response> => {
    const url=new URL(request.url);
    const headers={'Content-Type':'application/json; charset=utf-8','Cache-Control':'no-store','X-Content-Type-Options':'nosniff'};
    if (request.method !== 'GET') return Response.json({error:'Método no permitido.'},{status:405,headers});
    if (url.pathname === '/api/health') return Response.json({status:'ok'},{headers});
    if (url.pathname === '/api/route') {
      try {
        let raw:unknown; try { raw=JSON.parse(url.searchParams.get('points')??'null'); } catch { return Response.json({error:'Coordenadas inválidas.'},{status:400,headers}); }
        const parsed=routeSchema.safeParse(raw);
        if(!parsed.success) return Response.json({error:'Coordenadas inválidas.'},{status:400,headers});
        return Response.json(await route(parsed.data),{headers});
      } catch(error) {return Response.json({error:error instanceof ServiceError?error.message:'Mapas no disponibles.'},{status:503,headers});}
    }
    if (url.pathname !== '/api/stations') return Response.json({error:'No encontrado.'},{status:404,headers});
    const query=searchSchema.safeParse(Object.fromEntries(url.searchParams));
    if (!query.success) return Response.json({error:'Usa coordenadas de Australia, un radio de 1–50 km y un combustible válido.'},{status:400,headers});
    try { return Response.json(await service.search(query.data), {headers}); }
    catch(error) { return Response.json({error:error instanceof ServiceError?error.message:'No se pudieron consultar los precios. Intenta de nuevo.'},{status:error instanceof ServiceError?error.status:503,headers}); }
  };
}
