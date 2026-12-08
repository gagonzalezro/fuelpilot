import { randomBytes } from 'node:crypto';
import { mkdirSync } from 'node:fs';
import { dirname } from 'node:path';
import { DatabaseSync } from 'node:sqlite';
import { z } from 'zod';
import { verifyAssertion, verifyAttestation } from 'node-app-attest';
import type { APIAuthorization, AuthBootstrapResponse, AuthFailure } from './auth.ts';
import { unavailableAuthorization } from './auth.ts';

type AppAttestEnv = {
  APP_ATTEST_TEAM_ID?: string;
  APP_ATTEST_BUNDLE_ID?: string;
  APP_ATTEST_ALLOW_DEVELOPMENT?: string;
  APP_ATTEST_DATABASE_PATH?: string;
};

type AttestationVerification = { keyId: string; publicKey: string };
type AssertionVerification = { signCount: number };
type Verifier = {
  verifyAttestation(params: {
    attestation: Buffer; challenge: string; keyId: string; bundleIdentifier: string; teamIdentifier: string; allowDevelopmentEnvironment: boolean;
  }): AttestationVerification;
  verifyAssertion(params: {
    assertion: Buffer; payload: string; publicKey: string; bundleIdentifier: string; teamIdentifier: string; signCount: number;
  }): AssertionVerification;
};

type AppAttestOptions = {
  databasePath?: string;
  now?: () => number;
  verifier?: Verifier;
};

const purposeSchema = z.enum(['attestation', 'request']);
const envelopeSchema = z.object({
  challenge: z.string().min(32).max(256).regex(/^[A-Za-z0-9_-]+$/),
  // DCAppAttestService returns an opaque Base64 identifier. Depending on the
  // device, it may use either standard or URL-safe Base64 characters.
  keyId: z.string().min(16).max(512).regex(/^[A-Za-z0-9+/_=-]+$/),
  attestation: z.string().min(64).max(100_000).regex(/^[A-Za-z0-9+/]+={0,2}$/),
}).strict();

const challengeLifetimeMs = 5 * 60_000;
const challengeLimit = 16;
const requestLimit = 90;
const rateWindowMs = 60_000;

export class RateLimit {
  private readonly values = new Map<string, number[]>();
  private readonly now: () => number;
  private readonly maxKeys: number;
  constructor(now: () => number, maxKeys = 10_000) { this.now = now; this.maxKeys = maxKeys; }
  allow(key: string, max: number) {
    const current = this.now();
    if (!this.values.has(key) && this.values.size >= this.maxKeys) {
      for (const [existing, timestamps] of this.values) {
        if (timestamps[timestamps.length - 1] <= current - rateWindowMs) this.values.delete(existing);
      }
      if (this.values.size >= this.maxKeys) return false;
    }
    const entries = (this.values.get(key) ?? []).filter((at) => at > current - rateWindowMs);
    if (entries.length >= max) { this.values.set(key, entries); return false; }
    entries.push(current); this.values.set(key, entries); return true;
  }
}

function base64(value: string) {
  if (!/^[A-Za-z0-9+/]+={0,2}$/.test(value) || value.length % 4 === 1) throw new Error('Invalid base64');
  const decoded = Buffer.from(value, 'base64');
  if (!decoded.length) throw new Error('Invalid base64');
  return decoded;
}

function clientKey(request: Request) {
  // Node sets this header from the socket, and a trusted edge may set CF-Connecting-IP.
  const supplied = request.headers.get('x-fuelpilot-client-ip') ?? request.headers.get('cf-connecting-ip') ?? 'unknown';
  return supplied.slice(0, 128);
}

/** Must exactly match AppAttestationClient.canonicalRequestPayload on iOS. */
export function canonicalRequestPayload(request: Request, challenge: string) {
  const url = new URL(request.url);
  return `${request.method.toUpperCase()}\n${url.pathname}\n${url.search.startsWith('?') ? url.search.slice(1) : ''}\n${challenge}`;
}

class AppAttestAuthorization implements APIAuthorization {
  private readonly config: { teamIdentifier: string; bundleIdentifier: string; allowDevelopmentEnvironment: boolean };
  private readonly database: DatabaseSync;
  private readonly limiter: RateLimit;
  private readonly now: () => number;
  private readonly verifier: Verifier;

  constructor(
    config: { teamIdentifier: string; bundleIdentifier: string; allowDevelopmentEnvironment: boolean },
    options: AppAttestOptions,
  ) {
    this.config = config;
    this.now = options.now ?? Date.now;
    this.limiter = new RateLimit(this.now);
    const path = options.databasePath ?? 'data/fuelpilot-app-attest.sqlite';
    if (path !== ':memory:') mkdirSync(dirname(path), { recursive: true });
    this.database = new DatabaseSync(path);
    this.database.exec(`
      PRAGMA journal_mode = WAL;
      CREATE TABLE IF NOT EXISTS app_attest_challenges (
        challenge TEXT PRIMARY KEY NOT NULL,
        purpose TEXT NOT NULL CHECK (purpose IN ('attestation', 'request')),
        expires_at INTEGER NOT NULL
      ) STRICT;
      CREATE TABLE IF NOT EXISTS app_attest_devices (
        key_id TEXT PRIMARY KEY NOT NULL,
        public_key TEXT NOT NULL,
        sign_count INTEGER NOT NULL CHECK (sign_count >= 0),
        attested_at INTEGER NOT NULL
      ) STRICT;
      CREATE INDEX IF NOT EXISTS app_attest_challenges_expiry ON app_attest_challenges(expires_at);
    `);
    this.verifier = options.verifier ?? { verifyAttestation, verifyAssertion };
  }

  async handleBootstrap(request: Request): Promise<AuthBootstrapResponse | null> {
    const url = new URL(request.url);
    if (url.pathname === '/api/auth/challenge') return this.challenge(request, url);
    if (url.pathname === '/api/auth/attest') return this.attest(request);
    return null;
  }

  async authorize(request: Request): Promise<AuthFailure | null> {
    const keyId = request.headers.get('x-fuelpilot-key-id');
    const encodedAssertion = request.headers.get('x-fuelpilot-assertion');
    const challenge = request.headers.get('x-fuelpilot-challenge');
    if (!keyId || !encodedAssertion || !challenge) {
      return { status: 401, error: 'No se pudo validar esta instalación de FuelPilot.' };
    }
    if (!/^[A-Za-z0-9+/_=-]{16,512}$/.test(keyId) || !/^[A-Za-z0-9_-]{32,256}$/.test(challenge)) {
      return { status: 401, error: 'No se pudo validar esta instalación de FuelPilot.' };
    }
    const record = this.database.prepare('SELECT public_key, sign_count FROM app_attest_devices WHERE key_id = ?').get(keyId) as { public_key: string; sign_count: number } | undefined;
    const storedChallenge = this.challengeRecord(challenge, 'request');
    if (!record || !storedChallenge || !this.limiter.allow(`request:${keyId}`, requestLimit)) return { status: 401, error: 'No se pudo validar esta instalación de FuelPilot.' };
    try {
      const result = this.verifier.verifyAssertion({
        assertion: base64(encodedAssertion),
        payload: canonicalRequestPayload(request, challenge),
        publicKey: record.public_key,
        bundleIdentifier: this.config.bundleIdentifier,
        teamIdentifier: this.config.teamIdentifier,
        signCount: record.sign_count,
      });
      const signCount = Number(result.signCount);
      if (!Number.isSafeInteger(signCount) || signCount <= record.sign_count) throw new Error('Invalid counter');
      const update = this.database.prepare('UPDATE app_attest_devices SET sign_count = ? WHERE key_id = ? AND sign_count = ?').run(signCount, keyId, record.sign_count);
      if (update.changes !== 1) throw new Error('Concurrent assertion');
      this.database.prepare('DELETE FROM app_attest_challenges WHERE challenge = ?').run(challenge);
      return null;
    } catch {
      return { status: 401, error: 'No se pudo validar esta instalación de FuelPilot.' };
    }
  }

  private async challenge(request: Request, url: URL): Promise<AuthBootstrapResponse> {
    if (request.method !== 'GET') return { status: 405, body: { error: 'Método no permitido.' } };
    const parsed = purposeSchema.safeParse(url.searchParams.get('purpose'));
    if (!parsed.success || !this.limiter.allow(`challenge:${clientKey(request)}`, challengeLimit)) {
      return { status: 429, body: { error: 'Demasiadas solicitudes de validación. Intenta de nuevo.' } };
    }
    this.removeExpiredChallenges();
    const challenge = randomBytes(32).toString('base64url');
    this.database.prepare('INSERT INTO app_attest_challenges (challenge, purpose, expires_at) VALUES (?, ?, ?)').run(challenge, parsed.data, this.now() + challengeLifetimeMs);
    return { status: 200, body: { challenge } };
  }

  private async attest(request: Request): Promise<AuthBootstrapResponse> {
    if (request.method !== 'POST') return { status: 405, body: { error: 'Método no permitido.' } };
    if (!this.limiter.allow(`attest:${clientKey(request)}`, 6)) return { status: 429, body: { error: 'Demasiados intentos de validación. Intenta de nuevo.' } };
    let parsed: z.infer<typeof envelopeSchema>;
    try { parsed = envelopeSchema.parse(await request.json()); }
    catch { return { status: 400, body: { error: 'Solicitud de validación inválida.' } }; }
    if (!this.challengeRecord(parsed.challenge, 'attestation')) return { status: 401, body: { error: 'El reto de validación expiró. Intenta de nuevo.' } };
    try {
      const result = this.verifier.verifyAttestation({
        attestation: base64(parsed.attestation),
        challenge: parsed.challenge,
        keyId: parsed.keyId,
        bundleIdentifier: this.config.bundleIdentifier,
        teamIdentifier: this.config.teamIdentifier,
        allowDevelopmentEnvironment: this.config.allowDevelopmentEnvironment,
      });
      if (result.keyId !== parsed.keyId || typeof result.publicKey !== 'string' || !result.publicKey.length) throw new Error('Invalid attestation');
      this.database.prepare(`
        INSERT INTO app_attest_devices (key_id, public_key, sign_count, attested_at) VALUES (?, ?, 0, ?)
        ON CONFLICT(key_id) DO UPDATE SET public_key = excluded.public_key, sign_count = 0, attested_at = excluded.attested_at
      `).run(parsed.keyId, result.publicKey, this.now());
      this.database.prepare('DELETE FROM app_attest_challenges WHERE challenge = ?').run(parsed.challenge);
      return { status: 204, body: {} };
    } catch {
      return { status: 401, body: { error: 'No se pudo validar esta instalación de FuelPilot.' } };
    }
  }

  private challengeRecord(challenge: string, purpose: 'attestation' | 'request') {
    const row = this.database.prepare('SELECT purpose, expires_at FROM app_attest_challenges WHERE challenge = ?').get(challenge) as { purpose: string; expires_at: number } | undefined;
    return row?.purpose === purpose && row.expires_at > this.now();
  }

  private removeExpiredChallenges() {
    this.database.prepare('DELETE FROM app_attest_challenges WHERE expires_at <= ?').run(this.now());
  }
}

export function createAppAttestAuthorization(env: AppAttestEnv, options: AppAttestOptions = {}): APIAuthorization {
  const teamIdentifier = env.APP_ATTEST_TEAM_ID?.trim();
  const bundleIdentifier = env.APP_ATTEST_BUNDLE_ID?.trim();
  if (!teamIdentifier || !/^[A-Z0-9]{10}$/.test(teamIdentifier) || !bundleIdentifier || !/^[A-Za-z0-9.-]+$/.test(bundleIdentifier)) {
    return unavailableAuthorization('La seguridad App Attest del servicio no está configurada.');
  }
  return new AppAttestAuthorization({
    teamIdentifier,
    bundleIdentifier,
    allowDevelopmentEnvironment: env.APP_ATTEST_ALLOW_DEVELOPMENT === 'true',
  }, { ...options, databasePath: options.databasePath ?? env.APP_ATTEST_DATABASE_PATH });
}
