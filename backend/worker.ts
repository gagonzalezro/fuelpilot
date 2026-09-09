import { createAPI } from './handler.ts';
import type { Env } from './fuelcheck.ts';
type WorkerEnv = Env & {ASSETS:{fetch(request:Request):Promise<Response>}};
let handler:ReturnType<typeof createAPI>;
export default {
  async fetch(request:Request,env:WorkerEnv) {
    if(new URL(request.url).pathname.startsWith('/api/')){
      handler??=createAPI(env);
      return handler(request);
    }
    return env.ASSETS.fetch(request);
  },
};
