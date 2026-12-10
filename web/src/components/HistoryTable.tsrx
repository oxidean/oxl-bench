import { Card } from '@octanejs/shadcn/base-ui/Card';
import { Button } from '@octanejs/shadcn/base-ui/Button';
import { Database, RefreshCw, Trash2 } from '@octanejs/lucide';
import type { BenchmarkRun } from '../api';
import { formatDuration, formatMb, formatRate, formatTime } from '../lib/format';
import { StatusBadge } from './StatusBadge.tsrx';

export function HistoryTable(props: { runs: BenchmarkRun[]; loading: boolean; resetting: boolean; selectedId: string; onSelect: (id: string) => void; onRefresh: () => void; onReset: () => void }) @{
  const columns = 10;
  <Card>
    <div class="flex flex-wrap items-center justify-between gap-4 border-b border-border/80 px-4 py-5 sm:px-6">
      <div>
        <h2 class="flex items-center gap-2 font-display text-xl font-semibold tracking-tight text-foreground"><Database size={17} class="text-primary" aria-hidden="true" /> Run history</h2>
        <p class="mt-1.5 text-sm leading-relaxed text-muted-foreground">{`Latest ${props.runs.length} retained runs · select a row for the full pipeline and result metrics`}</p>
      </div>
      <div class="flex shrink-0 gap-2">
        <Button variant="outline" size="sm" disabled={props.loading} onClick={props.onRefresh} aria-label="Refresh benchmark history"><RefreshCw size={14} aria-hidden="true" /> Refresh</Button>
        <Button variant="outline" size="sm" disabled={props.resetting || props.runs.length === 0} onClick={props.onReset} aria-label="Reset benchmark history" class="border-destructive/40 text-destructive hover:bg-destructive/10"><Trash2 size={14} aria-hidden="true" /> Reset</Button>
      </div>
    </div>
    <div data-history-scroll class="relative isolate overflow-x-auto rounded-b-xl pb-3">
      <table class="relative z-0 w-full min-w-[1120px] border-separate border-spacing-0 text-left text-sm">
        <caption class="sr-only">Benchmark runs and all available process metrics</caption>
        <thead class="bg-muted/70">
           <tr>
            <th scope="col" class="sticky left-0 z-30 border-r border-border bg-muted px-3 py-3 text-xs font-bold text-foreground">Run</th>
            <th scope="col" class="px-3 py-3 text-xs font-bold text-foreground">Profile</th>
            <th scope="col" class="px-3 py-3 text-xs font-bold text-foreground">Status</th>
            <th scope="col" class="px-3 py-3 text-right text-xs font-bold text-foreground">Iterations</th>
            <th scope="col" class="px-3 py-3 text-right text-xs font-bold text-foreground">Wall time</th>
            <th scope="col" class="px-3 py-3 text-right text-xs font-bold text-foreground">CPU time</th>
            <th scope="col" class="px-3 py-3 text-right text-xs font-bold text-foreground">Peak RSS</th>
            <th scope="col" class="px-3 py-3 text-right text-xs font-bold text-foreground">Throughput</th>
            <th scope="col" class="px-3 py-3 text-center text-xs font-bold text-foreground">Timing</th>
            <th scope="col" class="px-3 py-3 text-right text-xs font-bold text-foreground">Exit code</th>
          </tr>
        </thead>
        <tbody>
          @if (props.loading && props.runs.length === 0) {
            <tr><td colspan={columns} class="px-3 py-10 text-center text-muted-foreground"><span class="block text-sm font-semibold text-foreground">Connecting to the Oxl service…</span>Loading persisted run history.</td></tr>
          } @else {
            @for (const run of props.runs; key run.id) {
              <tr class={['border-b border-border/70 transition-colors hover:bg-accent/40 focus-within:bg-accent/50', props.selectedId === run.id ? 'bg-accent/40' : '']} aria-selected={props.selectedId === run.id}>
                <td class={['sticky left-0 z-20 border-r border-border px-3 py-3 align-middle', props.selectedId === run.id ? 'bg-accent' : 'bg-card']}><button type="button" class="min-h-10 rounded text-left font-medium focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-ring" aria-label={`Inspect run ${run.id}`} aria-current={props.selectedId === run.id ? 'true' : undefined} onClick={() => props.onSelect(run.id)}><span class="font-mono text-sm text-foreground">#{run.id as string}</span><span class="block text-xs text-muted-foreground">{formatTime(run.created_at)}</span></button></td>
                <td class="px-3 py-3 align-middle text-sm font-medium text-foreground">{run.profile === 'memory' ? 'Memory' : 'Compute'}</td>
                <td class="px-3 py-3 align-middle"><StatusBadge status={run.status} /></td>
                <td class="px-3 py-3 text-right align-middle font-mono text-sm font-medium tabular-nums text-foreground">{formatRate(run.iterations)}</td>
                <td class="px-3 py-3 text-right align-middle font-mono text-sm tabular-nums text-foreground">{run.result ? formatDuration(run.result.elapsed_ms ?? 0) : '—'}</td>
                <td class="px-3 py-3 text-right align-middle font-mono text-sm tabular-nums text-foreground">{run.result ? formatDuration(run.result.cpu_ms ?? 0) : '—'}</td>
                <td class="px-3 py-3 text-right align-middle font-mono text-sm tabular-nums text-foreground">{run.result ? formatMb(run.result.peak_rss_bytes ?? 0) : '—'}</td>
                <td class="px-3 py-3 text-right align-middle font-mono text-sm tabular-nums text-foreground">{run.result?.iterations_per_second ? `${formatRate(run.result.iterations_per_second)} it/s` : '—'}</td>
                <td class="px-3 py-3 text-center align-middle text-sm font-medium">{run.result ? run.result.timing_available === false ? <span class="text-warning">Low resolution</span> : <span class="text-success">Measured</span> : '—'}</td>
                <td class="px-3 py-3 text-right align-middle font-mono text-sm tabular-nums text-foreground">{run.result ? String(run.result.exit_code ?? '—') : '—'}</td>
              </tr>
            } @empty {
              <tr><td colspan={columns} class="px-3 py-10 text-center text-muted-foreground"><span class="block text-sm font-semibold text-foreground">No benchmark runs yet</span>Choose a workload and it will appear here with its measurements.</td></tr>
            }
          }
        </tbody>
      </table>
    </div>
  </Card>
}
