import type { BenchmarkRun } from '../api';

export function formatRate(value: number): string {
  return new Intl.NumberFormat('en-US', { maximumFractionDigits: 0 }).format(value);
}

export function formatDuration(value: number): string {
  if (value < 1000) return `${Math.round(value)} ms`;
  return `${(value / 1000).toFixed(2)} s`;
}

export function formatTime(value: number): string {
  return new Date(value).toLocaleTimeString(undefined, { hour: '2-digit', minute: '2-digit', second: '2-digit' });
}

export function formatMb(bytes: number): string {
  return `${(bytes / 1024 / 1024).toFixed(1)} MB`;
}

export const STATUS_LABELS: Record<BenchmarkRun['status'], string> = {
  publish_pending: 'Publishing',
  queued: 'Queued',
  running: 'Running',
  completed: 'Complete',
  failed: 'Failed',
};

export interface FlowStage {
  name: string;
  detail: string;
  state: 'done' | 'active' | 'pending' | 'failed';
  durationMs: number | null;
  hint: string | null;
}

const ACTIVE_RUN_STATUSES: BenchmarkRun['status'][] = ['publish_pending', 'queued', 'running'];

/** Is the run still moving through the pipeline? */
export function isRunActive(run: BenchmarkRun): boolean {
  return ACTIVE_RUN_STATUSES.includes(run.status);
}

/**
 * Derive the stage flow of one run from its recorded transitions:
 * API accept → DynamoDB insert → SNS publish (worker) → SQS dispatch
 * (fan-out or reconciler) → isolated benchmark process → result write.
 * Each stage carries a bottleneck hint when it dominates the run.
 */
export function pipelineStages(run: BenchmarkRun): FlowStage[] {
  const p = run.pipeline;
  const failed = run.status === 'failed';

  function stage(state: FlowStage['state'], name: string, detail: string, durationMs: number | null, hint: string | null): FlowStage {
    return { name, detail, state, durationMs, hint };
  }

  const accepted: FlowStage = stage('done', 'Accepted', 'API · DynamoDB insert', 0, null);
  accepted.durationMs = 0;

  let publish: FlowStage;
  if (p.dispatched_at > 0) {
    const ms = p.dispatched_at - p.created_at;
    publish = stage('done', 'Publish', 'worker → Floci SNS', ms, ms > 2000 ? 'Slow publish — worker retry loop had to repeat' : null);
  } else if (run.status === 'publish_pending') {
    publish = stage('active', 'Publish', 'worker → Floci SNS', null, null);
  } else {
    publish = stage(failed ? 'done' : 'pending', 'Publish', 'worker → Floci SNS', null, null);
  }

  let dispatch: FlowStage;
  if (p.started_at > 0) {
    const ms = p.started_at - p.dispatched_at;
    const hint = ms > 10500
      ? 'Floci fan-out dropped the message — reconciler recovered it (~10 s floor)'
      : ms > 3000
        ? 'Slow fan-out — SNS → SQS delivery lagged'
        : null;
    dispatch = stage('done', 'Dispatch', 'SNS → SQS → worker', ms, hint);
  } else if (p.dispatched_at > 0) {
    dispatch = stage('active', 'Dispatch', 'SNS → SQS → worker', null, null);
  } else {
    dispatch = stage('pending', 'Dispatch', 'SNS → SQS → worker', null, null);
  }

  let benchmark: FlowStage;
  if (p.finished_at > 0) {
    const ms = p.finished_at - p.started_at;
    const hint = failed
      ? 'Benchmark process failed — check exit code in history'
      : ms < 10
        ? 'Below /usr/bin/time resolution — raise iterations for a usable sample'
        : ms > 5000
          ? 'Sustained sample — expected for large iteration counts'
          : null;
    benchmark = stage(failed ? 'failed' : 'done', 'Benchmark', 'isolated Oxl process', ms, hint);
  } else if (p.started_at > 0) {
    benchmark = stage('active', 'Benchmark', 'isolated Oxl process', null, null);
  } else {
    benchmark = stage('pending', 'Benchmark', 'isolated Oxl process', null, null);
  }

  const persisted: FlowStage = failed
    ? stage('failed', 'Persist', 'result → DynamoDB', 0, null)
    : p.finished_at > 0
      ? stage('done', 'Persist', 'result → DynamoDB', 0, null)
      : stage('pending', 'Persist', 'result → DynamoDB', 0, null);

  return [accepted, publish, dispatch, benchmark, persisted];
}
