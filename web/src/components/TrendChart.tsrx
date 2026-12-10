import { formatDuration, formatMb, formatRate, formatTime } from '../lib/format';
import type { TrendPoint } from '../lib/stats';

const W = 620;
const H = 236;
const LEFT = 76;
const RIGHT = 24;
const BOTTOM = 40;
const TOP = 26;
const TOOLTIP_W = 320;
const TOOLTIP_H = 96;

function tooltipWidth(): number {
  return Math.min(TOOLTIP_W, W - LEFT - RIGHT);
}

function tooltipLeft(pointX: number): number {
  const width = tooltipWidth();
  return pointX > (LEFT + W - RIGHT) / 2 ? LEFT : W - RIGHT - width;
}

function tooltipTop(pointY: number): number {
  const top = pointY > (TOP + H - BOTTOM) / 2 ? TOP : H - BOTTOM - TOOLTIP_H;
  return Math.max(TOP, top);
}

function rateTicks(min: number, max: number): number[] {
  const span = max - min;
  const raw = span / 4;
  const power = 10 ** Math.floor(Math.log10(raw || 1));
  const step = Math.max(power, Math.round(raw / power) * power);
  const start = Math.floor(min / step) * step;
  const ticks: number[] = [];
  for (let value = start; value <= max + step; value += step) ticks.push(value);
  return ticks;
}

/** Throughput trend with per-point keyboard/pointer inspection. */
export function TrendChart(props: { points: TrendPoint[] }) @{
  const points = props.points;
  const n = points.length;
  if (n === 0) {
    return <div class="flex h-56 items-center justify-center rounded-xl border border-border bg-muted/30 text-center text-sm text-muted-foreground">Run a completed compute workload to plot throughput history.</div>;
  }
  const min = Math.min(...points.map((p) => p.itps));
  const max = Math.max(...points.map((p) => p.itps));
  const spread = max - min;
  const pad = spread === 0 ? Math.max(max * 0.12, 1) : spread * 0.14;
  const low = Math.max(0, min - pad);
  const high = max + pad || 1;
  const ticks = rateTicks(low, high).filter((value) => value >= low && value <= high);
  const plotWidth = W - LEFT - RIGHT;
  const plotHeight = H - TOP - BOTTOM;
  const x = (i: number) => n === 1 ? LEFT + plotWidth / 2 : LEFT + (i * plotWidth) / (n - 1);
  const y = (value: number) => TOP + plotHeight - ((value - low) / (high - low || 1)) * plotHeight;
  const path = points.map((p, i) => `${i === 0 ? 'M' : 'L'}${x(i).toFixed(1)},${y(p.itps).toFixed(1)}`).join(' ');
  const first = points[0];
  const last = points[n - 1];
  const change = first.itps === 0 ? null : ((last.itps - first.itps) / first.itps) * 100;
  <figure class="m-0 space-y-3">
    <div class="flex flex-wrap items-center justify-between gap-x-5 gap-y-2 rounded-lg border border-border bg-muted/20 px-3 py-2 text-xs sm:px-4">
      <div><span class="text-muted-foreground">Latest</span><strong class="ml-2 font-mono text-sm tabular-nums text-foreground">{`${formatRate(last.itps)} it/s`}</strong></div>
      <div><span class="text-muted-foreground">Best</span><strong class="ml-2 font-mono text-sm tabular-nums text-foreground">{`${formatRate(max)} it/s`}</strong></div>
      <div><span class="text-foreground/80">First → latest</span><strong class={['ml-2 font-mono text-sm font-semibold tabular-nums', change !== null && change < 0 ? 'text-warning' : 'text-success']}>{change === null ? '—' : `${change > 0 ? '+' : ''}${change.toFixed(1)}%`}</strong></div>
      <div><span class="text-muted-foreground">Samples</span><strong class="ml-2 font-mono text-sm tabular-nums text-foreground">{n}</strong></div>
    </div>
    <div class="overflow-x-auto rounded-lg border border-border bg-background/50 p-2 sm:p-3">
      <svg viewBox={`0 0 ${W} ${H}`} class="h-auto min-w-[520px] w-full" role="group" aria-label="Compute throughput history. Focus or hover a data point for run details.">
        @for (const tick of ticks; key tick) {
          <>
            <line x1={LEFT} y1={y(tick)} x2={W - RIGHT} y2={y(tick)} class="stroke-border" stroke-width="0.8" stroke-dasharray="3 4" />
            <text x={LEFT - 9} y={y(tick) + 4} text-anchor="end" class="fill-muted-foreground" font-size="11">{formatRate(tick)}</text>
          </>
        }
        <line x1={LEFT} y1={TOP + plotHeight} x2={W - RIGHT} y2={TOP + plotHeight} class="stroke-border" stroke-width="1.2" />
        <line x1={LEFT} y1={TOP} x2={LEFT} y2={TOP + plotHeight} class="stroke-border" stroke-width="1.2" />
        <path d={path} fill="none" class="stroke-chart-2" stroke-width="3" stroke-linejoin="round" stroke-linecap="round" />
        @for (const p of points; key p.id) {
          <g class="group/point" tabindex="0" role="img" style="isolation: isolate" aria-label={`Run ${p.id}, ${formatRate(p.itps)} iterations per second, ${formatRate(p.iterations)} iterations, ${p.elapsedMs === null ? 'wall time unavailable' : formatDuration(p.elapsedMs)}, ${p.cpuMs === null ? 'CPU time unavailable' : formatDuration(p.cpuMs)}, ${p.peakRssBytes === null ? 'peak memory unavailable' : formatMb(p.peakRssBytes)}, ${formatTime(p.t)}`}>
            <circle cx={x(points.indexOf(p))} cy={y(p.itps)} r="13" fill="transparent" pointer-events="all" />
            <circle cx={x(points.indexOf(p))} cy={y(p.itps)} r="8" class="fill-none stroke-chart-1 stroke-2 opacity-0 group-hover/point:opacity-100 group-focus/point:opacity-100" pointer-events="none" />
            <circle data-chart-marker={p.id} cx={x(points.indexOf(p))} cy={y(p.itps)} r="5" class="fill-chart-1 stroke-background stroke-2" pointer-events="none" />
            <g data-chart-tooltip={p.id} class="pointer-events-none opacity-0 transition-opacity group-hover/point:opacity-100 group-focus/point:opacity-100">
              <rect x={tooltipLeft(x(points.indexOf(p)))} y={tooltipTop(y(p.itps))} width={tooltipWidth()} height={TOOLTIP_H} rx="8" class="fill-card stroke-border" />
              <text x={tooltipLeft(x(points.indexOf(p))) + 12} y={tooltipTop(y(p.itps)) + 16} class="fill-foreground" font-size="12" font-weight="700">{`Run #${p.id} · ${formatTime(p.t)}`}</text>
              <text x={tooltipLeft(x(points.indexOf(p))) + 12} y={tooltipTop(y(p.itps)) + 35} class="fill-chart-2" font-size="12">{`${formatRate(p.itps)} it/s · ${formatRate(p.iterations)} iterations`}</text>
              <text x={tooltipLeft(x(points.indexOf(p))) + 12} y={tooltipTop(y(p.itps)) + 54} class="fill-muted-foreground" font-size="11">{`Wall ${p.elapsedMs === null ? 'n/a' : formatDuration(p.elapsedMs)} · CPU ${p.cpuMs === null ? 'n/a' : formatDuration(p.cpuMs)}`}</text>
              <text x={tooltipLeft(x(points.indexOf(p))) + 12} y={tooltipTop(y(p.itps)) + 73} class="fill-muted-foreground" font-size="11">{`Peak RSS ${p.peakRssBytes === null ? 'n/a' : formatMb(p.peakRssBytes)}`}</text>
            </g>
          </g>
        }
        <text x={LEFT + plotWidth / 2} y={H - 6} text-anchor="middle" class="fill-muted-foreground" font-size="11">Completed compute runs · oldest to newest</text>
        <text x="16" y={TOP + plotHeight / 2} transform={`rotate(-90 16 ${TOP + plotHeight / 2})`} text-anchor="middle" class="fill-muted-foreground" font-size="11">Iterations per second</text>
      </svg>
    </div>
    <figcaption class="text-xs leading-relaxed text-muted-foreground">Higher is faster. The y-axis uses a data-fitted scale; focus or hover any point for throughput, workload size, elapsed time, and peak RSS.</figcaption>
  </figure>
}
