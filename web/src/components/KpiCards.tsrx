import { Activity, Cpu, Rocket } from '@octanejs/lucide';
import type { RunSummary } from '../lib/stats';
import { formatRate } from '../lib/format';

const LABEL_CLASS = 'text-[11px] font-semibold tracking-wide text-muted-foreground uppercase';
const VALUE_CLASS = 'mt-1 font-display text-2xl font-semibold tabular-nums text-foreground';

function MetricCard(props: { label: string; value: string; detail: string; icon: typeof Activity; tone?: string }) @{
  <article class="min-w-0 rounded-lg border border-border bg-card p-3.5 sm:p-4">
    <div class="flex items-center justify-between gap-2">
      <h3 class={LABEL_CLASS}>{props.label as string}</h3>
      <props.icon size={15} class={props.tone ?? 'text-primary'} aria-hidden="true" />
    </div>
    <div class={VALUE_CLASS}>{props.value as string}</div>
    <p class="mt-1 min-h-5 text-xs leading-snug text-muted-foreground">{props.detail as string}</p>
  </article>
}

export function KpiCards(props: { summary: RunSummary }) @{
  const s = props.summary;
  const failureDetail = `${s.failed} failed · ${Math.round(s.failureRate * 100)}% failure rate`;
  <>
    <MetricCard label="Runs completed" value={`${s.completed} / ${s.total}`} detail={`${s.active} active · ${failureDetail}`} icon={Activity} tone={s.failed > 0 ? 'text-destructive' : 'text-success'} />
    <MetricCard label="Best throughput" value={s.best ? `${formatRate(s.best.itps)}` : '—'} detail={s.best ? `${formatRate(s.best.iterations)} iterations · run #${s.best.id}` : 'No completed timing samples'} icon={Rocket} />
    <MetricCard label="Median process" value={s.medianBenchmarkMs !== null ? `${Math.round(s.medianBenchmarkMs)} ms` : '—'} detail="Isolated Oxl wall time · excludes queue handoff" icon={Cpu} />
  </>
}
