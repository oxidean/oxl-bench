import { useEffect, useState } from 'octane';
import { Activity, ChartLine, Gauge, ListChecks } from '@octanejs/lucide';
import { createRun, listRuns, resetRuns, type BenchmarkProfile, type BenchmarkRun } from './api';
import { KpiCards } from './components/KpiCards.tsrx';
import { HistoryTable } from './components/HistoryTable.tsrx';
import { RunDetail } from './components/RunDetail.tsrx';
import { RunnerPanel } from './components/RunnerPanel.tsrx';
import { TrendChart } from './components/TrendChart.tsrx';
import { ScatterChart } from './components/ScatterChart.tsrx';
import { formatDuration, formatMb, formatRate, formatTime, isRunActive } from './lib/format';
import type { OctaneNode } from 'octane';
import { profileBreakdown, scatterPoints, summarize, throughputTrend } from './lib/stats';

const TABS = [
  { id: 'overview', label: 'Overview', icon: Gauge },
  { id: 'runs', label: 'Runs', icon: ListChecks },
  { id: 'insights', label: 'Insights', icon: ChartLine },
] as const;

type TabId = (typeof TABS)[number]['id'];

function TabButton(props: { tab: TabId; label: string; icon: typeof Gauge; active: boolean; onSelect: (id: TabId) => void }) @{
  const Icon = props.icon;
  <button type="button" role="tab" aria-selected={props.active} class={['inline-flex items-center gap-1.5 rounded-lg px-3.5 py-2 text-sm font-medium transition-colors focus-visible:outline-2 focus-visible:outline-ring', props.active ? 'bg-secondary text-foreground' : 'text-muted-foreground hover:text-foreground']} onClick={() => props.onSelect(props.tab)}>
    <Icon size={14} /> {props.label as string}
  </button>
}


function Panel(props: { title: string; subtitle: string; children?: OctaneNode }) @{
  <section class="rounded-xl border border-border bg-card p-5">
    <h2 class="font-display text-lg text-foreground">{props.title as string}</h2>
    <p class="mt-0.5 mb-3 text-xs text-muted-foreground">{props.subtitle as string}</p>
    {props.children}
  </section>
}

export function App() @{
  const [runs, setRuns] = useState<BenchmarkRun[]>([]);
  const [loading, setLoading] = useState(true);
  const [submitting, setSubmitting] = useState(false);
  const [resetting, setResetting] = useState(false);
  const [error, setError] = useState('');
  const [lastUpdated, setLastUpdated] = useState(0);
  const [tab, setTab] = useState<TabId>('overview');
  const [selectedId, setSelectedId] = useState('');

  function apply(next: BenchmarkRun[]) {
    setRuns(next);
    setLastUpdated(Date.now());
    setError('');
    setSelectedId((current) => (next.some((r) => r.id === current) ? current : next[0]?.id ?? ''));
  }

  async function refresh() {
    try {
      apply(await listRuns());
    } catch (cause) {
      setError(cause instanceof Error ? cause.message : 'Could not reach the benchmark API');
    } finally {
      setLoading(false);
    }
  }

  useEffect(() => {
    let active = true;
    async function poll() {
      try {
        const next = await listRuns();
        if (active) apply(next);
      } catch (cause) {
        if (active) setError(cause instanceof Error ? cause.message : 'Could not reach the benchmark API');
      } finally {
        if (active) setLoading(false);
      }
    }
    void poll();
    const timer = window.setInterval(() => void poll(), 2000);
    return () => { active = false; window.clearInterval(timer); };
  }, []);

  async function triggerRun(profile: BenchmarkProfile, iterations: number) {
    setSubmitting(true);
    setError('');
    try {
      await createRun(profile, iterations);
      await refresh();
    } catch (cause) {
      setError(cause instanceof Error ? cause.message : 'Run request failed');
    } finally {
      setSubmitting(false);
    }
  }

  async function resetHistory() {
    if (!window.confirm('Delete all benchmark runs from DynamoDB? This cannot be undone.')) return;
    setResetting(true);
    setError('');
    try {
      await resetRuns();
      await refresh();
    } catch (cause) {
      setError(cause instanceof Error ? cause.message : 'Reset failed');
    } finally {
      setResetting(false);
    }
  }

  const summary = summarize(runs);
  const trend = throughputTrend(runs);
  const scatter = scatterPoints(runs);
  const breakdown = profileBreakdown(runs);
  const latestRun = runs[0] ?? null;
  const selectedRun = runs.find((r) => r.id === selectedId) ?? null;
  const completed = runs.filter((r) => r.status === 'completed' && r.result);
  const peakRss = completed.reduce((max, r) => Math.max(max, r.result?.peak_rss_bytes ?? 0), 0);
  const lastCompleted = completed[0] ?? null;

  <>
    <div class="min-h-screen bg-background text-foreground">
      <header class="sticky top-0 z-10 flex items-center justify-between border-b border-border bg-background/90 px-6 py-3 backdrop-blur-md xl:px-10">
        <div class="flex items-center gap-3">
          <span class="grid size-9 place-items-center rounded-xl border border-primary/40 bg-accent text-primary"><Gauge size={18} /></span>
          <div>
            <div class="font-display font-bold">bench / oxl</div>
            <div class="-mt-0.5 text-[11px] tracking-[0.12em] text-muted-foreground uppercase">runtime observatory</div>
          </div>
        </div>
        <div class="flex items-center gap-4 text-xs text-muted-foreground">
          <span class="flex items-center gap-1.5 text-emerald-300"><span class="size-1.5 rounded-full bg-current" /> local cluster</span>
          <span class="font-mono">us-east-1 · native</span>
        </div>
      </header>

      <main class="mx-auto w-full max-w-[1440px] px-4 pt-8 pb-12 xl:px-10">
        <div class="flex items-center gap-2 text-xs font-bold tracking-[0.18em] text-primary uppercase"><Activity size={14} /> Performance lab</div>
        <h1 class="mt-2 font-display text-4xl font-medium tracking-tight sm:text-5xl">Measure the runtime.</h1>
        <p class="mt-3 max-w-2xl text-base leading-relaxed text-muted-foreground">Repeatable Oxl workloads, isolated from the control plane. Track throughput and process resources across every run — and see which pipeline stage the time went to.</p>

        @if (error) { <p class="mt-5 rounded-xl border border-rose-500/40 bg-rose-500/10 px-4 py-3 text-sm text-rose-300" role="alert" aria-live="polite">{error as string}</p> }

        <div class="mt-6 grid items-start gap-4 xl:grid-cols-[minmax(0,1fr)_21rem]">
          <div class="min-w-0">
            <div role="tablist" aria-label="Dashboard views" class="mb-4 inline-flex gap-1 rounded-xl border border-border bg-card p-1">
              @for (const t of TABS; key t.id) {
                <TabButton tab={t.id} label={t.label} icon={t.icon} active={tab === t.id} onSelect={setTab} />
              }
            </div>

            @if (tab === 'overview') {
              <>
                <div class="grid gap-3 sm:grid-cols-2 xl:grid-cols-4">
                  <KpiCards summary={summary} />
                </div>
                <div class="mt-4 grid gap-4">
                  <Panel title="Throughput Trend" subtitle="Iterations per second across completed compute runs">
                    <TrendChart points={trend} />
                  </Panel>
                  <Panel title="Queue Health" subtitle="How reliably Floci's SNS → SQS pipeline hands runs to the worker">
                    <div class="grid gap-3 sm:grid-cols-3">
                      <div class="rounded-lg border border-border bg-muted/30 p-3"><div class="text-[11px] tracking-wide text-muted-foreground uppercase">Median dispatch</div><div class="mt-1 font-display text-2xl tabular-nums">{summary.medianDispatchMs !== null ? formatDuration(summary.medianDispatchMs) : '—'}</div></div>
                      <div class="rounded-lg border border-border bg-muted/30 p-3"><div class="text-[11px] tracking-wide text-muted-foreground uppercase">Fan-out drops</div><div class={['mt-1 font-display text-2xl tabular-nums', summary.dispatchDrops > 0 ? 'text-amber-300' : '']}>{summary.dispatchDrops}</div><div class="text-[11px] text-muted-foreground">recovered by the reconciler</div></div>
                      <div class="rounded-lg border border-border bg-muted/30 p-3"><div class="text-[11px] tracking-wide text-muted-foreground uppercase">Latest completed</div><div class="mt-1 font-display text-2xl tabular-nums">{lastCompleted ? formatDuration(lastCompleted.result?.elapsed_ms ?? 0) : '—'}</div><div class="text-[11px] text-muted-foreground">{lastCompleted ? `${formatRate(lastCompleted.iterations)} iterations · ${formatMb(lastCompleted.result?.peak_rss_bytes ?? 0)} RSS` : 'no completed runs yet'}</div></div>
                    </div>
                  </Panel>
                  <Panel title="Latest Run" subtitle="Stage-by-stage timing of the most recent run">
                    <RunDetail run={latestRun} />
                  </Panel>
                </div>
              </>
            } @else if (tab === 'runs') {
              <div class="grid gap-4">
                <HistoryTable runs={runs} loading={loading} resetting={resetting} selectedId={selectedId} onSelect={setSelectedId} onRefresh={() => void refresh()} onReset={() => void resetHistory()} />
                <RunDetail run={selectedRun} />
              </div>
            } @else {
              <div class="grid gap-4">
                <Panel title="Scale Behaviour" subtitle="Iterations vs measured wall time — the slope is the per-iteration cost">
                  <ScatterChart points={scatter} />
                </Panel>
                <Panel title="Profile Comparison" subtitle="Completed runs grouped by workload profile">
                  <div class="grid gap-3 sm:grid-cols-2">
                    @for (const p of breakdown; key p.profile) {
                      <div class="rounded-lg border border-border bg-muted/30 p-3">
                        <div class="flex items-center justify-between">
                          <span class={['rounded border px-1.5 py-px font-mono text-[10px]', p.profile === 'memory' ? 'border-sky-500/40 text-sky-300' : 'border-emerald-500/40 text-emerald-300']}>{p.profile as string}</span>
                          <span class="text-[11px] text-muted-foreground">{`${p.count} runs`}</span>
                        </div>
                        <dl class="mt-2 grid grid-cols-3 gap-2 text-xs">
                          <div><dt class="text-muted-foreground">Median wall</dt><dd class="mt-0.5 font-mono tabular-nums">{p.medianWallMs !== null ? formatDuration(p.medianWallMs) : '—'}</dd></div>
                          <div><dt class="text-muted-foreground">Median it/s</dt><dd class="mt-0.5 font-mono tabular-nums">{p.medianItps !== null ? formatRate(p.medianItps) : '—'}</dd></div>
                          <div><dt class="text-muted-foreground">Peak RSS</dt><dd class="mt-0.5 font-mono tabular-nums">{p.peakRss > 0 ? formatMb(p.peakRss) : '—'}</dd></div>
                        </dl>
                      </div>
                    }
                  </div>
                </Panel>
                <Panel title="Reliability" subtitle="Where runs get lost or slow between the API and the worker">
                  <ul class="space-y-2 text-sm">
                    <li class="flex items-start gap-2 rounded-lg border border-border bg-muted/30 p-3"><span class="mt-0.5 size-2 shrink-0 rounded-full bg-amber-300" /><span>{`${summary.dispatchDrops} dispatch${summary.dispatchDrops === 1 ? '' : 'es'} exceeded 10 s — Floci's SNS → SQS fan-out dropped the message and the worker's reconciler recovered the run.`}</span></li>
                    <li class="flex items-start gap-2 rounded-lg border border-border bg-muted/30 p-3"><span class="mt-0.5 size-2 shrink-0 rounded-full bg-sky-300" /><span>{`${summary.slowDispatches} dispatch${summary.slowDispatches === 1 ? ' was' : 'es were'} slow (3–10 s) — fan-out delivery lagged but arrived.`}</span></li>
                    <li class="flex items-start gap-2 rounded-lg border border-border bg-muted/30 p-3"><span class={['mt-0.5 size-2 shrink-0 rounded-full', summary.failed > 0 ? 'bg-rose-400' : 'bg-emerald-400']} /><span>{`${summary.failed} failed run${summary.failed === 1 ? '' : 's'} out of ${summary.total} retained (${Math.round(summary.failureRate * 100)}% failure rate).`}</span></li>
                  </ul>
                </Panel>
              </div>
            }
          </div>

          <aside class="sticky top-20 self-start min-w-0">
            <RunnerPanel onStart={(profile, iterations) => void triggerRun(profile, iterations)} submitting={submitting} activeCount={summary.active} />
            <p class="mt-3 px-1 text-[11px] text-muted-foreground">Updated {lastUpdated ? formatTime(lastUpdated) : '—'} · history persists in DynamoDB · measurements are for this local host only.</p>
          </aside>
        </div>
      </main>
    </div>
  </>
}
