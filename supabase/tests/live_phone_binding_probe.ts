// Temporary whole-flow experiment for one test account in bitirme-auth-test.
const project = 'https://zrujpncyhcijzmkdqylp.supabase.co';
const fixtureEmail = 'bitirme-phone-live-probe@example.com';
const uuid = /^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/i;
const verificationSid = /^VE[a-f0-9]{32}$/i;

Deno.serve(async (request) => {
  if (request.method !== 'POST') return reply('method_not_allowed', 405);
  const authorization = request.headers.get('Authorization') ?? '';
  if (!/^Bearer eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$/.test(authorization)) {
    return reply('sign_in_required', 401);
  }
  const input = await request.json().catch(() => null);
  const action = input?.action;
  const validInput = action === 'check'
    ? Object.keys(input).length === 2 && typeof input.code === 'string' && /^[0-9]{4,10}$/.test(input.code)
    : (action === 'send' || action === 'status') && Object.keys(input).length === 1;
  if (!validInput) return reply('invalid_request', 400);

  const publicKey = defaultKey('SUPABASE_PUBLISHABLE_KEYS');
  const adminKey = defaultKey('SUPABASE_SECRET_KEYS');
  const owner = Deno.env.get('VERIFY_BIND_PROBE_OWNER_UID') ?? '';
  const phone = Deno.env.get('VERIFY_BIND_PROBE_TO') ?? '';
  const service = Deno.env.get('VERIFY_BIND_PROBE_SERVICE_SID') ?? '';
  const key = Deno.env.get('VERIFY_BIND_PROBE_API_KEY_SID') ?? '';
  const secret = Deno.env.get('VERIFY_BIND_PROBE_API_KEY_SECRET') ?? '';
  if (Deno.env.get('SUPABASE_URL') !== project || !publicKey.startsWith('sb_publishable_') ||
      !adminKey.startsWith('sb_secret_') || !uuid.test(owner) ||
      !/^\+90[0-9]{10}$/.test(phone) || !/^VA[a-f0-9]{32}$/i.test(service) ||
      !/^SK[a-f0-9]{32}$/i.test(key) || !/^[!-~]+$/.test(secret)) {
    return reply('probe_configuration_unavailable', 503);
  }

  async function fetchJson(url: string, init: RequestInit) {
    const response = await fetch(url, {...init, redirect: 'error', signal: AbortSignal.timeout(8_000)});
    return {ok: response.ok, status: response.status, data: await response.json().catch(() => null)};
  }

  async function adminUser(update?: object) {
    const response = await fetchJson(project + '/auth/v1/admin/users/' + owner, {
      method: update ? 'PUT' : 'GET',
      headers: {apikey: adminKey, 'Content-Type': 'application/json'},
      body: update ? JSON.stringify(update) : undefined,
    });
    const user = response.data;
    if (!response.ok || user?.id !== owner || user.email !== fixtureEmail) {
      throw Error('Unexpected fixture account');
    }
    return user;
  }

  async function state(filter: string, changes?: object) {
    const response = await fetchJson(project + '/rest/v1/live_phone_binding_probe_state?id=eq.1&' +
      filter + '&select=owner_user_id,verification_sid,phase', {
      method: changes ? 'PATCH' : 'GET',
      headers: {apikey: adminKey, 'Content-Type': 'application/json', Prefer: 'return=representation'},
      body: changes ? JSON.stringify(changes) : undefined,
    });
    if (!response.ok || !Array.isArray(response.data) || response.data.length > 1) {
      throw Error('State unavailable');
    }
    return response.data[0] ?? null;
  }

  async function twilio(endpoint: string, fields: Record<string, string>) {
    return fetchJson(`https://verify.twilio.com/v2/Services/${service}/${endpoint}`, {
      method: 'POST',
      headers: {
        Authorization: 'Basic ' + btoa(key + ':' + secret),
        'Content-Type': 'application/x-www-form-urlencoded',
      },
      body: new URLSearchParams(fields),
    });
  }

  function matchingProof(proof: Record<string, unknown> | null) {
    return proof?.service_sid === service && proof.to === phone && proof.channel === 'sms' &&
      typeof proof.sid === 'string' && verificationSid.test(proof.sid);
  }

  const ownFilter = 'owner_user_id=eq.' + owner;
  const inWindow = () => '&deadline=gt.' + new Date().toISOString();
  let step = 'authorization';
  try {
    const caller = await fetchJson(project + '/auth/v1/user', {
      method: 'GET', headers: {apikey: publicKey, Authorization: authorization},
    });
    if (!caller.ok) return reply('sign_in_required', 401);
    if (caller.data?.id !== owner || caller.data?.email !== fixtureEmail) {
      return reply('probe_account_required', 403);
    }

    step = 'state';
    if (action === 'status') {
      const row = await state('or=(phase.eq.ready,owner_user_id.eq.' + owner + ')');
      switch (row?.phase) {
        case 'ready': return reply('ready_to_send', 200);
        case 'pending': return reply('sms_requested', 200);
        case 'sending': return reply('send_result_unknown', 503);
        case 'checking': return reply('code_result_unknown', 503);
        case 'writing':
        case 'verified': return await confirmWritten();
        default: return reply('probe_state_unavailable', 503);
      }
    }

    step = 'fixture';
    if ((await adminUser()).phone) return reply('fixture_already_has_phone', 409);

    if (action === 'send') {
      step = 'send_claim';
      const claimed = await state('phase=eq.ready' + inWindow(), {phase: 'sending', owner_user_id: owner});
      if (claimed?.owner_user_id !== owner || claimed.phase !== 'sending') {
        return reply('send_unavailable', 409);
      }
      step = 'twilio_send';
      const sms = await twilio('Verifications', {To: phone, Channel: 'sms'});
      if (!sms.ok) return reply('twilio_rejected', 502, sms.status);
      if (!matchingProof(sms.data) || sms.data.status !== 'pending') {
        return reply('unexpected_twilio_response', 502);
      }
      step = 'save_send';
      const saved = await state(ownFilter + '&phase=eq.sending', {
        phase: 'pending', verification_sid: sms.data.sid,
      });
      return saved?.verification_sid === sms.data.sid
        ? reply('sms_requested', 200)
        : reply('send_result_unknown', 503);
    }

    step = 'check_claim';
    const claimed = await state(ownFilter + '&phase=eq.pending' + inWindow(), {phase: 'checking'});
    const sid = claimed?.verification_sid;
    if (typeof sid !== 'string' || !verificationSid.test(sid)) return reply('check_unavailable', 409);
    step = 'twilio_check';
    const checked = await twilio('VerificationCheck', {VerificationSid: sid, Code: input.code});
    if (!checked.ok) return reply('twilio_rejected', 502, checked.status);
    if (!matchingProof(checked.data) || checked.data.sid !== sid) {
      return reply('unexpected_twilio_response', 502);
    }
    if (checked.data.status !== 'approved' || checked.data.valid !== true) {
      return reply('code_not_approved', 422);
    }
    step = 'auth_write_claim';
    if ((await state(ownFilter + '&phase=eq.checking' + inWindow(), {phase: 'writing'}))?.phase !== 'writing') {
      return reply('phone_write_unavailable', 409);
    }
    step = 'auth_write';
    if ((await adminUser()).phone) return reply('fixture_already_has_phone', 409);
    try {
      await adminUser({phone, phone_confirm: true});
    } catch {
      // A lost response can still mean the write succeeded. Read it back.
    }
    step = 'auth_readback';
    return await confirmWritten();
  } catch {
    return reply('probe_outcome_unknown', 503, undefined, step);
  }

  async function confirmWritten() {
    const fresh = await adminUser();
    const confirmed = typeof fresh.phone_confirmed_at === 'string' &&
      Number.isFinite(Date.parse(fresh.phone_confirmed_at));
    if (!confirmed || typeof fresh.phone !== 'string' ||
        '+' + fresh.phone.replace(/^\+/, '') !== phone) return reply('phone_outcome_unknown', 503);
    // The current Auth read is the proof. A failed state update cannot justify a second write.
    await state(ownFilter + '&phase=eq.writing', {phase: 'verified'}).catch(() => null);
    return reply('same_account_phone_confirmed', 200);
  }
});

function defaultKey(name: string): string {
  try {
    const key = JSON.parse(Deno.env.get(name) ?? '{}')?.default;
    return typeof key === 'string' ? key : '';
  } catch {
    return '';
  }
}

function reply(result: string, status: number, twilioStatus?: number, step?: string) {
  return Response.json({
    result,
    ...(twilioStatus !== undefined ? {twilioStatus} : {}),
    ...(step !== undefined ? {step} : {}),
  }, {status, headers: {'Cache-Control': 'no-store'}});
}
