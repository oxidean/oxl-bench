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
    const tooltip = app.page.locator('[data-chart-tooltip="e2e-1001"]');
    const point = app.page.locator('svg[aria-label^="Compute throughput"] circle[fill="transparent"]').first();
    const marker = app.page.locator('circle[data-chart-marker="e2e-1001"]');
    const beforeX = await marker.getAttribute('cx');
    const beforeY = await marker.getAttribute('cy');
    await point.hover();
    await app.page.waitForFunction(() => getComputedStyle(document.querySelector('[data-chart-tooltip="e2e-1001"]')!).opacity === '1');
    expect(await tooltip.textContent()).toContain('25,000,000 it/s');
    expect(await tooltip.textContent()).toContain('Wall 40 ms');
    expect(await tooltip.textContent()).toContain('CPU 30 ms');
    const card = await tooltip.locator('rect').evaluate((element) => ({ x: Number(element.getAttribute('x')), width: Number(element.getAttribute('width')) }));
    const textBounds = await tooltip.locator('text').evaluateAll((nodes) => nodes.map((node) => {
      const bounds = (node as SVGGraphicsElement).getBBox();
      return { x: bounds.x, right: bounds.x + bounds.width };
    }));
    expect(textBounds.every((bounds) => bounds.x >= card.x - 1 && bounds.right <= card.x + card.width + 1)).toBe(true);
    expect(await marker.getAttribute('cx')).toBe(beforeX);
    expect(await marker.getAttribute('cy')).toBe(beforeY);
    await point.focus();
    await app.page.waitForFunction(() => getComputedStyle(document.querySelector('[data-chart-tooltip="e2e-1001"]')!).opacity === '1');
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
    await visible(app.page.getByRole('heading', { name: 'Run history' }));
    const firstRun = app.page.getByRole('button', { name: 'Inspect run e2e-1001' });
    const row = app.page.locator('tr').filter({ has: firstRun });
    await app.page.evaluate(() => window.scrollTo(0, 400));
    const headerBox = await app.page.locator('header').boundingBox();
    const rowBox = await row.boundingBox();
    expect(headerBox!.y + headerBox!.height <= rowBox!.y || rowBox!.y + rowBox!.height <= headerBox!.y).toBe(true);
    await app.page.evaluate(() => window.scrollTo(0, 0));
    await screenshotSnapshot(app.page, 'oxidean-dashboard-history.png');
    await app.page.getByRole('tab', { name: 'Insights' }).click();
    await visible(app.page.getByRole('heading', { name: 'Scale behaviour' }));
    const scalePoint = app.page.locator('svg[aria-label^="Run scaling chart"] circle[fill="transparent"]').first();
    const marker = app.page.locator('circle[data-chart-marker="e2e-1001"]');
    const beforeX = await marker.getAttribute('cx');
    const beforeY = await marker.getAttribute('cy');
    await scalePoint.hover();
    await app.page.waitForFunction(() => document.querySelector('[data-chart-tooltip="e2e-1001"]') instanceof SVGElement && getComputedStyle(document.querySelector('[data-chart-tooltip="e2e-1001"]')!).opacity === '1');
    const tooltip = app.page.locator('[data-chart-tooltip="e2e-1001"]');
    expect(await tooltip.textContent()).toContain('1,000,000 iterations');
    expect(await tooltip.textContent()).toContain('40 ms wall');
    const card = await tooltip.locator('rect').evaluate((element) => ({ x: Number(element.getAttribute('x')), width: Number(element.getAttribute('width')) }));
    const textBounds = await tooltip.locator('text').evaluateAll((nodes) => nodes.map((node) => {
      const bounds = (node as SVGGraphicsElement).getBBox();
      return { x: bounds.x, right: bounds.x + bounds.width };
    }));
    expect(textBounds.every((bounds) => bounds.x >= card.x - 1 && bounds.right <= card.x + card.width + 1)).toBe(true);
    const pointX = Number(await marker.getAttribute('cx'));
    const pointY = Number(await marker.getAttribute('cy'));
    const rectGeometry = await tooltip.locator('rect').evaluate((element) => ({ x: Number(element.getAttribute('x')), y: Number(element.getAttribute('y')), width: Number(element.getAttribute('width')), height: Number(element.getAttribute('height')) }));
    expect(pointX + 5 <= rectGeometry.x || pointX - 5 >= rectGeometry.x + rectGeometry.width || pointY + 5 <= rectGeometry.y || pointY - 5 >= rectGeometry.y + rectGeometry.height).toBe(true);
    expect(await app.page.locator('svg[aria-label^="Run scaling chart"] [data-chart-tooltip]').count()).toBe(1);
    await scalePoint.focus();
    await app.page.waitForFunction(() => getComputedStyle(document.querySelector('[data-chart-tooltip="e2e-1001"]')!).opacity === '1');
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
    for (const label of ['Iterations', 'Wall time', 'CPU time', 'Peak RSS', 'Throughput', 'Timing', 'Exit code']) await visible(app.page.getByRole('columnheader', { name: label }));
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

test('mobile overview and insights tooltips stay within viewport', async () => {
  const app = await startApp();
  try {
    await app.page.setViewportSize({ width: 390, height: 844 });
    await app.page.goto(app.origin);
    await visible(app.page.getByRole('heading', { name: 'Benchmark console' }));
    expect(await app.page.evaluate(() => document.documentElement.scrollWidth <= document.documentElement.clientWidth)).toBe(true);
    await screenshotSnapshot(app.page, 'oxidean-dashboard-mobile.png');
    const throughputPoint = app.page.locator('svg[aria-label^="Compute throughput"] circle[fill="transparent"]').first();
    await throughputPoint.hover();
    await app.page.waitForFunction(() => getComputedStyle(document.querySelector('[data-chart-tooltip="e2e-1001"]')!).opacity === '1');
    const throughputTooltip = app.page.locator('[data-chart-tooltip="e2e-1001"]');
    const throughputCard = await throughputTooltip.locator('rect').evaluate((element) => ({ x: Number(element.getAttribute('x')), width: Number(element.getAttribute('width')) }));
    const throughputText = await throughputTooltip.locator('text').evaluateAll((nodes) => nodes.map((node) => {
      const bounds = (node as SVGGraphicsElement).getBBox();
      return { x: bounds.x, right: bounds.x + bounds.width };
    }));
    expect(throughputText.every((bounds) => bounds.x >= throughputCard.x - 1 && bounds.right <= throughputCard.x + throughputCard.width + 1)).toBe(true);
    await app.page.getByRole('tab', { name: 'Insights' }).click();
    const scalePoint = app.page.locator('svg[aria-label^="Run scaling chart"] circle[fill="transparent"]').first();
    await scalePoint.hover();
    await app.page.waitForFunction(() => document.querySelector('[data-chart-tooltip="e2e-1001"]') instanceof SVGElement && getComputedStyle(document.querySelector('[data-chart-tooltip="e2e-1001"]')!).opacity === '1');
    expect(await app.page.evaluate(() => document.documentElement.scrollWidth <= document.documentElement.clientWidth)).toBe(true);
    const tooltip = app.page.locator('[data-chart-tooltip="e2e-1001"]');
    const textBounds = await tooltip.locator('text').evaluateAll((nodes) => nodes.map((node) => {
      const bounds = (node as SVGGraphicsElement).getBBox();
      return { x: bounds.x, right: bounds.x + bounds.width };
    }));
    const rect = await tooltip.locator('rect').evaluate((element) => ({ x: Number(element.getAttribute('x')), width: Number(element.getAttribute('width')) }));
    expect(textBounds.every((bounds) => bounds.x >= rect.x - 1 && bounds.right <= rect.x + rect.width + 1)).toBe(true);
    expect(await app.page.locator('svg[aria-label^="Run scaling chart"] [data-chart-tooltip]').count()).toBe(1);
  } finally {
    await app.close();
  }
});
