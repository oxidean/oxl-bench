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
      timeText: stage.state === 'active' ? 'In progress' : done ? (index === 0 ? 'Instant' : formatDuration(stage.durationMs ?? 0)) : 'Waiting',
    };
  });
}

export function RunDetail(props: { run: BenchmarkRun | null }) @{
  const run = props.run;
  if (!run) {
    return (
      <Card class="border-dashed">
        <CardContent class="flex min-h-32 items-center justify-center text-sm text-muted-foreground">
          Select a run to inspect its pipeline and measurements.
        </CardContent>
      </Card>
    );
  }
  const stages = renderStages(run);
  const result = run.result;
  <Card>
    <CardHeader>
      <div class="flex w-full flex-wrap items-center justify-between gap-2">
        <div class="min-w-0">
          <CardTitle class="flex items-center gap-2 font-display text-lg"><Workflow size={16} class="text-primary" aria-hidden="true" /> {`Run #${run.id as string}`}</CardTitle>
          <CardDescription class="mt-1">{`${formatTime(run.created_at)} · ${run.profile === 'memory' ? 'Memory' : 'Compute'} · ${formatRate(run.iterations)} iterations`}</CardDescription>
        </div>
        <StatusBadge status={run.status} />
      </div>
    </CardHeader>
    <CardContent class="space-y-4">
      <div>
        <h3 class="mb-2 text-xs font-semibold tracking-wide text-muted-foreground uppercase">Run pipeline</h3>
        <ol class="grid gap-2 sm:grid-cols-2 xl:grid-cols-5" aria-label="Pipeline stages of the selected run">
          @for (const stage of stages; key stage.name) {
            <li class={['grid content-start gap-1 rounded-lg border p-3 text-xs', stage.state === 'active' ? 'border-primary/50 bg-primary/5' : stage.state === 'failed' ? 'border-destructive/40 bg-destructive/10' : stage.state === 'done' ? 'border-border bg-muted/30' : 'border-border/50 bg-transparent opacity-70']}>
              <span class="flex items-center gap-1.5 font-semibold text-foreground"><stage.icon size={14} aria-hidden="true" /> {stage.name as string}</span>
              <span class="text-[11px] leading-snug text-muted-foreground">{stage.detail as string}</span>
              <span class={['mt-1 font-mono tabular-nums', stage.live ? 'text-running' : stage.state === 'pending' ? 'text-muted-foreground' : 'text-success']}>{stage.timeText as string}</span>
              @if (stage.hint) { <span class="mt-1 rounded border border-warning/30 bg-warning/10 px-1.5 py-1 text-[11px] leading-snug text-warning">{stage.hint as string}</span> }
            </li>
          }
        </ol>
      </div>
      <div>
        <h3 class="mb-2 text-xs font-semibold tracking-wide text-muted-foreground uppercase">Process measurements</h3>
        <dl class="grid grid-cols-2 gap-2 text-xs sm:grid-cols-3">
          <div class="rounded-lg border border-border bg-muted/30 p-3"><dt class="text-muted-foreground">Wall time</dt><dd class="mt-1 font-mono font-semibold tabular-nums">{result ? formatDuration(result.elapsed_ms ?? 0) : '—'}</dd></div>
          <div class="rounded-lg border border-border bg-muted/30 p-3"><dt class="text-muted-foreground">CPU time</dt><dd class="mt-1 font-mono font-semibold tabular-nums">{result ? formatDuration(result.cpu_ms ?? 0) : '—'}</dd></div>
          <div class="rounded-lg border border-border bg-muted/30 p-3"><dt class="text-muted-foreground">Peak memory</dt><dd class="mt-1 font-mono font-semibold tabular-nums">{result ? formatMb(result.peak_rss_bytes ?? 0) : '—'}</dd></div>
          <div class="rounded-lg border border-border bg-muted/30 p-3"><dt class="text-muted-foreground">Throughput</dt><dd class="mt-1 font-mono font-semibold tabular-nums">{result && (result.iterations_per_second ?? 0) > 0 ? `${formatRate(result.iterations_per_second!)} it/s` : '—'}</dd></div>
          <div class="rounded-lg border border-border bg-muted/30 p-3"><dt class="text-muted-foreground">Timing source</dt><dd class="mt-1 font-mono font-semibold">{result ? result.timing_available === false ? <span class="text-warning">Low resolution</span> : 'Measured' : 'Pending'}</dd></div>
          <div class="rounded-lg border border-border bg-muted/30 p-3"><dt class="text-muted-foreground">Exit code</dt><dd class="mt-1 font-mono font-semibold tabular-nums">{result ? String(result.exit_code ?? '—') : '—'}</dd></div>
          <div class="min-w-0 rounded-lg border border-border bg-muted/30 p-3"><dt class="text-muted-foreground">Checksum</dt><dd class="mt-1 truncate font-mono" title={result?.checksum ?? ''}>{result?.checksum ?? '—'}</dd></div>
          @if (result?.host) { <div class="min-w-0 rounded-lg border border-border bg-muted/30 p-3"><dt class="text-muted-foreground">Host</dt><dd class="mt-1 break-words font-mono">{result.host as string}</dd></div> }
          @if (result?.oxl_version) { <div class="rounded-lg border border-border bg-muted/30 p-3"><dt class="text-muted-foreground">Oxl version</dt><dd class="mt-1 font-mono">{result.oxl_version as string}</dd></div> }
        </dl>
      </div>
      <p class="text-xs leading-relaxed text-muted-foreground">Stage durations use worker status timestamps. Dispatch includes SNS → SQS delivery and worker receive time; reconciliation may add approximately 10 seconds.</p>
    </CardContent>
  </Card>
}
