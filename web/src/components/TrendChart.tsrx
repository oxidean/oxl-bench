import type { TrendPoint } from '../lib/stats';
import { formatRate } from '../lib/format';

const W = 560;
const H = 150;
const PAD = 8;

/** SVG line chart: throughput across completed compute runs (oldest → newest). */
export function TrendChart(props: { points: TrendPoint[] }) @{
  const points = props.points;
  const n = points.length;
  if (n === 0) {
    return (
      <div class="flex h-[150px] items-center justify-center rounded-lg border border-border bg-muted/30 text-sm text-muted-foreground">
        Queue compute runs to see the throughput trend.
      </div>
    );
  }
  const max = Math.max(...points.map((p) => p.itps));
  const min = Math.min(...points.map((p) => p.itps));
  const span = max - min || 1;
  const x = (i: number) => PAD + (i * (W - PAD * 2)) / Math.max(n - 1, 1);
  const y = (v: number) => H - PAD - ((v - min) * (H - PAD * 2)) / span;
  const path = points.map((p, i) => `${i === 0 ? 'M' : 'L'}${x(i).toFixed(1)},${y(p.itps).toFixed(1)}`).join(' ');
  const last = points[n - 1];
  return (
    <figure class="m-0">
      <svg viewBox={`0 0 ${W} ${H}`} class="h-[150px] w-full" role="img" aria-label="Throughput trend across completed compute runs">
        <line x1={PAD} y1={H - PAD} x2={W - PAD} y2={H - PAD} class="stroke-border" stroke-width="1" />
        <path d={path} fill="none" class="stroke-chart-2" stroke-width="2.5" stroke-linejoin="round" stroke-linecap="round" />
        @for (const p of points; key p.id) {
          <circle cx={x(points.indexOf(p))} cy={y(p.itps)} r="3" class="fill-chart-1">
            <title>{`#${p.id as string} · ${formatRate(p.itps)} it/s`}</title>
          </circle>
        }
        <text x={PAD} y={PAD + 8} class="fill-muted-foreground" font-size="10">{`${formatRate(max)} it/s peak`}</text>
        <text x={W - PAD} y={PAD + 8} text-anchor="end" class="fill-chart-1" font-size="10">{`latest ${formatRate(last.itps)} it/s`}</text>
      </svg>
      <figcaption class="mt-1 text-right text-[11px] text-muted-foreground">{`${n} completed compute runs`}</figcaption>
    </figure>
  );
}
