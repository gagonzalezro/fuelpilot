import { createAPI } from './handler.ts';
import type { Env } from './fuelcheck.ts';
import { unavailableAuthorization } from './auth.ts';
type WorkerEnv = Env & {ASSETS:{fetch(request:Request):Promise<Response>}};
let handler:ReturnType<typeof createAPI>;
export default {
  async fetch(request:Request,env:WorkerEnv) {
    if(new URL(request.url).pathname.startsWith('/api/')){
      // This Node App Attest verifier needs SQLite and certificate validation.
      // A Worker deployment must add an equivalent verifier before exposing APIs.
      handler??=createAPI(env,unavailableAuthorization('Este despliegue no admite App Attest. Usa el servicio Node de FuelPilot.'));
      return handler(request);
    }
    return env.ASSETS.fetch(request);
  },
};
