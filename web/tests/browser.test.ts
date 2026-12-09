import { test, expect } from 'bun:test';
import type { Locator } from 'playwright';
import pixelmatch from 'pixelmatch';
import { PNG } from 'pngjs';
import { startApp } from './browser-harness';

async function visible(locator: Locator) {
  await locator.waitFor({ state: 'visible', timeout: 10_000 });
}

async function screenshotSnapshot(page: import('playwright').Page, snapshotName: string) {
  const image = PNG.sync.read(await page.screenshot({ fullPage: true, animations: 'disabled' }));
  const path = new URL(`./snapshots/${snapshotName}`, import.meta.url);
  const snapshot = Bun.file(path);
  if (!(await snapshot.exists()) || Bun.env.UPDATE_SNAPSHOTS === '1') {
    await Bun.write(path, PNG.sync.write(image));
    return;
  }
  const expected = PNG.sync.read(Buffer.from(await snapshot.arrayBuffer()));
  expect(image.width).toBe(expected.width);
  expect(image.height).toBe(expected.height);
  const diff = new PNG({ width: image.width, height: image.height });
  const mismatches = pixelmatch(expected.data, image.data, diff.data, image.width, image.height, { threshold: 0.15, includeAA: false });
  const ratio = mismatches / (image.width * image.height);
  if (ratio > 0.01) await Bun.write(new URL(`./snapshots/${snapshotName.replace('.png', '.diff.png')}`, import.meta.url), PNG.sync.write(diff));
  expect(ratio).toBeLessThanOrEqual(0.01);
}

test('overview desktop snapshot preserves KPI, queue, latest run and runner', async () => {
  const app = await startApp();
  try {
    await app.page.goto(app.origin);
    await visible(app.page.getByRole('heading', { name: 'Benchmark console' }));
    await visible(app.page.getByRole('heading', { name: 'Runs completed' }));
    await visible(app.page.getByRole('heading', { name: 'Queue handoff' }));
    await visible(app.page.getByRole('heading', { name: 'Latest completed run' }));
    await visible(app.page.getByRole('heading', { name: 'Run a benchmark' }));
    await screenshotSnapshot(app.page, 'oxidean-dashboard-desktop.png');
  } finally {
    await app.close();
  }
});

test('history and insights screenshots cover metrics and bottleneck views', async () => {
  const app = await startApp();
  try {
    await app.page.goto(app.origin);
    await app.page.getByRole('tab', { name: 'Run history' }).click();
    await visible(app.page.getByRole('columnheader', { name: 'Peak RSS' }));
    await screenshotSnapshot(app.page, 'oxidean-dashboard-history.png');
    await app.page.getByRole('tab', { name: 'Insights' }).click();
    await visible(app.page.getByRole('heading', { name: 'Scale behaviour' }));
    await screenshotSnapshot(app.page, 'oxidean-dashboard-insights.png');
  } finally {
    await app.close();
  }
});

test('reset clears persisted run history from the UI', async () => {
  const app = await startApp();
  try {
    await app.page.goto(app.origin);
    await app.page.getByRole('tab', { name: 'Run history' }).click();
    app.page.once('dialog', (dialog) => dialog.accept());
    await app.page.getByRole('button', { name: 'Reset benchmark history' }).click();
    await visible(app.page.getByText('No benchmark runs yet'));
    expect(app.runs).toHaveLength(0);
  } finally {
    await app.close();
  }
});

test('history shows all metrics and rows work with keyboard selection', async () => {
  const app = await startApp();
  try {
    await app.page.goto(app.origin);
    await app.page.getByRole('tab', { name: 'Run history' }).click();
    for (const label of ['Iterations', 'Wall', 'CPU', 'Peak RSS', 'Throughput', 'Timing', 'Exit']) await visible(app.page.getByRole('columnheader', { name: label }));
    const row = app.page.getByRole('button', { name: 'Inspect run e2e-1001' });
    await row.focus();
    await app.page.keyboard.press('Enter');
    for (const label of ['Process measurements', 'Timing source', 'Host', 'Oxl version', 'Checksum']) await visible(app.page.getByRole('heading', { name: label }).or(app.page.getByText(label, { exact: true })));
    await visible(app.page.getByRole('definition').filter({ hasText: '25,000,000 it/s' }));
    await visible(app.page.getByText('local-arm64', { exact: true }));
  } finally {
    await app.close();
  }
});

test('runner selects memory preset and queues its exact iteration count', async () => {
  const app = await startApp();
  try {
    await app.page.goto(app.origin);
    await app.page.getByRole('radio', { name: /Memory pressure/ }).check();
    await app.page.getByRole('button', { name: 'Start benchmark' }).click();
    await app.page.getByRole('tab', { name: 'Run history' }).waitFor({ state: 'visible' });
    await visible(app.page.getByRole('button', { name: 'Inspect run e2e-created-1' }));
    expect(app.runs[0].profile).toBe('memory');
    expect(app.runs[0].iterations).toBe(12_000_000);
  } finally {
    await app.close();
  }
});

test('mobile overview snapshot stays within viewport width', async () => {
  const app = await startApp();
  try {
    await app.page.setViewportSize({ width: 390, height: 844 });
    await app.page.goto(app.origin);
    await visible(app.page.getByRole('heading', { name: 'Benchmark console' }));
    expect(await app.page.evaluate(() => document.documentElement.scrollWidth <= document.documentElement.clientWidth)).toBe(true);
    await screenshotSnapshot(app.page, 'oxidean-dashboard-mobile.png');
  } finally {
    await app.close();
  }
});

test('insights displays workload populations and queue timing diagnostics', async () => {
  const app = await startApp();
  try {
    await app.page.goto(app.origin);
    await app.page.getByRole('tab', { name: 'Insights' }).click();
    await visible(app.page.getByRole('heading', { name: 'Scale behaviour' }));
    await visible(app.page.getByRole('heading', { name: 'Workload profiles' }));
    await visible(app.page.getByText(/below the timer's resolution/));
  } finally {
    await app.close();
  }
});
