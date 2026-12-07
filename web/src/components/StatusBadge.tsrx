import type { BenchmarkRun } from '../api';

const STATUS_STYLES: Record<BenchmarkRun['status'], string> = {
  publish_pending: 'border-sky-500/40 bg-sky-500/10 text-sky-300',
  queued: 'border-sky-500/40 bg-sky-500/10 text-sky-300',
  running: 'border-lime-500/40 bg-lime-500/10 text-lime-300',
  completed: 'border-emerald-500/40 bg-emerald-500/10 text-emerald-300',
  failed: 'border-rose-500/40 bg-rose-500/10 text-rose-300',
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
    <span class="size-1.5 rounded-full bg-current" />
    {STATUS_LABELS[props.status]}
  </span>
}
