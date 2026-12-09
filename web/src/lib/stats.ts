import type { BenchmarkRun } from '../api';

export interface RunSummary {
  total: number;
  completed: number;
  failed: number;
  active: number;
  failureRate: number;
  timingUnavailable: number;
  best: { itps: number; iterations: number; id: string } | null;
  medianDispatchMs: number | null;
  dispatchDrops: number;
  slowDispatches: number;
  medianBenchmarkMs: number | null;
}

function median(values: number[]): number | null {
  const sorted = values.filter((v) => Number.isFinite(v)).sort((a, b) => a - b);
  if (sorted.length === 0) return null;
  const mid = Math.floor(sorted.length / 2);
  return sorted.length % 2 ? sorted[mid] : (sorted[mid - 1] + sorted[mid]) / 2;
}

/** Aggregate insight metrics across the retained run history. */
export function summarize(runs: BenchmarkRun[]): RunSummary {
  const completedRuns = runs.filter((r) => r.status === 'completed' && r.result);
  const failed = runs.filter((r) => r.status === 'failed').length;
  const active = runs.filter((r) => ['publish_pending', 'queued', 'running'].includes(r.status)).length;

  let best: RunSummary['best'] = null;
  for (const run of completedRuns) {
    const itps = run.result?.iterations_per_second ?? 0;
    if (itps > 0 && (!best || itps > best.itps)) {
      best = { itps, iterations: run.iterations, id: run.id };
    }
  }

  const dispatchMs: number[] = [];
  const benchmarkMs: number[] = [];
  let dispatchDrops = 0;
  let slowDispatches = 0;
  for (const run of completedRuns) {
    const p = run.pipeline;
    if (p.started_at > 0 && p.dispatched_at > 0) {
      const ms = p.started_at - p.dispatched_at;
      dispatchMs.push(ms);
      if (ms > 10500) dispatchDrops += 1;
      else if (ms > 3000) slowDispatches += 1;
    }
    if (p.finished_at > 0 && p.started_at > 0) benchmarkMs.push(p.finished_at - p.started_at);
  }

  return {
    total: runs.length,
    completed: completedRuns.length,
    failed,
    active,
    failureRate: runs.length > 0 ? failed / runs.length : 0,
    timingUnavailable: completedRuns.filter((run) => run.result?.timing_available === false || (run.result?.elapsed_ms ?? 0) <= 0).length,
    best,
    medianDispatchMs: median(dispatchMs),
    dispatchDrops,
    slowDispatches,
    medianBenchmarkMs: median(benchmarkMs),
  };
}

export interface TrendPoint {
  id: string;
  t: number;
  iterations: number;
  itps: number;
  elapsedMs: number | null;
  cpuMs: number | null;
  peakRssBytes: number | null;
}

/** Throughput trend across completed compute runs, oldest first. */
export function throughputTrend(runs: BenchmarkRun[]): TrendPoint[] {
  return runs
    .filter((r) => r.status === 'completed' && r.profile === 'compute' && (r.result?.iterations_per_second ?? 0) > 0)
    .sort((a, b) => a.created_at - b.created_at)
    .map((r) => ({
      id: r.id,
      t: r.created_at,
      iterations: r.iterations,
      itps: r.result!.iterations_per_second!,
      elapsedMs: r.result?.elapsed_ms ?? null,
      cpuMs: r.result?.cpu_ms ?? null,
      peakRssBytes: r.result?.peak_rss_bytes ?? null,
    }));
}

export interface ScatterPoint {
  id: string;
  createdAt: number;
  iterations: number;
  elapsedMs: number;
  cpuMs: number | null;
  peakRssBytes: number | null;
  itps: number | null;
  timingAvailable: boolean;
  profile: 'compute' | 'memory';
}

/** Scale-behaviour points: iterations vs measured wall time per completed run. */
export function scatterPoints(runs: BenchmarkRun[]): ScatterPoint[] {
  return runs
    .filter((r) => r.status === 'completed' && r.result && (r.result.elapsed_ms ?? 0) > 0)
    .map((r) => ({
      id: r.id,
      createdAt: r.created_at,
      iterations: r.iterations,
      elapsedMs: r.result!.elapsed_ms!,
      cpuMs: r.result?.cpu_ms ?? null,
      peakRssBytes: r.result?.peak_rss_bytes ?? null,
      itps: r.result?.iterations_per_second ?? null,
      timingAvailable: r.result?.timing_available !== false,
      profile: r.profile,
    }));
}

/** Per-profile comparison: median wall time and total RSS high-water mark. */
export function profileBreakdown(runs: BenchmarkRun[]) {
  const profiles = ['compute', 'memory'] as const;
  return profiles.map((profile) => {
    const rs = runs.filter((r) => r.status === 'completed' && r.profile === profile && r.result);
    const wall = median(rs.map((r) => r.result!.elapsed_ms ?? 0));
    const rss = rs.reduce((max, r) => Math.max(max, r.result?.peak_rss_bytes ?? 0), 0);
    const itps = median(rs.map((r) => r.result?.iterations_per_second ?? 0).filter((v) => v > 0));
    return { profile, count: rs.length, medianWallMs: wall, peakRss: rss, medianItps: itps };
  });
}
