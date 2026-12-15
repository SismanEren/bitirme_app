// Temporary Dashboard probe. Reads one Twilio Verify service without sending SMS.
const probeTokenFormat = /^[a-f0-9]{64}$/;
const serviceSidFormat = /^VA[0-9a-f]{32}$/i;
const keySidFormat = /^SK[0-9a-f]{32}$/i;

Deno.serve(async (request) => {
  if (request.method !== 'POST') return result('method_not_allowed', 405);

  const expectedToken = Deno.env.get('VERIFY_ACCESS_PROBE_TOKEN') ?? '';
  const suppliedToken = request.headers.get('x-verify-probe-token') ?? '';
  if (!probeTokenFormat.test(expectedToken) || !probeTokenFormat.test(suppliedToken) ||
      !sameToken(suppliedToken, expectedToken)) {
    return result('unauthorized', 401);
  }

  const serviceSid = Deno.env.get('VERIFY_ACCESS_PROBE_SERVICE_SID') ?? '';
  const keySid = Deno.env.get('VERIFY_ACCESS_PROBE_API_KEY_SID') ?? '';
  const secret = Deno.env.get('VERIFY_ACCESS_PROBE_API_KEY_SECRET') ?? '';
  if (!serviceSidFormat.test(serviceSid) || !keySidFormat.test(keySid) ||
      !/^[!-~]+$/.test(secret)) {
    return result('missing_or_invalid_configuration', 503);
  }

  try {
    const response = await fetch(`https://verify.twilio.com/v2/Services/${serviceSid}`, {
      method: 'GET',
      headers: {
        Authorization: `Basic ${btoa(`${keySid}:${secret}`)}`,
        Accept: 'application/json',
      },
      redirect: 'error',
      signal: AbortSignal.timeout(8_000),
    });
    if (!response.ok) {
      await response.body?.cancel();
      return result('twilio_rejected', 502, response.status);
    }

    const service = await response.json().catch(() => null);
    if (response.status !== 200 || service?.sid !== serviceSid) {
      return result('unexpected_twilio_response', 502);
    }
    return result('verify_service_reachable', 200);
  } catch {
    return result('twilio_unreachable', 502);
  }
});

function sameToken(supplied: string, expected: string): boolean {
  let difference = 0;
  for (let i = 0; i < expected.length; i++) {
    difference |= supplied.charCodeAt(i) ^ expected.charCodeAt(i);
  }
  return difference === 0;
}

function result(code: string, status: number, twilioStatus?: number): Response {
  return Response.json(
    twilioStatus === undefined ? {result: code} : {result: code, twilioStatus},
    {status, headers: {'Cache-Control': 'no-store'}},
  );
}
