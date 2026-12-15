// Temporary Dashboard probe for one send and one code check.
const tokenFormat = /^[0-9a-f]{64}$/;
const verificationSidFormat = /^VE[0-9a-f]{32}$/i;

Deno.serve(async (request) => {
  if (request.method !== 'POST') return reply('method_not_allowed', 405);

  const expected = Deno.env.get('VERIFY_SMS_PROBE_TOKEN') ?? '';
  const supplied = request.headers.get('x-verify-probe-token') ?? '';
  if (!tokenFormat.test(expected) || !tokenFormat.test(supplied) ||
      !sameToken(supplied, expected)) return reply('unauthorized', 401);

  const input = await request.json().catch(() => null);
  const send = input?.action === 'send' && Object.keys(input).length === 1;
  const check = input?.action === 'check' && Object.keys(input).length === 2 &&
    typeof input.code === 'string' && /^[0-9]{4,10}$/.test(input.code);
  if (!send && !check) return reply('invalid_request', 400);

  const serviceSid = Deno.env.get('VERIFY_SMS_PROBE_SERVICE_SID') ?? '';
  const keySid = Deno.env.get('VERIFY_SMS_PROBE_API_KEY_SID') ?? '';
  const secret = Deno.env.get('VERIFY_SMS_PROBE_API_KEY_SECRET') ?? '';
  const phone = Deno.env.get('VERIFY_SMS_PROBE_TO') ?? '';
  const project = Deno.env.get('SUPABASE_URL') ?? '';
  const roleKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? '';
  if (!/^VA[0-9a-f]{32}$/i.test(serviceSid) ||
      !/^SK[0-9a-f]{32}$/i.test(keySid) || !/^[!-~]+$/.test(secret) ||
      !/^\+90[0-9]{10}$/.test(phone) ||
      !/^https:\/\/[a-z0-9]+\.supabase\.co$/.test(project) || !roleKey) {
    return reply('missing_or_invalid_configuration', 503);
  }

  // PostgreSQL grants a slot to at most one request across all Edge instances.
  async function updateState(filter: string, values: Record<string, unknown>) {
    const response = await fetch(
      `${project}/rest/v1/twilio_verify_sms_probe_state?id=eq.1&${filter}&select=verification_sid`,
      {
        method: 'PATCH',
        headers: {
          apikey: roleKey,
          Authorization: `Bearer ${roleKey}`,
          'Content-Type': 'application/json',
          Prefer: 'return=representation',
        },
        body: JSON.stringify(values),
        redirect: 'error',
        signal: AbortSignal.timeout(8_000),
      },
    );
    if (!response.ok) throw new Error('state unavailable');
    const rows: unknown = await response.json();
    if (!Array.isArray(rows) || rows.length > 1 ||
        (rows.length === 1 && !Object.hasOwn(rows[0] ?? {}, 'verification_sid'))) {
      throw new Error('unexpected state response');
    }
    return rows[0] ?? null;
  }

  let slot;
  try {
    slot = send
      ? await updateState('send_started=eq.false', {send_started: true})
      : await updateState('check_started=eq.false&verification_sid=not.is.null', {check_started: true});
  } catch {
    return reply('probe_state_unavailable', 503);
  }
  if (!slot) return reply(send ? 'send_already_claimed' : 'check_unavailable', 409);

  const storedSid = slot.verification_sid;
  if (!send && (typeof storedSid !== 'string' || !verificationSidFormat.test(storedSid))) {
    return reply('probe_state_unavailable', 503);
  }
  const endpoint = send ? 'Verifications' : 'VerificationCheck';
  const body = new URLSearchParams(send
    ? {To: phone, Channel: 'sms'}
    : {VerificationSid: storedSid, Code: input.code});

  let proof;
  try {
    const response = await fetch(`https://verify.twilio.com/v2/Services/${serviceSid}/${endpoint}`, {
      method: 'POST',
      headers: {
        Authorization: `Basic ${btoa(`${keySid}:${secret}`)}`,
        'Content-Type': 'application/x-www-form-urlencoded',
      },
      body,
      redirect: 'error',
      signal: AbortSignal.timeout(8_000),
    });
    if (!response.ok) return reply('twilio_rejected', 502, response.status);
    proof = await response.json();
  } catch {
    return reply('twilio_outcome_unknown', 502);
  }

  if (proof?.service_sid !== serviceSid || proof?.to !== phone ||
      proof?.channel !== 'sms' || typeof proof?.sid !== 'string' ||
      !verificationSidFormat.test(proof.sid) || (!send && proof.sid !== storedSid)) {
    return reply('unexpected_twilio_response', 502);
  }
  if (!send) {
    return proof.status === 'approved' && proof.valid === true
      ? reply('code_accepted', 200)
      : reply('code_not_approved', 422);
  }
  if (proof.status !== 'pending') return reply('unexpected_twilio_response', 502);

  try {
    const saved = await updateState('verification_sid=is.null', {verification_sid: proof.sid});
    if (saved?.verification_sid !== proof.sid) throw new Error('send not recorded');
  } catch {
    return reply('send_result_not_recorded', 503);
  }
  return reply('sms_requested', 200);
});

function sameToken(supplied: string, expected: string): boolean {
  let difference = 0;
  for (let index = 0; index < expected.length; index++) {
    difference |= supplied.charCodeAt(index) ^ expected.charCodeAt(index);
  }
  return difference === 0;
}

function reply(result: string, status: number, twilioStatus?: number): Response {
  return Response.json(
    twilioStatus === undefined ? {result} : {result, twilioStatus},
    {status, headers: {'Cache-Control': 'no-store'}},
  );
}
