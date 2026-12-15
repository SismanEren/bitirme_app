import assert from 'node:assert/strict';
import {beforeEach, test} from 'node:test';

const token = 'a'.repeat(64);
const serviceSid = 'VA' + '1'.repeat(32);
const verificationSid = 'VE' + '2'.repeat(32);
const phone = '+905000000000';
const env = {
  VERIFY_SMS_PROBE_TOKEN: token,
  VERIFY_SMS_PROBE_SERVICE_SID: serviceSid,
  VERIFY_SMS_PROBE_API_KEY_SID: 'SK' + '3'.repeat(32),
  VERIFY_SMS_PROBE_API_KEY_SECRET: 'fixture-password',
  VERIFY_SMS_PROBE_TO: phone,
  SUPABASE_URL: 'https://fixture.supabase.co',
  SUPABASE_SERVICE_ROLE_KEY: 'fixture-admin',
};

let handle;
let state;
let providerCalls;
let twilio;
let stateOffline;

globalThis.Deno = {env: {get: (name) => env[name]}, serve: (fn) => { handle = fn; }};
globalThis.fetch = async (url, init) => {
  const target = new URL(url);
  if (target.origin === 'https://verify.twilio.com') {
    const fields = Object.fromEntries(init.body);
    providerCalls.push({path: target.pathname, fields});
    assert.equal(init.method, 'POST');
    assert.equal(init.redirect, 'error');
    return twilio(target.pathname, fields);
  }
  assert.equal(target.origin, env.SUPABASE_URL);
  assert.equal(init.method, 'PATCH');
  assert.equal(init.headers.Authorization, 'Bearer fixture-admin');
  if (stateOffline) throw new Error('mock state timeout');
  const filters = target.searchParams;
  assert.equal(filters.get('id'), 'eq.1');
  assert.equal(filters.get('select'), 'verification_sid');
  if ((filters.get('send_started') === 'eq.false' && state.send_started) ||
      (filters.get('check_started') === 'eq.false' && state.check_started) ||
      (filters.get('verification_sid') === 'is.null' && state.verification_sid !== null) ||
      (filters.get('verification_sid') === 'not.is.null' && state.verification_sid === null)) {
    return Response.json([]);
  }
  Object.assign(state, JSON.parse(init.body));
  return Response.json([{verification_sid: state.verification_sid}]);
};

await import('./twilio_verify_sms_probe.ts');

function acceptedProof(status) {
  return {sid: verificationSid, service_sid: serviceSid, to: phone, channel: 'sms',
    status, valid: status === 'approved'};
}

beforeEach(() => {
  state = {send_started: false, check_started: false, verification_sid: null};
  providerCalls = [];
  stateOffline = false;
  twilio = (path) => Response.json(acceptedProof(
    path.endsWith('/Verifications') ? 'pending' : 'approved',
  ));
});

async function invoke(body, suppliedToken = token) {
  const response = await handle(new Request('https://probe.example', {
    method: 'POST',
    headers: {'x-verify-probe-token': suppliedToken},
    body: JSON.stringify(body),
  }));
  return {status: response.status, ...await response.json()};
}

test('unauthorized requests and caller-selected destinations cannot start the test', async () => {
  assert.equal((await invoke({action: 'send'}, '')).status, 401);
  assert.equal((await invoke({action: 'send', to: '+905000000001'})).status, 400);
  assert.equal(state.send_started, false);
  assert.equal(providerCalls.length, 0);
});

test('check before send uses no check slot', async () => {
  assert.equal((await invoke({action: 'check', code: '012345'})).result, 'check_unavailable');
  assert.equal(state.check_started, false);
  assert.equal(providerCalls.length, 0);
});

test('concurrent sends and checks each reach Twilio once', async () => {
  assert.deepEqual((await Promise.all([invoke({action: 'send'}), invoke({action: 'send'})]))
    .map(({status}) => status).sort(), [200, 409]);
  assert.deepEqual((await Promise.all([invoke({action: 'check', code: '012345'}),
    invoke({action: 'check', code: '012345'})])).map(({status}) => status).sort(), [200, 409]);
  assert.deepEqual(providerCalls, [
    {path: '/v2/Services/' + serviceSid + '/Verifications', fields: {To: phone, Channel: 'sms'}},
    {path: '/v2/Services/' + serviceSid + '/VerificationCheck',
      fields: {VerificationSid: verificationSid, Code: '012345'}},
  ]);
});

test('an unknown send outcome stays claimed and a second send is blocked', async () => {
  twilio = () => { throw Error('mock provider timeout'); };
  assert.equal((await invoke({action: 'send'})).result, 'twilio_outcome_unknown');
  assert.equal((await invoke({action: 'send'})).result, 'send_already_claimed');
  assert.equal((await invoke({action: 'check', code: '012345'})).result, 'check_unavailable');
  assert.equal(providerCalls.length, 1);
});

test('state outage prevents Twilio calls', async () => {
  stateOffline = true;
  assert.equal((await invoke({action: 'send'})).result, 'probe_state_unavailable');
  assert.equal(providerCalls.length, 0);
});

test('a different verification is not reported as success', async () => {
  await invoke({action: 'send'});
  twilio = () => Response.json({...acceptedProof('approved'), sid: 'VE' + '4'.repeat(32)});
  assert.equal((await invoke({action: 'check', code: '012345'})).result, 'unexpected_twilio_response');
  assert.equal((await invoke({action: 'check', code: '012345'})).result, 'check_unavailable');
});

test('a matching check that Twilio has not approved cannot pass', async () => {
  await invoke({action: 'send'});
  twilio = () => Response.json(acceptedProof('pending'));
  assert.deepEqual(await invoke({action: 'check', code: '000000'}),
    {status: 422, result: 'code_not_approved'});
});
