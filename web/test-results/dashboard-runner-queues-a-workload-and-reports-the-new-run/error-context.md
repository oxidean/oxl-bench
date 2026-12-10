# Instructions

- Following Playwright test failed.
- Explain why, be concise, respect Playwright best practices.
- Provide a snippet of code with the fix, if possible.

# Test info

- Name: dashboard.spec.ts >> runner queues a workload and reports the new run
- Location: tests/e2e/dashboard.spec.ts:57:1

# Error details

```
Error: expect(locator).toBeVisible() failed

Locator: getByText('Publishing', { exact: true })
Expected: visible
Error: strict mode violation: getByText('Publishing', { exact: true }) resolved to 2 elements:
    1) <span class="inline-flex items-center gap-1.5 rounded-full border px-2 py-0.5 text-[11px] font-medium whitespace-nowrap border-sky-500/40 bg-sky-500/10 text-sky-300">…</span> aka getByRole('table').getByText('Publishing')
    2) <span class="inline-flex items-center gap-1.5 rounded-full border px-2 py-0.5 text-[11px] font-medium whitespace-nowrap border-sky-500/40 bg-sky-500/10 text-sky-300">…</span> aka getByText('Publishing').nth(1)

Call log:
  - Expect "toBeVisible" getByText('Publishing', { exact: true }) with timeout 5000ms
  - waiting for getByText('Publishing', { exact: true })

```

# Page snapshot

```yaml
- generic [ref=e2]:
  - link "Skip to dashboard" [ref=e3] [cursor=pointer]:
    - /url: "#main-content"
  - generic [ref=e4]:
    - banner [ref=e5]:
      - link "bench / oxl runtime observatory" [ref=e6] [cursor=pointer]:
        - /url: "#main-content"
        - generic [ref=e11]:
          - generic [ref=e12]: bench / oxl
          - generic [ref=e13]: runtime observatory
      - generic [ref=e14]:
        - generic [ref=e15]: local cluster
        - generic [ref=e17]: us-east-1 · native
    - main [ref=e18]:
      - generic [ref=e19]:
        - generic [ref=e20]:
          - generic [ref=e21]: Performance lab
          - heading "Benchmark console" [level=1] [ref=e24]
          - paragraph [ref=e25]: Run isolated Oxl workloads. Compare throughput, memory use, and queue handoff.
        - generic [ref=e26]:
          - status [ref=e28]: Updated 02:41:24 PM
          - button "Refresh dashboard" [ref=e29] [cursor=pointer]:
            - generic [ref=e33]: Refresh
      - generic [ref=e34]:
        - generic [ref=e35]:
          - tablist "Dashboard views" [ref=e36]:
            - tab "Overview" [ref=e37] [cursor=pointer]
            - tab "Run history" [selected] [ref=e41] [cursor=pointer]
            - tab "Insights" [ref=e45] [cursor=pointer]
          - tabpanel "Run history" [ref=e49]:
            - generic [ref=e50]:
              - generic [ref=e51]:
                - generic [ref=e52]:
                  - generic [ref=e53]:
                    - heading "Run History" [level=2] [ref=e54]
                    - paragraph [ref=e59]: Latest 2 runs · persisted in DynamoDB · click a row for detail
                  - generic [ref=e60]:
                    - button "Refresh benchmark history" [ref=e61] [cursor=pointer]: Refresh
                    - button "Reset benchmark history" [ref=e62] [cursor=pointer]: Reset
                - table "Benchmark runs with status, iteration count and measured results" [ref=e64]:
                  - caption [ref=e65]: Benchmark runs with status, iteration count and measured results
                  - rowgroup [ref=e66]:
                    - row [ref=e67]:
                      - columnheader "Run" [ref=e68]
                      - columnheader "Profile" [ref=e69]
                      - columnheader "Status" [ref=e70]
                      - columnheader "Iterations" [ref=e71]
                      - columnheader "Duration" [ref=e72]
                      - columnheader "CPU" [ref=e73]
                      - columnheader "Peak RSS" [ref=e74]
                  - rowgroup [ref=e75]:
                    - row [selected] [ref=e76] [cursor=pointer]:
                      - cell "#e2e-created 02:41:24 PM" [ref=e77]:
                        - generic [ref=e78]: "#e2e-created"
                        - generic [ref=e79]: 02:41:24 PM
                      - cell "Memory" [ref=e80]
                      - cell "Publishing" [ref=e81]
                      - cell "12,000,000" [ref=e84]
                      - cell "0 ms" [ref=e85]
                      - cell "0 ms" [ref=e86]
                      - cell "0.0 MB" [ref=e87]
                    - row [ref=e88] [cursor=pointer]:
                      - cell "#e2e-1001 09:00:00 AM" [ref=e89]:
                        - generic [ref=e90]: "#e2e-1001"
                        - generic [ref=e91]: 09:00:00 AM
                      - cell "Compute" [ref=e92]
                      - cell "Complete" [ref=e93]
                      - cell "1,000,000" [ref=e96]
                      - cell "40 ms" [ref=e97]
                      - cell "30 ms" [ref=e98]
                      - cell "1.4 MB" [ref=e99]
              - generic [ref=e100]:
                - generic [ref=e102]:
                  - generic [ref=e103]:
                    - generic [ref=e104]: "Run #e2e-created"
                    - generic [ref=e109]: 02:41:24 PM · Memory · 12,000,000 iterations
                  - generic [ref=e110]: Publishing
                - generic [ref=e112]:
                  - generic [ref=e113]:
                    - heading "Run pipeline" [level=3] [ref=e114]
                    - list "Pipeline stages of the selected run" [ref=e115]:
                      - listitem [ref=e116]:
                        - generic [ref=e117]: Accepted
                        - generic [ref=e122]: API · DynamoDB insert
                        - generic [ref=e123]: Instant
                      - listitem [ref=e124]:
                        - generic [ref=e125]: Publish
                        - generic [ref=e128]: worker → Floci SNS
                        - generic [ref=e129]: In progress
                      - listitem [ref=e130]:
                        - generic [ref=e131]: Dispatch
                        - generic [ref=e136]: SNS → SQS → worker
                        - generic [ref=e137]: Waiting
                      - listitem [ref=e138]:
                        - generic [ref=e139]: Benchmark
                        - generic [ref=e143]: isolated Oxl process
                        - generic [ref=e144]: Waiting
                      - listitem [ref=e145]:
                        - generic [ref=e146]: Persist
                        - generic [ref=e150]: result → DynamoDB
                        - generic [ref=e151]: Waiting
                  - generic [ref=e152]:
                    - heading "Process measurements" [level=3] [ref=e153]
                    - generic [ref=e154]:
                      - generic [ref=e155]:
                        - term [ref=e156]: Wall time
                        - definition [ref=e157]: 0 ms
                      - generic [ref=e158]:
                        - term [ref=e159]: CPU time
                        - definition [ref=e160]: 0 ms
                      - generic [ref=e161]:
                        - term [ref=e162]: Peak memory
                        - definition [ref=e163]: 0.0 MB
                      - generic [ref=e164]:
                        - term [ref=e165]: Throughput
                        - definition [ref=e166]: —
                      - generic [ref=e167]:
                        - term [ref=e168]: Exit code
                        - definition [ref=e169]: —
                      - generic [ref=e170]:
                        - term [ref=e171]: Checksum
                        - definition [ref=e172]: —
                  - paragraph [ref=e173]: Stage durations use worker status timestamps. Dispatch includes SNS → SQS delivery and worker receive time; reconciliation may add approximately 10 seconds.
        - complementary "Benchmark controls" [ref=e174]:
          - generic [ref=e175]:
            - generic [ref=e176]:
              - generic [ref=e177]:
                - heading "Run a benchmark" [level=2] [ref=e178]
                - paragraph [ref=e181]: Choose what to measure.
              - status [ref=e182]: 1 active
            - group "Workload preset" [ref=e183]:
              - generic [ref=e185] [cursor=pointer]:
                - radio "Compute loop Compute CPU throughput 1,000,000iters" [ref=e186]
                - generic [ref=e187]:
                  - generic [ref=e188]:
                    - generic [ref=e189]: Compute loop
                    - generic [ref=e190]: Compute
                  - generic [ref=e191]: CPU throughput
                - generic [ref=e192]: 1,000,000iters
              - generic [ref=e193] [cursor=pointer]:
                - radio "Extended compute Compute Longer CPU sample 5,000,000iters" [ref=e194]
                - generic [ref=e195]:
                  - generic [ref=e196]:
                    - generic [ref=e197]: Extended compute
                    - generic [ref=e198]: Compute
                  - generic [ref=e199]: Longer CPU sample
                - generic [ref=e200]: 5,000,000iters
              - generic [ref=e201] [cursor=pointer]:
                - radio "Memory pressure Memory Peak process memory 12,000,000iters" [checked] [ref=e202]
                - generic [ref=e203]:
                  - generic [ref=e204]:
                    - generic [ref=e205]: Memory pressure
                    - generic [ref=e206]: Memory
                  - generic [ref=e207]: Peak process memory
                - generic [ref=e208]: 12,000,000iters
              - generic [ref=e210] [cursor=pointer]:
                - radio "Custom compute 1k–20M Set an exact iteration count." [ref=e211]
                - generic [ref=e212]:
                  - generic [ref=e213]:
                    - generic [ref=e214]: Custom compute
                    - generic [ref=e215]: 1k–20M
                  - generic [ref=e216]: Set an exact iteration count.
            - generic [ref=e217]:
              - button "Start benchmark" [ref=e218] [cursor=pointer]
              - paragraph [ref=e219]: A fresh Oxl process runs each workload. Queue and API time are measured separately.
          - paragraph [ref=e220]: Each run starts a fresh Oxl process. API, queue, and build time are shown separately from process measurements.
```

# Test source

```ts
  1  | import { expect, test } from '@playwright/test';
  2  | 
  3  | const BASELINE_RUNS = [
  4  |   {
  5  |     id: 'e2e-1001', created_at: 1_800_000_000_000, status: 'completed', profile: 'compute', iterations: 1_000_000,
  6  |     result: { elapsed_ms: 40, cpu_ms: 30, peak_rss_bytes: 1_500_000, iterations_per_second: 25_000_000, exit_code: 0, checksum: '173917679' },
  7  |     pipeline: { created_at: 1_800_000_000_000, dispatched_at: 1_800_000_000_010, started_at: 1_800_000_000_020, finished_at: 1_800_000_000_060 },
  8  |   },
  9  | ];
  10 | 
  11 | test.beforeEach(async ({ page }) => {
  12 |   const runs = structuredClone(BASELINE_RUNS);
  13 |   await page.route('**/api/runs', async (route) => {
  14 |     if (route.request().method() === 'GET') {
  15 |       await route.fulfill({ json: { runs } });
  16 |       return;
  17 |     }
  18 |     if (route.request().method() === 'POST') {
  19 |       const body = route.request().postDataJSON();
  20 |       const created_at = Date.now();
  21 |       const run = {
  22 |         id: 'e2e-created', created_at, status: 'publish_pending', profile: body.profile, iterations: body.iterations, result: {},
  23 |         pipeline: { created_at, dispatched_at: 0, started_at: 0, finished_at: 0 },
  24 |       };
  25 |       runs.unshift(run);
  26 |       await route.fulfill({ status: 202, json: run });
  27 |       return;
  28 |     }
  29 |     if (route.request().method() === 'DELETE') {
  30 |       runs.splice(0);
  31 |       await route.fulfill({ json: { status: 'ok' } });
  32 |       return;
  33 |     }
  34 |     await route.continue();
  35 |   });
  36 |   await page.goto('/');
  37 |   await expect(page.getByRole('heading', { name: 'Benchmark console' })).toBeVisible();
  38 | });
  39 | 
  40 | 
  41 | test('overview snapshot keeps the key results above the fold', async ({ page }) => {
  42 |   await expect(page.getByRole('heading', { name: 'Completed' })).toBeVisible();
  43 |   await expect(page.getByRole('heading', { name: 'Queue handoff' })).toBeVisible();
  44 |   await expect(page.getByRole('heading', { name: 'Latest completed run' })).toBeVisible();
  45 |   await expect(page.getByRole('heading', { name: 'Run a benchmark' })).toBeVisible();
  46 |   await expect(page).toHaveScreenshot('overview.png', { fullPage: true });
  47 | });
  48 | 
  49 | test('run history tab selects rows and displays process detail', async ({ page }) => {
  50 |   await page.getByRole('tab', { name: 'Run history' }).click();
  51 |   await expect(page.getByRole('heading', { name: 'Run History' })).toBeVisible();
  52 |   await page.getByText('#e2e-1001', { exact: true }).click();
  53 |   await expect(page.getByText('Process measurements')).toBeVisible();
  54 |   await expect(page.getByText('25,000,000 it/s')).toBeVisible();
  55 | });
  56 | 
  57 | test('runner queues a workload and reports the new run', async ({ page }) => {
  58 |   await page.getByRole('radio', { name: /Memory pressure/ }).check();
  59 |   await page.getByRole('button', { name: 'Start benchmark' }).click();
  60 |   await expect(page.getByRole('tab', { name: 'Run history' })).toHaveAttribute('aria-selected', 'true');
  61 |   await expect(page.getByText('#e2e-created', { exact: true })).toBeVisible();
> 62 |   await expect(page.getByText('Publishing', { exact: true })).toBeVisible();
     |                                                               ^ Error: expect(locator).toBeVisible() failed
  63 | });
  64 | 
  65 | test('reset confirmation clears run history', async ({ page }) => {
  66 |   page.once('dialog', (dialog) => dialog.accept());
  67 |   await page.getByRole('tab', { name: 'Run history' }).click();
  68 |   await page.getByRole('button', { name: 'Reset benchmark history' }).click();
  69 |   await expect(page.getByText('No benchmark runs yet')).toBeVisible();
  70 | });
  71 | 
```