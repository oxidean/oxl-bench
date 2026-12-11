import { test, expect } from 'bun:test';
import type { BenchmarkRun } from '../src/api';
import { getComparison } from '../src/api';
import { summarize, throughputTrend, scatterPoints, profileBreakdown } from '../src/lib/stats';
import { formatDuration, formatMb, formatRate, pipelineStages } from '../src/lib/format';

const sample = (overrides: Partial<BenchmarkRun> = {}): BenchmarkRun => ({
  id: 'r1',
  created_at: 1_800_000_000_000,
  status: 'completed',
  profile: 'compute',
  iterations: 1_000_000,
  result: { elapsed_ms: 40, cpu_ms: 30, peak_rss_bytes: 1_500_000, iterations_per_second: 25_000_000, exit_code: 0, checksum: '173917679', timing_available: true, host: 'local', oxl_version: '0.33.4' },
  pipeline: { created_at: 1_800_000_000_000, dispatched_at: 1_800_000_000_010, started_at: 1_800_000_000_020, finished_at: 1_800_000_000_060 },
  ...overrides,
});

test('summary keeps completion, failure, active, throughput and queue metrics distinct', () => {
  const runs = [
    sample(),
    sample({ id: 'r2', profile: 'memory', status: 'failed', result: { elapsed_ms: 90, cpu_ms: 80, peak_rss_bytes: 12_000_000, exit_code: 1 }, pipeline: { created_at: 1_800_000_001_000, dispatched_at: 1_800_000_001_010, started_at: 1_800_000_001_020, finished_at: 1_800_000_001_110 } }),
    sample({ id: 'r3', status: 'running', result: null, pipeline: { created_at: 1_800_000_002_000, dispatched_at: 1_800_000_002_010, started_at: 1_800_000_002_020, finished_at: 0 } }),
  ];
  expect(summarize(runs)).toEqual({ total: 3, completed: 1, failed: 1, active: 1, failureRate: 1 / 3, timingUnavailable: 0, best: { itps: 25_000_000, iterations: 1_000_000, id: 'r1' }, medianDispatchMs: 10, dispatchDrops: 0, slowDispatches: 0, medianBenchmarkMs: 40 });
});
test('summary counts completed workloads with unavailable timing resolution', () => {
  const lowResolution = sample({ id: 'low', result: { elapsed_ms: 0, timing_available: false } });
  expect(summarize([lowResolution]).timingUnavailable).toBe(1);
});

test('comparison client normalizes Go nil slices to arrays', async () => {
  const original = globalThis.fetch;
  const payload = { id: 'c1', status: 'running', requested_repetitions: 10, total_attempts: 150, completed_attempts: 0, current_case_id: null, current_repetition: null, current_language: null, execution_order: null, cases: null, attempts: null, created_at: '2026-12-11T00:00:00Z', finished_at: null, error: null, results: null };
  globalThis.fetch = (async () => new Response(JSON.stringify(payload), { status: 200, headers: { 'content-type': 'application/json' } })) as typeof fetch;
  try {
    const detail = await getComparison('c1');
    expect(detail.attempts).toEqual([]);
    expect(detail.cases).toEqual([]);
    expect(detail.execution_order).toEqual([]);
    expect(detail.results).toEqual([]);
  } finally {
    globalThis.fetch = original;
  }
});
test('timing diagnostics count reconciler and slow fan-out dispatches', () => {
  const fast = sample();
  const slow = sample({ id: 'r2', pipeline: { created_at: 0, dispatched_at: 100, started_at: 3_200, finished_at: 0 } });
  const recovered = sample({ id: 'r3', pipeline: { created_at: 0, dispatched_at: 100, started_at: 10_700, finished_at: 0 } });
  const summary = summarize([fast, slow, recovered]);
  expect(summary.dispatchDrops).toBe(1);
  expect(summary.slowDispatches).toBe(1);
  expect(summary.medianDispatchMs).toBe(3_100);
});

test('charts and profile comparison retain their source populations', () => {
  const compute = sample({ created_at: 20 });
  const memory = sample({ id: 'm1', created_at: 10, profile: 'memory', iterations: 12_000_000, result: { elapsed_ms: 60, cpu_ms: 50, peak_rss_bytes: 12_000_000, iterations_per_second: 200_000_000 } });
  const trend = throughputTrend([compute, memory]);
  expect(trend.map((p) => p.id)).toEqual(['r1']);
  expect(trend[0]).toMatchObject({ iterations: 1_000_000, elapsedMs: 40, cpuMs: 30, peakRssBytes: 1_500_000 });
  const scatter = scatterPoints([compute, memory]);
  expect(scatter).toHaveLength(2);
  expect(scatter.find((p) => p.id === 'm1')).toMatchObject({ createdAt: 10, cpuMs: 50, peakRssBytes: 12_000_000, itps: 200_000_000, timingAvailable: true });
  expect(profileBreakdown([compute, memory])).toEqual([
    { profile: 'compute', count: 1, medianWallMs: 40, peakRss: 1_500_000, medianItps: 25_000_000 },
    { profile: 'memory', count: 1, medianWallMs: 60, peakRss: 12_000_000, medianItps: 200_000_000 },
  ]);
});

test('formatters preserve units and readable magnitudes', () => {
  expect(formatRate(25_000_000)).toBe('25,000,000');
  expect(formatDuration(40)).toBe('40 ms');
  expect(formatMb(1_500_000)).toBe('1.4 MB');
});

test('pipeline details expose publish, dispatch, run and persist stages', () => {
  expect(pipelineStages(sample()).map((stage) => stage.name)).toEqual(['Accepted', 'Publish', 'Dispatch', 'Benchmark', 'Persist']);
  expect(pipelineStages(sample({ result: { elapsed_ms: 1, timing_available: false } })).map((stage) => stage.name)).toHaveLength(5);
});
