import { Card } from '@octanejs/shadcn/base-ui/Card';
import { Button } from '@octanejs/shadcn/base-ui/Button';
import { Database, RefreshCw, Trash2 } from '@octanejs/lucide';
import type { BenchmarkRun } from '../api';
import { formatDuration, formatMb, formatRate, formatTime } from '../lib/format';
import { StatusBadge } from './StatusBadge.tsrx';

export function HistoryTable(props: { runs: BenchmarkRun[]; loading: boolean; resetting: boolean; selectedId: string; onSelect: (id: string) => void; onRefresh: () => void; onReset: () => void }) @{
  const columns = 10;
  <Card>
    <div class="flex flex-wrap items-start justify-between gap-3 p-4 pb-3 sm:p-5">
      <div>
        <h2 class="flex items-center gap-2 font-display text-lg font-semibold text-foreground"><Database size={16} class="text-primary" aria-hidden="true" /> Run history</h2>
        <p class="mt-1 text-sm text-muted-foreground">{`Latest ${props.runs.length} retained runs · select a row for all metrics`}</p>
      </div>
      <div class="flex shrink-0 gap-2">
        <Button variant="outline" size="sm" disabled={props.loading} onClick={props.onRefresh} aria-label="Refresh benchmark history"><RefreshCw size={14} aria-hidden="true" /> Refresh</Button>
        <Button variant="outline" size="sm" disabled={props.resetting || props.runs.length === 0} onClick={props.onReset} aria-label="Reset benchmark history" class="border-destructive/40 text-destructive hover:bg-destructive/10"><Trash2 size={14} aria-hidden="true" /> Reset</Button>
      </div>
    </div>
    <div class="overflow-x-auto px-2 pb-2">
      <table class="w-full min-w-[1020px] border-collapse text-left text-sm">
        <caption class="sr-only">Benchmark runs and all available process metrics</caption>
        <thead>
          <tr>
            <th scope="col" class="px-3 py-2 text-[11px] font-semibold tracking-wide text-muted-foreground uppercase">Run</th>
            <th scope="col" class="px-3 py-2 text-[11px] font-semibold tracking-wide text-muted-foreground uppercase">Profile</th>
            <th scope="col" class="px-3 py-2 text-[11px] font-semibold tracking-wide text-muted-foreground uppercase">Status</th>
            <th scope="col" class="px-3 py-2 text-right text-[11px] font-semibold tracking-wide text-muted-foreground uppercase">Iterations</th>
            <th scope="col" class="px-3 py-2 text-right text-[11px] font-semibold tracking-wide text-muted-foreground uppercase">Wall</th>
            <th scope="col" class="px-3 py-2 text-right text-[11px] font-semibold tracking-wide text-muted-foreground uppercase">CPU</th>
            <th scope="col" class="px-3 py-2 text-right text-[11px] font-semibold tracking-wide text-muted-foreground uppercase">Peak RSS</th>
            <th scope="col" class="px-3 py-2 text-right text-[11px] font-semibold tracking-wide text-muted-foreground uppercase">Throughput</th>
            <th scope="col" class="px-3 py-2 text-center text-[11px] font-semibold tracking-wide text-muted-foreground uppercase">Timing</th>
            <th scope="col" class="px-3 py-2 text-right text-[11px] font-semibold tracking-wide text-muted-foreground uppercase">Exit</th>
          </tr>
        </thead>
        <tbody>
          @if (props.loading && props.runs.length === 0) {
            <tr><td colspan={columns} class="px-3 py-10 text-center text-muted-foreground"><span class="block text-sm font-semibold text-foreground">Connecting to the Oxl service…</span>Loading persisted run history.</td></tr>
          } @else {
            @for (const run of props.runs; key run.id) {
              <tr class={['border-b border-border/50 transition-colors hover:bg-muted/40 focus-within:bg-accent/50', props.selectedId === run.id ? 'bg-accent/40' : '']} aria-selected={props.selectedId === run.id}>
                <td class="px-3 py-2.5 align-middle"><button type="button" class="min-h-9 rounded text-left focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-ring" aria-label={`Inspect run ${run.id}`} aria-current={props.selectedId === run.id ? 'true' : undefined} onClick={() => props.onSelect(run.id)}><span class="font-mono text-xs text-foreground">#{run.id as string}</span><span class="block text-[11px] text-muted-foreground">{formatTime(run.created_at)}</span></button></td>
                <td class="px-3 py-2.5 align-middle">{run.profile === 'memory' ? 'Memory' : 'Compute'}</td>
                <td class="px-3 py-2.5 align-middle"><StatusBadge status={run.status} /></td>
                <td class="px-3 py-2.5 text-right align-middle font-mono text-xs tabular-nums">{formatRate(run.iterations)}</td>
                <td class="px-3 py-2.5 text-right align-middle font-mono text-xs tabular-nums">{run.result ? formatDuration(run.result.elapsed_ms ?? 0) : '—'}</td>
                <td class="px-3 py-2.5 text-right align-middle font-mono text-xs tabular-nums">{run.result ? formatDuration(run.result.cpu_ms ?? 0) : '—'}</td>
                <td class="px-3 py-2.5 text-right align-middle font-mono text-xs tabular-nums">{run.result ? formatMb(run.result.peak_rss_bytes ?? 0) : '—'}</td>
                <td class="px-3 py-2.5 text-right align-middle font-mono text-xs tabular-nums">{run.result?.iterations_per_second ? `${formatRate(run.result.iterations_per_second)} it/s` : '—'}</td>
                <td class="px-3 py-2.5 text-center align-middle text-xs">{run.result ? run.result.timing_available === false ? <span class="text-warning">Low resolution</span> : <span class="text-success">Measured</span> : '—'}</td>
                <td class="px-3 py-2.5 text-right align-middle font-mono text-xs tabular-nums">{run.result ? String(run.result.exit_code ?? '—') : '—'}</td>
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
