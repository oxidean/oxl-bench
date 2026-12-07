import type { ScatterPoint } from '../lib/stats';
import { formatDuration, formatRate } from '../lib/format';

const W = 560;
const H = 220;
const PAD = 44;

const PROFILE_DOT: Record<'compute' | 'memory', string> = {
  compute: 'fill-emerald-400',
  memory: 'fill-sky-400',
};

function logTicks(minLog: number, maxLog: number): number[] {
  // decade powers inside the data range
  const ticks: number[] = [];
  for (let e = Math.ceil(minLog); e <= Math.floor(maxLog); e++) ticks.push(10 ** e);
  return ticks;
}

/** SVG scatter: iterations (log scale) vs measured wall time per completed run. */
export function ScatterChart(props: { points: ScatterPoint[] }) @{
  const points = props.points;
  const n = points.length;
  if (n === 0) {
    return (
      <div class="flex h-[220px] items-center justify-center rounded-lg border border-border bg-muted/30 text-sm text-muted-foreground">
        Completed runs will plot here — iterations against measured wall time.
      </div>
    );
  }
  // axes scale dynamically to the data actually present
  const iters = points.map((p) => p.iterations);
  const minLog = Math.log10(Math.min(...iters));
  const maxLog = Math.log10(Math.max(...iters));
  const maxMs = Math.max(...points.map((p) => p.elapsedMs));
  const logSpan = maxLog - minLog || 1;
  const plotTop = 14;
  const plotBottom = H - PAD;
  const plotH = plotBottom - plotTop;
  const x = (iters: number) => PAD + ((Math.log10(iters) - minLog) * (W - PAD - 14)) / logSpan;
  const y = (ms: number) => plotBottom - (ms / (maxMs || 1)) * plotH;

  // x ticks: decade powers inside the range; when the data spans less than
  // two decades, label the distinct iteration counts present instead
  let xticks = logTicks(minLog, maxLog);
  if (xticks.length < 2) {
    xticks = [...new Set(iters)].sort((a, b) => a - b);
    if (xticks.length > 4) xticks = [Math.min(...iters), Math.max(...iters)];
  }
  // y ticks: five evenly spaced values from zero to the observed maximum
  const yticks = [0, 0.25, 0.5, 0.75, 1].map((f) => maxMs * f);
  return (
    <figure class="m-0">
      <svg viewBox={`0 0 ${W} ${H}`} class="h-[220px] w-full" role="img" aria-label="Iterations versus measured wall time">
        @for (const f of [0.25, 0.5, 0.75]; key f) {
          <>
            <line x1={PAD} y1={y(maxMs * f)} x2={W - 14} y2={y(maxMs * f)} class="stroke-border" stroke-width="0.5" stroke-dasharray="2 3" />
          </>
        }
        <line x1={PAD} y1={plotTop} x2={PAD} y2={plotBottom} class="stroke-border" stroke-width="1" />
        <line x1={PAD} y1={plotBottom} x2={W - 14} y2={plotBottom} class="stroke-border" stroke-width="1" />
        @for (const tick of xticks; key tick) {
          <>
            <line x1={x(tick)} y1={plotTop} x2={x(tick)} y2={plotBottom} class="stroke-border" stroke-width="0.5" stroke-dasharray="2 3" />
            <text x={x(tick)} y={plotBottom + 14} text-anchor="middle" class="fill-muted-foreground" font-size="9">{formatRate(tick)}</text>
          </>
        }
        @for (const t of yticks; key t) {
          <text x={PAD - 5} y={y(t) + 3} text-anchor="end" class="fill-muted-foreground" font-size="9">{formatDuration(t)}</text>
        }
        @for (const p of points; key p.id) {
          <circle cx={x(p.iterations)} cy={y(p.elapsedMs)} r="4" class={[PROFILE_DOT[p.profile], 'fill-opacity-80']}>
            <title>{`#${p.id as string} · ${formatRate(p.iterations)} iterations · ${formatDuration(p.elapsedMs)} · ${p.profile as string}`}</title>
          </circle>
        }
      </svg>
      <figcaption class="mt-1 flex items-center justify-between text-[11px] text-muted-foreground">
        <span>log-scale iterations → wall time</span>
        <span class="flex items-center gap-3">
          <span class="flex items-center gap-1"><span class="inline-block size-2 rounded-full bg-emerald-400" /> compute</span>
          <span class="flex items-center gap-1"><span class="inline-block size-2 rounded-full bg-sky-400" /> memory</span>
        </span>
      </figcaption>
    </figure>
  );
}
