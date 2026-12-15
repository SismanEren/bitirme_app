// Local prototype. Both external clients are supplied by the test fixture.
type VerifiedContact = {
  accountId: string;
  phone: string | null;
  confirmed: boolean;
};

type CodeCheck = {
  providerId: string;
  phone: string;
  status: 'approved' | 'invalid' | 'expired';
};

export interface PrototypeDependencies {
  authenticate(authorization: string): Promise<string | null>;
  verify: {
    send(phone: string): Promise<string>;
    check(providerId: string, code: string): Promise<CodeCheck>;
  };
  auth: {
    attachVerifiedPhone(accountId: string, phone: string): Promise<void>;
    readContact(accountId: string): Promise<VerifiedContact | null>;
  };
  now(): number;
}

type State =
  | 'sending'
  | 'awaiting_code'
  | 'checking'
  | 'provider_uncertain'
  | 'applying'
  | 'attachment_uncertain'
  | 'verified'
  | 'expired'
  | 'attempts_exhausted';

type Attempt = {
  id: string;
  accountId: string;
  phone: string;
  expiresAt: number;
  state: State;
  checks: number;
  providerId?: string;
};

const prototypeLifetimeMs = 5 * 60 * 1000;
const prototypeMaximumChecks = 3;
const phoneFormat = /^\+[1-9][0-9]{1,14}$/;
const codeFormat = /^[0-9]{6}$/;
const requestIdFormat = /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/;
const providerIdFormat = /^VE[0-9a-f]{32}$/i;

export function createPhoneVerificationPrototype(deps: PrototypeDependencies) {
  const attempts = new Map<string, Attempt>();
  const usedProviderIds = new Set<string>();

  function expireIfSafe(attempt: Attempt, providerCallSettled = false): boolean {
    const providerCallInFlight = attempt.state === 'sending' || attempt.state === 'checking';
    // An Auth request may still commit after its response is lost. Prevent
    // a new attachment for that account or number until it is reconciled.
    const canExpire = attempt.state !== 'applying' &&
      attempt.state !== 'attachment_uncertain' && attempt.state !== 'verified' &&
      (!providerCallInFlight || providerCallSettled);
    if (canExpire && deps.now() >= attempt.expiresAt) {
      attempt.state = 'expired';
    }
    return attempt.state === 'expired';
  }

  function isActive(attempt: Attempt): boolean {
    expireIfSafe(attempt);
    return attempt.state !== 'expired' && attempt.state !== 'verified';
  }

  function result(attempt: Attempt): Response {
    return reply(attempt.state, attempt.id);
  }

  async function readAttachment(attempt: Attempt): Promise<Response> {
    const expected = await deps.auth.readContact(attempt.accountId)
      .catch(() => null);
    if (expected?.accountId === attempt.accountId &&
        expected.phone === attempt.phone && expected.confirmed) {
      attempt.state = 'verified';
      return result(attempt);
    }
    return reply('attachment_uncertain', attempt.id);
  }

  async function start(accountId: string, phone: string): Promise<Response> {
    // A single JS process can claim an account/number before awaiting any
    // network calls. A deployed implementation needs an atomic shared store.
    for (const attempt of attempts.values()) {
      if (!isActive(attempt)) continue;
      if (attempt.accountId === accountId) {
        return attempt.phone === phone
          ? result(attempt)
          : reply('active_request', undefined, 409);
      }
      if (attempt.phone === phone) {
        return reply('phone_unavailable', undefined, 409);
      }
    }

    const attempt: Attempt = {
      id: crypto.randomUUID(),
      accountId,
      phone,
      expiresAt: deps.now() + prototypeLifetimeMs,
      state: 'sending',
      checks: 0,
    };
    attempts.set(attempt.id, attempt);
    try {
      const providerId = (await deps.verify.send(phone)).toUpperCase();
      if (!providerIdFormat.test(providerId) || usedProviderIds.has(providerId)) {
        if (!expireIfSafe(attempt, true)) attempt.state = 'provider_uncertain';
        return result(attempt);
      }
      usedProviderIds.add(providerId);
      if (expireIfSafe(attempt, true)) return result(attempt);
      attempt.providerId = providerId;
      attempt.state = 'awaiting_code';
    } catch {
      if (!expireIfSafe(attempt, true)) attempt.state = 'provider_uncertain';
    }
    return result(attempt);
  }

  async function status(attempt: Attempt): Promise<Response> {
    expireIfSafe(attempt);
    if (attempt.state === 'attachment_uncertain' || attempt.state === 'verified') {
      return readAttachment(attempt);
    }
    return result(attempt);
  }

  async function check(attempt: Attempt, code: string): Promise<Response> {
    expireIfSafe(attempt);
    const providerId = attempt.providerId;
    if (attempt.state !== 'awaiting_code' || !providerId) return status(attempt);

    attempt.state = 'checking';
    attempt.checks++;
    let proof: CodeCheck;
    try {
      proof = await deps.verify.check(providerId, code);
    } catch {
      if (!expireIfSafe(attempt, true)) attempt.state = 'provider_uncertain';
      return result(attempt);
    }

    if (expireIfSafe(attempt, true)) return result(attempt);
    if (proof.providerId.toUpperCase() !== providerId || proof.phone !== attempt.phone) {
      attempt.state = 'provider_uncertain';
      return result(attempt);
    }
    if (proof.status === 'expired') {
      attempt.state = 'expired';
      return result(attempt);
    }
    if (proof.status === 'invalid') {
      attempt.state = attempt.checks >= prototypeMaximumChecks
        ? 'attempts_exhausted'
        : 'awaiting_code';
      return attempt.state === 'attempts_exhausted'
        ? result(attempt)
        : reply('invalid_code', attempt.id);
    }
    if (proof.status !== 'approved') {
      attempt.state = 'provider_uncertain';
      return result(attempt);
    }

    // Take the owner and target only from the server's original record.
    attempt.state = 'applying';
    try {
      await deps.auth.attachVerifiedPhone(attempt.accountId, attempt.phone);
    } catch {
      // Verify the effective state. A failed response does not mean rollback.
    }
    attempt.state = 'attachment_uncertain';
    return readAttachment(attempt);
  }

  return async function handle(request: Request): Promise<Response> {
    if (request.method !== 'POST') return reply('method_not_allowed', undefined, 405);

    const authorization = request.headers.get('authorization');
    if (!authorization) return reply('sign_in_required', undefined, 401);
    let accountId: string | null;
    try {
      accountId = await deps.authenticate(authorization);
    } catch {
      return reply('authentication_unavailable', undefined, 503);
    }
    if (!accountId) return reply('sign_in_required', undefined, 401);

    const input: unknown = await request.json().catch(() => null);
    if (!isObject(input)) return reply('invalid_request', undefined, 400);

    if (input.action === 'start' &&
        hasExactFields(input, ['action', 'phone']) &&
        typeof input.phone === 'string' && phoneFormat.test(input.phone)) {
      return start(accountId, input.phone);
    }
    if (!hasValidLookup(input)) return reply('invalid_request', undefined, 400);

    const attempt = attempts.get(input.requestId);
    if (!attempt || attempt.accountId !== accountId) {
      return reply('request_not_found', undefined, 404);
    }
    return input.action === 'check' ? check(attempt, input.code) : status(attempt);
  };
}

function isObject(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}

function hasExactFields(value: Record<string, unknown>, fields: string[]): boolean {
  return Object.keys(value).length === fields.length &&
    fields.every((field) => Object.hasOwn(value, field));
}

function hasValidLookup(value: Record<string, unknown>): value is
  | {action: 'status'; requestId: string}
  | {action: 'check'; requestId: string; code: string} {
  if (typeof value.requestId !== 'string' || !requestIdFormat.test(value.requestId)) {
    return false;
  }
  if (value.action === 'status') return hasExactFields(value, ['action', 'requestId']);
  return value.action === 'check' && hasExactFields(value, ['action', 'requestId', 'code']) &&
    typeof value.code === 'string' && codeFormat.test(value.code);
}

function reply(state: string, requestId?: string, status = 200): Response {
  return Response.json(
    requestId ? {state, requestId} : {state},
    {status, headers: {'Cache-Control': 'no-store'}},
  );
}
