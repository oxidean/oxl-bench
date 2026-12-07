import { Card, CardContent } from '@octanejs/shadcn/base-ui/Card';
import { Activity, Cpu, Rocket, Timer } from '@octanejs/lucide';
import type { RunSummary } from '../lib/stats';
import { formatDuration, formatRate } from '../lib/format';

function Head(props: { label: string; icon: typeof Activity }) @{
  <div class="flex items-center justify-between text-[11px] font-semibold tracking-wider text-muted-foreground uppercase">
    <span>{props.label as string}</span>
    <span class="grid size-7 place-items-center rounded-md border border-border bg-muted text-primary"><props.icon size={14} /></span>
  </div>
}

export function KpiCards(props: { summary: RunSummary }) @{
  const s = props.summary;
  <>
    <Card><CardContent class="p-4">
      <Head label="Runs retained" icon={Activity} />
      <div class="mt-2 font-display text-3xl tracking-tight tabular-nums">{s.total}</div>
      <div class="mt-1 text-xs text-muted-foreground">{`${s.completed} complete · ${s.failed} failed · ${s.active} active`}</div>
    </CardContent></Card>
    <Card><CardContent class="p-4">
      <Head label="Best throughput" icon={Rocket} />
      <div class="mt-2 font-display text-3xl tracking-tight tabular-nums">{s.best ? formatRate(s.best.itps) : '—'}</div>
      <div class="mt-1 text-xs text-muted-foreground">{s.best ? `it/s on a ${formatRate(s.best.iterations)}-iteration run` : 'no measured runs yet'}</div>
    </CardContent></Card>
    <Card><CardContent class="p-4">
      <Head label="Median dispatch" icon={Timer} />
      <div class={['mt-2 font-display text-3xl tracking-tight tabular-nums', s.dispatchDrops > 0 ? 'text-amber-300' : '']}>{s.medianDispatchMs !== null ? formatDuration(s.medianDispatchMs) : '—'}</div>
      <div class="mt-1 text-xs text-muted-foreground">{`SNS → SQS → worker · ${s.dispatchDrops} dropped, ${s.slowDispatches} slow`}</div>
    </CardContent></Card>
    <Card><CardContent class="p-4">
      <Head label="Median benchmark" icon={Cpu} />
      <div class="mt-2 font-display text-3xl tracking-tight tabular-nums">{s.medianBenchmarkMs !== null ? formatDuration(s.medianBenchmarkMs) : '—'}</div>
      <div class="mt-1 text-xs text-muted-foreground">isolated Oxl process wall time</div>
    </CardContent></Card>
  </>
}
