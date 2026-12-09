import { chromium } from 'playwright';
import type { Browser, BrowserContext, Page } from 'playwright';
import { createServer, type Server } from 'node:http';
import { readFile } from 'node:fs/promises';
import { extname, resolve, sep } from 'node:path';
import type { BenchmarkRun } from '../src/api';

export interface AppSession {
  browser: Browser;
  context: BrowserContext;
  page: Page;
  runs: BenchmarkRun[];
  origin: string;
  close(): Promise<void>;
}

const MIME: Record<string, string> = { '.css': 'text/css; charset=utf-8', '.html': 'text/html; charset=utf-8', '.js': 'text/javascript; charset=utf-8', '.svg': 'image/svg+xml', '.woff2': 'font/woff2' };

export function fixtureRun(overrides: Partial<BenchmarkRun> = {}): BenchmarkRun {
  const created = 1_800_000_000_000;
  return {
    id: 'e2e-1001', created_at: created, status: 'completed', profile: 'compute', iterations: 1_000_000,
    result: { elapsed_ms: 40, cpu_ms: 30, peak_rss_bytes: 1_500_000, iterations_per_second: 25_000_000, exit_code: 0, checksum: '173917679', timing_available: true, host: 'local-arm64', oxl_version: '0.33.4' },
    pipeline: { created_at: created, dispatched_at: created + 10, started_at: created + 20, finished_at: created + 60 },
    ...overrides,
  };
}

async function listen(server: Server): Promise<void> {
  const { promise, resolve: ready, reject } = Promise.withResolvers<void>();
  server.once('error', reject);
  server.listen(0, '127.0.0.1', ready);
  await promise;
}

async function closeServer(server: Server): Promise<void> {
  const { promise, resolve: closed, reject } = Promise.withResolvers<void>();
  server.close((error) => error ? reject(error) : closed());
  await promise;
}

export async function startApp(): Promise<AppSession> {
  const dist = resolve(process.cwd(), 'dist');
  const server = createServer(async (request, response) => {
    try {
      const pathname = new URL(request.url ?? '/', 'http://127.0.0.1').pathname;
      const relative = pathname === '/' ? 'index.html' : decodeURIComponent(pathname.slice(1));
      const filePath = resolve(dist, relative);
      if (filePath !== dist && !filePath.startsWith(`${dist}${sep}`)) {
        response.writeHead(404).end('Not found');
        return;
      }
      const contents = await readFile(filePath);
      response.writeHead(200, { 'Content-Type': MIME[extname(filePath)] ?? 'application/octet-stream' }).end(contents);
    } catch {
      response.writeHead(404).end('Not found');
    }
  });
  let browser: Browser | undefined;
  let context: BrowserContext | undefined;
  try {
    await listen(server);
    const address = server.address();
    if (!address || typeof address === 'string') throw new Error('Test server did not expose its port');
    const origin = `http://127.0.0.1:${address.port}`;
    browser = await chromium.launch({ headless: true });
    context = await browser.newContext({ viewport: { width: 1440, height: 1000 }, deviceScaleFactor: 1, locale: 'en-US', timezoneId: 'UTC', colorScheme: 'dark' });
    const runs = [fixtureRun(), fixtureRun({
      id: 'e2e-1002', created_at: 1_800_000_001_000, status: 'failed', profile: 'memory', iterations: 12_000_000,
      result: { elapsed_ms: 90, cpu_ms: 80, peak_rss_bytes: 12_000_000, exit_code: 1, timing_available: false, host: 'local-arm64', oxl_version: '0.33.4', checksum: 'failed-checksum' },
      pipeline: { created_at: 1_800_000_001_000, dispatched_at: 1_800_000_001_010, started_at: 1_800_000_001_020, finished_at: 1_800_000_001_110 },
    })];
    let counter = 0;
    const page = await context.newPage();
    await page.route('**/api/runs', async (route) => {
      const method = route.request().method();
      if (method === 'GET') return route.fulfill({ json: { runs: [...runs] } });
      if (method === 'POST') {
        const body = route.request().postDataJSON() as { profile: 'compute' | 'memory'; iterations: number };
        const created = 1_800_000_100_000 + ++counter;
        const run = fixtureRun({ id: `e2e-created-${counter}`, created_at: created, status: 'publish_pending', profile: body.profile, iterations: body.iterations, result: {}, pipeline: { created_at: created, dispatched_at: 0, started_at: 0, finished_at: 0 } });
        runs.unshift(run);
        return route.fulfill({ status: 202, json: run });
      }
      if (method === 'DELETE') {
        runs.splice(0);
        return route.fulfill({ json: { status: 'ok' } });
      }
      return route.continue();
    });
    return {
      browser, context, page, runs, origin,
      async close() {
        await context!.close();
        await browser!.close();
        await closeServer(server);
      },
    };
  } catch (error) {
    await context?.close();
    await browser?.close();
    await closeServer(server);
    throw error;
  }
}
