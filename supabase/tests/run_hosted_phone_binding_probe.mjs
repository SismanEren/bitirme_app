import {createInterface} from 'node:readline/promises';
import {Writable} from 'node:stream';
import {pathToFileURL} from 'node:url';

const project = 'zrujpncyhcijzmkdqylp';
const endpoint = `https://${project}.supabase.co/functions/v1/hosted-phone-binding-probe`;
const results = new Set([
  'probe_failed', 'admin_required', 'probe_configuration_unavailable', 'invalid_request',
]);
const steps = new Set([
  'create_fixtures', 'sign_in', 'start', 'account_isolation', 'owner_binding', 'cleanup',
]);

export async function runProbe(key, fetchRequest = fetch) {
  if (!/^sb_secret_[A-Za-z0-9_-]+$/.test(key)) return {result: 'invalid_secret_key_format'};

  let response;
  try {
    response = await fetchRequest(endpoint, {
      method: 'POST',
      headers: {apikey: key, 'Content-Type': 'application/json'},
      body: '{"action":"run"}',
      redirect: 'error',
      signal: AbortSignal.timeout(90_000),
    });
  } catch {
    return {result: 'network_error'};
  }

  const output = await response.json().catch(() => null);
  if (response.ok && output?.result === 'same_account_phone_confirmed') {
    return {
      result: 'same_account_phone_confirmed',
      otherAccountBlocked: output.otherAccountBlocked === true,
      repeatedWriteBlocked: output.repeatedWriteBlocked === true,
      fixtureAccountsRemoved: output.fixtureAccountsRemoved === true,
    };
  }
  return {
    status: response.status,
    result: results.has(output?.result) ? output.result : 'unexpected_response',
    ...(steps.has(output?.step) ? {step: output.step} : {}),
    ...(typeof output?.runId === 'string' && /^[a-f0-9-]{36}$/.test(output.runId)
      ? {runId: output.runId}
      : {}),
  };
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  if (!process.stdin.isTTY) {
    process.stderr.write('Open a PowerShell terminal to enter the key privately.\n');
    process.exitCode = 1;
  } else {
    const muted = new Writable({write(_chunk, _encoding, done) { done(); }});
    const input = createInterface({input: process.stdin, output: muted, terminal: true});
    const cancel = new AbortController();
    input.on('SIGINT', () => cancel.abort());
    process.stdout.write('Paste the bitirme-auth-test default sb_secret key (hidden input), then press Enter: ');
    let key;
    try {
      key = (await input.question('', {signal: cancel.signal})).trim();
    } catch {
      process.exitCode = 1;
    } finally {
      input.close();
      process.stdout.write('\n');
    }
    if (key) {
      const result = await runProbe(key);
      key = undefined;
      console.log(JSON.stringify(result, null, 2));
      if (result.result !== 'same_account_phone_confirmed' || !result.otherAccountBlocked ||
          !result.repeatedWriteBlocked || !result.fixtureAccountsRemoved) process.exitCode = 1;
    }
  }
}
