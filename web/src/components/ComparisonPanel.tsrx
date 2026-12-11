import { useEffect, useState } from 'octane';
import { cancelComparison, getComparison, getLatestComparison, startComparison, type ComparisonAttempt, type ComparisonCaseId, type ComparisonDetail, type ComparisonLanguage } from '../api';

const CASES: { id: ComparisonCaseId; label: string; measure: string }[] = [
  { id: 'integer-chain', label: 'Integer chain', measure: 'child elapsed · ns' },
  { id: 'allocation-scan', label: 'Allocation scan', measure: 'child elapsed · ns' },
  { id: 'json-roundtrip', label: 'JSON round-trip', measure: 'child elapsed · ns' },
  { id: 'http-concurrency', label: 'Concurrent HTTP', measure: 'service CPU · µs' },
  { id: 'queue-storage-e2e', label: 'Queue → storage', measure: 'enqueue to completion · ns' },
];
const LANGUAGES: ComparisonLanguage[] = ['oxl', 'rust', 'go'];
const LANGUAGE_LABEL: Record<ComparisonLanguage, string> = { oxl: 'Oxl', rust: 'Rust', go: 'Go' };

type Metric = 'child_elapsed_ns' | 'service_cpu_usec' | 'queue_latency_ns';

function median(values: number[]): number | null {
  if (values.length === 0) return null;
  values.sort((a, b) => a - b);
  const middle = Math.floor(values.length / 2);
  return values.length % 2 ? values[middle] : (values[middle - 1] + values[middle]) / 2;
}

function format(value: number | null, unit: string): string {
  if (value === null || !Number.isFinite(value)) return '—';
  return `${new Intl.NumberFormat('en-US', { maximumFractionDigits: 1 }).format(value)} ${unit}`;
}

function validRows(rows: ComparisonAttempt[]): ComparisonAttempt[] {
  return rows.filter((row) => row.state === 'completed' && row.checksum !== null);
}

function settledAttempts(comparison: ComparisonDetail): ComparisonAttempt[] {
  return comparison.attempts.filter((row) => row.state !== 'queued');
}

function MetricSummary(props: { rows: ComparisonAttempt[]; metric: Metric; unit: string }) @{
  const values = validRows(props.rows).map((row) => row[props.metric]).filter((value): value is number => value !== null);
  const middle = median([...values]);
  return <span class="font-mono text-xs tabular-nums text-foreground">{middle === null ? '—' : `${format(middle, props.unit)} · ${format(Math.min(...values), props.unit)}–${format(Math.max(...values), props.unit)}`}</span>;
}

export function ComparisonTable(props: { comparison: ComparisonDetail }) @{
  const inProgress = props.comparison.status === 'queued' || props.comparison.status === 'running' || props.comparison.status === 'cancelling';
  const phase = props.comparison.current_phase;
  const allChecksumsAgree = CASES.every((benchmarkCase) => {
    const checksums = LANGUAGES.map((language) => new Set(validRows(props.comparison.attempts.filter((attempt) => attempt.case_id === benchmarkCase.id && attempt.language === language)).map((attempt) => attempt.checksum)));
    return checksums.every((set) => set.size === 1) && new Set(checksums.map((set) => [...set][0])).size === 1;
  });

  <div class="space-y-4">
    <p role="status" aria-live="polite" class="rounded-lg border border-border bg-background/70 px-4 py-3 text-sm text-foreground">
      {`Comparison ${props.comparison.status} · ${props.comparison.completed_attempts} of ${props.comparison.total_attempts} attempts · requested ${props.comparison.requested_repetitions} repetitions`}
      {phase && inProgress ? ` · ${phase === 'warmup' ? `warmup round ${props.comparison.current_repetition ?? ''}` : `measurement: ${props.comparison.current_case_id ?? ''} ${LANGUAGE_LABEL[props.comparison.current_language ?? 'oxl']} round ${props.comparison.current_repetition ?? ''}`}` : ''}
      {inProgress && props.comparison.warmup_attempts_completed > 0 ? ` · warmup ${props.comparison.warmup_attempts_completed - props.comparison.warmup_attempts_failed}/${props.comparison.warmup_attempts_completed} ok` : ''}
    </p>
    <div class="rounded-lg border border-border bg-background/50 px-4 py-3 text-sm">
      <span class="font-semibold text-foreground">Rotating order</span>
      <span class="ml-2 text-muted-foreground">Oxl → Rust → Go · Rust → Go → Oxl · Go → Oxl → Rust</span>
    </div>
    <p class={['rounded-lg border px-4 py-3 text-sm font-semibold', allChecksumsAgree ? 'border-success/40 bg-success/10 text-foreground' : inProgress ? 'border-border bg-muted/60 text-foreground' : 'border-warning/40 bg-warning/10 text-foreground']} role="status">
      {allChecksumsAgree ? 'Checksums agree for all cases' : inProgress ? 'Running: parity is judged once every case has 10 successful matching samples per language. Progress updates every 2 seconds.' : 'Comparison incomplete: checksum parity needs 10 successful matching samples per language and case.'}
    </p>
    <div class="space-y-4">
      @for (const benchmarkCase of CASES; key benchmarkCase.id) {
        <section class="overflow-hidden rounded-xl border border-border bg-card" aria-labelledby={`comparison-${benchmarkCase.id}`}>
          <div class="flex flex-wrap items-baseline justify-between gap-2 border-b border-border px-4 py-3">
            <h3 id={`comparison-${benchmarkCase.id}`} class="font-display text-lg font-semibold text-foreground">{benchmarkCase.label as string}</h3>
            <span class="text-xs font-medium text-muted-foreground">{benchmarkCase.measure as string}</span>
          </div>
          <div class="overflow-x-auto">
            <table class="w-full min-w-[680px] text-left text-sm">
              <caption class="sr-only">{`${benchmarkCase.label} resource measurements by backend`}</caption>
              <thead class="bg-muted/40 text-xs uppercase tracking-wide text-muted-foreground">
                <tr><th scope="col" class="px-4 py-3">Backend</th><th scope="col" class="px-4 py-3">Valid / 10</th><th scope="col" class="px-4 py-3">Container CPU · median [min–max]</th><th scope="col" class="px-4 py-3">Child process · median [min–max]</th><th scope="col" class="px-4 py-3">Checksum / failures</th></tr>
              </thead>
              <tbody>
                @for (const language of LANGUAGES; key language) {
                  <ComparisonRow comparison={props.comparison} caseId={benchmarkCase.id} language={language} inProgress={inProgress} />
                }
              </tbody>
            </table>
          </div>
        </section>
      }
    </div>
    <details class="rounded-xl border border-border bg-card p-4">
      <summary class="cursor-pointer font-semibold text-foreground focus-visible:outline-2 focus-visible:outline-ring">{`Attempt details (${settledAttempts(props.comparison).length} of ${props.comparison.attempts.length} settled)`}</summary>
      <ul class="mt-3 space-y-2">
        @for (const attempt of settledAttempts(props.comparison); key attempt.run_id) {
          <li class="grid gap-1 rounded-md border border-border bg-background/50 px-3 py-2 text-xs sm:grid-cols-[1fr_auto]">
            <span class="font-mono text-foreground">{`${attempt.case_id} · ${LANGUAGE_LABEL[attempt.language]} · round ${attempt.repetition} · ${attempt.state}`}</span>
            <span class={attempt.error ? 'text-warning' : 'text-muted-foreground'}>{attempt.error ?? attempt.checksum ?? 'No checksum'}</span>
          </li>
        }
      </ul>
    </details>
  </div>
}

function ComparisonRow(props: { comparison: ComparisonDetail; caseId: ComparisonCaseId; language: ComparisonLanguage; inProgress: boolean }) @{
  const rows = props.comparison.attempts.filter((attempt) => attempt.case_id === props.caseId && attempt.language === props.language);
  const valid = validRows(rows);
  const failed = rows.filter((row) => row.state === 'infrastructure_failed' || row.state === 'checksum_mismatch').length;
  const cancelled = rows.filter((row) => row.state === 'cancelled').length;
  const pending = rows.filter((row) => row.state === 'queued' || row.state === 'running').length;
  const checksums = new Set(valid.map((row) => row.checksum));
  const allValidForCase = validRows(props.comparison.attempts.filter((attempt) => attempt.case_id === props.caseId));
  const expected = new Set(allValidForCase.map((row) => row.expected_checksum ?? row.checksum));
  const parityMismatch = checksums.size > 0 && (expected.size > 1 || allValidForCase.some((row) => row.expected_checksum !== null && row.checksum !== row.expected_checksum));
  const complete = valid.length === 10 && checksums.size === 1 && expected.size === 1 && !parityMismatch;
  const status = complete ? 'Agree' : parityMismatch ? 'Mismatch' : props.inProgress ? 'Pending' : 'Incomplete';
  const statusClass = complete ? 'font-semibold text-success' : parityMismatch ? 'font-semibold text-destructive' : props.inProgress ? 'font-semibold text-muted-foreground' : 'font-semibold text-warning';
  const metric: Metric = props.caseId === 'http-concurrency' ? 'service_cpu_usec' : props.caseId === 'queue-storage-e2e' ? 'queue_latency_ns' : 'child_elapsed_ns';
  const unit = metric === 'service_cpu_usec' ? 'µs' : 'ns';
  <tr class="border-t border-border align-top">
    <th scope="row" class="whitespace-nowrap px-4 py-3 font-semibold text-foreground">{LANGUAGE_LABEL[props.language]}</th>
    <td class="px-4 py-3 font-mono tabular-nums text-foreground">{`${valid.length} / 10`}{failed > 0 ? <span class="ml-1 text-warning">{`(${failed} failed)`}</span> : null}</td>
    <td class="px-4 py-3"><MetricSummary rows={valid} metric="service_cpu_usec" unit="µs" /><span class="mt-1 block text-xs text-muted-foreground">{`Container peak: ${format(median(valid.map((row) => row.service_peak_rss_bytes).filter((value): value is number => value !== null)), 'bytes')}`}</span></td>
    <td class="px-4 py-3"><MetricSummary rows={valid} metric={metric} unit={unit} />{props.caseId !== 'queue-storage-e2e' ? <span class="mt-1 block text-xs text-muted-foreground">{`Child peak RSS: ${format(median(valid.map((row) => row.child_peak_rss_bytes).filter((value): value is number => value !== null)), 'bytes')}`}</span> : null}</td>
    <td class="px-4 py-3 text-xs">
      <span class={statusClass}>{status}</span>
      <span class="mt-1 block text-muted-foreground">{`${pending} pending · ${failed} failed${cancelled > 0 ? ` · ${cancelled} cancelled` : ''}`}</span>
    </td>
  </tr>
}

export function ComparisonPanel() @{
  const [comparison, setComparison] = useState<ComparisonDetail | null>(null);
  const [comparisonId, setComparisonId] = useState('');
  const [loading, setLoading] = useState(false);
  const [canceling, setCanceling] = useState(false);
  const [error, setError] = useState('');
  const active = comparison?.status === 'queued' || comparison?.status === 'running' || comparison?.status === 'cancelling';

  async function refresh(id: string) {
    try {
      const next = await getComparison(id);
      setComparison(next);
      setError('');
    } catch (cause) {
      setError(cause instanceof Error ? cause.message : 'Comparison status could not be loaded.');
    }
  }

  useEffect(() => {
    let mounted = true;
    const adopt = async () => {
      try {
        const latest = await getLatestComparison();
        if (mounted && latest && (latest.status === 'queued' || latest.status === 'running' || latest.status === 'cancelling')) {
          setComparisonId(latest.id);
          setComparison(latest);
        }
      } catch {
        // runner unreachable: keep the empty state
      }
    };
    void adopt();
    return () => { mounted = false; };
  }, []);


  useEffect(() => {
    if (!comparisonId) return;
    let mounted = true;
    const poll = async () => {
      try {
        const next = await getComparison(comparisonId);
        if (mounted) { setComparison(next); setError(''); }
      } catch (cause) {
        if (mounted) setError(cause instanceof Error ? cause.message : 'Comparison status could not be loaded.');
      }
    };
    void poll();
    const timer = window.setInterval(() => void poll(), 2000);
    return () => { mounted = false; window.clearInterval(timer); };
  }, [comparisonId]);

  async function begin() {
    setLoading(true);
    setError('');
    try {
      const started = await startComparison();
      setComparisonId(started.id);
      await refresh(started.id);
    } catch (cause) {
      setError(cause instanceof Error ? cause.message : 'Comparison could not be started.');
    } finally {
      setLoading(false);
    }
  }

  async function cancel() {
    if (!comparison || !active) return;
    setCanceling(true);
    setError('');
    try {
      await cancelComparison(comparison.id);
      await refresh(comparison.id);
    } catch (cause) {
      setError(cause instanceof Error ? cause.message : 'Comparison could not be cancelled.');
    } finally {
      setCanceling(false);
    }
  }

  <div class="space-y-5">
    <section class="rounded-xl border border-border bg-card p-5 shadow-sm sm:p-6">
      <div class="flex flex-wrap items-start justify-between gap-4">
        <div>
          <h2 class="font-display text-xl font-semibold tracking-tight text-foreground">Full-stack comparison</h2>
          <p class="mt-1.5 max-w-3xl text-sm leading-relaxed text-muted-foreground">Run the same CPU, allocation, JSON, concurrent HTTP, and SNS → SQS → DynamoDB cases in isolated Oxl, Rust, and Go containers. Each case runs 10 times in rotated backend order.</p>
        </div>
        <span class="rounded-lg border border-border bg-background/60 px-3 py-2 font-mono text-xs text-foreground">1 vCPU · 2 GiB · 128 PIDs</span>
      </div>
      <div class="mt-5 flex flex-wrap gap-3">
        <button type="button" class="inline-flex min-h-11 items-center justify-center rounded-lg bg-primary px-5 py-2.5 text-sm font-semibold text-primary-foreground hover:bg-primary/90 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-ring disabled:cursor-not-allowed disabled:opacity-50" disabled={loading || active} aria-busy={loading} onClick={() => void begin()}>{loading ? 'Starting comparison…' : 'Run 10-round comparison'}</button>
        <button type="button" class="inline-flex min-h-11 items-center justify-center rounded-lg border border-warning/50 bg-warning/10 px-5 py-2.5 text-sm font-semibold text-foreground hover:bg-warning/20 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-ring disabled:cursor-not-allowed disabled:opacity-50" disabled={!active || canceling} aria-busy={canceling} onClick={() => void cancel()}>{canceling ? 'Cancelling…' : 'Cancel after current run'}</button>
      </div>
      <p class="mt-3 text-xs leading-relaxed text-muted-foreground">Single-backend diagnostics and legacy Oxl runs remain available in the existing runner. Container counters are separate from child-process metrics; emulator and orchestrator usage are excluded.</p>
      {error ? <p role="alert" class="mt-3 rounded-lg border border-destructive/40 bg-destructive/10 px-3 py-2 text-sm text-foreground">{error as string}</p> : null}
    </section>
    {comparison ? <ComparisonTable comparison={comparison} /> : <section class="rounded-xl border border-dashed border-border bg-card/60 px-5 py-10 text-center"><p class="font-semibold text-foreground">No comparison selected</p><p class="mt-2 text-sm text-muted-foreground">Start the full suite to collect matched language and container measurements.</p></section>}
  </div>
}
