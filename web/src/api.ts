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

/** Stage timestamps recorded by the backend at each status transition. */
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
  const response = await request<{ runs: BenchmarkRun[] }>('/api/runs');
  return response.runs;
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
