import { execFile } from 'node:child_process';
import { mkdir, writeFile } from 'node:fs/promises';
import { join, resolve } from 'node:path';
import { setTimeout as delay } from 'node:timers/promises';
import { promisify } from 'node:util';
import { AndroidDevice, agentFromAdbDevice } from '@midscene/android';
import { explore, screenshots } from './explore.mjs';

const [hostId, guestId] = process.argv.slice(2);
if (!hostId || !guestId || hostId === guestId) {
  throw new Error('Usage: npm run android -- <QA emulator A> <QA emulator B>');
}
const adb = process.env.MIDSCENE_ADB_PATH ?? (process.env.ANDROID_HOME
  ? join(process.env.ANDROID_HOME, 'platform-tools', process.platform === 'win32' ? 'adb.exe' : 'adb')
  : 'adb');
const app = 'org.kingqa.king';
const execute = promisify(execFile);
const local = process.env.KING_MIDSCENE_AI !== '1';
const decode = value => value.replace(/&#10;/g, '\n').replace(/&quot;/g, '"')
  .replace(/&apos;/g, "'").replace(/&gt;/g, '>').replace(/&lt;/g, '<').replace(/&amp;/g, '&');

async function connect(serial) {
  const options = { androidAdbPath: adb, autoDismissKeyboard: false };
  const agent = local ? null : await agentFromAdbDevice(serial, options);
  const device = agent?.interface ?? new AndroidDevice(serial, options);
  if (!agent) await device.connect();
  const command = async (...args) => (await execute(adb, ['-s', serial, ...args], {
    timeout: 12000, maxBuffer: 16 * 1024 * 1024,
  })).stdout;
  const shell = (...args) => command('shell', ...args);
  const display = (await shell('wm', 'size')).trim().match(/(\d+)x(\d+)$/);
  const width = Number(display[1]);
  const height = Number(display[2]);
  async function swipe(down) {
    const x = Math.round(width * 0.5);
    const upper = Math.round(height * 0.24);
    const lower = Math.round(height * 0.60);
    await shell('input swipe ' + [x, down ? lower : upper, x, down ? upper : lower, 340].join(' '));
  }
  async function nodes() {
    const path = '/data/local/tmp/king-qa-view.xml';
    let xml = '';
    for (let attempt = 0; attempt < 3; attempt++) {
      const result = await shell('uiautomator', 'dump', path);
      if (result.includes('dumped to')) {
        xml = await shell('cat', path);
        break;
      }
      await delay(800);
    }
    if (!xml) throw new Error('Android UI hierarchy did not reach idle.');
    return [...xml.matchAll(/<node\b([^>]+)>/g)].map(([, properties]) =>
      Object.fromEntries([...properties.matchAll(/([\w-]+)="([^"]*)"/g)]
        .map(([, key, value]) => [key, decode(value)]))).filter(node => node.package === app);
  }
  function point(node) {
    const [left, top, right, bottom] = node.bounds.match(/\d+/g).map(Number);
    return [Math.round((left + right) / 2), Math.round((top + bottom) / 2)];
  }
  const find = (tree, name) => tree.find(node => (node.clickable === 'true' ||
    /Button|RadioButton/.test(node.class)) &&
    [node.text, node['content-desc']].some(value => value === name || value?.split('\n').includes(name)));
  async function locate(match, tries = 5) {
    for (let attempt = 0; attempt < tries; attempt++) {
      const node = match(await nodes());
      if (node) return node;
      await swipe(true);
      await delay(300);
    }
    throw new Error('UI element unavailable after scrolling');
  }
  async function tap(name) {
    if (agent) return agent.aiTap('Control with the visible label "' + name + '", on the KING app screen');
    const node = await locate(tree => find(tree, name));
    await shell('input', 'tap', ...point(node).map(String));
    await delay(350);
  }
  await (agent ?? device).launch(app);
  await delay(3500);
  if (agent) await agent.aiAssert('The KING app shows its guest entry screen or its court home screen.');
  return {
    tap,
    close: () => (agent ?? device).destroy(),
    async tapTwice(name) {
      const [x, y] = point(await locate(tree => find(tree, name)));
      await shell('input tap ' + x + ' ' + y + '; input tap ' + x + ' ' + y);
    },
    async input(index, value) {
      const field = await locate(tree => tree.filter(node => node.class === 'android.widget.EditText')[index]);
      const [x, y] = point(field);
      await shell('input', 'tap', String(x), String(y));
      const deletes = Array.from(field.text ?? '').length + 1;
      await shell('input keycombination 113 123; input keyevent 123 ' + '67 '.repeat(deletes));
      if (value) {
        // The built-in Android keyboard injection is sufficient for these ASCII fixtures.
        const text = value.replaceAll(' ', '%s').replaceAll("'", "'\\''");
        await shell("input text '" + text + "'");
      }
    },
    async hideKeyboard() {
      const state = await shell("dumpsys input_method | grep -E 'mInputShown=|mDecorViewVisible='");
      if (/mInputShown=true|mDecorViewVisible=true[^\n]*mWindowVisible=true/.test(state)) {
        await device.back();
        await delay(250);
      }
    },
    async networkOffline(value) {
      await shell('cmd', 'connectivity', 'airplane-mode', value ? 'enable' : 'disable');
      await delay(value ? 700 : 2200);
    },
    async background() {
      await device.home();
      await delay(900);
      await device.launch(app);
      await delay(900);
    },
    async scrollTop() { for (let i = 0; i < 4; i++) await swipe(false); },
    async back() { await device.back(); },
    async goHome() { await tap('Home'); },
    async readCode() {
      for (let attempt = 0; attempt < 4; attempt++) {
        const tree = await nodes();
        const values = tree.flatMap(node => [node.text, node['content-desc']]);
        for (const value of values) {
          const match = value?.match(/\bqa\d{2}\b/);
          if (match) return match[0];
        }
        await swipe(true);
      }
      throw new Error('Invitation code unavailable in Android accessibility tree');
    },
    async visible(name) {
      return locate(tree => find(tree, name), 3).then(node => node.enabled !== 'false', () => false);
    },
    async describe() {
      return (await nodes()).flatMap(node => {
        const label = node['content-desc'] || node.text;
        return label ? [label + (node.enabled === 'false' ? ' [disabled]' : '')] : [];
      }).join('\n');
    },
    async shot(path) {
      const screenshot = (await device.screenshotBase64()).split(',').at(-1);
      await writeFile(path, Buffer.from(screenshot, 'base64'));
    },
    log: () => command('logcat', '-d', '-t', '1500', '-s', 'flutter', 'AndroidRuntime'),
  };
}

if (!local && !process.env.MIDSCENE_MODEL_API_KEY) {
  throw new Error('Set Midscene model environment variables for KING_MIDSCENE_AI=1.');
}
await mkdir(screenshots, { recursive: true });
const clients = [];
try {
  clients.push(await connect(hostId), await connect(guestId));
  for (const [index, client] of clients.entries()) {
    await client.shot(resolve(screenshots, 'android-start-' + index + '.png'));
  }
  const mode = (local ? 'android-adb' : 'android-ai') + (process.env.KING_EXPECT_FIXED === '1' ? '-fixed' : '');
  await explore(...clients, mode);
} finally {
  for (const [index, client] of clients.entries()) {
    await writeFile(resolve('artifacts', 'android-logcat-' + index + '.log'), await client.log());
    await client.close();
  }
}
