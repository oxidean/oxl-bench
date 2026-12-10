import { useEffect, useState } from 'octane';
import { Activity, ChartLine, Gauge, ListChecks, RotateCw, Scale } from '@octanejs/lucide';
import { createRun, listRuns, resetRuns, type BenchmarkProfile, type BenchmarkRun } from './api';
import { ComparisonPanel } from './components/ComparisonPanel.tsrx';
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
  { id: 'comparison', label: 'Comparison', icon: Scale },
  { id: 'insights', label: 'Insights', icon: ChartLine },
];

type TabId = (typeof TABS)[number]['id'];

function TabButton(props: { tab: TabId; label: string; icon: typeof Gauge; active: boolean; onSelect: (id: TabId) => void }) @{
  const Icon = props.icon;
  <button id={`tab-${props.tab}`} type="button" role="tab" aria-selected={props.active} aria-controls="dashboard-panel" tabIndex={props.active ? 0 : -1} class={['inline-flex min-h-11 items-center gap-2 rounded-lg border px-4 text-sm font-semibold focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-ring', props.active ? 'border-primary bg-primary text-primary-foreground shadow-sm' : 'border-border bg-muted text-foreground hover:border-primary hover:bg-primary hover:text-primary-foreground']} onClick={() => props.onSelect(props.tab)}>
    <Icon size={15} aria-hidden="true" /> {props.label as string}
  </button>
}

function Panel(props: { title: string; subtitle?: string; children?: OctaneNode }) @{
  <section class="min-w-0 rounded-xl border border-border bg-card p-5 shadow-sm sm:p-6">
    <div class="mb-5 border-b border-border/80 pb-4">
      <h2 class="font-display text-xl font-semibold tracking-tight text-foreground">{props.title as string}</h2>
      @if (props.subtitle) { <p class="mt-1.5 max-w-3xl text-sm leading-relaxed text-muted-foreground">{props.subtitle as string}</p> }
    </div>
    {props.children}
  </section>
}

function QueueSummary(props: { dispatchMs: number | null; drops: number; slow: number; unavailable: number }) @{
  <section aria-label="Queue handoff" class="rounded-xl border border-border bg-card p-5 shadow-sm sm:p-6">
    <div class="flex flex-wrap items-start justify-between gap-3">
      <div>
        <h2 class="font-display text-xl font-semibold tracking-tight text-foreground">Queue handoff</h2>
        <p class="mt-1.5 text-sm leading-relaxed text-muted-foreground">Time from worker dispatch through SNS/SQS delivery until the benchmark begins.</p>
      </div>
      <div class="flex items-baseline gap-2 rounded-lg border border-border bg-background/60 px-3 py-2">
        <span class="font-mono text-2xl font-semibold tabular-nums text-foreground">{props.dispatchMs === null ? '—' : formatDuration(props.dispatchMs)}</span>
        <span class="text-xs font-medium text-muted-foreground">median</span>
      </div>
    </div>
    <div class="mt-5 grid gap-2 border-t border-border pt-4 text-sm sm:grid-cols-2">
      <span class={['rounded-md border px-3 py-2', props.drops > 0 ? 'border-warning/40 bg-warning/10 text-foreground' : 'border-border bg-background/50 text-muted-foreground']}><strong class="font-mono tabular-nums text-foreground">{props.drops}</strong> recovered after 10 s</span>
      <span class={['rounded-md border px-3 py-2', props.slow > 0 ? 'border-warning/40 bg-warning/10 text-foreground' : 'border-border bg-background/50 text-muted-foreground']}><strong class="font-mono tabular-nums text-foreground">{props.slow}</strong> handoffs delayed 3–10 s</span>
      <span class={['rounded-md border px-3 py-2', props.unavailable > 0 ? 'border-warning/40 bg-warning/10 text-foreground' : 'border-border bg-background/50 text-muted-foreground']}><strong class="font-mono tabular-nums text-foreground">{props.unavailable}</strong> low-resolution timings</span>
      <span class="rounded-md border border-border bg-background/50 px-3 py-2 font-medium text-foreground">Queue path <span class="ml-1 text-muted-foreground">SNS → SQS → worker</span></span>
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
      <header class="relative z-10 flex min-h-14 items-center justify-between border-b border-border bg-header px-4 sm:px-6 xl:px-10">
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
            <div class="flex items-center gap-2 text-xs font-bold tracking-[0.14em] text-primary uppercase"><Activity size={15} aria-hidden="true" /> Performance lab</div>
            <h1 class="mt-1 font-display text-3xl font-semibold tracking-tight text-wrap-balance text-foreground sm:text-4xl">Benchmark console</h1>
            <p class="mt-2 max-w-2xl text-base leading-relaxed text-foreground/80">Run isolated Oxl workloads. Compare throughput, memory use, and queue handoff.</p>
          </div>
          <div class="flex items-center gap-2 text-xs text-muted-foreground">
            <span class={['size-2 rounded-full', error ? 'bg-destructive' : loading ? 'bg-warning' : 'bg-success']} aria-hidden="true" />
            <span role="status" aria-live="polite">{error ? 'API unavailable' : loading ? 'Connecting…' : `Updated ${lastUpdated ? formatTime(lastUpdated) : '—'}`}</span>
            <button type="button" class="ml-1 inline-flex min-h-9 items-center gap-1.5 rounded-lg border border-border px-3 text-foreground hover:bg-muted focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-ring disabled:opacity-50" disabled={loading} onClick={() => void refresh()} aria-label="Refresh dashboard"><RotateCw size={14} aria-hidden="true" /><span class="hidden sm:inline">Refresh</span></button>
          </div>
        </div>

        @if (error) { <p class="mt-4 rounded-xl border border-destructive/40 bg-destructive/10 px-4 py-3 text-sm text-rose-200" role="alert">{error as string}</p> }

        <div class="mt-6 grid min-w-0 items-start gap-4 overflow-x-clip xl:grid-cols-[minmax(0,1fr)_20rem]">
          <div class="min-w-0">
            <div role="tablist" aria-label="Dashboard views" onKeyDown={onTabKey} class="mb-4 inline-flex max-w-full gap-1 overflow-x-auto rounded-xl border border-border bg-card p-1">
              @for (const item of TABS; key item.id) {
                <TabButton tab={item.id} label={item.label} icon={item.icon} active={tab === item.id} onSelect={setTab} />
              }
            </div>

            <section id="dashboard-panel" role="tabpanel" aria-labelledby={`tab-${tab}`} tabIndex={0} class="min-w-0 space-y-5 rounded-lg focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-ring">
              @if (tab === 'overview') {
                <>
                  <div class="grid gap-3 sm:grid-cols-3">
                    <KpiCards summary={summary} />
                  </div>
                  <div class="grid gap-4 2xl:grid-cols-[minmax(0,1.4fr)_minmax(16rem,0.8fr)]">
                    <Panel title="Compute throughput" subtitle="Completed compute workloads · iterations per second. Hover or focus a point for run-level measurements.">
                      <TrendChart points={trend} />
                    </Panel>
                    <QueueSummary dispatchMs={summary.medianDispatchMs} drops={summary.dispatchDrops} slow={summary.slowDispatches} unavailable={summary.timingUnavailable} />
                  </div>
                  <Panel title="Latest completed run" subtitle={lastCompleted ? `Run #${lastCompleted.id} · ${lastCompleted.profile === 'memory' ? 'Memory' : 'Compute'} workload · ${formatRate(lastCompleted.iterations)} iterations · ${formatTime(lastCompleted.created_at)}` : 'Run a workload to see its measurements.'}>
                    @if (lastCompleted) {
                      <>
                        <dl class="grid gap-3 sm:grid-cols-2 xl:grid-cols-4">
                          <div class="rounded-lg border border-border bg-background/60 p-4"><dt class="text-sm font-medium text-foreground/80">Wall time</dt><dd class="mt-1 font-mono text-xl font-semibold tabular-nums text-foreground">{formatDuration(lastCompleted.result?.elapsed_ms ?? 0)}</dd></div>
                          <div class="rounded-lg border border-border bg-background/60 p-4"><dt class="text-sm font-medium text-foreground/80">CPU time</dt><dd class="mt-1 font-mono text-xl font-semibold tabular-nums text-foreground">{formatDuration(lastCompleted.result?.cpu_ms ?? 0)}</dd></div>
                          <div class="rounded-lg border border-border bg-background/60 p-4"><dt class="text-sm font-medium text-foreground/80">Peak memory</dt><dd class="mt-1 font-mono text-xl font-semibold tabular-nums text-foreground">{formatMb(lastCompleted.result?.peak_rss_bytes ?? 0)}</dd></div>
                          <div class="rounded-lg border border-border bg-background/60 p-4"><dt class="text-sm font-medium text-foreground/80">Throughput</dt><dd class="mt-1 font-mono text-xl font-semibold tabular-nums text-foreground">{lastCompleted.result?.iterations_per_second ? `${formatRate(lastCompleted.result.iterations_per_second)} it/s` : '—'}</dd></div>
                        </dl>
                        <details class="mt-4 border-t border-border pt-3">
                          <summary class="cursor-pointer rounded py-2 text-sm font-semibold text-primary focus-visible:outline-2 focus-visible:outline-ring">Show run pipeline</summary>
                          <div class="mt-3"><RunDetail run={lastCompleted} /></div>
                        </details>
                      </>
                    } @else {
                      <p class="text-sm text-muted-foreground">No completed measurements yet. Choose a workload to start your first run.</p>
                    }
                  </Panel>
                  <div class="flex flex-wrap items-center justify-between gap-2 rounded-xl border border-border bg-card px-4 py-3 text-sm">
                    <span class="font-semibold text-foreground">{`${summary.total} retained · ${summary.completed} complete · ${summary.active} active · ${summary.failed} failed`}</span>
                    <span class="text-muted-foreground">Process measurements only · local host</span>
                  </div>
                </>
              } @else if (tab === 'runs') {
                <div class="space-y-4">
                  <HistoryTable runs={runs} loading={loading} resetting={resetting} selectedId={selectedId} onSelect={setSelectedId} onRefresh={() => void refresh()} onReset={() => void resetHistory()} />
                  @if (selectedRun) {
                    <RunDetail run={selectedRun} />
                  } @else {
                    <section class="rounded-xl border border-border bg-card px-5 py-8 text-center sm:px-8">
                      <h2 class="font-display text-lg font-semibold text-foreground">Select a run to inspect its pipeline</h2>
                      <p class="mx-auto mt-2 max-w-xl text-sm leading-relaxed text-muted-foreground">Choose any run above to see its queue stages, process measurements, timing quality, host, and Oxl version.</p>
                    </section>
                  }
                </div>
              } @else if (tab === 'comparison') {
                <ComparisonPanel />
              } @else {
                <div class="space-y-4">
                  <Panel title="Scale behaviour" subtitle="Compare completed runs: iteration count (log scale) against measured wall time. Hover or focus a point for process metrics.">
                    <ScatterChart points={scatter} />
                  </Panel>
                  <Panel title="Workload profile comparison" subtitle="Median process wall time and throughput, with the highest observed memory use for each profile.">
                    <div class="grid gap-3 sm:grid-cols-2">
                      @for (const profile of breakdown; key profile.profile) {
                        <div class="rounded-lg border border-border bg-muted/20 p-4">
                          <div class="flex items-center justify-between gap-3">
                            <h3 class="font-display text-lg font-semibold capitalize text-foreground">{profile.profile as string} workload</h3>
                            <span class="text-sm font-medium text-muted-foreground">{`${profile.count} completed runs`}</span>
                          </div>
                          <dl class="mt-4 grid gap-3 sm:grid-cols-3">
                            <div class="rounded-md bg-background/50 p-3"><dt class="text-sm font-medium text-foreground/75">Median wall</dt><dd class="mt-1 font-mono text-sm font-semibold tabular-nums text-foreground">{profile.medianWallMs !== null ? formatDuration(profile.medianWallMs) : '—'}</dd></div>
                            <div class="rounded-md bg-background/50 p-3"><dt class="text-sm font-medium text-foreground/75">Median throughput</dt><dd class="mt-1 font-mono text-sm font-semibold tabular-nums text-foreground">{profile.medianItps !== null ? `${formatRate(profile.medianItps)} it/s` : '—'}</dd></div>
                            <div class="rounded-md bg-background/50 p-3"><dt class="text-sm font-medium text-foreground/75">Peak memory</dt><dd class="mt-1 font-mono text-sm font-semibold tabular-nums text-foreground">{profile.peakRss > 0 ? formatMb(profile.peakRss) : '—'}</dd></div>
                          </dl>
                        </div>
                      }
                    </div>
                  </Panel>
                  <Panel title="Queue reliability" subtitle="Worker dispatch to process start. Counts show when the SNS → SQS handoff needed recovery or was delayed.">
                    <ul class="grid gap-3 sm:grid-cols-2">
                      <li class="rounded-lg border border-border bg-background/60 p-4"><span class="block text-sm font-medium text-foreground/80">Recovered by reconciliation</span><strong class="mt-2 block font-mono text-2xl tabular-nums text-foreground">{summary.dispatchDrops}</strong><span class="mt-1 block text-sm leading-relaxed text-muted-foreground">Handoffs taking over 10 seconds.</span></li>
                      <li class="rounded-lg border border-border bg-background/60 p-4"><span class="block text-sm font-medium text-foreground/80">Slow handoffs</span><strong class="mt-2 block font-mono text-2xl tabular-nums text-foreground">{summary.slowDispatches}</strong><span class="mt-1 block text-sm leading-relaxed text-muted-foreground">Dispatch taking 3–10 seconds.</span></li>
                      <li class="rounded-lg border border-border bg-background/60 p-4"><span class="block text-sm font-medium text-foreground/80">Below timer resolution</span><strong class="mt-2 block font-mono text-2xl tabular-nums text-foreground">{summary.timingUnavailable}</strong><span class="mt-1 block text-sm leading-relaxed text-muted-foreground">Completed runs without reliable duration metrics.</span></li>
                      <li class="rounded-lg border border-border bg-background/60 p-4"><span class="block text-sm font-medium text-foreground/80">Failed runs</span><strong class="mt-2 block font-mono text-2xl tabular-nums text-foreground">{`${summary.failed} / ${summary.total}`}</strong><span class="mt-1 block text-sm leading-relaxed text-muted-foreground">{`${Math.round(summary.failureRate * 100)}% of retained runs`}</span></li>
                    </ul>
                  </Panel>
                </div>
              }
            </section>
          </div>

          <aside aria-label="Benchmark controls" class="min-w-0 xl:sticky xl:top-20 xl:self-start">
            <RunnerPanel onStart={(profile, iterations) => void triggerRun(profile, iterations)} submitting={submitting} activeCount={summary.active} />
            <p class="mt-3 px-1 text-xs leading-relaxed text-muted-foreground">{tab === 'comparison' ? 'Single-backend diagnostic run. API, queue, and build time stay separate from process measurements.' : 'Each run starts a fresh Oxl process. API, queue, and build time are shown separately from process measurements.'}</p>
          </aside>
        </div>
      </main>
    </div>
  </>
}
