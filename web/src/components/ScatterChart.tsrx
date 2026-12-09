import type { ScatterPoint } from '../lib/stats';
import { formatDuration, formatMb, formatRate, formatTime } from '../lib/format';

const W = 620;
const H = 280;
const LEFT = 78;
const RIGHT = 22;
const TOP = 28;
const BOTTOM = 54;

const PROFILE_DOT: Record<'compute' | 'memory', string> = {
  compute: 'fill-chart-1',
  memory: 'fill-chart-2',
};

function logTicks(minLog: number, maxLog: number): number[] {
  const ticks: number[] = [];
  for (let exponent = Math.ceil(minLog); exponent <= Math.floor(maxLog); exponent += 1) ticks.push(10 ** exponent);
  return ticks;
}

function median(values: number[]): number {
  const sorted = [...values].sort((a, b) => a - b);
  const middle = Math.floor(sorted.length / 2);
  return sorted.length % 2 ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2;
}

/** Log-scale iterations vs measured wall time, with rich point inspection. */
export function ScatterChart(props: { points: ScatterPoint[] }) @{
  const points = props.points;
  const n = points.length;
  if (n === 0) {
    return <div class="flex h-64 items-center justify-center rounded-xl border border-border bg-muted/30 px-4 text-center text-sm text-muted-foreground">Completed runs with measurable wall time will appear here.</div>;
  }
  const iters = points.map((p) => p.iterations);
  const minLog = Math.log10(Math.min(...iters));
  const maxLog = Math.log10(Math.max(...iters));
  const maxMs = Math.max(...points.map((p) => p.elapsedMs));
  const minMs = Math.min(...points.map((p) => p.elapsedMs));
  const logSpan = maxLog - minLog || 1;
  const plotTop = TOP;
  const plotBottom = H - BOTTOM;
  const plotHeight = plotBottom - plotTop;
  const plotRight = W - RIGHT;
  const x = (value: number) => minLog === maxLog ? LEFT + (plotRight - LEFT) / 2 : LEFT + ((Math.log10(value) - minLog) * (plotRight - LEFT)) / logSpan;
  const maxScaleMs = maxMs + Math.max((maxMs - minMs) * 0.12, maxMs * 0.08, 1);
  const y = (ms: number) => plotBottom - (ms / maxScaleMs) * plotHeight;
  let xTicks = logTicks(minLog, maxLog);
  if (xTicks.length < 2) {
    xTicks = [...new Set(iters)].sort((a, b) => a - b);
    if (xTicks.length > 4) xTicks = [Math.min(...iters), Math.max(...iters)];
  }
  const yTicks = [0, 0.25, 0.5, 0.75, 1].map((fraction) => maxScaleMs * fraction);
  const wallMedian = median(points.map((point) => point.elapsedMs));
  <figure class="m-0 space-y-3">
    <div class="grid gap-2 rounded-lg border border-border bg-muted/20 p-3 sm:grid-cols-3 sm:px-4">
      <div><div class="text-sm font-medium text-foreground/80">Measured samples</div><div class="mt-1 font-mono text-base font-semibold tabular-nums text-foreground">{n}</div></div>
      <div><div class="text-sm font-medium text-foreground/80">Median wall time</div><div class="mt-1 font-mono text-base font-semibold tabular-nums text-foreground">{formatDuration(wallMedian)}</div></div>
      <div><div class="text-sm font-medium text-foreground/80">Fastest → slowest</div><div class="mt-1 font-mono text-base font-semibold tabular-nums text-foreground">{`${formatDuration(minMs)} → ${formatDuration(maxMs)}`}</div></div>
    </div>
    <div class="overflow-hidden rounded-lg border border-border bg-background/50 p-2 sm:p-3">
      <svg viewBox={`0 0 ${W} ${H}`} class="h-64 w-full" role="group" aria-label="Run scaling chart. Horizontal axis is iterations on a logarithmic scale; vertical axis is measured wall time. Focus or hover a point for run details.">
        @for (const tick of yTicks; key tick) {
          <>
            <line x1={LEFT} y1={y(tick)} x2={plotRight} y2={y(tick)} class="stroke-border" stroke-width="0.8" stroke-dasharray="3 4" />
            <text x={LEFT - 10} y={y(tick) + 4} text-anchor="end" class="fill-muted-foreground" font-size="11">{formatDuration(tick)}</text>
          </>
        }
        <line x1={LEFT} y1={plotTop} x2={LEFT} y2={plotBottom} class="stroke-border" stroke-width="1.2" />
        <line x1={LEFT} y1={plotBottom} x2={plotRight} y2={plotBottom} class="stroke-border" stroke-width="1.2" />
        @for (const tick of xTicks; key tick) {
          <>
            <line x1={x(tick)} y1={plotTop} x2={x(tick)} y2={plotBottom} class="stroke-border" stroke-width="0.7" stroke-dasharray="3 4" />
            <text x={x(tick)} y={plotBottom + 17} text-anchor="middle" class="fill-muted-foreground" font-size="10">{formatRate(tick)}</text>
          </>
        }
        @for (const point of points; key point.id) {
          <g class="group/point" tabindex="0" role="img" aria-label={`Run ${point.id}, ${point.profile} profile, ${formatRate(point.iterations)} iterations, ${formatDuration(point.elapsedMs)} wall, ${point.cpuMs === null ? 'CPU unavailable' : `${formatDuration(point.cpuMs)} CPU`}, ${point.peakRssBytes === null ? 'peak memory unavailable' : formatMb(point.peakRssBytes)}, ${point.timingAvailable ? 'measured timing' : 'low-resolution timing'}, ${formatTime(point.createdAt)}`}>
            <circle cx={x(point.iterations)} cy={y(point.elapsedMs)} r="14" fill="transparent" pointer-events="all" />
            <circle cx={x(point.iterations)} cy={y(point.elapsedMs)} r="5" class={[PROFILE_DOT[point.profile], 'stroke-background stroke-2 transition-transform group-hover/point:scale-125 group-focus/point:scale-125']} pointer-events="none" />
            <g data-chart-tooltip={point.id} class="pointer-events-none opacity-0 transition-opacity group-hover/point:opacity-100 group-focus/point:opacity-100">
              <rect x={Math.min(Math.max(x(point.iterations) - 104, LEFT), plotRight - 208)} y={Math.max(TOP, y(point.elapsedMs) - 98)} width="208" height="88" rx="8" class="fill-card stroke-border" />
              <text x={Math.min(Math.max(x(point.iterations) - 90, LEFT + 14), plotRight - 194)} y={Math.max(TOP + 17, y(point.elapsedMs) - 79)} class="fill-foreground" font-size="12" font-weight="700">{`Run #${point.id} · ${point.profile}`}</text>
              <text x={Math.min(Math.max(x(point.iterations) - 90, LEFT + 14), plotRight - 194)} y={Math.max(TOP + 36, y(point.elapsedMs) - 60)} class="fill-muted-foreground" font-size="11">{`${formatTime(point.createdAt)} · ${formatRate(point.iterations)} iterations`}</text>
              <text x={Math.min(Math.max(x(point.iterations) - 90, LEFT + 14), plotRight - 194)} y={Math.max(TOP + 55, y(point.elapsedMs) - 41)} class="fill-chart-2" font-size="11">{`${formatDuration(point.elapsedMs)} wall · ${point.cpuMs === null ? 'CPU n/a' : `${formatDuration(point.cpuMs)} CPU`}`}</text>
              <text x={Math.min(Math.max(x(point.iterations) - 90, LEFT + 14), plotRight - 194)} y={Math.max(TOP + 74, y(point.elapsedMs) - 22)} class="fill-muted-foreground" font-size="11">{`${point.peakRssBytes === null ? 'RSS n/a' : formatMb(point.peakRssBytes)} peak · ${point.timingAvailable ? 'measured' : 'low resolution'}`}</text>
            </g>
          </g>
        }
        <text x={LEFT + (plotRight - LEFT) / 2} y={H - 7} text-anchor="middle" class="fill-muted-foreground" font-size="11">Iterations · logarithmic scale</text>
        <text x="15" y={plotTop + plotHeight / 2} transform={`rotate(-90 15 ${plotTop + plotHeight / 2})`} text-anchor="middle" class="fill-muted-foreground" font-size="11">Measured wall time</text>
      </svg>
    </div>
    <figcaption class="flex flex-wrap items-center justify-between gap-2 text-xs leading-relaxed text-muted-foreground">
      <span>Points higher on the chart took longer; each point is one completed run.</span>
      <span class="flex items-center gap-4 font-medium text-foreground"><span class="flex items-center gap-2"><span class="size-2.5 rounded-full bg-chart-1" />Compute</span><span class="flex items-center gap-2"><span class="size-2.5 rounded-full bg-chart-2" />Memory</span></span>
    </figcaption>
  </figure>
}
