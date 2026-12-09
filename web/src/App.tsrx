import { useEffect, useState } from 'octane';
import { Activity, ChartLine, Gauge, ListChecks, RotateCw } from '@octanejs/lucide';
import { createRun, listRuns, resetRuns, type BenchmarkProfile, type BenchmarkRun } from './api';
import { KpiCards } from './components/KpiCards.tsrx';
import { HistoryTable } from './components/HistoryTable.tsrx';
import { RunDetail } from './components/RunDetail.tsrx';
import { RunnerPanel } from './components/RunnerPanel.tsrx';
import { TrendChart } from './components/TrendChart.tsrx';
import { ScatterChart } from './components/ScatterChart.tsrx';
import { formatDuration, formatMb, formatRate, formatTime } from './lib/format';
import type { OctaneNode } from 'octane';
import { profileBreakdown, scatterPoints, summarize, throughputTrend } from './lib/stats';

const TABS = [
  { id: 'overview', label: 'Overview', icon: Gauge },
  { id: 'runs', label: 'Run history', icon: ListChecks },
  { id: 'insights', label: 'Insights', icon: ChartLine },
] as const;

type TabId = (typeof TABS)[number]['id'];

function TabButton(props: { tab: TabId; label: string; icon: typeof Gauge; active: boolean; onSelect: (id: TabId) => void }) @{
  const Icon = props.icon;
  <button id={`tab-${props.tab}`} type="button" role="tab" aria-selected={props.active} aria-controls="dashboard-panel" tabIndex={props.active ? 0 : -1} class={['inline-flex min-h-10 items-center gap-2 rounded-lg px-3.5 text-sm font-medium transition-colors focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-ring', props.active ? 'bg-secondary text-foreground' : 'text-muted-foreground hover:bg-muted/60 hover:text-foreground']} onClick={() => props.onSelect(props.tab)}>
    <Icon size={15} aria-hidden="true" /> {props.label as string}
  </button>
}

function Panel(props: { title: string; subtitle?: string; children?: OctaneNode }) @{
  <section class="rounded-xl border border-border bg-card p-4 sm:p-5">
    <div class="mb-4">
      <h2 class="font-display text-lg font-semibold text-foreground">{props.title as string}</h2>
      @if (props.subtitle) { <p class="mt-1 text-sm text-muted-foreground">{props.subtitle as string}</p> }
    </div>
    {props.children}
  </section>
}

function QueueSummary(props: { dispatchMs: number | null; drops: number; slow: number; unavailable: number }) @{
  <section aria-label="Queue handoff" class="rounded-xl border border-border bg-card p-4 sm:p-5">
    <div class="flex flex-wrap items-start justify-between gap-3">
      <div>
        <h2 class="font-display text-lg font-semibold text-foreground">Queue handoff</h2>
        <p class="mt-1 text-sm text-muted-foreground">Time from worker dispatch to benchmark start.</p>
      </div>
      <div class="flex items-baseline gap-2">
        <span class="font-mono text-2xl font-semibold tabular-nums text-foreground">{props.dispatchMs === null ? '—' : formatDuration(props.dispatchMs)}</span>
        <span class="text-xs text-muted-foreground">median</span>
      </div>
    </div>
    <div class="mt-4 flex flex-wrap gap-x-5 gap-y-2 border-t border-border pt-3 text-xs">
      <span class={props.drops > 0 ? 'text-warning' : 'text-muted-foreground'}><strong class="font-mono tabular-nums">{props.drops}</strong> recovered after 10 s</span>
      <span class={props.slow > 0 ? 'text-warning' : 'text-muted-foreground'}><strong class="font-mono tabular-nums">{props.slow}</strong> slow handoffs (3–10 s)</span>
      <span class={props.unavailable > 0 ? 'text-warning' : 'text-muted-foreground'}><strong class="font-mono tabular-nums">{props.unavailable}</strong> timing unavailable</span>
      <span class="text-muted-foreground">SNS → SQS → worker</span>
    </div>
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
    setSelectedId((current) => (next.some((run) => run.id === current) ? current : next[0]?.id ?? ''));
  }

  async function refresh() {
    try {
      apply(await listRuns());
    } catch (cause) {
      setError(cause instanceof Error ? cause.message : 'Cannot reach the benchmark API. Check that the backend is running.');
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
        if (active) setError(cause instanceof Error ? cause.message : 'Cannot reach the benchmark API. Check that the backend is running.');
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
      const created = await createRun(profile, iterations);
      setError('');
      setSelectedId(created.id);
      setTab('runs');
      await refresh();
    } catch (cause) {
      setError(cause instanceof Error ? cause.message : 'Run could not be queued. Check the API and try again.');
    } finally {
      setSubmitting(false);
    }
  }

  async function resetHistory() {
    if (!window.confirm('Delete all benchmark runs? This cannot be undone.')) return;
    setResetting(true);
    setError('');
    try {
      await resetRuns();
      setSelectedId('');
      await refresh();
    } catch (cause) {
      setError(cause instanceof Error ? cause.message : 'History could not be reset. Try again.');
    } finally {
      setResetting(false);
    }
  }

  function onTabKey(event: KeyboardEvent) {
    if (event.key !== 'ArrowLeft' && event.key !== 'ArrowRight') return;
    event.preventDefault();
    const currentIndex = TABS.findIndex((item) => item.id === tab);
    const direction = event.key === 'ArrowRight' ? 1 : -1;
    const next = TABS[(currentIndex + direction + TABS.length) % TABS.length];
    setTab(next.id);
    document.getElementById(`tab-${next.id}`)?.focus();
  }

  const summary = summarize(runs);
  const trend = throughputTrend(runs);
  const scatter = scatterPoints(runs);
  const breakdown = profileBreakdown(runs);
  const latestRun = runs[0] ?? null;
  const selectedRun = runs.find((run) => run.id === selectedId) ?? null;
  const lastCompleted = runs.find((run) => run.status === 'completed' && run.result) ?? null;

  <>
    <a href="#main-content" class="sr-only focus:not-sr-only focus:fixed focus:left-4 focus:top-4 focus:z-50 focus:rounded-md focus:bg-card focus:px-4 focus:py-3 focus:text-foreground focus:outline-2 focus:outline-ring">Skip to dashboard</a>
    <div class="min-h-screen bg-background text-foreground">
      <header class="sticky top-0 z-10 flex min-h-14 items-center justify-between border-b border-border bg-header/95 px-4 backdrop-blur-md sm:px-6 xl:px-10">
        <a href="#main-content" class="flex items-center gap-3 rounded-md focus-visible:outline-2 focus-visible:outline-offset-4 focus-visible:outline-ring">
          <img src="/oxidean-mark.svg" alt="" width="32" height="32" class="size-8 rounded-lg bg-card p-1" />
          <span>
            <span class="block font-display font-bold leading-tight">bench / oxl</span>
            <span class="block text-[10px] tracking-[0.12em] text-muted-foreground uppercase">runtime observatory</span>
          </span>
        </a>
        <div class="flex items-center gap-2 text-xs text-muted-foreground sm:gap-4">
          <span class="flex items-center gap-1.5 text-success"><span class="size-1.5 rounded-full bg-current" aria-hidden="true" /> local cluster</span>
          <span class="hidden font-mono sm:inline">us-east-1 · native</span>
        </div>
      </header>
 
      <main id="main-content" class="mx-auto w-full max-w-[1440px] px-4 pt-6 pb-12 sm:px-6 xl:px-10">
        <div class="flex flex-wrap items-end justify-between gap-4">
          <div>
            <div class="flex items-center gap-2 text-[11px] font-bold tracking-[0.16em] text-primary uppercase"><Activity size={14} aria-hidden="true" /> Performance lab</div>
            <h1 class="mt-1 font-display text-3xl font-semibold tracking-tight text-wrap-balance sm:text-4xl">Benchmark console</h1>
            <p class="mt-2 max-w-2xl text-sm leading-relaxed text-muted-foreground">Run isolated Oxl workloads. Compare throughput, memory use, and queue handoff.</p>
          </div>
          <div class="flex items-center gap-2 text-xs text-muted-foreground">
            <span class={['size-2 rounded-full', error ? 'bg-destructive' : loading ? 'bg-warning' : 'bg-success']} aria-hidden="true" />
            <span role="status" aria-live="polite">{error ? 'API unavailable' : loading ? 'Connecting…' : `Updated ${lastUpdated ? formatTime(lastUpdated) : '—'}`}</span>
            <button type="button" class="ml-1 inline-flex min-h-9 items-center gap-1.5 rounded-lg border border-border px-3 text-foreground hover:bg-muted focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-ring disabled:opacity-50" disabled={loading} onClick={() => void refresh()} aria-label="Refresh dashboard"><RotateCw size={14} aria-hidden="true" /><span class="hidden sm:inline">Refresh</span></button>
          </div>
        </div>

        @if (error) { <p class="mt-4 rounded-xl border border-destructive/40 bg-destructive/10 px-4 py-3 text-sm text-rose-200" role="alert">{error as string}</p> }

        <div class="mt-6 grid items-start gap-4 xl:grid-cols-[minmax(0,1fr)_20rem]">
          <div class="min-w-0">
            <div role="tablist" aria-label="Dashboard views" onKeyDown={onTabKey} class="mb-4 inline-flex max-w-full gap-1 overflow-x-auto rounded-xl border border-border bg-card p-1">
              @for (const item of TABS; key item.id) {
                <TabButton tab={item.id} label={item.label} icon={item.icon} active={tab === item.id} onSelect={setTab} />
              }
            </div>

            <section id="dashboard-panel" role="tabpanel" aria-labelledby={`tab-${tab}`} tabIndex={0} class="space-y-4 rounded-lg focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-ring">
              @if (tab === 'overview') {
                <>
                  <div class="grid gap-3 sm:grid-cols-3">
                    <KpiCards summary={summary} />
                  </div>
                  <div class="grid gap-4 2xl:grid-cols-[minmax(0,1.4fr)_minmax(16rem,0.8fr)]">
                    <Panel title="Compute throughput" subtitle="Completed compute runs · iterations per second">
                      <TrendChart points={trend} />
                    </Panel>
                    <QueueSummary dispatchMs={summary.medianDispatchMs} drops={summary.dispatchDrops} slow={summary.slowDispatches} unavailable={summary.timingUnavailable} />
                  </div>
                  <Panel title="Latest completed run" subtitle={lastCompleted ? `${lastCompleted.profile === 'memory' ? 'Memory' : 'Compute'} · ${formatRate(lastCompleted.iterations)} iterations · ${formatTime(lastCompleted.created_at)}` : 'Run a workload to see its measurements.'}>
                    @if (lastCompleted) {
                      <>
                        <div class="grid gap-3 sm:grid-cols-4">
                          <div><div class="text-xs text-muted-foreground">Wall time</div><div class="mt-1 font-mono text-lg tabular-nums">{formatDuration(lastCompleted.result?.elapsed_ms ?? 0)}</div></div>
                          <div><div class="text-xs text-muted-foreground">CPU time</div><div class="mt-1 font-mono text-lg tabular-nums">{formatDuration(lastCompleted.result?.cpu_ms ?? 0)}</div></div>
                          <div><div class="text-xs text-muted-foreground">Peak memory</div><div class="mt-1 font-mono text-lg tabular-nums">{formatMb(lastCompleted.result?.peak_rss_bytes ?? 0)}</div></div>
                          <div><div class="text-xs text-muted-foreground">Throughput</div><div class="mt-1 font-mono text-lg tabular-nums">{lastCompleted.result?.iterations_per_second ? `${formatRate(lastCompleted.result.iterations_per_second)} it/s` : '—'}</div></div>
                        </div>
                        <details class="mt-4 border-t border-border pt-3">
                          <summary class="cursor-pointer rounded py-1 text-sm font-medium text-primary focus-visible:outline-2 focus-visible:outline-ring">Show run pipeline</summary>
                          <div class="mt-3"><RunDetail run={lastCompleted} /></div>
                        </details>
                      </>
                    } @else {
                      <p class="text-sm text-muted-foreground">No completed measurements yet. Choose a workload to start your first run.</p>
                    }
                  </Panel>
                  <div class="flex flex-wrap items-center justify-between gap-2 rounded-xl border border-border bg-muted/20 px-4 py-3 text-xs text-muted-foreground">
                    <span>{`${summary.total} retained · ${summary.completed} complete · ${summary.active} active · ${summary.failed} failed`}</span>
                    <span>Oxl process only · local host measurements</span>
                  </div>
                </>
              } @else if (tab === 'runs') {
                <div class="space-y-4">
                  <HistoryTable runs={runs} loading={loading} resetting={resetting} selectedId={selectedId} onSelect={setSelectedId} onRefresh={() => void refresh()} onReset={() => void resetHistory()} />
                  <RunDetail run={selectedRun} />
                </div>
              } @else {
                <div class="space-y-4">
                  <Panel title="Scale behaviour" subtitle="Iterations versus measured wall time. Axes scale to the retained results.">
                    <ScatterChart points={scatter} />
                  </Panel>
                  <Panel title="Workload profiles" subtitle="Compare compute throughput and memory footprint by profile.">
                    <div class="grid gap-3 sm:grid-cols-2">
                      @for (const profile of breakdown; key profile.profile) {
                        <div class="rounded-lg border border-border bg-muted/20 p-4">
                          <div class="flex items-center justify-between">
                            <h3 class="font-semibold capitalize">{profile.profile as string}</h3>
                            <span class="text-xs text-muted-foreground">{`${profile.count} complete`}</span>
                          </div>
                          <dl class="mt-3 grid grid-cols-3 gap-2 text-xs">
                            <div><dt class="text-muted-foreground">Median wall</dt><dd class="mt-1 font-mono tabular-nums">{profile.medianWallMs !== null ? formatDuration(profile.medianWallMs) : '—'}</dd></div>
                            <div><dt class="text-muted-foreground">Median throughput</dt><dd class="mt-1 font-mono tabular-nums">{profile.medianItps !== null ? `${formatRate(profile.medianItps)} it/s` : '—'}</dd></div>
                            <div><dt class="text-muted-foreground">Peak memory</dt><dd class="mt-1 font-mono tabular-nums">{profile.peakRss > 0 ? formatMb(profile.peakRss) : '—'}</dd></div>
                          </dl>
                        </div>
                      }
                    </div>
                  </Panel>
                  <Panel title="Queue reliability" subtitle="Dispatch delays are measured from worker dispatch to process start.">
                    <ul class="space-y-2 text-sm">
                      <li class="rounded-lg border border-border bg-muted/20 p-3">{`${summary.dispatchDrops} runs took over 10 s to reach the worker and were recovered by reconciliation.`}</li>
                      <li class="rounded-lg border border-border bg-muted/20 p-3">{`${summary.slowDispatches} runs had a 3–10 s handoff delay.`}</li>
                      <li class="rounded-lg border border-border bg-muted/20 p-3">{`${summary.timingUnavailable} completed runs were below the timer's resolution and do not have reliable duration metrics.`}</li>
                      <li class="rounded-lg border border-border bg-muted/20 p-3">{`${summary.failed} of ${summary.total} retained runs failed (${Math.round(summary.failureRate * 100)}%).`}</li>
                    </ul>
                  </Panel>
                </div>
              }
            </section>
          </div>

          <aside aria-label="Benchmark controls" class="min-w-0 xl:sticky xl:top-20 xl:self-start">
            <RunnerPanel onStart={(profile, iterations) => void triggerRun(profile, iterations)} submitting={submitting} activeCount={summary.active} />
            <p class="mt-3 px-1 text-xs leading-relaxed text-muted-foreground">Each run starts a fresh Oxl process. API, queue, and build time are shown separately from process measurements.</p>
          </aside>
        </div>
      </main>
    </div>
  </>
}
