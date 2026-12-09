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
  measure: string;
}

const OPTIONS: WorkloadOption[] = [
  { id: 'compute-loop', name: 'Compute loop', description: 'CPU throughput', kind: 'compute', iterations: 1000000, measure: 'Compute' },
  { id: 'extended', name: 'Extended compute', description: 'Longer CPU sample', kind: 'compute', iterations: 5000000, measure: 'Compute' },
  { id: 'memory', name: 'Memory pressure', description: 'Peak process memory', kind: 'memory', iterations: 12000000, measure: 'Memory' },
  { id: 'custom', name: 'Custom compute', description: 'Choose iteration count', kind: 'compute', iterations: null, measure: 'Compute' },
];

const MIN_ITERATIONS = 1000;
const MAX_ITERATIONS = 20000000;

export function RunnerPanel(props: { onStart: (profile: BenchmarkProfile, iterations: number) => void; submitting: boolean; activeCount: number }) @{
  const [selected, setSelected] = useState('compute-loop');
  const [iterations, setIterations] = useState('1000000');
  const option = OPTIONS.find((item) => item.id === selected) ?? OPTIONS[0];
  const count = Number(iterations);
  const customValid = Number.isInteger(count) && count >= MIN_ITERATIONS && count <= MAX_ITERATIONS;
  const ready = option.iterations !== null || customValid;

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
    <div class="flex items-start justify-between gap-2 p-4 pb-3 sm:p-5 sm:pb-3">
      <div>
        <h2 class="flex items-center gap-2 font-display text-lg font-semibold text-foreground"><Zap size={16} class="text-primary" aria-hidden="true" /> Run a benchmark</h2>
        <p class="mt-1 text-sm text-muted-foreground">Choose what to measure.</p>
      </div>
      @if (props.activeCount > 0) { <span role="status" class="rounded-full border border-running/40 bg-running/10 px-2 py-1 text-xs text-running">{`${props.activeCount} active`}</span> }
    </div>

    <fieldset class="space-y-2 px-4 pb-3 sm:px-5">
      <legend class="sr-only">Workload preset</legend>
      @for (const item of OPTIONS; key item.id) {
        @if (item.id === 'custom') {
          <div class={['rounded-xl border p-3 transition-colors', selected === item.id ? 'border-primary/60 bg-primary/5' : 'border-border bg-muted/20']}>
            <label class="flex cursor-pointer items-start gap-3">
              <input type="radio" name="workload" value="custom" checked={selected === item.id} onChange={() => select(item.id)} class="mt-1 size-4 accent-primary" />
              <span class="min-w-0 flex-1">
                <span class="flex items-center justify-between gap-3"><span class="font-semibold text-foreground">Custom compute</span><span class="text-[11px] text-muted-foreground">1k–20M</span></span>
                <span class="mt-0.5 block text-xs text-muted-foreground">Set an exact iteration count.</span>
              </span>
            </label>
            @if (selected === 'custom') {
              <div class="mt-3 pl-7">
                <label for="custom-iterations" class="mb-1 block text-xs font-medium text-muted-foreground">Iterations</label>
                <Input id="custom-iterations" name="iterations" type="number" inputmode="numeric" autocomplete="off" min={MIN_ITERATIONS} max={MAX_ITERATIONS} step={1000} value={iterations} onInput={onIterations} aria-describedby="runner-note" aria-invalid={!customValid} class="w-full font-mono tabular-nums" />
                @if (!customValid) { <p class="mt-1 text-xs text-destructive" role="alert">Enter a whole number from 1,000 to 20,000,000.</p> }
              </div>
            }
          </div>
        } @else {
          <label class={['flex min-h-16 cursor-pointer items-start gap-3 rounded-xl border p-3 transition-colors focus-within:outline-2 focus-within:outline-offset-2 focus-within:outline-ring', selected === item.id ? 'border-primary/60 bg-primary/5' : 'border-border bg-muted/20 hover:border-ring/50']}>
            <input type="radio" name="workload" value={item.id} checked={selected === item.id} onChange={() => select(item.id)} class="mt-1 size-4 shrink-0 accent-primary" />
            <span class="min-w-0 flex-1">
              <span class="flex items-center justify-between gap-2"><span class="font-semibold text-foreground">{item.name as string}</span><span class="rounded border border-border px-1.5 py-0.5 text-[10px] text-muted-foreground">{item.measure as string}</span></span>
              <span class="mt-0.5 block text-xs text-muted-foreground">{item.description as string}</span>
            </span>
            <span class="shrink-0 text-right font-mono text-xs font-semibold tabular-nums text-primary">{formatRate(item.iterations ?? 0)}<span class="ml-1 font-sans font-normal text-muted-foreground">iters</span></span>
          </label>
        }
      }
    </fieldset>

    <div class="border-t border-border p-4 sm:p-5">
      <Button class="min-h-11 w-full bg-primary font-semibold text-primary-foreground hover:bg-primary/85 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-ring" disabled={props.submitting || !ready} aria-busy={props.submitting} onClick={start}>
        <Play size={15} aria-hidden="true" /> {props.submitting ? 'Queueing…' : 'Start benchmark'}
      </Button>
      <p id="runner-note" class="mt-3 text-xs leading-relaxed text-muted-foreground">A fresh Oxl process runs each workload. Queue and API time are measured separately.</p>
    </div>
  </Card>
}
