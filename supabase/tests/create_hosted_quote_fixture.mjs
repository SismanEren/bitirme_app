import {randomBytes} from 'node:crypto';
import {createInterface} from 'node:readline/promises';
import {Writable} from 'node:stream';
import {pathToFileURL} from 'node:url';

const endpoint = 'https://zrujpncyhcijzmkdqylp.supabase.co/auth/v1/admin/users';
const email = 'bitirme-quote-probe@example.com';
const phone = '+12025550142';

export async function createQuoteFixture(key, fetchRequest = fetch) {
  if (!/^sb_secret_[A-Za-z0-9_-]+$/.test(key)) return {result: 'invalid_key_format'};

  const password = randomBytes(18).toString('base64url') + 'Aa7!';
  try {
    const response = await fetchRequest(endpoint, {
      method: 'POST',
      headers: {apikey: key, 'Content-Type': 'application/json'},
      body: JSON.stringify({email, password, phone, email_confirm: true, phone_confirm: true}),
      redirect: 'error',
      signal: AbortSignal.timeout(15_000),
    });
    if (!response.ok) return {result: 'fixture_not_created', status: response.status};
    const user = await response.json();
    if (user.email !== email || '+' + user.phone?.replace(/^\+/, '') !== phone ||
        !user.email_confirmed_at || !user.phone_confirmed_at) {
      return {result: 'fixture_needs_review'};
    }
    return {result: 'fixture_ready', password};
  } catch {
    return {result: 'fixture_outcome_unknown'};
  }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  if (!process.stdin.isTTY) {
    console.error('Anahtari gizli girmek icin PowerShell kullan.');
    process.exitCode = 1;
  } else {
    const muted = new Writable({write(_chunk, _encoding, done) { done(); }});
    const input = createInterface({input: process.stdin, output: muted, terminal: true});
    const cancel = new AbortController();
    input.on('SIGINT', () => cancel.abort());
    try {
      process.stdout.write('bitirme-auth-test sb_secret anahtari (gizli): ');
      let key = (await input.question('', {signal: cancel.signal})).trim();
      process.stdout.write('\n');
      const {result, status, password} = await createQuoteFixture(key);
      key = undefined;
      console.log(JSON.stringify({result, status}));
      if (password) console.log('Emulator icin gecici hesap sifresi: ' + password);
      else process.exitCode = 1;
    } catch {
      process.stdout.write('\n');
      process.exitCode = 1;
    } finally {
      // Some Windows pseudoterminals deny restoring cooked mode at process exit.
      input.on('error', (error) => {
        if (error.code !== 'EPERM' || error.syscall !== 'setRawMode') throw error;
      });
      input.close();
      process.stdin.unref();
    }
  }
}
