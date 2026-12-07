import assert from 'node:assert/strict';
import { mkdir, writeFile } from 'node:fs/promises';
import { resolve } from 'node:path';
import { setTimeout as delay } from 'node:timers/promises';

const fixture = 'http://127.0.0.1:6785';
export const screenshots = resolve('artifacts/screenshots');

export async function exploreTimeout(client, mode) {
  await mkdir(screenshots, { recursive: true });
  await client.tap('Enter as a Guest');
  await client.tap('Enter the Royal Court');
  await client.input(0, 'zzzz');
  const fault = await fetch(fixture + '/__qa/fault', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ method: 'POST', suffix: '/rooms/join', delayMs: 18500 }),
  });
  assert(fault.ok);
  const started = performance.now();
  await client.tap('Enter the Royal Court');
  let outcome = '';
  while (performance.now() - started < 17500) {
    outcome = await client.describe();
    if (outcome.includes('Could not reach the server')) break;
    await delay(250);
  }
  const elapsedMs = Math.round(performance.now() - started);
  assert.match(outcome, /Could not reach the server/);
  assert(await client.visible('Enter the Royal Court'));
  await client.shot(resolve(screenshots, mode + '-request-timeout.png'));
  await client.tap('Enter the Royal Court');
  const retry = await client.describe();
  assert.match(retry, /The court could not be found/);
  await writeFile(resolve('artifacts', mode + '-timeout.json'), JSON.stringify({ elapsedMs, outcome, retry }, null, 2));
}

export async function exploreLoad(startSession, size, mode) {
  assert(Number.isInteger(size) && size >= 2 && size <= 30);
  await mkdir(screenshots, { recursive: true });
  const sessions = [];
  const phases = [];
  async function phase(name, run) {
    const started = performance.now();
    await run();
    phases.push({ name, elapsedMs: Math.round(performance.now() - started) });
    console.log(JSON.stringify(phases.at(-1)));
  }
  await phase('independent guest sessions', async () => {
    for (let offset = 0; offset < size; offset += 5) {
      const wave = await Promise.all(
        Array.from({ length: Math.min(5, size - offset) }, async () => {
          const client = await startSession();
          await client.tap('Enter as a Guest');
          return client;
        }),
      );
      sessions.push(...wave);
    }
  });
  const [host, ...guests] = sessions;
  let code;
  const title = 'QA ' + size + ' Guest Load';
  await phase('host configures room and copies invite', async () => {
    await host.tap('Convene a Court');
    await host.input(0, title);
    await host.input(1, 'Which delivery option should the group choose?');
    const step = size < 5 ? 'Remove one member' : 'Add one member';
    for (let i = 0; i < Math.abs(size - 5); i++) await host.tap(step);
    await host.tap('Convene a Court');
    code = await host.readCode();
    assert.match(code, /^[a-z0-9]{4}$/);
  });
  await phase('guests join concurrently', async () => {
    await Promise.all(guests.map(async client => {
      await client.tap('Enter the Royal Court');
      await client.input(0, code.toUpperCase());
    }));
    await Promise.all(guests.map(client => client.tap('Enter the Royal Court')));
    for (const client of guests) assert.match(await client.describe(), new RegExp(title));
  });
  await phase('all participants submit concurrently', async () => {
    await Promise.all(sessions.map((client, index) =>
      client.input(0, 'Synthetic petition from distinct guest ' + (index + 1) + '.')));
    await Promise.all(sessions.map(client => client.tap('Submit a Petition')));
    await delay(2000);
  });
  await phase('all participants receive the verdict', async () => {
    await Promise.all(sessions.map(async client => {
      if (!(await client.describe()).includes('QA fixture verdict')) {
        await client.tap('Check Submission Status');
      }
    }));
    await delay(1500);
    const states = await Promise.all(sessions.map(client => client.describe()));
    assert(states.every(state => state.includes('QA fixture verdict')),
      'Every isolated UI session must observe the same verdict');
  });
  await phase('owner finalizes and guest reopens record', async () => {
    await host.tap('Confirm Decision');
    const record = await host.describe();
    assert.match(record, /DECISION RECORDED/);
    assert.match(record, new RegExp(size + ' members'));
    await host.shot(resolve(screenshots, mode + '-record.png'));
    const guest = guests.at(-1);
    await guest.goHome('Home');
    await guest.tap('Court Records');
    await guest.tap(title);
    assert.match(await guest.describe(), /DECISION RECORDED/);
  });
  await writeFile(resolve('artifacts', mode + '.json'), JSON.stringify({ participants: size, phases }, null, 2));
}

export async function exploreSettings(client, mode) {
  await mkdir(screenshots, { recursive: true });
  const captures = {};
  async function capture(name) {
    captures[name] = await client.describe();
    await client.shot(resolve(screenshots, mode + '-' + name + '.png'));
  }
  await client.tap('Enter as a Guest');
  await client.tap('Settings');
  await client.tap('한국어 (Korean)');
  await capture('settings-korean');
  await client.tap('English');
  await capture('settings-english');
  await client.goHome('Home');
  await client.tap('Convene a Court');
  await client.input(0, 'QA Guest Records');
  await client.input(1, 'Verify records are visible before guest sign-out.');
  await client.hideKeyboard();
  await client.tap('Convene a Court');
  await client.readCode();
  await client.goHome('Home');
  await client.tap('Court Records');
  await capture('records-before-sign-out');
  await client.goHome('Home');
  await client.tap('Settings');
  await client.tap('Sign Out');
  if (process.env.KING_EXPECT_FIXED === '1') {
    await capture('sign-out-confirmation');
    assert.match(captures['sign-out-confirmation'], /lose access to its court records/);
    await client.tap('Cancel');
    await capture('sign-out-cancelled');
    assert.match(captures['sign-out-cancelled'], /Settings/);
    await client.tap('Sign Out');
    await client.tap('Sign Out');
  }
  await capture('after-sign-out-click');
  await client.tap('Enter as a Guest');
  await client.tap('Court Records');
  await capture('records-after-new-guest');
  await writeFile(resolve('artifacts', mode + '-settings.json'), JSON.stringify(captures, null, 2));
}

// The adapters use only user-facing controls. Fixture requests inject faults
// and inspect network events, without modifying rooms or navigating the app.
export async function explore(host, guest, mode) {
  await mkdir(screenshots, { recursive: true });
  const ui = {
    enter: 'Enter as a Guest', create: 'Convene a Court', join: 'Enter the Royal Court',
    settings: 'Settings', records: 'Court Records', submit: 'Submit a Petition',
    check: 'Check Submission Status', confirm: 'Confirm Decision', back: 'Back',
    end: 'End Council', home: 'Home',
  };
  const result = [];
  async function step(id, client, action) {
    try {
      const observation = await action();
      result.push({ id, result: 'observed', observation });
    } catch (error) {
      result.push({ id, result: 'needs-review', observation: String(error).slice(0, 1400) });
    }
    try {
      await client.shot(resolve(screenshots, mode + '-' + id + '.png'));
    } catch (error) {
      result.push({ id, result: 'capture-error', observation: String(error) });
    }
    console.log(JSON.stringify(result.at(-1)));
  }
  const events = async () => (await fetch(fixture + '/__qa/events')).json();
  const fault = (body) => fetch(fixture + '/__qa/fault', {
    method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(body),
  });
  const sample = 'QA !? @# - choose option A. ';
  let code;
  await step('01-login-host', host, async () => {
    if (!(await host.describe()).includes(ui.create)) await host.tap(ui.enter);
    return host.visible(ui.create);
  });
  await step('02-login-guest', guest, async () => {
    if (!(await guest.describe()).includes(ui.join)) await guest.tap(ui.enter);
    return guest.visible(ui.join);
  });
  await step('03-empty-history', host, async () => {
    await host.tap(ui.records);
    const state = await host.describe();
    await host.shot(resolve(screenshots, mode + '-03-history-screen.png'));
    await host.back();
    return state;
  });
  await step('04-settings', guest, async () => {
    await guest.tap(ui.settings);
    const state = await guest.describe();
    await guest.shot(resolve(screenshots, mode + '-04-settings-screen.png'));
    await guest.back();
    return state;
  });
  await step('05-create-empty', host, async () => {
    await host.tap(ui.create);
    await host.input(0, '');
    await host.input(1, '   ');
    await host.hideKeyboard();
    const enabled = await host.visible(ui.create);
    const state = await host.describe();
    await host.scrollTop();
    return { enabled, state };
  });
  await step('06-create-boundary', host, async () => {
    await host.input(0, 'QA Court');
    await host.input(1, sample.repeat(6));
    const state = await host.describe();
    await host.input(1, 'Where should we ship QA goods? !?');
    await host.hideKeyboard();
    for (let i = 0; i < 3; i++) await host.tap('Remove one member');
    return state;
  });
  await step('06b-king-selection', host, async () => {
    await host.tap('The Iron King');
    const before = await host.describe();
    await host.tap('WarGreymon');
    await host.shot(resolve(screenshots, mode + '-06b-king-popup.png'));
    await host.tap('Close');
    return { before, after: await host.describe() };
  });
  await step('07-room-created', host, async () => {
    await host.tap(ui.create);
    code = await host.readCode();
    return { code, ownerCanEnd: await host.visible(ui.end) };
  });
  await step('08-invalid-invite', guest, async () => {
    await guest.tap(ui.join);
    const before = (await events()).filter(e => e.path === '/rooms/join').length;
    await guest.input(0, '12!?');
    await guest.hideKeyboard();
    const invalid = await guest.describe();
    await guest.input(0, 'zzzz');
    await guest.hideKeyboard();
    await guest.tap(ui.join);
    const unknown = await guest.describe();
    return { invalid, unknown, requests: (await events()).filter(e => e.path === '/rooms/join').length - before };
  });
  await step('09-join-uppercase', guest, async () => {
    if (!code) throw new Error('Host invite code unavailable');
    await guest.input(0, code.toUpperCase());
    await guest.hideKeyboard();
    await guest.tap(ui.join);
    return { code: await guest.readCode(), guestCanEnd: await guest.visible(ui.end) };
  });
  await step('10-submit-host-twice', host, async () => {
    await host.input(0, sample.repeat(15));
    await host.hideKeyboard();
    await fault({ method: 'POST', suffix: '/opinions', delayMs: 1500 });
    const before = (await events()).filter(e => e.path.endsWith('/opinions')).length;
    await host.tapTwice(ui.submit);
    await delay(1900);
    return { requests: (await events()).filter(e => e.path.endsWith('/opinions')).slice(before), state: await host.describe() };
  });
  await step('11-room-stale-before-submit', guest, async () => {
    if (process.env.KING_EXPECT_FIXED === '1') await delay(7500);
    return guest.describe();
  });
  await step('12-verdict-loading', guest, async () => {
    await fault({ method: 'POST', suffix: '/verdict', delayMs: 4500, code: 'VERDICT_FAILED' });
    await guest.input(0, 'Please prioritize the least expensive option.');
    await guest.hideKeyboard();
    await guest.tap(ui.submit);
    await delay(950);
    return guest.describe();
  });
  await step('13-verdict-error', guest, async () => {
    await delay(4200);
    return guest.describe();
  });
  if (process.env.KING_VERIFY_CAPACITY === '1' && guest.simulateVerdictCapacityOnce) {
    await step('14a-capacity-waiting', guest, async () => {
      await guest.simulateVerdictCapacityOnce();
      await guest.tap(ui.check);
      const state = await guest.describe();
      assert.match(state, /Many courts are waiting for a verdict\. Your petition is saved\./);
      assert.match(state, /check again automatically/);
      assert.match(state, /Check Submission Status" \[disabled\]/);
      return state;
    });
    await step('14b-capacity-automatic-verdict', guest, async () => {
      await delay(5300);
      const state = await guest.describe();
      assert.match(state, /QA fixture verdict/);
      return state;
    });
  } else {
    await step('14-verdict-retry', guest, async () => {
      await guest.tap(ui.check);
      await delay(600);
      return { guestCanConfirm: await guest.visible(ui.confirm), state: await guest.describe() };
    });
  }
  await step('15-host-verdict', host, async () => {
    await host.tap(ui.check);
    await delay(600);
    return { ownerCanConfirm: await host.visible(ui.confirm), state: await host.describe() };
  });
  await step('16-confirm-record', host, async () => {
    await host.tap(ui.confirm);
    await delay(600);
    return host.describe();
  });
  await step('16b-guest-confirmation-sync', guest, async () => {
    await delay(6200);
    return guest.describe();
  });
  await step('17-guest-reopen-record', guest, async () => {
    await guest.goHome(ui.home);
    await guest.tap(ui.records);
    await guest.tap('QA Court');
    await delay(500);
    return guest.describe();
  });
  await step('18-host-reopen-record', host, async () => {
    await host.goHome(ui.home);
    await host.tap(ui.records);
    await host.tap('QA Court');
    return host.describe();
  });
  let closingCode;
  await step('19-create-cancellation-room', host, async () => {
    await host.goHome(ui.home);
    await host.tap(ui.create);
    await host.input(0, 'QA Cancellation');
    await host.input(1, 'Verify that leaving and ending are distinct.');
    await host.hideKeyboard();
    await host.tap(ui.create);
    closingCode = await host.readCode();
    return closingCode;
  });
  await step('20-join-disconnected', guest, async () => {
    if (!closingCode) throw new Error('Cancellation room code unavailable');
    await guest.goHome(ui.home);
    await guest.tap(ui.join);
    await guest.input(0, closingCode);
    await guest.hideKeyboard();
    await guest.networkOffline(true);
    try {
      await guest.tap(ui.join);
      await delay(900);
      return await guest.describe();
    } finally {
      await guest.networkOffline(false);
    }
  });
  await step('21-retry-and-draft', guest, async () => {
    await guest.tap(ui.join);
    await guest.input(0, 'QA draft retained only until submitting.');
    await guest.shot(resolve(screenshots, mode + '-21-draft-focused.png'));
    await guest.hideKeyboard();
    const state = await guest.describe();
    let afterResume;
    if (guest.background) {
      await guest.background();
      afterResume = await guest.describe();
      await guest.shot(resolve(screenshots, mode + '-21-draft-resumed.png'));
    }
    await guest.back();
    return { state, afterResume };
  });
  await step('22-reenter-by-code', guest, async () => {
    await guest.tap(ui.join);
    await guest.input(0, closingCode);
    await guest.hideKeyboard();
    await guest.tap(ui.join);
    return guest.describe();
  });
  await step('23-end-room', host, async () => {
    await host.tap(ui.end);
    await host.tap('Cancel');
    await host.tap(ui.end);
    await host.tap(ui.end);
    return host.describe();
  });
  await step('24-guest-stale-after-end', guest, async () => {
    await delay(process.env.KING_EXPECT_FIXED === '1' ? 7500 : 700);
    const state = await guest.describe();
    if (process.env.KING_EXPECT_FIXED === '1') return state;
    await guest.input(0, 'Trying to submit after host ended.');
    await guest.hideKeyboard();
    return state;
  });
  await step('25-submit-after-end', guest, async () => {
    if (process.env.KING_EXPECT_FIXED === '1') return guest.describe();
    await guest.tap(ui.submit);
    await delay(300);
    return guest.describe();
  });
  await step('26-leave-while-creating', host, async () => {
    await host.goHome(ui.home);
    await host.tap(ui.create);
    await host.input(0, 'QA Abandoned Create');
    await host.input(1, 'Check what happens when navigating away during a slow request.');
    await host.hideKeyboard();
    await fault({ method: 'POST', suffix: '/rooms', delayMs: 8000 });
    await host.tap(ui.create);
    await host.shot(resolve(screenshots, mode + '-26-create-loading.png'));
    await host.goHome(ui.home);
    await host.tap(ui.join);
    await host.input(0, closingCode);
    await host.hideKeyboard();
    const during = await host.describe();
    await host.shot(resolve(screenshots, mode + '-26-new-screen-busy.png'));
    await delay(8500);
    const after = await host.describe();
    await host.goHome(ui.home);
    await host.tap(ui.records);
    return { during, after, history: await host.describe() };
  });
  await writeFile(resolve('artifacts', mode + '-steps.json'), JSON.stringify({ result, events: await events() }, null, 2));
  if (result.some(item => item.result !== 'observed')) process.exitCode = 1;
  if (process.env.KING_EXPECT_FIXED === '1') {
    const observation = (id) => result.find(item => item.id === id).observation;
    assert.match(observation('06b-king-selection').after, /The Iron King.*Decisive and efficient/s);
    assert.match(observation('11-room-stale-before-submit'), /1\s*\/\s*2|1 member has submitted/);
    const draft = observation('22-reenter-by-code');
    assert.match(draft, /260 characters remaining/);
    assert.doesNotMatch(draft, /Submit a Petition.*disabled/);
    assert.match(observation('24-guest-stale-after-end'), /The host ended this/);
    assert.doesNotMatch(observation('26-leave-while-creating').during, /Checking your invitation code/);
  }
}
