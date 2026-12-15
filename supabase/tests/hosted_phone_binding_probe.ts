import { createPhoneVerificationPrototype } from './phone_verification_prototype.ts';

// This project and number are fixed. The request cannot select an existing user
// or supply a phone. NANPA reserves 555-0100 through 555-0199 for fiction.
const projectUrl = 'https://zrujpncyhcijzmkdqylp.supabase.co';
const fictionalPhone = '+12025550141';
const fixtureCode = '728491';
const fixtureVerificationId = 'VE' + '1'.repeat(32);
const uuidFormat = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;

type AuthUser = {
  id: string;
  email?: string;
  phone?: string;
  phone_confirmed_at?: string;
  app_metadata?: { bitirme_binding_probe?: string };
};

Deno.serve(async (request) => {
  if (request.method !== 'POST') return reply({result: 'method_not_allowed'}, 405);

  const adminKey = defaultProjectKey('SUPABASE_SECRET_KEYS');
  const clientKey = defaultProjectKey('SUPABASE_PUBLISHABLE_KEYS');
  if (Deno.env.get('SUPABASE_URL') !== projectUrl ||
      !adminKey.startsWith('sb_secret_') || !clientKey.startsWith('sb_publishable_')) {
    return reply({result: 'probe_configuration_unavailable'}, 503);
  }
  if (!matchesCredential(request.headers.get('apikey') ?? '', adminKey)) {
    return reply({result: 'admin_required'}, 401);
  }
  const input = await request.json().catch(() => null);
  if (input?.action !== 'run' || Object.keys(input).length !== 1) {
    return reply({result: 'invalid_request'}, 400);
  }

  const runId = crypto.randomUUID();
  const users: AuthUser[] = [];
  const sessions = new Map<string, string>();
  let step = 'create_fixtures';
  let writes = 0;
  let passed = false;
  let cleaned = false;

  async function authFetch(
    path: string,
    method: string,
    key: string,
    authorization?: string,
    body?: object,
  ) {
    return fetch(projectUrl + '/auth/v1' + path, {
      method,
      headers: {
        apikey: key,
        ...(authorization ? {Authorization: authorization} : {}),
        'Content-Type': 'application/json',
      },
      body: body ? JSON.stringify(body) : undefined,
      redirect: 'error',
      signal: AbortSignal.timeout(8_000),
    });
  }

  async function admin(path: string, method: string, body?: object) {
    const response = await authFetch(path, method, adminKey, undefined, body);
    if (!response.ok) throw new Error('Admin operation failed');
    return response;
  }

  async function createFixture(suffix: string) {
    const email = `bitirme-phone-probe-${runId}-${suffix}@example.com`;
    const password = crypto.randomUUID() + 'Aa1!';
    const created = await admin('/admin/users', 'POST', {
      email, password, email_confirm: true, app_metadata: {bitirme_binding_probe: runId},
    });
    const user: AuthUser = await created.json();
    if (!uuidFormat.test(user.id) || user.email !== email ||
        user.app_metadata?.bitirme_binding_probe !== runId) {
      throw Error('Unexpected fixture account');
    }
    users.push(user);
    return {user, email, password};
  }

  async function signIn(fixture: {user: AuthUser; email: string; password: string}) {
    const response = await authFetch('/token?grant_type=password', 'POST', clientKey,
      undefined, {email: fixture.email, password: fixture.password});
    if (!response.ok) throw Error('Fixture sign-in failed');
    const session = await response.json();
    if (typeof session.access_token !== 'string' || session.user?.id !== fixture.user.id) {
      throw Error('Unexpected fixture session');
    }
    const bearer = 'Bearer ' + session.access_token;
    sessions.set(bearer, fixture.user.id);
    return bearer;
  }

  async function getFixture(accountId: string): Promise<AuthUser> {
    if (!users.some((user) => user.id === accountId)) throw Error('Invalid fixture');
    const response = await admin('/admin/users/' + accountId, 'GET');
    const user: AuthUser = await response.json();
    if (user.id !== accountId || user.app_metadata?.bitirme_binding_probe !== runId) {
      throw Error('Fixture identity changed');
    }
    return user;
  }

  try {
    const owner = await createFixture('a');
    const other = await createFixture('b');
    step = 'sign_in';
    const ownerAuth = await signIn(owner);
    const otherAuth = await signIn(other);

    const handle = createPhoneVerificationPrototype({
      authenticate: async (authorization) => {
        const expectedId = sessions.get(authorization);
        if (!expectedId) return null;
        const response = await authFetch('/user', 'GET', clientKey, authorization);
        if (!response.ok) return null;
        const user: AuthUser = await response.json();
        return user.id === expectedId ? user.id : null;
      },
      verify: {
        send: async () => fixtureVerificationId,
        check: async (providerId, code) => ({
          providerId,
          phone: fictionalPhone,
          status: code === fixtureCode ? 'approved' : 'invalid',
        }),
      },
      auth: {
        attachVerifiedPhone: async (accountId, phone) => {
          if (accountId !== owner.user.id || phone !== fictionalPhone) {
            throw Error('Unexpected account or phone');
          }
          const current = await getFixture(accountId);
          if (current.phone) throw Error('Fixture already has a phone');
          writes++;
          await admin('/admin/users/' + accountId, 'PUT', {phone, phone_confirm: true});
        },
        readContact: async (accountId) => {
          const user = await getFixture(accountId);
          return {
            accountId: user.id,
            phone: user.phone ? '+' + user.phone.replace(/^\+/, '') : null,
            confirmed: typeof user.phone_confirmed_at === 'string' &&
              Number.isFinite(Date.parse(user.phone_confirmed_at)),
          };
        },
      },
      now: Date.now,
    });
    const invoke = (authorization: string, body: object) => handle(new Request(projectUrl, {
      method: 'POST', headers: {Authorization: authorization}, body: JSON.stringify(body),
    }));

    step = 'start';
    const start = await invoke(ownerAuth, {action: 'start', phone: fictionalPhone});
    const started = await start.json();
    if (start.status !== 200 || started.state !== 'awaiting_code' ||
        !uuidFormat.test(started.requestId)) throw Error('Could not start binding');
    const check = {action: 'check', requestId: started.requestId, code: fixtureCode};

    step = 'account_isolation';
    const foreign = await invoke(otherAuth, check);
    if (foreign.status !== 404 ||
        (await getFixture(owner.user.id)).phone || (await getFixture(other.user.id)).phone) {
      throw Error('Unexpected cross-account result');
    }

    step = 'owner_binding';
    const success = await invoke(ownerAuth, check);
    if (success.status !== 200 || (await success.json()).state !== 'verified') {
      throw Error('Could not confirm the owner phone');
    }
    const replay = await invoke(ownerAuth, check);
    if ((await replay.json()).state !== 'verified' || writes !== 1 ||
        (await getFixture(other.user.id)).phone) {
      throw Error('Unexpected replay or other account result');
    }
    passed = true;
  } catch {
    // Return only the phase. Auth responses contain fixture credentials.
  } finally {
    const results = await Promise.allSettled(users.map(async (user) => {
      await getFixture(user.id);
      await admin('/admin/users/' + user.id, 'DELETE');
      const readBack = await authFetch('/admin/users/' + user.id, 'GET', adminKey);
      if (readBack.status !== 404) throw Error('Fixture still exists');
    }));
    cleaned = users.length === 2 && results.every((result) => result.status === 'fulfilled');
  }

  if (!passed || !cleaned) {
    return reply({result: 'probe_failed', step: passed ? 'cleanup' : step, runId}, 502);
  }
  return reply({
    result: 'same_account_phone_confirmed',
    otherAccountBlocked: true,
    repeatedWriteBlocked: true,
    fixtureAccountsRemoved: true,
  }, 200);
});

function defaultProjectKey(name: string): string {
  try {
    const key = JSON.parse(Deno.env.get(name) ?? '{}')?.default;
    return typeof key === 'string' ? key : '';
  } catch {
    return '';
  }
}

function matchesCredential(supplied: string, expected: string): boolean {
  if (supplied.length !== expected.length) return false;
  let difference = 0;
  for (let index = 0; index < expected.length; index++) {
    difference |= supplied.charCodeAt(index) ^ expected.charCodeAt(index);
  }
  return difference === 0;
}

function reply(data: object, status: number) {
  return Response.json(data, {status, headers: {'Cache-Control': 'no-store'}});
}
