export type BenchmarkProfile = 'compute' | 'memory';

export interface BenchmarkResult {
  elapsed_ms?: number;
  cpu_ms?: number;
  peak_rss_bytes?: number;
  iterations_per_second?: number;
  exit_code?: number;
  checksum?: string;
  timing_available?: boolean;
  host?: string;
  oxl_version?: string;
}

export interface PipelineStages {
  created_at: number;
  dispatched_at: number;
  started_at: number;
  finished_at: number;
}

export interface BenchmarkRun {
  id: string;
  created_at: number;
  status: 'publish_pending' | 'queued' | 'running' | 'completed' | 'failed';
  profile: BenchmarkProfile;
  iterations: number;
  result: BenchmarkResult | null;
  pipeline: PipelineStages;
}

async function request<T>(path: string, init?: RequestInit): Promise<T> {
  const response = await fetch(path, {
    ...init,
    headers: { 'content-type': 'application/json', ...init?.headers },
  });
  if (!response.ok) {
    const body = (await response.json().catch(() => null)) as { error?: string } | null;
    throw new Error(body?.error ?? `Request failed (${response.status})`);
  }
  return (await response.json()) as T;
}

export async function listRuns(): Promise<BenchmarkRun[]> {
  const response = await request<{ runs: BenchmarkRun[] | null }>('/api/runs');
  return list(response.runs);
}

export function createRun(profile: BenchmarkProfile, iterations: number): Promise<BenchmarkRun> {
  return request<BenchmarkRun>('/api/runs', {
    method: 'POST',
    body: JSON.stringify({ profile, iterations }),
  });
}

export async function resetRuns(): Promise<void> {
  await request<{ status: string }>('/api/runs', { method: 'DELETE' });
}
export type ComparisonLanguage = 'oxl' | 'rust' | 'go';
export type ComparisonCaseId = 'integer-chain' | 'allocation-scan' | 'json-roundtrip' | 'http-concurrency' | 'queue-storage-e2e';
export type ComparisonState = 'queued' | 'running' | 'cancelling' | 'completed' | 'cancelled' | 'failed';
export type ComparisonPhase = 'warmup' | 'measurement';
export type ComparisonAttemptState = 'queued' | 'running' | 'completed' | 'checksum_mismatch' | 'infrastructure_failed' | 'cancelled';

// list coerces Go nil-slice JSON (`null`) into an empty array; the Go
// backends marshal absent slices as null, which crashes array consumers.
function list<T>(value: T[] | null | undefined): T[] {
  return Array.isArray(value) ? value : [];
}

function normalizeProgress(progress: ComparisonProgress): ComparisonProgress {
  return { ...progress, execution_order: list(progress.execution_order), cases: list(progress.cases), attempts: list(progress.attempts) };
}

function normalizeDetail(detail: ComparisonDetail): ComparisonDetail {
  return { ...normalizeProgress(detail), results: list(detail.results) };
}

export interface ComparisonAttempt {
  run_id: string;
  case_id: ComparisonCaseId;
  language: ComparisonLanguage;
  repetition: number;
  order: number;
  state: ComparisonAttemptState;
  seed: number;
  size: number;
  checksum: string | null;
  expected_checksum: string | null;
  started_at: string | null;
  finished_at: string | null;
  error: string | null;
  service_cpu_usec: number | null;
  service_peak_rss_bytes: number | null;
  service_oom_kill_delta: number | null;
  child_elapsed_ns: number | null;
  child_cpu_usec: number | null;
  child_peak_rss_bytes: number | null;
  queue_latency_ns: number | null;
  completed_requests: number | null;
  failed_requests: number | null;
}

export interface ComparisonCase {
  id: ComparisonCaseId;
  label: string;
  default_size: number;
  max_size: number;
}

export interface ComparisonProgress {
  id: string;
  status: ComparisonState;
  requested_repetitions: number;
  current_phase: ComparisonPhase | null;
  warmup_attempts_completed: number;
  warmup_attempts_failed: number;
  total_attempts: number;
  completed_attempts: number;
  current_case_id: ComparisonCaseId | null;
  current_repetition: number | null;
  current_language: ComparisonLanguage | null;
  execution_order: ComparisonLanguage[];
  cases: ComparisonCase[];
  attempts: ComparisonAttempt[];
  created_at: string;
  finished_at: string | null;
  error: string | null;
}

export interface ComparisonResourceSummary {
  valid_samples: number;
  median_service_cpu_usec: number | null;
  min_service_cpu_usec: number | null;
  max_service_cpu_usec: number | null;
  median_service_peak_rss_bytes: number | null;
  min_service_peak_rss_bytes: number | null;
  max_service_peak_rss_bytes: number | null;
  median_child_elapsed_ns: number | null;
  min_child_elapsed_ns: number | null;
  max_child_elapsed_ns: number | null;
  median_child_cpu_usec: number | null;
  min_child_cpu_usec: number | null;
  max_child_cpu_usec: number | null;
  median_child_peak_rss_bytes: number | null;
  min_child_peak_rss_bytes: number | null;
  max_child_peak_rss_bytes: number | null;
  median_queue_latency_ns: number | null;
  min_queue_latency_ns: number | null;
  max_queue_latency_ns: number | null;
}

export interface ComparisonCaseResult {
  case_id: ComparisonCaseId;
  language: ComparisonLanguage;
  requested_samples: number;
  valid_samples: number;
  failed_samples: number;
  checksum_agrees: boolean;
  incomplete: boolean;
  resources: ComparisonResourceSummary;
  attempts: ComparisonAttempt[];
}

export interface ComparisonDetail extends ComparisonProgress {
  results: ComparisonCaseResult[];
}

export async function startComparison(): Promise<ComparisonProgress> {
  const started = await request<ComparisonProgress>('/api/v1/comparisons', { method: 'POST', body: '{}' });
  return normalizeProgress(started);
}

export function getComparison(id: string): Promise<ComparisonDetail> {
  return request<ComparisonDetail>(`/api/v1/comparisons/${encodeURIComponent(id)}`).then(normalizeDetail);
}

export async function cancelComparison(id: string): Promise<void> {
  await request<{ status: string }>(`/api/v1/comparisons/${encodeURIComponent(id)}/cancel`, { method: 'POST', body: '{}' });
}

export async function getLatestComparison(): Promise<ComparisonDetail | null> {
  try {
    return await request<ComparisonDetail>('/api/v1/comparisons/latest').then(normalizeDetail);
  } catch (cause) {
    if (cause instanceof Error && /not found/i.test(cause.message)) return null;
    throw cause;
  }
}
