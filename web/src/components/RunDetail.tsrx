import { Card, CardContent, CardDescription, CardHeader, CardTitle } from '@octanejs/shadcn/base-ui/Card';
import { CircleCheck, Database, Timer, Workflow, Zap } from '@octanejs/lucide';
import type { BenchmarkRun } from '../api';
import { formatDuration, formatMb, formatRate, formatTime, pipelineStages, STATUS_LABELS } from '../lib/format';
import type { FlowStage } from '../lib/format';
import { StatusBadge } from './StatusBadge.tsrx';

interface RenderStage extends FlowStage {
  icon: typeof CircleCheck;
  timeText: string;
  live: boolean;
}

function renderStages(run: BenchmarkRun): RenderStage[] {
  return pipelineStages(run).map((stage, index) => {
    const icons = [Database, Zap, Workflow, Timer, CircleCheck];
    const done = stage.state === 'done' || stage.state === 'failed';
    return {
      ...stage,
      icon: icons[index] ?? CircleCheck,
      live: stage.state === 'active',
      timeText: stage.state === 'active' ? 'in flight…' : done ? (index === 0 ? 'instant' : formatDuration(stage.durationMs ?? 0)) : '—',
    };
  });
}

export function RunDetail(props: { run: BenchmarkRun | null }) @{
  const run = props.run;
  if (!run) {
    return (
      <Card class="border-dashed">
        <CardContent class="flex min-h-40 items-center justify-center text-sm text-muted-foreground">
          Select a run in the history to inspect its pipeline and result.
        </CardContent>
      </Card>
    );
  }
  const stages = renderStages(run);
  const result = run.result;
  <Card>
    <CardHeader>
      <div class="flex w-full flex-wrap items-center justify-between gap-2">
        <div>
          <CardTitle class="flex items-center gap-2 font-display text-lg"><Workflow size={15} class="text-primary" /> {`Run #${run.id as string}`}</CardTitle>
          <CardDescription class="mt-0.5">{`${formatTime(run.created_at)} · ${run.profile === 'memory' ? 'Memory' : 'Compute'} · ${formatRate(run.iterations)} iterations`}</CardDescription>
        </div>
        <StatusBadge status={run.status} />
      </div>
    </CardHeader>
    <CardContent class="space-y-4">
      <ol class="flex flex-wrap gap-2" aria-label="Pipeline stages of the selected run">
        @for (const stage of stages; key stage.name) {
          <li class={['grid min-w-36 flex-1 gap-0.5 rounded-lg border p-3 text-xs', stage.state === 'active' ? 'border-primary/50 bg-primary/5' : stage.state === 'failed' ? 'border-rose-500/40 bg-rose-500/10' : stage.state === 'done' ? 'border-border bg-muted/30' : 'border-border/50 bg-transparent opacity-60']}>
            <span class="flex items-center gap-1.5 font-semibold text-foreground"><stage.icon size={13} class="text-primary" /> {stage.name as string}</span>
            <span class="text-[11px] text-muted-foreground">{stage.detail as string}</span>
            <span class={['font-mono tabular-nums', stage.live ? 'text-lime-300' : stage.state === 'pending' ? 'text-muted-foreground' : 'text-emerald-300']}>{stage.timeText as string}</span>
            @if (stage.hint) { <span class="mt-1 rounded border border-amber-500/30 bg-amber-500/10 px-1.5 py-0.5 text-[10px] leading-snug text-amber-200">{stage.hint as string}</span> }
          </li>
        }
      </ol>
      <dl class="grid grid-cols-2 gap-2 text-xs sm:grid-cols-3">
        <div class="rounded-lg border border-border bg-muted/30 p-2.5"><dt class="text-muted-foreground">Wall time</dt><dd class="mt-0.5 font-mono tabular-nums">{result ? formatDuration(result.elapsed_ms ?? 0) : '—'}</dd></div>
        <div class="rounded-lg border border-border bg-muted/30 p-2.5"><dt class="text-muted-foreground">CPU time</dt><dd class="mt-0.5 font-mono tabular-nums">{result ? formatDuration(result.cpu_ms ?? 0) : '—'}</dd></div>
        <div class="rounded-lg border border-border bg-muted/30 p-2.5"><dt class="text-muted-foreground">Peak RSS</dt><dd class="mt-0.5 font-mono tabular-nums">{result ? formatMb(result.peak_rss_bytes ?? 0) : '—'}</dd></div>
        <div class="rounded-lg border border-border bg-muted/30 p-2.5"><dt class="text-muted-foreground">Throughput</dt><dd class="mt-0.5 font-mono tabular-nums">{result && (result.iterations_per_second ?? 0) > 0 ? `${formatRate(result.iterations_per_second!)} it/s` : '—'}</dd></div>
        <div class="rounded-lg border border-border bg-muted/30 p-2.5"><dt class="text-muted-foreground">Exit code</dt><dd class="mt-0.5 font-mono tabular-nums">{result ? String(result.exit_code ?? '—') : '—'}</dd></div>
        <div class="rounded-lg border border-border bg-muted/30 p-2.5"><dt class="text-muted-foreground">Checksum</dt><dd class="mt-0.5 truncate font-mono" title={result?.checksum ?? ''}>{result?.checksum ?? '—'}</dd></div>
      </dl>
      <p class="text-[11px] leading-snug text-muted-foreground">Stage timings come from the worker's status transitions. Dispatch covers Floci's SNS → SQS fan-out plus the worker's receive loop; when the fan-out silently drops a message, the reconciler processes the run after ~10 s, which shows up here.</p>
    </CardContent>
  </Card>
}
