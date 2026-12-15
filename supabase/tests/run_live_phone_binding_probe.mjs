import {createInterface} from 'node:readline/promises';
import {Writable} from 'node:stream';

const project = 'https://zrujpncyhcijzmkdqylp.supabase.co';
const apikey = process.env.SUPABASE_PUBLISHABLE_KEY?.trim();
const email = 'bitirme-phone-live-probe@example.com';
const probeEndpoint = project + '/functions/v1/live-phone-binding-probe';

async function post(url, body, token) {
  return fetch(url, {
    method: 'POST',
    headers: {
      apikey,
      ...(token ? {Authorization: 'Bearer ' + token} : {}),
      'Content-Type': 'application/json',
    },
    body: JSON.stringify(body),
    redirect: 'error',
    signal: AbortSignal.timeout(35_000),
  });
}

async function run(prompt) {
  let token;
  try {
    const login = await post(project + '/auth/v1/token?grant_type=password', {
      email,
      password: await prompt('Gecici test hesabinin sifresi (gizli): ', true),
    });
    if (!login.ok) {
      console.log('Test hesabiyla giris yapilamadi. HTTP', login.status);
      return;
    }
    token = (await login.json()).access_token;
    if (typeof token !== 'string') throw Error('Session unavailable');

    const invoke = async (action, code) => {
      const response = await post(probeEndpoint, code === undefined ? {action} : {action, code}, token);
      const body = await response.json().catch(() => null);
      const safeLabel = (value) => typeof value === 'string' && /^[a-z_]{1,50}$/.test(value) ? value : undefined;
      const result = safeLabel(body?.result) ?? 'unexpected_response';
      console.log(JSON.stringify({
        status: response.status,
        result,
        ...(safeLabel(body?.step) ? {step: body.step} : {}),
        ...(Number.isInteger(body?.twilioStatus) ? {twilioStatus: body.twilioStatus} : {}),
      }));
      return result;
    };

    let result = await invoke('status');
    if (result === 'ready_to_send') {
      const decision = await prompt("Tek test SMS'i icin GONDER yaz: ", false);
      if (decision.trim().toUpperCase() !== 'GONDER') return;
      result = await invoke('send');
    }
    if (result !== 'sms_requested') return;
    const code = (await prompt('Telefona gelen kod (gizli): ', true)).trim();
    if (!/^[0-9]{4,10}$/.test(code)) {
      console.log('Kod bicimi gecersiz. Twilio kontrolu kullanilmadi.');
      return;
    }
    await invoke('check', code);
  } finally {
    if (typeof token === 'string') {
      // End only the temporary script session. No token is saved to disk.
      await post(project + '/auth/v1/logout?scope=local', {}, token).catch(() => null);
    }
  }
}

if (!/^sb_publishable_[A-Za-z0-9_-]+$/.test(apikey ?? '')) {
  console.error('Test projesinin SUPABASE_PUBLISHABLE_KEY ortam degiskenini ayarlayin.');
  process.exitCode = 1;
} else if (!process.stdin.isTTY) {
  console.error('Bu denemeyi PowerShell terminalinden ac.');
  process.exitCode = 1;
} else {
  // Reuse the terminal interface until the probe exits. Only echo the send confirmation.
  let hidden = true;
  const output = new Writable({
    write(chunk, _encoding, done) {
      if (hidden) done();
      else process.stdout.write(chunk, done);
    },
  });
  const input = createInterface({input: process.stdin, output, terminal: true});
  const cancel = new AbortController();
  input.on('SIGINT', () => cancel.abort());
  input.on('close', () => cancel.abort());

  const prompt = async (label, hideInput) => {
    hidden = hideInput;
    if (hidden) process.stdout.write(label);
    try {
      return await input.question(hidden ? '' : label, {signal: cancel.signal});
    } finally {
      if (hidden) process.stdout.write('\n');
    }
  };

  try {
    await run(prompt);
  } catch {
    console.log('Deneme tamamlanamadi. Bir sonraki calistirmada once mevcut durum okunur.');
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
