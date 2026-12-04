import test from 'node:test';
import assert from 'node:assert/strict';
import { createAppAttestAuthorization, canonicalRequestPayload } from '../backend/app-attest.ts';
import { localDevelopmentAuthorization } from '../backend/auth.ts';

const env={APP_ATTEST_TEAM_ID:'4W35C7DD8B',APP_ATTEST_BUNDLE_ID:'com.gustavogonzalez.fuelpilot',APP_ATTEST_ALLOW_DEVELOPMENT:'true'};
let now=1_000_000;
const verifier={
  verifyAttestation({keyId}:{keyId:string}) { return {keyId,publicKey:'test-public-key'}; },
  verifyAssertion({payload,signCount}:{payload:string;signCount:number}) { assert.match(payload,/^GET\n\/api\/stations\nlat=-35\.28&lon=149\.13&fuel=U91&radius=10\n/); return {signCount:signCount+1}; },
};

test('App Attest registers a device and consumes each signed request challenge once',async()=>{
  const auth=createAppAttestAuthorization(env,{databasePath:':memory:',now:()=>now,verifier});
  const issue=await auth.handleBootstrap(new Request('http://localhost/api/auth/challenge?purpose=attestation'));
  assert.equal(issue?.status,200); const challenge=String(issue?.body.challenge);
  const registration=await auth.handleBootstrap(new Request('http://localhost/api/auth/attest',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({challenge,keyId:'a'.repeat(32),attestation:Buffer.alloc(48, 7).toString('base64')})}));
  assert.equal(registration?.status,204);
  const requestChallenge=await auth.handleBootstrap(new Request('http://localhost/api/auth/challenge?purpose=request'));
  const requestURL='http://localhost/api/stations?lat=-35.28&lon=149.13&fuel=U91&radius=10';
  const request=new Request(requestURL,{headers:{'X-FuelPilot-Key-Id':'a'.repeat(32),'X-FuelPilot-Assertion':Buffer.from('assertion').toString('base64'),'X-FuelPilot-Challenge':String(requestChallenge?.body.challenge)}});
  assert.equal(await auth.authorize(request),null);
  assert.equal((await auth.authorize(request))?.status,401);
});

test('App Attest signature covers the exact path and query string',()=>{
  const request=new Request('https://api.example/api/stations?fuel=U91&lat=-35.28');
  assert.equal(canonicalRequestPayload(request,'challenge'),'GET\n/api/stations\nfuel=U91&lat=-35.28\nchallenge');
});

test('unconfigured API authorization fails closed',async()=>{
  const auth=createAppAttestAuthorization({},{databasePath:':memory:'});
  assert.equal((await auth.authorize(new Request('http://localhost/api/stations')))?.status,503);
});

test('explicit local development guard rejects public callers',async()=>{
  const token='development-test-token-that-is-not-a-secret';
  const auth=localDevelopmentAuthorization(token);
  const headers={'x-fuelpilot-client-ip':'192.168.1.20','x-fuelpilot-development-token':token};
  assert.equal(await auth.authorize(new Request('http://localhost/api/stations',{headers})),null);
  assert.equal(await auth.authorize(new Request('http://localhost/api/stations',{headers:{...headers,'x-fuelpilot-client-ip':'100.72.95.5'}})),null);
  assert.equal(await auth.authorize(new Request('http://localhost/api/stations',{headers:{...headers,'x-fuelpilot-client-ip':'fdf1:7ce7:1480::1'}})),null);
  assert.equal((await auth.authorize(new Request('http://localhost/api/stations',{headers:{'x-fuelpilot-client-ip':'192.168.1.20'}})))?.status,401);
  assert.equal((await auth.authorize(new Request('http://localhost/api/stations',{headers:{'x-fuelpilot-client-ip':'203.0.113.20'}})))?.status,403);
});
