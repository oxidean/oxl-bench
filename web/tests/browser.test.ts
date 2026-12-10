import { test, expect } from 'bun:test';
import type { Locator } from 'playwright';
import pixelmatch from 'pixelmatch';
import { PNG } from 'pngjs';
import { startApp } from './browser-harness';

async function visible(locator: Locator) {
  await locator.waitFor({ state: 'visible', timeout: 10_000 });
}

async function expectTooltipNearMarker(tooltip: Locator, marker: Locator) {
  const tooltipBox = await tooltip.boundingBox();
  const markerBox = await marker.boundingBox();
  const markerCenterX = markerBox!.x + markerBox!.width / 2;
  const markerCenterY = markerBox!.y + markerBox!.height / 2;
  expect(Math.max(tooltipBox!.x - markerCenterX, markerCenterX - (tooltipBox!.x + tooltipBox!.width), 0)).toBeLessThanOrEqual(16);
  expect(Math.max(tooltipBox!.y - markerCenterY, markerCenterY - (tooltipBox!.y + tooltipBox!.height), 0)).toBeLessThanOrEqual(16);
}

async function expectTabContrast(tabs: Locator, selectedIndex: number) {
  await tabs.nth(selectedIndex).click();
  for (let index = 0; index < 3; index += 1) {
    const tab = tabs.nth(index);
    for (const hover of [false, true]) {
      if (hover) await tab.hover();
      const contrast = await tab.evaluate((element) => {
        const style = getComputedStyle(element);
        const luminance = (color: string) => color.match(/[\d.]+/g)!.slice(0, 3).map((channel) => { const linear = Number(channel) / 255; return linear <= 0.04045 ? linear / 12.92 : ((linear + 0.055) / 1.055) ** 2.4; }).reduce((total, channel, channelIndex) => total + Number(channel) * [0.2126, 0.7152, 0.0722][channelIndex], 0);
        const foreground = luminance(style.color);
        const background = luminance(style.backgroundColor);
        return { selected: element.getAttribute('aria-selected'), ratio: (Math.max(foreground, background) + 0.05) / (Math.min(foreground, background) + 0.05), background: style.backgroundColor };
      });
      expect(contrast.selected).toBe(index === selectedIndex ? 'true' : 'false');
      expect(contrast.background).not.toBe('rgba(0, 0, 0, 0)');
      expect(contrast.ratio).toBeGreaterThanOrEqual(4.5);
    }
  }
  await tabs.nth(selectedIndex).click();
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
    const tabs = app.page.getByRole('tab');
    await expectTabContrast(tabs, 0);
    await screenshotSnapshot(app.page, 'oxidean-dashboard-desktop.png');
    const tooltip = app.page.locator('[data-chart-tooltip="e2e-1001"]');
    const point = app.page.locator('svg[aria-label^="Compute throughput"] circle[fill="transparent"]').first();
    const marker = app.page.locator('circle[data-chart-marker="e2e-1001"]');
    const beforeX = await marker.getAttribute('cx');
    const beforeY = await marker.getAttribute('cy');
    await point.hover();
    await app.page.waitForFunction(() => document.querySelector('[data-chart-tooltip="e2e-1001"]') instanceof HTMLElement);
    expect(await tooltip.textContent()).toContain('25,000,000 it/s');
    expect(await tooltip.textContent()).toContain('Wall 40 ms');
    expect(await tooltip.textContent()).toContain('CPU 30 ms');
    expect(await tooltip.getAttribute('role')).toBe('tooltip');
    const tooltipBox = await tooltip.boundingBox();
    const padding = await tooltip.evaluate((element) => parseFloat(getComputedStyle(element).paddingLeft));
    const tooltipTextBounds = await tooltip.locator('p').evaluateAll((nodes) => nodes.map((node) => node.getBoundingClientRect()));
    expect(tooltipBox!.width).toBeLessThanOrEqual(280);
    expect(padding).toBeGreaterThanOrEqual(8);
    expect(tooltipTextBounds.every((rect) => rect.width > 0 && rect.height > 0 && rect.left >= tooltipBox!.x + padding - 1 && rect.right <= tooltipBox!.x + tooltipBox!.width - padding + 1)).toBe(true);
    expect(await marker.getAttribute('cx')).toBe(beforeX);
    expect(await marker.getAttribute('cy')).toBe(beforeY);
    await point.focus();
    await expectTooltipNearMarker(tooltip, marker);
  } finally {
    await app.close();
  }
});

test('history and insights screenshots cover metrics and bottleneck views', async () => {
  const app = await startApp();
  try {
    await app.page.goto(app.origin);
    const tabs = app.page.getByRole('tab');
    await expectTabContrast(tabs, 1);
    await tabs.nth(1).click();
    await visible(app.page.getByRole('columnheader', { name: 'Peak RSS' }));
    await visible(app.page.getByRole('heading', { name: 'Run history' }));
    const firstRun = app.page.getByRole('button', { name: 'Inspect run e2e-1001' });
    const historyScroll = app.page.locator('[data-history-scroll]');
    await historyScroll.evaluate((element) => { element.scrollLeft = 220; });
    const overlapHit = await app.page.evaluate(() => {
      const scroll = document.querySelector('[data-history-scroll]')!;
      const pinned = scroll.querySelector('thead th[scope="col"]')!;
      const pinnedCell = scroll.querySelector('tbody td.sticky')!;
      const profile = scroll.querySelector('thead th:nth-child(2)')!;
      const pinnedBox = pinned.getBoundingClientRect();
      const cellBox = pinnedCell.getBoundingClientRect();
      const profileBox = profile.getBoundingClientRect();
      const headerHit = document.elementFromPoint(pinnedBox.left + 12, pinnedBox.top + pinnedBox.height / 2);
      const cellHit = document.elementFromPoint(cellBox.left + 12, cellBox.top + cellBox.height / 2);
      return { headerHit: headerHit === pinned, cellHit: cellHit === pinnedCell || cellHit?.closest('td.sticky') === pinnedCell, pinnedLeft: pinnedBox.left, profileLeft: profileBox.left };
    });
    expect(overlapHit.pinnedLeft).toBeLessThanOrEqual(overlapHit.profileLeft);
    expect(overlapHit.headerHit).toBe(true);
    expect(overlapHit.cellHit).toBe(true);
    await historyScroll.evaluate((element) => { element.scrollLeft = 0; });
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
    await app.page.waitForFunction(() => document.querySelector('[data-chart-tooltip="e2e-1001"]') instanceof HTMLElement);
    expect(await marker.getAttribute('cx')).toBe(beforeX);
    expect(await marker.getAttribute('cy')).toBe(beforeY);
    const tooltip = app.page.locator('[data-chart-tooltip="e2e-1001"]');
    await visible(tooltip);
    expect(await tooltip.getAttribute('role')).toBe('tooltip');
    expect(await tooltip.textContent()).toContain('1,000,000 iterations');
    await expectTooltipNearMarker(tooltip, marker);
    expect(await app.page.locator('[data-chart-tooltip]').count()).toBe(1);
    await scalePoint.focus();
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
    const tabs = app.page.getByRole('tab');
    await expectTabContrast(tabs, 0);
    const throughputPoint = app.page.locator('svg[aria-label^="Compute throughput"] circle[fill="transparent"]').first();
    await throughputPoint.hover();
    const throughputTooltip = app.page.locator('[data-chart-tooltip="e2e-1001"]');
    await visible(throughputTooltip);
    const throughputBox = await throughputTooltip.boundingBox();
    await expectTooltipNearMarker(throughputTooltip, app.page.locator('circle[data-chart-marker="e2e-1001"]'));
    await app.page.getByRole('tab', { name: 'Insights' }).click();
    const scalePoint = app.page.locator('svg[aria-label^="Run scaling chart"] circle[fill="transparent"]').first();
    await scalePoint.hover();
    await app.page.waitForFunction(() => document.querySelector('[data-chart-tooltip="e2e-1001"]') instanceof HTMLElement);
    expect(await app.page.evaluate(() => document.documentElement.scrollWidth <= document.documentElement.clientWidth)).toBe(true);
    const tooltip = app.page.locator('[data-chart-tooltip="e2e-1001"]');
    await visible(tooltip);
    const tooltipBox = await tooltip.boundingBox();
    await expectTooltipNearMarker(tooltip, app.page.locator('circle[data-chart-marker="e2e-1001"]'));
  } finally {
    await app.close();
  }
});
