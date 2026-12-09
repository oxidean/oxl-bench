import { test, expect } from 'bun:test';
import { createRun, listRuns, resetRuns } from '../src/api';
import type { BenchmarkRun } from '../src/api';

function run(id: string): BenchmarkRun {
  return {
    id, created_at: 1_800_000_000_000, status: 'completed', profile: 'compute', iterations: 1_000_000,
    result: { elapsed_ms: 40, cpu_ms: 30, peak_rss_bytes: 1_500_000, iterations_per_second: 25_000_000, exit_code: 0, checksum: 'checksum', timing_available: true, host: 'local-arm64', oxl_version: '0.33.4' },
    pipeline: { created_at: 1_800_000_000_000, dispatched_at: 1_800_000_000_010, started_at: 1_800_000_000_020, finished_at: 1_800_000_000_060 },
  };
}

test('listRuns preserves every backend result and pipeline field', async () => {
  const expected = run('api-1');
  const original = globalThis.fetch;
  globalThis.fetch = async () => Response.json({ runs: [expected] });
  try {
    const result = await listRuns();
    expect(result).toEqual([expected]);
    expect(result[0].result?.timing_available).toBe(true);
    expect(result[0].result?.host).toBe('local-arm64');
    expect(result[0].result?.oxl_version).toBe('0.33.4');
  } finally { globalThis.fetch = original; }
});

test('createRun sends exact profile and iteration count', async () => {
  const original = globalThis.fetch;
  let request: RequestInit | undefined;
  globalThis.fetch = async (_input, init) => { request = init; return Response.json(run('api-2'), { status: 202 }); };
  try {
    await createRun('memory', 12_000_000);
    expect(request?.method).toBe('POST');
    expect(JSON.parse(String(request?.body))).toEqual({ profile: 'memory', iterations: 12_000_000 });
  } finally { globalThis.fetch = original; }
});

test('reset uses DELETE and API error bodies reach the caller', async () => {
  const original = globalThis.fetch;
  let method = '';
  globalThis.fetch = async (_input, init) => { method = String(init?.method); return Response.json({ status: 'ok' }); };
  try { await resetRuns(); expect(method).toBe('DELETE'); }
  finally { globalThis.fetch = original; }
  globalThis.fetch = async () => Response.json({ error: 'reset denied' }, { status: 500 });
  try { await expect(resetRuns()).rejects.toThrow('reset denied'); }
  finally { globalThis.fetch = original; }
});
