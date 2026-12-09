import type { BenchmarkRun } from '../api';

const STATUS_STYLES: Record<BenchmarkRun['status'], string> = {
  publish_pending: 'border-chart-2/40 bg-chart-2/10 text-chart-2',
  queued: 'border-chart-2/40 bg-chart-2/10 text-chart-2',
  running: 'border-running/40 bg-running/10 text-running',
  completed: 'border-success/40 bg-success/10 text-success',
  failed: 'border-destructive/40 bg-destructive/10 text-destructive',
};

const STATUS_LABELS: Record<BenchmarkRun['status'], string> = {
  publish_pending: 'Publishing',
  queued: 'Queued',
  running: 'Running',
  completed: 'Complete',
  failed: 'Failed',
};

export function StatusBadge(props: { status: BenchmarkRun['status'] }) @{
  <span class={['inline-flex items-center gap-1.5 rounded-full border px-2 py-0.5 text-[11px] font-medium whitespace-nowrap', STATUS_STYLES[props.status]]}>
    <span class="size-1.5 rounded-full bg-current" aria-hidden="true" />
    {STATUS_LABELS[props.status]}
  </span>
}
