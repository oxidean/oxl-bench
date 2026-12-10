import { useState } from 'octane';
import { formatDuration, formatMb, formatRate, formatTime } from '../lib/format';
import type { TrendPoint } from '../lib/stats';

const W = 620;
const H = 236;
const LEFT = 76;
const RIGHT = 24;
const BOTTOM = 40;
const TOP = 26;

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
  const [activeId, setActiveId] = useState('');
  const activeIndex = points.findIndex((point) => point.id === activeId);
  const activePoint = activeIndex < 0 ? null : points[activeIndex];
  const change = first.itps === 0 ? null : ((last.itps - first.itps) / first.itps) * 100;
  <figure class="m-0 space-y-3">
    <div class="flex flex-wrap items-center justify-between gap-x-5 gap-y-2 rounded-lg border border-border bg-muted/20 px-3 py-2 text-xs sm:px-4">
      <div><span class="text-muted-foreground">Latest</span><strong class="ml-2 font-mono text-sm tabular-nums text-foreground">{`${formatRate(last.itps)} it/s`}</strong></div>
      <div><span class="text-muted-foreground">Best</span><strong class="ml-2 font-mono text-sm tabular-nums text-foreground">{`${formatRate(max)} it/s`}</strong></div>
      <div><span class="text-foreground/80">First → latest</span><strong class={['ml-2 font-mono text-sm font-semibold tabular-nums', change !== null && change < 0 ? 'text-warning' : 'text-success']}>{change === null ? '—' : `${change > 0 ? '+' : ''}${change.toFixed(1)}%`}</strong></div>
      <div><span class="text-muted-foreground">Samples</span><strong class="ml-2 font-mono text-sm tabular-nums text-foreground">{n}</strong></div>
    </div>
    <div data-chart-viewport class="relative z-0 overflow-x-auto rounded-lg border border-border bg-background/50 p-2 sm:p-3">
      <div class="relative min-w-[520px]">
      <svg viewBox={`0 0 ${W} ${H}`} class="block h-auto w-full" role="group" aria-label="Compute throughput history. Focus or hover a data point for run details.">
        @for (const tick of ticks; key tick) {
          <>
            <line x1={LEFT} y1={y(tick)} x2={W - RIGHT} y2={y(tick)} class="stroke-border" stroke-width="0.8" stroke-dasharray="3 4" />
            <text x={LEFT - 9} y={y(tick) + 4} text-anchor="end" class="fill-muted-foreground" font-size="11">{formatRate(tick)}</text>
          </>
        }
        <line x1={LEFT} y1={TOP + plotHeight} x2={W - RIGHT} y2={TOP + plotHeight} class="stroke-border" stroke-width="1.2" />
        <line x1={LEFT} y1={TOP} x2={LEFT} y2={TOP + plotHeight} class="stroke-border" stroke-width="1.2" />
        <path d={path} fill="none" class="stroke-chart-2" stroke-width="3" stroke-linejoin="round" stroke-linecap="round" />
        @for (const [index, p] of points.entries(); key p.id) {
          <g class="group/point" tabindex="0" role="img" onPointerEnter={() => setActiveId(p.id)} onPointerLeave={() => setActiveId('')} onFocus={() => setActiveId(p.id)} onBlur={() => setActiveId('')} aria-describedby={activeId === p.id ? `chart-tooltip-${p.id}` : undefined} aria-label={`Run ${p.id}, ${formatRate(p.itps)} iterations per second, ${formatRate(p.iterations)} iterations, ${p.elapsedMs === null ? 'wall time unavailable' : formatDuration(p.elapsedMs)}, ${p.cpuMs === null ? 'CPU time unavailable' : formatDuration(p.cpuMs)}, ${p.peakRssBytes === null ? 'peak memory unavailable' : formatMb(p.peakRssBytes)}, ${formatTime(p.t)}`}>
            <circle cx={x(index)} cy={y(p.itps)} r="13" fill="transparent" pointer-events="all" />
            <circle cx={x(index)} cy={y(p.itps)} r="8" class="fill-none stroke-chart-1 stroke-2 opacity-0 group-hover/point:opacity-100 group-focus/point:opacity-100" pointer-events="none" />
            <circle data-chart-marker={p.id} cx={x(index)} cy={y(p.itps)} r="5" class="fill-chart-1 stroke-background stroke-2" pointer-events="none" />
          </g>
        }
        <text x={LEFT + plotWidth / 2} y={H - 6} text-anchor="middle" class="fill-muted-foreground" font-size="11">Completed compute runs · oldest to newest</text>
        <text x="16" y={TOP + plotHeight / 2} transform={`rotate(-90 16 ${TOP + plotHeight / 2})`} text-anchor="middle" class="fill-muted-foreground" font-size="11">Iterations per second</text>
      </svg>
      @if (activePoint) {
        <div id={`chart-tooltip-${activePoint.id}`} role="tooltip" data-chart-tooltip={activePoint.id} class="pointer-events-none absolute z-20 w-[280px] max-w-[calc(100vw-3rem)] rounded-lg border border-border bg-card px-3 py-2.5 text-xs leading-4 text-foreground shadow-xl" style={`left: ${x(activeIndex) / W * 100}%; top: ${y(activePoint.itps) / H * 100}%; transform: translate(${x(activeIndex) > W / 2 ? '-100%' : '0'}, ${y(activePoint.itps) > H - 120 ? 'calc(-100% - 12px)' : '12px'})`}>
          <p class="break-words font-semibold">{`Run #${activePoint.id}`}</p>
          <p class="mt-1 break-words text-chart-2">{`${formatRate(activePoint.itps)} it/s · ${formatRate(activePoint.iterations)} iterations`}</p>
          <p class="mt-1 break-words text-muted-foreground">{`Wall ${activePoint.elapsedMs === null ? 'n/a' : formatDuration(activePoint.elapsedMs)} · CPU ${activePoint.cpuMs === null ? 'n/a' : formatDuration(activePoint.cpuMs)}`}</p>
          <p class="mt-1 break-words text-muted-foreground">{`Peak RSS ${activePoint.peakRssBytes === null ? 'n/a' : formatMb(activePoint.peakRssBytes)} · ${formatTime(activePoint.t)}`}</p>
        </div>
      }
      </div>
    </div>
    <figcaption class="text-xs leading-relaxed text-muted-foreground">Higher is faster. The y-axis uses a data-fitted scale; focus or hover any point for throughput, workload size, elapsed time, and peak RSS.</figcaption>
  </figure>
}
