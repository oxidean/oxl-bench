import { Card } from '@octanejs/shadcn/base-ui/Card';
import { Button } from '@octanejs/shadcn/base-ui/Button';
import { Database, RefreshCw, Trash2 } from '@octanejs/lucide';
import type { BenchmarkRun } from '../api';
import { formatDuration, formatMb, formatRate, formatTime } from '../lib/format';
import { StatusBadge } from './StatusBadge.tsrx';

export function HistoryTable(props: { runs: BenchmarkRun[]; loading: boolean; resetting: boolean; selectedId: string; onSelect: (id: string) => void; onRefresh: () => void; onReset: () => void }) @{
  <Card>
    <div class="flex items-start justify-between gap-3 p-5 pb-3">
      <div>
        <h2 class="flex items-center gap-2 font-display text-lg text-foreground"><Database size={15} class="text-primary" /> Run History</h2>
        <p class="mt-0.5 text-xs text-muted-foreground">{`Latest ${props.runs.length} runs · persisted in DynamoDB · click a row for detail`}</p>
      </div>
      <div class="flex shrink-0 gap-2">
        <Button variant="outline" size="sm" disabled={props.loading} onClick={props.onRefresh} aria-label="Refresh benchmark history"><RefreshCw size={13} /> Refresh</Button>
        <Button variant="outline" size="sm" disabled={props.resetting || props.runs.length === 0} onClick={props.onReset} aria-label="Reset benchmark history" class="border-rose-500/40 text-rose-300 hover:bg-rose-500/10"><Trash2 size={13} /> Reset</Button>
      </div>
    </div>
    <div class="overflow-x-auto px-2 pb-2">
      <table class="w-full border-collapse text-left text-sm">
        <caption class="sr-only">Benchmark runs with status, iteration count and measured results</caption>
        <thead>
          <tr>
            <th scope="col" class="px-3 py-2 text-[11px] font-semibold tracking-wider text-muted-foreground uppercase">Run</th>
            <th scope="col" class="px-3 py-2 text-[11px] font-semibold tracking-wider text-muted-foreground uppercase">Profile</th>
            <th scope="col" class="px-3 py-2 text-[11px] font-semibold tracking-wider text-muted-foreground uppercase">Status</th>
            <th scope="col" class="px-3 py-2 text-[11px] font-semibold tracking-wider text-muted-foreground uppercase">Iterations</th>
            <th scope="col" class="px-3 py-2 text-[11px] font-semibold tracking-wider text-muted-foreground uppercase">Duration</th>
            <th scope="col" class="px-3 py-2 text-[11px] font-semibold tracking-wider text-muted-foreground uppercase">CPU</th>
            <th scope="col" class="px-3 py-2 text-[11px] font-semibold tracking-wider text-muted-foreground uppercase">Peak RSS</th>
          </tr>
        </thead>
        <tbody>
          @if (props.loading && props.runs.length === 0) {
            <tr><td colspan={7} class="px-3 py-10 text-center text-muted-foreground"><span class="block text-sm font-semibold text-foreground">Connecting to the Oxl service…</span>Loading persisted run history.</td></tr>
          } @else {
            <>
              @for (const run of props.runs; key run.id) {
                <tr class={['cursor-pointer border-b border-border/50 transition-colors', props.selectedId === run.id ? 'bg-accent/60' : 'hover:bg-muted/40']} aria-selected={props.selectedId === run.id} tabIndex={0} onClick={() => props.onSelect(run.id)} onFocus={() => props.onSelect(run.id)}>
                  <td class="px-3 py-2.5 align-middle"><span class="font-mono text-xs text-foreground">#{run.id as string}</span><div class="text-[11px] text-muted-foreground">{formatTime(run.created_at)}</div></td>
                  <td class="px-3 py-2.5 align-middle">{run.profile === 'memory' ? 'Memory' : 'Compute'}</td>
                  <td class="px-3 py-2.5 align-middle"><StatusBadge status={run.status} /></td>
                  <td class="px-3 py-2.5 align-middle font-mono text-xs tabular-nums">{formatRate(run.iterations)}</td>
                  <td class="px-3 py-2.5 align-middle tabular-nums">{run.result ? formatDuration(run.result.elapsed_ms ?? 0) : '—'}</td>
                  <td class="px-3 py-2.5 align-middle tabular-nums">{run.result ? formatDuration(run.result.cpu_ms ?? 0) : '—'}</td>
                  <td class="px-3 py-2.5 align-middle tabular-nums">{run.result ? formatMb(run.result.peak_rss_bytes ?? 0) : '—'}</td>
                </tr>
              } @empty {
                <tr><td colspan={7} class="px-3 py-10 text-center text-muted-foreground"><span class="block text-sm font-semibold text-foreground">No benchmark runs yet</span>Queue a workload and it will appear here with measured results.</td></tr>
              }
            </>
          }
        </tbody>
      </table>
    </div>
  </Card>
}
