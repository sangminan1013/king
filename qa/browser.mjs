import { chromium } from 'playwright';
import { existsSync } from 'node:fs';
import { explore, exploreLoad, exploreSettings, exploreTimeout } from './explore.mjs';

const installed = [
  process.env.KING_CHROME,
  'C:/Program Files/Google/Chrome/Application/chrome.exe',
  'C:/Program Files (x86)/Microsoft/Edge/Application/msedge.exe',
].find(path => path && existsSync(path));
const browser = await chromium.launch({ executablePath: installed });
const url = 'http://127.0.0.1:6785';
const viewport = { width: Number(process.env.KING_WIDTH ?? 390), height: 844 };

async function session() {
  const context = await browser.newContext({ viewport, locale: 'en-US', hasTouch: true,
    permissions: ['clipboard-read', 'clipboard-write'] });
  const page = await context.newPage();
  page.setDefaultTimeout(4500);
  page.on('pageerror', e => console.error('Flutter/browser error:', e.message));
  page.on('console', message => {
    if (message.type() === 'error') console.error('Browser:', message.text());
  });
  await page.goto(url, { waitUntil: 'domcontentloaded' });
  const switcher = page.locator('flt-semantics-placeholder');
  if (await switcher.waitFor({ state: 'attached', timeout: 45000 }).then(() => true, () => false)) {
    // Flutter exposes user-facing roles after this accessibility switch is activated.
    await switcher.evaluate(element => element.click());
  }
  const candidates = name => {
    const prefix = new RegExp('^' + name.replace(/[.*+?^${}()|[\]\\]/g, '\\$&') + '(?:\\s|$)');
    return [page.getByRole('button', { name: prefix }).first(),
      page.getByRole('radio', { name: prefix }).first()];
  };
  const textMatch = name => page.getByText(name, { exact: true }).first();
  async function moveTo(locator) {
    for (let attempt = 0; attempt < 7; attempt++) {
      if (await locator.isVisible()) return;
      await page.mouse.move(viewport.width / 2, viewport.height / 2);
      await page.mouse.wheel(0, 460);
      await page.waitForTimeout(170);
    }
  }
  async function tap(name) {
    const dialogButtons = page.getByRole('dialog').getByRole('button', { name, exact: true });
    const target = await dialogButtons.count()
      ? dialogButtons.first()
      : candidates(name)[0].or(candidates(name)[1]).first();
    await moveTo(target);
    if (await target.isVisible()) await target.click();
    else await textMatch(name).click();
    await page.waitForTimeout(350);
  }
  return {
    tap,
    async simulateVerdictCapacityOnce() {
      await page.route('**/functions/v1/server/rooms/*/verdict', route =>
        route.fulfill({
          status: 503,
          headers: { 'Retry-After': '3' },
          json: { error: { code: 'VERDICT_BUSY', message: 'Verdict generation is busy.' } },
        }), { times: 1 });
    },
    async tapTwice(name) {
      const target = candidates(name)[0];
      await moveTo(target);
      const box = await target.boundingBox();
      if (!box) throw new Error('Button not in viewport: ' + name);
      await page.mouse.click(box.x + box.width / 2, box.y + box.height / 2, { clickCount: 2 });
    },
    async input(index, value) {
      const field = page.getByRole('textbox').nth(index);
      await moveTo(field);
      await field.click();
      await page.keyboard.press('Control+A');
      await page.keyboard.press('Backspace');
      await page.waitForTimeout(150);
      await page.keyboard.insertText(value);
      await page.waitForTimeout(150);
    },
    async hideKeyboard() {},
    networkOffline: value => context.setOffline(value),
    async scrollTop() {
      await page.mouse.move(viewport.width / 2, viewport.height / 2);
      await page.mouse.wheel(0, -2300);
      await page.waitForTimeout(250);
    },
    async back() { await tap('Back'); },
    async goHome() { await tap('Home'); },
    async readCode() {
      await tap('Copy');
      return page.evaluate(() => navigator.clipboard.readText());
    },
    async visible(name) {
      const target = candidates(name)[0];
      await moveTo(target);
      return (await target.isVisible()) && (await target.isEnabled());
    },
    async describe() {
      return page.locator('body').ariaSnapshot();
    },
    async shot(path) { await page.screenshot({ path }); },
  };
}

try {
  const mode = 'web-' + viewport.width + (process.env.KING_VERIFY_CAPACITY === '1'
    ? '-capacity'
    : process.env.KING_EXPECT_FIXED === '1' ? '-fixed' : '');
  if (process.argv.includes('--settings')) {
    await exploreSettings(await session(), mode);
  } else if (process.argv.includes('--timeout')) {
    await exploreTimeout(await session(), mode);
  } else if (process.argv.includes('--load')) {
    const size = Number(process.env.KING_LOAD_USERS ?? 30);
    await exploreLoad(session, size, 'web-ui-load-' + size);
  } else {
    const [host, guest] = await Promise.all([session(), session()]);
    await explore(host, guest, mode);
  }
} finally {
  await browser.close();
}
