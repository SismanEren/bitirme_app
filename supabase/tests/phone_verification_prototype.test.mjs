import assert from 'node:assert/strict';
import test from 'node:test';
import { createPhoneVerificationPrototype } from './phone_verification_prototype.ts';

const owner = 'test-account-a';
const other = 'test-account-b';
const phone = '+12025550123';
const otherPhone = '+12025550124';
const code = '123456';
const fiveMinutes = 5 * 60 * 1000;
const verificationId = 'VE00000000000000000000000000000001';

function harness() {
  let clock = 0;
  const deliveries = new Map();
  const contacts = new Map();
  const checks = [];
  const attachments = [];
  const deps = {
    now: () => clock,
    authenticate: async (authorization) => {
      if (authorization === 'Bearer fixture-a') return owner;
      if (authorization === 'Bearer fixture-b') return other;
      return null;
    },
    verify: {
      send: async (destination) => {
        const idNumber = (deliveries.size + 1).toString(16).padStart(32, '0');
        const id = 'VE' + idNumber.toUpperCase();
        deliveries.set(id, destination);
        return id;
      },
      check: async (providerId, submittedCode) => {
        checks.push(providerId);
        return {
          providerId,
          phone: deliveries.get(providerId),
          status: submittedCode === code ? 'approved' : 'invalid',
        };
      },
    },
    auth: {
      attachVerifiedPhone: async (accountId, verifiedPhone) => {
        attachments.push({accountId, phone: verifiedPhone});
        contacts.set(accountId, verifiedPhone);
      },
      readContact: async (accountId) => ({
        accountId,
        phone: contacts.get(accountId) ?? null,
        confirmed: contacts.has(accountId),
      }),
    },
  };
  const handle = createPhoneVerificationPrototype(deps);
  async function call(input, bearer = 'fixture-a') {
    const headers = {'content-type': 'application/json'};
    if (bearer) headers.authorization = 'Bearer ' + bearer;
    const response = await handle(new Request('http://localhost/prototype', {
      method: 'POST',
      headers,
      body: JSON.stringify(input),
    }));
    assert.equal(response.headers.get('cache-control'), 'no-store');
    return {status: response.status, body: await response.json()};
  }
  return {
    deps,
    checks,
    deliveries,
    attachments,
    contacts,
    advance: (milliseconds) => { clock += milliseconds; },
    call,
    start: (bearer, number = phone) => call({action: 'start', phone: number}, bearer),
    submit: (requestId, submittedCode = code, bearer) =>
      call({action: 'check', requestId, code: submittedCode}, bearer),
    status: (requestId, bearer) => call({action: 'status', requestId}, bearer),
  };
}

test('a correct code updates only the original account and cannot repeat the write', async () => {
  const fixture = harness();
  const started = await fixture.start();
  assert.equal(started.body.state, 'awaiting_code');
  const id = started.body.requestId;
  assert.deepEqual(await fixture.submit(id), {
    status: 200, body: {state: 'verified', requestId: id},
  });
  assert.equal((await fixture.status(id)).body.state, 'verified');
  assert.equal((await fixture.submit(id)).body.state, 'verified');
  assert.deepEqual(fixture.attachments, [{accountId: owner, phone}]);
  assert.equal(fixture.checks.length, 1);
});

test('an unsigned request or extra account ID cannot enter the verification flow', async () => {
  const fixture = harness();
  assert.equal((await fixture.start(null)).status, 401);
  assert.equal((await fixture.start('unknown-session')).status, 401);
  assert.equal((await fixture.call({action: 'start', phone, accountId: other})).status, 400);
  assert.equal(fixture.deliveries.size, 0);
});

test('a switched account cannot read or use the previous account’s request', async () => {
  const fixture = harness();
  const {body: {requestId}} = await fixture.start();
  const unavailable = {status: 404, body: {state: 'request_not_found'}};
  assert.deepEqual(await fixture.status(requestId, 'fixture-b'), unavailable);
  assert.deepEqual(await fixture.submit(requestId, code, 'fixture-b'), unavailable);
  assert.equal((await fixture.call({
    action: 'check', requestId, code, phone: otherPhone,
  })).status, 400);
  assert.equal(fixture.checks.length, 0);
  assert.equal(fixture.attachments.length, 0);
  assert.equal((await fixture.submit(requestId)).body.state, 'verified');
});

test('one active request reserves the account and target before SMS starts', async () => {
  const fixture = harness();
  const delivery = Promise.withResolvers();
  const sending = Promise.withResolvers();
  fixture.deps.verify.send = () => {
    sending.resolve();
    return delivery.promise;
  };
  const waitingForSms = fixture.start();
  await sending.promise;
  const inProgress = await fixture.start();
  assert.equal(inProgress.body.state, 'sending');
  assert.equal((await fixture.start('fixture-b')).body.state, 'phone_unavailable');
  assert.equal((await fixture.start('fixture-a', otherPhone)).body.state, 'active_request');
  delivery.resolve(verificationId);
  const started = await waitingForSms;
  assert.equal(started.body.requestId, inProgress.body.requestId);
  assert.equal(started.body.state, 'awaiting_code');
});

test('simultaneous code submissions share one provider check and one Auth write', async () => {
  const fixture = harness();
  const {body: {requestId}} = await fixture.start();
  const approval = Promise.withResolvers();
  const checking = Promise.withResolvers();
  const check = fixture.deps.verify.check;
  fixture.deps.verify.check = async (providerId, submittedCode) => {
    checking.resolve();
    await approval.promise;
    return check(providerId, submittedCode);
  };

  const first = fixture.submit(requestId);
  await checking.promise;
  assert.equal((await fixture.submit(requestId)).body.state, 'checking');
  assert.equal((await fixture.submit(requestId, code, 'fixture-b')).status, 404);
  approval.resolve();

  assert.equal((await first).body.state, 'verified');
  assert.equal(fixture.checks.length, 1);
  assert.deepEqual(fixture.attachments, [{accountId: owner, phone}]);
});

test('one verification ID cannot be reused by a second request', async () => {
  const fixture = harness();
  fixture.deps.verify.send = async () => verificationId;
  assert.equal((await fixture.start()).body.state, 'awaiting_code');
  assert.equal((await fixture.start('fixture-b', otherPhone)).body.state, 'provider_uncertain');
  assert.equal(fixture.attachments.length, 0);
});

test('a late SMS response cannot hand its provider attempt to a different account', async () => {
  const fixture = harness();
  const delivery = Promise.withResolvers();
  const sending = Promise.withResolvers();
  fixture.deps.verify.send = () => {
    sending.resolve();
    return delivery.promise;
  };
  const first = fixture.start();
  await sending.promise;
  fixture.advance(fiveMinutes);
  assert.equal((await fixture.start('fixture-b')).body.state, 'phone_unavailable');
  delivery.resolve(verificationId);
  assert.equal((await first).body.state, 'expired');
  assert.equal((await fixture.start('fixture-b')).body.state, 'provider_uncertain');
  assert.equal(fixture.attachments.length, 0);
});

test('wrong codes never attach a phone and the test attempt limit is enforced', async () => {
  const fixture = harness();
  const {body: {requestId}} = await fixture.start();
  for (let i = 0; i < 2; i++) {
    assert.equal((await fixture.submit(requestId, '000000')).body.state, 'invalid_code');
  }
  assert.equal((await fixture.submit(requestId, '000000')).body.state, 'attempts_exhausted');
  assert.equal((await fixture.submit(requestId)).body.state, 'attempts_exhausted');
  assert.equal(fixture.checks.length, 3);
  assert.equal(fixture.attachments.length, 0);
});

test('different provider phone or attempt cannot authorize the original binding', async () => {
  for (const proof of [
    {providerId: verificationId, phone: otherPhone},
    {providerId: 'VE00000000000000000000000000000002', phone},
  ]) {
    const fixture = harness();
    const {body: {requestId}} = await fixture.start();
    fixture.deps.verify.check = async () => ({...proof, status: 'approved'});
    assert.equal((await fixture.submit(requestId)).body.state, 'provider_uncertain');
    assert.equal(fixture.attachments.length, 0);
  }
});

test('an approval received after expiration cannot trigger an Auth update', async () => {
  const fixture = harness();
  const {body: {requestId}} = await fixture.start();
  fixture.deps.verify.check = async (providerId) => {
    fixture.advance(fiveMinutes);
    return {providerId, phone, status: 'approved'};
  };
  assert.equal((await fixture.submit(requestId)).body.state, 'expired');
  assert.equal(fixture.attachments.length, 0);
});

test('a lost provider response remains unverified and never resubmits the code', async () => {
  const fixture = harness();
  const {body: {requestId}} = await fixture.start();
  let checks = 0;
  fixture.deps.verify.check = async () => {
    checks++;
    throw new Error('mock provider timeout');
  };
  assert.equal((await fixture.submit(requestId)).body.state, 'provider_uncertain');
  assert.equal((await fixture.status(requestId)).body.state, 'provider_uncertain');
  assert.equal((await fixture.submit(requestId)).body.state, 'provider_uncertain');
  assert.equal(checks, 1);
  assert.equal(fixture.attachments.length, 0);
});

test('a lost Auth response is recovered by reading the original account only', async () => {
  const fixture = harness();
  const {body: {requestId}} = await fixture.start();
  const attach = fixture.deps.auth.attachVerifiedPhone;
  const read = fixture.deps.auth.readContact;
  fixture.deps.auth.attachVerifiedPhone = async (uid, number) => {
    await attach(uid, number);
    throw new Error('mock response lost after commit');
  };
  fixture.deps.auth.readContact = async () => { throw new Error('mock read unavailable'); };
  assert.equal((await fixture.submit(requestId)).body.state, 'attachment_uncertain');
  fixture.advance(fiveMinutes);
  assert.equal((await fixture.start('fixture-b')).body.state, 'phone_unavailable');
  assert.equal((await fixture.start('fixture-a', otherPhone)).body.state, 'active_request');
  assert.equal((await fixture.status(requestId, 'fixture-b')).status, 404);
  fixture.deps.auth.readContact = read;
  assert.equal((await fixture.status(requestId)).body.state, 'verified');
  assert.deepEqual(fixture.attachments, [{accountId: owner, phone}]);
});

test('an Auth read with mismatched UID or missing confirmation is never success', async () => {
  const fixture = harness();
  const {body: {requestId}} = await fixture.start();
  fixture.deps.auth.readContact = async () => ({accountId: other, phone, confirmed: true});
  assert.equal((await fixture.submit(requestId)).body.state, 'attachment_uncertain');
  fixture.deps.auth.readContact = async () => ({accountId: owner, phone, confirmed: false});
  assert.equal((await fixture.status(requestId)).body.state, 'attachment_uncertain');
  assert.equal(fixture.attachments.length, 1);
});
