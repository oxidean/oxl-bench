import { cleanup, configure, render } from '@octanejs/testing-library';
import type { RenderResult } from '@octanejs/testing-library';
import { setIsOctaneActEnvironment } from 'octane/internal/client';
import type { ComponentBody } from 'octane';
import { expect, test, afterEach, beforeEach } from 'bun:test';
import type { BenchmarkRun } from '../src/api';
import { KpiCards } from '../src/components/KpiCards.tsrx';
import { RunDetail } from '../src/components/RunDetail.tsrx';
import { StatusBadge } from '../src/components/StatusBadge.tsrx';
import { ComparisonTable } from '../src/components/ComparisonPanel.tsrx';
import type { ComparisonAttempt, ComparisonDetail } from '../src/api';
import { TrendChart } from '../src/components/TrendChart.tsrx';
import { ScatterChart } from '../src/components/ScatterChart.tsrx';
import { summarize } from '../src/lib/stats';
configure({ asyncUtilTimeout: 1000 });
setIsOctaneActEnvironment(true);

type View = RenderResult;
function snapshot(component: ComponentBody, props: unknown): View {
  return render(component, { props });
}

const completedRun: BenchmarkRun = {
  id: '1001', created_at: 1_800_000_000_000, status: 'completed', profile: 'compute', iterations: 1_000_000,
  result: { elapsed_ms: 40, cpu_ms: 30, peak_rss_bytes: 1_500_000, iterations_per_second: 25_000_000, exit_code: 0, checksum: '173917679', timing_available: true, host: 'local-arm64', oxl_version: '0.33.4' },
  pipeline: { created_at: 1_800_000_000_000, dispatched_at: 1_800_000_000_010, started_at: 1_800_000_000_020, finished_at: 1_800_000_000_060 },
};

const failedRun: BenchmarkRun = {
  id: '1002', created_at: 1_800_000_001_000, status: 'failed', profile: 'memory', iterations: 12_000_000,
  result: { elapsed_ms: 90, cpu_ms: 80, peak_rss_bytes: 12_000_000, exit_code: 1, timing_available: false },
  pipeline: { created_at: 1_800_000_001_000, dispatched_at: 1_800_000_001_010, started_at: 1_800_000_001_020, finished_at: 1_800_000_001_110 },
};

beforeEach(() => setIsOctaneActEnvironment(true));
afterEach(cleanup);

test('KPI render snapshot retains completion, failures, best throughput and process median', () => {
  const summary = summarize([completedRun, failedRun]);
  const view = snapshot(KpiCards, { summary });
  expect(view.container.innerHTML).toMatchSnapshot();
  expect(view.getByText(/50% failure rate/)).toBeTruthy();
});

test('run-detail snapshot preserves five pipeline stages and all result metrics', () => {
  const view = snapshot(RunDetail, { run: completedRun });
  expect(view.container.innerHTML).toMatchSnapshot();
  for (const label of ['Run pipeline', 'Accepted', 'Publish', 'Dispatch', 'Benchmark', 'Persist', 'Wall time', 'CPU time', 'Peak memory', 'Throughput', 'Timing source', 'Exit code', 'Checksum', 'Host', 'Oxl version']) expect(view.container.textContent).toContain(label);
  expect(view.container.textContent).toContain('173917679');
  expect(view.container.textContent).toContain('local-arm64');
  expect(view.container.textContent).toContain('0.33.4');
});

test('failed low-resolution run retains failed status, RSS, exit and timing availability', () => {
  const view = snapshot(RunDetail, { run: failedRun });
  expect(view.container.innerHTML).toMatchSnapshot();
  expect(view.container.textContent).toContain('Failed');
  expect(view.container.textContent).toContain('11.4 MB');
  expect(view.container.textContent).toContain('Low resolution');
  expect(view.container.textContent).toContain('1');
});

test('throughput chart snapshot renders accessible datapoints without an active tooltip', () => {
  const view = snapshot(TrendChart, { points: [{ id: '1001', t: 1_800_000_000_000, iterations: 1_000_000, itps: 25_000_000, elapsedMs: 40, cpuMs: 30, peakRssBytes: 1_500_000 }, { id: '1002', t: 1_800_000_001_000, iterations: 2_000_000, itps: 30_000_000, elapsedMs: 55, cpuMs: 35, peakRssBytes: 2_000_000 }] });
  expect(view.container.innerHTML).toMatchSnapshot();
  expect(view.getByRole('img', { name: /Run 1001.*25,000,000.*1,000,000.*40 ms.*30 ms/ }).getAttribute('tabindex')).toBe('0');
  expect(view.container.querySelector('[data-chart-tooltip]')).toBeNull();
});

test('scale chart snapshot exposes accessible points, axes, and process metrics', () => {
  const view = snapshot(ScatterChart, { points: [{ id: '2001', createdAt: 1_800_000_000_000, iterations: 1_000_000, elapsedMs: 40, cpuMs: 30, peakRssBytes: 1_500_000, itps: 25_000_000, timingAvailable: true, profile: 'compute' }] });
  expect(view.container.innerHTML).toMatchSnapshot();
  expect(view.getByRole('img', { name: /Run 2001.*1,000,000.*40 ms.*30 ms.*1.4 MB/ }).getAttribute('tabindex')).toBe('0');
  expect(view.container.querySelector('[data-chart-tooltip]')).toBeNull();
});

test('status badge snapshot covers all user-visible status labels', () => {
  const labels = ['Publishing', 'Queued', 'Running', 'Complete', 'Failed'] as const;
  for (const [status, label] of [['publish_pending', labels[0]], ['queued', labels[1]], ['running', labels[2]], ['completed', labels[3]], ['failed', labels[4]]] as const) {
    const view = snapshot(StatusBadge, { status });
    expect(view.container.innerHTML).toMatchSnapshot();
    expect(view.container.textContent).toContain(label);
    view.unmount();
  }
});

const runningComparison: ComparisonDetail = {
  id: 'c1',
  status: 'running',
  requested_repetitions: 10,
  total_attempts: 150,
  completed_attempts: 0,
  current_case_id: 'integer-chain',
  current_repetition: 1,
  current_language: 'oxl',
  execution_order: ['oxl', 'rust', 'go', 'rust', 'go', 'oxl', 'go', 'oxl', 'rust'],
  cases: [{ id: 'integer-chain', label: 'Integer chain', default_size: 10_000_000, max_size: 100_000_000 }],
  attempts: [],
  created_at: '2026-12-11T00:00:00Z',
  finished_at: null,
  error: null,
  results: [],
};

test('comparison table snapshot renders an in-flight manifest with zero attempts', () => {
  const view = snapshot(ComparisonTable, { comparison: runningComparison });
  expect(view.container.innerHTML).toMatchSnapshot();
  expect(view.container.textContent).toContain('Comparison running · 0 of 150 attempts');
  expect(view.container.textContent).toContain('0 / 10');
  expect(view.container.textContent).toContain('Checksum parity is judged once');
  expect(view.container.textContent).not.toContain('Comparison incomplete');
});

test('comparison table reports incomplete when a finished manifest misses samples', () => {
  const view = snapshot(ComparisonTable, { comparison: { ...runningComparison, status: 'completed', current_case_id: null, current_repetition: null, current_language: null } });
  expect(view.container.textContent).toContain('Comparison incomplete');
});

function attempt(overrides: Partial<ComparisonAttempt>): ComparisonAttempt {
  return {
    run_id: 'a1', case_id: 'integer-chain', language: 'oxl', repetition: 1, order: 0, state: 'queued',
    seed: 42, size: 10_000_000, checksum: null, expected_checksum: null, started_at: null, finished_at: null,
    error: null, service_cpu_usec: null, service_peak_rss_bytes: null, child_elapsed_ns: null,
    child_cpu_usec: null, child_peak_rss_bytes: null, queue_latency_ns: null,
    completed_requests: null, failed_requests: null, ...overrides,
  };
}

test('comparison rows count queued attempts as pending, not failed', () => {
  const mixed: ComparisonDetail = {
    ...runningComparison,
    completed_attempts: 3,
    attempts: [
      attempt({ run_id: 'ok-1', state: 'completed', checksum: '12345678901' }),
      attempt({ run_id: 'ok-2', language: 'rust', state: 'completed', checksum: '12345678901' }),
      attempt({ run_id: 'bad-1', language: 'go', state: 'infrastructure_failed', error: 'workload exceeded 120 seconds' }),
      attempt({ run_id: 'pend-1', language: 'go', state: 'queued' }),
      attempt({ run_id: 'pend-2', language: 'rust', state: 'queued' }),
    ],
  };
  const view = snapshot(ComparisonTable, { comparison: mixed });
  expect(view.container.innerHTML).toMatchSnapshot();
  expect(view.container.textContent).toContain('1 pending · 1 failed');
  expect(view.container.textContent).toContain('1 pending · 0 failed');
  expect(view.container.textContent).toContain('0 pending · 0 failed');
  expect(view.container.textContent).toContain('Pending');
  expect(view.container.textContent).toContain('3 of 5 settled');
});

test('status badge renders every user-visible status label', () => {
  for (const [status, label] of [['publish_pending', 'Publishing'], ['queued', 'Queued'], ['running', 'Running'], ['completed', 'Complete'], ['failed', 'Failed']] as const) {
    const view = snapshot(StatusBadge, { status });
    expect(view.container.textContent).toContain(label);
    view.unmount();
  }
});
