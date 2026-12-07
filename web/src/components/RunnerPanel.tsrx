import { Card } from '@octanejs/shadcn/base-ui/Card';
import { Button } from '@octanejs/shadcn/base-ui/Button';
import { Input } from '@octanejs/shadcn/base-ui/Input';
import { Play, Zap } from '@octanejs/lucide';
import { useState } from 'octane';
import type { BenchmarkProfile } from '../api';
import { formatRate } from '../lib/format';

interface WorkloadOption {
  id: string;
  name: string;
  description: string;
  kind: BenchmarkProfile;
  iterations: number | null;
}

const OPTIONS: WorkloadOption[] = [
  { id: 'compute-loop', name: 'Compute loop', description: 'Integer mixing · CPU throughput', kind: 'compute', iterations: 1000000 },
  { id: 'extended', name: 'Extended compute', description: 'Longer sustained CPU sample', kind: 'compute', iterations: 5000000 },
  { id: 'memory', name: 'Memory pressure', description: 'Oxl allocations · peak RSS sample', kind: 'memory', iterations: 12000000 },
  { id: 'custom', name: 'Custom compute', description: 'Pick an exact iteration count', kind: 'compute', iterations: null },
];

const MIN_ITERATIONS = 1000;
const MAX_ITERATIONS = 20000000;

export function RunnerPanel(props: { onStart: (profile: BenchmarkProfile, iterations: number) => void; submitting: boolean; activeCount: number }) @{
  const [selected, setSelected] = useState('compute-loop');
  const [iterations, setIterations] = useState('1000000');

  const option = OPTIONS.find((o) => o.id === selected) ?? OPTIONS[0];
  const count = Number(iterations);
  const customValid = Number.isInteger(count) && count >= MIN_ITERATIONS && count <= MAX_ITERATIONS;
  const ready = option.iterations !== null || customValid;
  const summary = option.iterations !== null
    ? `${option.name} · ${formatRate(option.iterations)} iterations`
    : `Custom compute · ${customValid ? formatRate(count) : 'invalid count'} iterations`;

  function select(id: string) {
    setSelected(id);
  }

  function onIterations(event: InputEvent) {
    setSelected('custom');
    setIterations((event.currentTarget as HTMLInputElement).value);
  }

  function start() {
    if (!ready || props.submitting) return;
    props.onStart(option.kind, option.iterations ?? count);
  }

  <Card>
    <div class="flex items-start justify-between gap-2 p-5 pb-3">
      <div>
        <h2 class="flex items-center gap-2 font-display text-lg text-foreground"><Zap size={15} class="text-primary" /> Benchmark Runner</h2>
        <p class="mt-0.5 text-xs text-muted-foreground">Pick a workload, then start the run.</p>
      </div>
      @if (props.activeCount > 0) { <span class="rounded-full border border-lime-500/40 bg-lime-500/10 px-2 py-0.5 text-[11px] text-lime-300">{`${props.activeCount} active`}</span> }
    </div>
    <div class="space-y-2 px-5 pb-2" role="radiogroup" aria-label="Workload presets">
        @for (const item of OPTIONS; key item.id) {
          @if (item.id === 'custom') {
            <div class={['rounded-xl border p-3 transition-colors select-none', selected === item.id ? 'border-primary bg-primary/5' : 'border-border bg-muted/20']}>
              <button type="button" role="radio" aria-checked={selected === item.id} class="flex w-full items-center justify-between gap-3 text-left focus-visible:outline-2 focus-visible:outline-ring" onClick={() => select('custom')} onFocus={() => select('custom')}>
                <span>
                  <span class="inline-block rounded border border-emerald-500/40 px-1.5 py-px font-mono text-[10px] tracking-wide text-emerald-300">compute</span>
                  <span class="block text-sm font-semibold text-foreground">Custom Compute</span>
                  <span class="block text-[11px] text-muted-foreground">{item.description as string}</span>
                </span>
              </button>
              <label class="mt-2 flex items-center justify-between gap-3 text-[11px] text-muted-foreground" for="custom-iterations">
                Iterations · 1,000–20,000,000
                <Input id="custom-iterations" type="number" inputmode="numeric" autocomplete="off" min={MIN_ITERATIONS} max={MAX_ITERATIONS} step={1000} value={iterations} onInput={onIterations} onFocus={() => select('custom')} aria-describedby="runner-note" class="w-28 font-mono tabular-nums" />
              </label>
            </div>
          } @else {
            <button type="button" role="radio" aria-checked={selected === item.id} class={['flex w-full items-center justify-between gap-3 rounded-xl border p-3 text-left transition-colors select-none focus-visible:outline-2 focus-visible:outline-ring', selected === item.id ? 'border-primary bg-primary/5' : 'border-border bg-muted/20 hover:border-ring/50']} onClick={() => select(item.id)} onFocus={() => select(item.id)}>
              <span class="min-w-0">
                <span class={['inline-block rounded border px-1.5 py-px font-mono text-[10px] tracking-wide', item.kind === 'memory' ? 'border-sky-500/40 text-sky-300' : 'border-emerald-500/40 text-emerald-300']}>{item.kind === 'memory' ? 'memory' : 'compute'}</span>
                <span class="block text-sm font-semibold text-foreground">{item.name as string}</span>
                <span class="block text-[11px] text-muted-foreground">{item.description as string}</span>
              </span>
              <span class="font-mono text-xs whitespace-nowrap text-emerald-300 tabular-nums">{formatRate(item.iterations ?? 0)}<span class="text-muted-foreground"> iters</span></span>
            </button>
          }
        }
    </div>
    <div class="p-5 pt-2">
      <Button class="h-10 w-full bg-primary font-bold text-primary-foreground hover:bg-primary/80" disabled={props.submitting || !ready} onClick={start}>
        <Play size={14} /> {props.submitting ? 'Queueing…' : 'Start benchmark'}
      </Button>
      <div class={['mt-2 text-center font-mono text-[11px]', ready ? 'text-emerald-300' : 'text-rose-300']}>{props.submitting ? 'sending run to the queue…' : summary}</div>
      <p id="runner-note" class="mt-3 text-[11px] leading-snug text-muted-foreground">Each run starts a fresh Oxl process. Build time, API latency, and queue time are excluded from the target measurement — the run detail shows exactly where that overhead goes.</p>
    </div>
  </Card>
}
