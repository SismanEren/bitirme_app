import assert from 'node:assert/strict';
import {beforeEach, test} from 'node:test';

const project = 'https://zrujpncyhcijzmkdqylp.supabase.co';
const owner = '00000000-0000-4000-8000-000000000012';
const other = '00000000-0000-4000-8000-000000000013';
const email = 'bitirme-phone-live-probe@example.com';
const phone = '+905000000000';
const service = 'VA' + '1'.repeat(32);
const sid = 'VE' + '2'.repeat(32);
const signedOwner = 'Bearer eyJfixture.owner.signature';
const signedOther = 'Bearer eyJfixture.other.signature';
const env = {
  SUPABASE_URL: project,
  SUPABASE_SECRET_KEYS: '{"default":"sb_secret_fixture"}',
  SUPABASE_PUBLISHABLE_KEYS: '{"default":"sb_publishable_fixture"}',
  VERIFY_BIND_PROBE_OWNER_UID: owner,
  VERIFY_BIND_PROBE_TO: phone,
  VERIFY_BIND_PROBE_SERVICE_SID: service,
  VERIFY_BIND_PROBE_API_KEY_SID: 'SK' + '3'.repeat(32),
  VERIFY_BIND_PROBE_API_KEY_SECRET: 'fixture-only',
};

let handler;
let rows;
let contact;
let calls;
let proofChanges;
let dropWriteResponse;
let expired;
let sendTimeout;

globalThis.Deno = {env: {get: (name) => env[name]}, serve: (fn) => { handler = fn; }};
globalThis.fetch = async (url, init) => {
  const target = new URL(url);
  if (target.host === 'verify.twilio.com') {
    const send = target.pathname.endsWith('/Verifications');
    calls.push(send ? 'send' : 'check');
    assert.deepEqual(Object.fromEntries(init.body), send
      ? {To: phone, Channel: 'sms'}
      : {VerificationSid: sid, Code: '012345'});
    if (send && sendTimeout) throw Error('mock provider timeout');
    return Response.json({status: send ? 'pending' : 'approved', valid: !send,
      sid, service_sid: service, to: phone, channel: 'sms', ...(!send ? proofChanges : {})});
  }
  assert.equal(target.origin, project);
  if (target.pathname === '/auth/v1/user') {
    assert.equal(init.headers.apikey, 'sb_publishable_fixture');
    return init.headers.Authorization === signedOwner
      ? Response.json({id: owner, email})
      : Response.json({id: other, email: 'other@example.com'});
  }
  assert.equal(init.headers.apikey, 'sb_secret_fixture');
  if (target.pathname.startsWith('/auth/v1/admin/users/')) {
    assert.equal(target.pathname, '/auth/v1/admin/users/' + owner);
    if (init.method === 'PUT') {
      calls.push('write');
      assert.deepEqual(JSON.parse(init.body), {phone, phone_confirm: true});
      contact = {...contact, phone: phone.slice(1), phone_confirmed_at: '2026-12-09T10:00:00Z'};
      if (dropWriteResponse) throw Error('mock write response lost');
    }
    return Response.json(contact);
  }
  assert.equal(target.pathname, '/rest/v1/live_phone_binding_probe_state');
  const query = target.searchParams;
  if ((query.has('deadline') && expired) ||
      (query.has('phase') && query.get('phase') !== 'eq.' + rows.phase) ||
      (query.has('owner_user_id') && query.get('owner_user_id') !== 'eq.' + rows.owner_user_id)) {
    return Response.json([]);
  }
  if (init.method === 'PATCH') Object.assign(rows, JSON.parse(init.body));
  return Response.json([rows]);
};

await import('./live_phone_binding_probe.ts');

beforeEach(() => {
  rows = {owner_user_id: null, phase: 'ready', verification_sid: null};
  contact = {id: owner, email, phone: ''};
  calls = [];
  proofChanges = {};
  dropWriteResponse = false;
  expired = false;
  sendTimeout = false;
});

async function invoke(action, {auth = signedOwner, ...extra} = {}) {
  const response = await handler(new Request(project, {
    method: 'POST', headers: {Authorization: auth}, body: JSON.stringify({action, ...extra}),
  }));
  return {status: response.status, ...await response.json()};
}

test('a caller cannot supply a phone or use a different or missing account', async () => {
  assert.equal((await invoke('send', {auth: ''})).status, 401);
  assert.equal((await invoke('send', {auth: signedOther})).status, 403);
  assert.equal((await invoke('send', {phone})).status, 400);
  assert.deepEqual(calls, []);
});

test('concurrent sends and checks cause one SMS and one write for the owner', async () => {
  assert.equal((await invoke('status')).result, 'ready_to_send');
  assert.deepEqual((await Promise.all([invoke('send'), invoke('send')]))
    .map(({status}) => status).sort(), [200, 409]);
  assert.equal((await invoke('check', {auth: signedOther, code: '012345'})).status, 403);
  assert.deepEqual((await Promise.all([invoke('check', {code: '012345'}),
    invoke('check', {code: '012345'})])).map(({status}) => status).sort(), [200, 409]);
  assert.equal((await invoke('status')).result, 'same_account_phone_confirmed');
  assert.deepEqual(calls, ['send', 'check', 'write']);
});

test('mismatched or unapproved provider proof never writes the account', async () => {
  for (const proof of [{sid: 'VE' + '4'.repeat(32)}, {status: 'pending', valid: false}]) {
    rows = {owner_user_id: null, phase: 'ready', verification_sid: null};
    proofChanges = proof;
    assert.equal((await invoke('send')).status, 200);
    assert.notEqual((await invoke('check', {code: '012345'})).status, 200);
  }
  assert.equal(calls.includes('write'), false);
});

test('lost Auth reply is reconciled with a fresh read; replay performs no write', async () => {
  await invoke('send');
  dropWriteResponse = true;
  assert.equal((await invoke('check', {code: '012345'})).result, 'same_account_phone_confirmed');
  assert.equal((await invoke('check', {code: '012345'})).status, 409);
  assert.deepEqual(calls, ['send', 'check', 'write']);
});

test('unknown SMS response does not allow another send', async () => {
  sendTimeout = true;
  assert.equal((await invoke('send')).result, 'probe_outcome_unknown');
  assert.equal((await invoke('status')).result, 'send_result_unknown');
  assert.equal((await invoke('send')).status, 409);
  assert.deepEqual(calls, ['send']);
});

test('an expired window and a preexisting phone block sending', async () => {
  expired = true;
  assert.equal((await invoke('send')).status, 409);
  expired = false;
  contact.phone = '905000000001';
  assert.equal((await invoke('send')).result, 'fixture_already_has_phone');
  assert.deepEqual(calls, []);
});
