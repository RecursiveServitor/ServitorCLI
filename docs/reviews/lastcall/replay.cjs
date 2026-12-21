'use strict';

// Run with Node and Playwright's Chromium installed. No Servitor state is needed.
const assert = require('node:assert/strict');
const { chromium } = require('playwright');
const { join } = require('node:path');
const { pathToFileURL } = require('node:url');

async function exercise(page, version) {
  const pickup = page.locator('#pickup');
  const large = page.getByRole('checkbox', { name: /Large order/i });
  const button = page.getByRole('button', { name: 'Calculate', exact: true });
  const result = page.locator('#result');
  const error = page.locator('#error');
  const submit = async value => {
    await pickup.fill(value);
    await button.click();
  };
  assert.equal(await page.evaluate(() => navigator.onLine), false);
  assert.equal(await large.count(), version === 1 ? 0 : 1);
  if (version === 2) {
    assert(await large.isVisible());
    assert.equal(await large.isChecked(), false);
  }

  for (const interval of version === 1 ? [25] : [25, 40]) {
    if (interval === 40) await large.check();
    await submit('00:25');
    assert.equal(await result.innerText(), interval === 25 ? '00:00' : '23:45 (previous day)');
    assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth));

    // Walk the complete input space in the browser. A UTC reference date
    // provides an oracle independent of the product's modulo arithmetic.
    const failures = await page.evaluate(minutes => {
      const field = document.querySelector('#pickup');
      const calculate = document.querySelector('button[type=submit]');
      const output = document.querySelector('#result');
      const problem = document.querySelector('#error');
      const mismatches = [];
      for (let minute = 0; minute < 1440; minute++) {
        const pickup = new Date(Date.UTC(2026, 0, 2, 0, minute));
        const start = new Date(pickup.getTime() - minutes * 60000);
        const expected = start.toISOString().slice(11, 16)
          + (start.getUTCDate() === 1 ? ' (previous day)' : '');
        field.value = pickup.toISOString().slice(11, 16);
        field.dispatchEvent(new Event('input', { bubbles: true }));
        field.dispatchEvent(new Event('change', { bubbles: true }));
        calculate.click();
        if (!output.checkVisibility() || output.innerText !== expected || problem.textContent) {
          mismatches.push([field.value, expected, output.innerText]);
        }
      }
      return mismatches;
    }, interval);
    assert.deepEqual(failures, []);

    const invalid = ['', '9:05', '24:00', '12:60', '00:99', '-1:00',
      '09:5', '23.59', '12:3x', 'aa:bb', '1245', '12:34:56'];
    for (const value of invalid) {
      await submit(value);
      assert(await error.isVisible());
      assert((await error.innerText()).trim());
      assert.equal(await result.textContent(), '');
      await submit('14:30');
      assert.equal(await result.innerText(), interval === 25 ? '14:05' : '13:50');
      assert.equal(await error.textContent(), '');
    }
  }
  if (version === 2) {
    await large.uncheck();
    await submit('00:25');
    assert.equal(await result.innerText(), '00:00');
  }
}

async function main() {
  const browser = await chromium.launch();
  try {
    for (const version of [1, 2]) {
      const path = join(__dirname, 'LastCall-v' + version + '.html');
      for (const timezoneId of ['Europe/Copenhagen', 'America/New_York']) {
        const context = await browser.newContext({
          timezoneId, offline: true, serviceWorkers: 'block', viewport: { width: 375, height: 720 }
        });
        const errors = [];
        context.on('console', msg => { if (msg.type() === 'error') errors.push(msg.text()); });
        await context.route(/^https?:/, route => {
          errors.push(route.request().url());
          return route.abort();
        });
        const page = await context.newPage();
        page.on('pageerror', err => errors.push(err.message));
        page.setDefaultTimeout(5000);
        await page.goto(pathToFileURL(path).href);
        await exercise(page, version);
        assert.deepEqual(errors, []);
        await context.close();
        console.log('Passed revision', version, timezoneId);
      }
    }
  } finally {
    await browser.close();
  }
}

main().catch(error => {
  console.error(error);
  process.exitCode = 1;
});
