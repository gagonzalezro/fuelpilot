/**
 * The API must never silently become public when its mobile attestation
 * configuration is missing.  Concrete guards live in runtime-specific files
 * so the API handler stays usable in Node tests and fail-closed on Workers.
 */
export type AuthFailure = { status: number; error: string };
export type AuthBootstrapResponse = { status: number; body: Record<string, unknown> };

export interface APIAuthorization {
  handleBootstrap(request: Request): Promise<AuthBootstrapResponse | null>;
  authorize(request: Request): Promise<AuthFailure | null>;
}

export function unavailableAuthorization(message = 'La seguridad del servicio no está configurada.'): APIAuthorization {
  return {
    async handleBootstrap(request) {
      if (new URL(request.url).pathname.startsWith('/api/auth/')) return { status: 503, body: { error: message } };
      return null;
    },
    async authorize() { return { status: 503, error: message }; },
  };
}

/** Deliberately explicit: this is for deterministic unit tests only. */
export function unsafeTestAuthorization(): APIAuthorization {
  return {
    async handleBootstrap() { return null; },
    async authorize() { return null; },
  };
}

function isPrivateNetworkAddress(value: string) {
  const address = value.trim().replace(/^::ffff:/, '');
  if (address === '127.0.0.1' || address === '::1') return true;
  const lowercase = address.toLowerCase();
  if (lowercase.startsWith('fc') || lowercase.startsWith('fd') || lowercase.startsWith('fe80:')) return true;
  const parts = address.split('.').map(Number);
  if (parts.length !== 4 || parts.some((part) => !Number.isInteger(part) || part < 0 || part > 255)) return false;
  return parts[0] === 10 || (parts[0] === 100 && parts[1] >= 64 && parts[1] <= 127) || (parts[0] === 192 && parts[1] === 168) || (parts[0] === 172 && parts[1] >= 16 && parts[1] <= 31);
}

/**
 * Explicit development-only escape hatch for a physical iPhone on the same
 * LAN. It never accepts public source addresses and is never selected unless
 * the Node process opts in with FUELPILOT_DEVELOPMENT_ALLOW_UNATTESTED_LAN.
 */
export function localDevelopmentAuthorization(token = process.env.FUELPILOT_DEVELOPMENT_ACCESS_TOKEN): APIAuthorization {
  return {
    async handleBootstrap() { return null; },
    async authorize(request) {
      const address = request.headers.get('x-fuelpilot-client-ip') ?? '';
      if (!isPrivateNetworkAddress(address)) return {
        status: 403,
        error: 'El modo de desarrollo solo admite dispositivos de la red local.',
      };
      if (!token || request.headers.get('x-fuelpilot-development-token') !== token) return {
        status: 401,
        error: 'La compilación de desarrollo no está autorizada.',
      };
      return null;
    },
  };
}
