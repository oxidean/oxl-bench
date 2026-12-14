package main

import (
	"bufio"
	"context"
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"sort"
	"strings"
	"sync"
	"sync/atomic"
	"time"
)

type Language string

const (
	Oxl  Language = "oxl"
	Rust Language = "rust"
	Go   Language = "go"
)

var languages = []Language{Oxl, Rust, Go}

type Case struct {
	ID          string `json:"id"`
	Label       string `json:"label"`
	DefaultSize uint64 `json:"default_size"`
	MaxSize     uint64 `json:"max_size"`
}

var cases = []Case{{"integer-chain", "Integer chain", 10_000_000, 100_000_000}, {"allocation-scan", "Allocation scan", 67_108_864, 268_435_456}, {"json-roundtrip", "JSON round-trip", 100_000, 1_000_000}, {"http-concurrency", "Concurrent HTTP", 1000, 1000}, {"queue-storage-e2e", "Queue → storage", 10_000_000, 100_000_000}}

type Resource struct {
	ServiceCPUUsec      *uint64 `json:"service_cpu_usec"`
	ServicePeakRSSBytes *uint64 `json:"service_peak_rss_bytes"`
	ServiceOOMKillDelta *uint64 `json:"service_oom_kill_delta,omitempty"`
	ChildElapsedNS      *uint64 `json:"child_elapsed_ns"`
	ChildCPUUsec        *uint64 `json:"child_cpu_usec"`
	ChildPeakRSSBytes   *uint64 `json:"child_peak_rss_bytes"`
	QueueLatencyNS      *uint64 `json:"queue_latency_ns"`
	CompletedRequests   *int    `json:"completed_requests"`
	FailedRequests      *int    `json:"failed_requests"`
}
type Attempt struct {
	RunID            string    `json:"run_id"`
	CaseID           string    `json:"case_id"`
	Language         Language  `json:"language"`
	Repetition       int       `json:"repetition"`
	Order            int       `json:"order"`
	State            string    `json:"state"`
	Seed             uint64    `json:"seed"`
	Size             uint64    `json:"size"`
	Checksum         string    `json:"checksum,omitempty"`
	ExpectedChecksum string    `json:"expected_checksum,omitempty"`
	StartedAt        time.Time `json:"started_at"`
	FinishedAt       time.Time `json:"finished_at"`
	Error            string    `json:"error,omitempty"`
	Resource
}
type Manifest struct {
	ID                      string              `json:"id"`
	Status                  string              `json:"status"`
	RequestedRepetitions    int                 `json:"requested_repetitions"`
	WarmupRepetitions       int                 `json:"warmup_repetitions,omitempty"`
	CurrentPhase            string              `json:"current_phase,omitempty"`
	WarmupAttemptsCompleted int                 `json:"warmup_attempts_completed,omitempty"`
	WarmupAttemptsFailed    int                 `json:"warmup_attempts_failed,omitempty"`
	TotalAttempts           int                 `json:"total_attempts"`
	CompletedAttempts       int                 `json:"completed_attempts"`
	CurrentCaseID           string              `json:"current_case_id,omitempty"`
	CurrentRepetition       int                 `json:"current_repetition,omitempty"`
	CurrentLanguage         Language            `json:"current_language,omitempty"`
	ExecutionOrder          []Language          `json:"execution_order"`
	Cases                   []Case              `json:"cases"`
	Attempts                []Attempt           `json:"attempts"`
	CreatedAt               time.Time           `json:"created_at"`
	FinishedAt              *time.Time          `json:"finished_at,omitempty"`
	Error                   string              `json:"error,omitempty"`
	CodeRevision            string              `json:"code_revision"`
	OS                      string              `json:"os"`
	Architecture            string              `json:"architecture"`
	Hostname                string              `json:"hostname"`
	ConfigHash              string              `json:"config_hash"`
	PodmanVersion           string              `json:"podman_version"`
	PodmanMachine           string              `json:"podman_machine"`
	CPUModel                string              `json:"cpu_model"`
	CPUCount                int                 `json:"cpu_count"`
	MemoryBytes             uint64              `json:"memory_bytes"`
	CgroupScope             map[Language]string `json:"cgroup_scope,omitempty"`
	PeakResetSupported      *bool               `json:"peak_reset_supported,omitempty"`
	Toolchains              map[Language]string `json:"toolchains"`
	ServiceURLs             map[Language]string `json:"-"`
}
type Request struct {
	RunID  string `json:"run_id"`
	CaseID string `json:"case_id"`
	Seed   uint64 `json:"seed"`
	Size   uint64 `json:"size"`
}
type ServiceRecord struct {
	RunID             string `json:"run_id"`
	CaseID            string `json:"case_id"`
	State             string `json:"state"`
	Checksum          string `json:"checksum"`
	Error             string `json:"error"`
	ChildElapsedNS    uint64 `json:"child_elapsed_ns"`
	ChildCPUUsec      uint64 `json:"child_cpu_usec"`
	ChildPeakRSSBytes uint64 `json:"child_peak_rss_bytes"`
}
type cgroupSample struct{ cpu, memory, oomKill uint64 }
type runner struct {
	mu     sync.Mutex
	active *Manifest
	cancel context.CancelFunc
	http   *http.Client
	urls   map[Language]string
	output string
	// cancelRequested is the synchronized "cancel after current run"
	// flag: the active request context is NOT cancelled, the current
	// attempt finishes and no further attempts are dispatched
	cancelRequested atomic.Bool
}

func defaultURLs() map[Language]string {
	return map[Language]string{Oxl: env("COMPARISON_OXL_URL", "http://127.0.0.1:18081"), Rust: env("COMPARISON_RUST_URL", "http://127.0.0.1:18082"), Go: env("COMPARISON_GO_URL", "http://127.0.0.1:18083")}
}
func env(k, d string) string {
	if v := os.Getenv(k); v != "" {
		return v
	}
	return d
}
func newID() (string, error) {
	b := make([]byte, 16)
	if _, err := rand.Read(b); err != nil {
		return "", err
	}
	b[6] = (b[6] & 15) | 64
	b[8] = (b[8] & 63) | 128
	x := hex.EncodeToString(b)
	return x[:8] + "-" + x[8:12] + "-" + x[12:16] + "-" + x[16:20] + "-" + x[20:], nil
}

// envFile parses KEY=VALUE lines from <output>/<name> (written by
// scripts/compare.sh on the host, e.g. cgroup-roots.env).
func envFile(dir, name string) map[string]string {
	b, e := os.ReadFile(filepath.Join(dir, name))
	if e != nil {
		return nil
	}
	out := map[string]string{}
	for _, line := range strings.Split(string(b), "\n") {
		line = strings.TrimSpace(line)
		if line == "" || strings.HasPrefix(line, "#") {
			continue
		}
		if k, v, ok := strings.Cut(line, "="); ok && k != "" && v != "" {
			out[k] = v
		}
	}
	return out
}
func orderForRound(n int) [3]Language {
	all := [3][3]Language{{Oxl, Rust, Go}, {Rust, Go, Oxl}, {Go, Oxl, Rust}}
	return all[n%3]
}
func planOrder(cs []Case, n int) []Attempt {
	out := make([]Attempt, 0, len(cs)*n*3)
	for _, c := range cs {
		for r := 0; r < n; r++ {
			order := orderForRound(r)
			for i, l := range order {
				out = append(out, Attempt{CaseID: c.ID, Language: l, Repetition: r + 1, Order: i + 1, Seed: 42, Size: c.DefaultSize, State: "queued"})
			}
		}
	}
	return out
}
func parseKV(text string) (map[string]uint64, error) {
	values := map[string]uint64{}
	s := bufio.NewScanner(strings.NewReader(text))
	for s.Scan() {
		fields := strings.Fields(s.Text())
		if len(fields) == 2 {
			var n uint64
			if _, e := fmt.Sscan(fields[1], &n); e == nil {
				values[fields[0]] = n
			}
		}
	}
	return values, s.Err()
}
func readCgroup(root string, reset bool) (cgroupSample, bool, error) {
	b, e := os.ReadFile(filepath.Join(root, "cpu.stat"))
	if e != nil {
		return cgroupSample{}, false, e
	}
	cpu, e := parseKV(string(b))
	if e != nil {
		return cgroupSample{}, false, e
	}
	usage, ok := cpu["usage_usec"]
	if !ok {
		return cgroupSample{}, false, errors.New("cpu.stat has no usage_usec")
	}
	// oom_kill comes from memory.events; a missing file (cgroup v1 or
	// unmounted controller) counts as zero rather than a hard error —
	// cpu.stat above is the hard requirement
	oomKill := uint64(0)
	if b, e := os.ReadFile(filepath.Join(root, "memory.events")); e == nil {
		events, e := parseKV(string(b))
		if e == nil {
			oomKill = events["oom_kill"]
		}
	}
	f, e := os.OpenFile(filepath.Join(root, "memory.peak"), os.O_RDWR, 0)
	if e != nil {
		return cgroupSample{}, false, e
	}
	defer f.Close()
	b, e = io.ReadAll(f)
	if e != nil {
		return cgroupSample{}, false, e
	}
	var peak uint64
	if _, e = fmt.Sscan(strings.TrimSpace(string(b)), &peak); e != nil {
		return cgroupSample{}, false, e
	}
	if !reset {
		return cgroupSample{usage, peak, oomKill}, true, nil
	}
	if _, e = f.WriteString("1"); e != nil {
		return cgroupSample{usage, peak, oomKill}, false, nil
	}
	if _, e = f.Seek(0, 0); e != nil {
		return cgroupSample{usage, peak, oomKill}, false, nil
	}
	b, e = io.ReadAll(f)
	if e != nil {
		return cgroupSample{usage, peak, oomKill}, false, nil
	}
	if _, e = fmt.Sscan(strings.TrimSpace(string(b)), &peak); e != nil {
		return cgroupSample{usage, peak, oomKill}, false, nil
	}
	return cgroupSample{usage, peak, oomKill}, true, nil
}

func subtractSample(a, b cgroupSample) (uint64, uint64, error) {
	if b.cpu < a.cpu {
		return 0, 0, errors.New("CPU counter moved backwards")
	}
	return b.cpu - a.cpu, b.memory, nil
}
func median(v []uint64) uint64 {
	if len(v) == 0 {
		return 0
	}
	x := append([]uint64(nil), v...)
	sort.Slice(x, func(i, j int) bool { return x[i] < x[j] })
	m := len(x) / 2
	if len(x)%2 == 1 {
		return x[m]
	}
	return x[m-1]/2 + x[m]/2
}
func spread(v []uint64) (uint64, uint64) {
	if len(v) == 0 {
		return 0, 0
	}
	sort.Slice(v, func(i, j int) bool { return v[i] < v[j] })
	return v[0], v[len(v)-1]
}
func (r *runner) health(ctx context.Context) error {
	for _, l := range languages {
		q, e := http.NewRequestWithContext(ctx, "GET", r.urls[l]+"/api/v1/health", nil)
		if e != nil {
			return e
		}
		p, e := r.http.Do(q)
		if e != nil {
			return e
		}
		p.Body.Close()
		if p.StatusCode != 200 {
			return fmt.Errorf("%s health status %d", l, p.StatusCode)
		}
	}
	return nil
}
func (r *runner) run(ctx context.Context, caseID string, reps int, seed uint64, warmup int) (*Manifest, error) {
	id, err := newID()
	if err != nil {
		return nil, err
	}
	return r.runWith(ctx, &Manifest{ID: id}, caseID, reps, seed, warmup)
}

// runWith executes the suite into the caller-supplied manifest so that the
// serve API mutates the same object it hands out: progress (status, attempts,
// current position) becomes visible to pollers during warmup and rounds.
func (r *runner) runWith(ctx context.Context, m *Manifest, caseID string, reps int, seed uint64, warmup int) (*Manifest, error) {
	if reps < 1 || reps > 10 {
		return nil, errors.New("repetitions must be 1..10")
	}
	if warmup < 0 || warmup > 10 {
		return nil, errors.New("warmup must be 0..10")
	}
	selected := cases
	if caseID != "" {
		selected = nil
		for _, c := range cases {
			if c.ID == caseID {
				selected = append(selected, c)
			}
		}
		if len(selected) == 0 {
			return nil, errors.New("unknown case")
		}
	}
	if err := r.health(ctx); err != nil {
		return nil, fmt.Errorf("health preflight: %w", err)
	}
	sharedRoot := env("COMPARISON_CGROUP_ROOT", "/sys/fs/cgroup")
	fileValues := envFile(r.output, "cgroup-roots.env")
	// The env file is not the process environment; bridge the injected
	// code revision before the manifest captures it.
	if rev := fileValues["COMPARISON_CODE_REVISION"]; rev != "" {
		os.Setenv("COMPARISON_CODE_REVISION", rev)
	}
	roots := make(map[Language]string, len(languages))
	scope := make(map[Language]string, len(languages))
	for _, l := range languages {
		key := "COMPARISON_CGROUP_ROOT_" + strings.ToUpper(string(l))
		root := sharedRoot
		scope[l] = "machine"
		if v := fileValues[key]; v != "" {
			root = v
			scope[l] = "container"
		}
		if v := os.Getenv(key); v != "" {
			root = v
			scope[l] = "container"
		}
		if _, _, err := readCgroup(root, false); err != nil {
			return nil, fmt.Errorf("cgroup v2 counters for %s at %s required before dispatch: %w", l, root, err)
		}
		roots[l] = root
	}
	m.Status = "running"
	m.RequestedRepetitions = reps
	m.WarmupRepetitions = warmup
	m.CgroupScope = scope
	m.TotalAttempts = len(selected) * reps * 3
	m.ExecutionOrder = []Language{Oxl, Rust, Go, Rust, Go, Oxl, Go, Oxl, Rust}
	m.Cases = selected
	m.OS = runtime.GOOS
	m.Architecture = runtime.GOARCH
	m.Hostname = hostname()
	m.CodeRevision = codeRevision()
	m.ConfigHash = configHash()
	m.ServiceURLs = r.urls
	m.Toolchains = map[Language]string{Oxl: "0.36.1", Rust: "0.1.0", Go: "go-1.27.5"}
	if m.CreatedAt.IsZero() {
		m.CreatedAt = time.Now().UTC()
	}
	m.Attempts = planOrder(selected, reps)
	if err := r.persist(m); err != nil {
		return nil, err
	}
	peakReset := true
	m.CurrentPhase = "warmup"
	for w := 0; w < warmup; w++ {
		for _, c := range selected {
			for _, l := range orderForRound(w) {
				if ctx.Err() != nil || r.cancelRequested.Load() {
					break
				}
				m.CurrentCaseID = c.ID
				m.CurrentRepetition = w + 1
				m.CurrentLanguage = l
				wa := &Attempt{CaseID: c.ID, Language: l, Repetition: w + 1, State: "queued"}
				if _, _, e := readCgroup(roots[l], true); e == nil {
					_ = r.runAttempt(ctx, wa)
				}
				m.WarmupAttemptsCompleted++
				if wa.State != "completed" {
					m.WarmupAttemptsFailed++
				}
				if e := r.persist(m); e != nil {
					return m, e
				}
				time.Sleep(500 * time.Millisecond)
			}
		}
	}
	m.CurrentPhase = "measurement"
	for i := range m.Attempts {
		a := &m.Attempts[i]
		if ctx.Err() != nil {
			// SIGTERM shutdown: separate from "cancel after current
			// run", which never aborts in-flight work
			a.State = "infrastructure_failed"
			a.Error = "cancelled"
			finalizeAttempt(m, a)
			continue
		}
		if r.cancelRequested.Load() || m.Status == "cancelling" {
			// cancel requested: dispatch nothing further; undispatched
			// rows are cancelled, not failed
			a.State = "cancelled"
			finalizeAttempt(m, a)
			continue
		}
		m.CurrentCaseID = a.CaseID
		m.CurrentRepetition = a.Repetition
		m.CurrentLanguage = a.Language
		a.Seed = seed
		a.StartedAt = time.Now().UTC()
		before, resetOK, e := readCgroup(roots[a.Language], true)
		if !resetOK {
			peakReset = false
		}
		if e != nil {
			a.State = "infrastructure_failed"
			a.Error = e.Error()
			finalizeAttempt(m, a)
			if e := r.persist(m); e != nil {
				return m, e
			}
			continue
		}
		if e := r.runAttempt(ctx, a); e != nil && a.State == "queued" {
			a.State = "infrastructure_failed"
			a.Error = e.Error()
		}
		after, _, e := readCgroup(roots[a.Language], false)
		if e != nil {
			a.State = "infrastructure_failed"
			a.Error = e.Error()
		} else {
			// memory.events oom_kill is monotonic (reset clears only
			// memory.peak); any delta is a real OOM even if the API
			// stayed reachable
			oom := after.oomKill
			if after.oomKill >= before.oomKill {
				oom = after.oomKill - before.oomKill
			}
			a.ServiceOOMKillDelta = &oom
			if oom > 0 {
				a.State = "infrastructure_failed"
				a.Error = fmt.Sprintf("service OOM kill: cgroup oom_kill +%d", oom)
			} else if cpu, mem, e := subtractSample(before, after); e != nil {
				a.State = "infrastructure_failed"
				a.Error = e.Error()
			} else {
				a.ServiceCPUUsec = &cpu
				a.ServicePeakRSSBytes = &mem
			}
		}
		finalizeAttempt(m, a)
		compareTrio(m, a)
		if e := r.persist(m); e != nil {
			return m, e
		}
		time.Sleep(time.Second)
	}
	m.CurrentPhase = ""
	m.PeakResetSupported = &peakReset
	done := time.Now().UTC()
	m.FinishedAt = &done
	if r.cancelRequested.Load() || m.Status == "cancelling" {
		m.Status = "cancelled"
	} else if m.Status != "cancelled" {
		m.Status = "completed"
	}
	return m, r.persist(m)
}

// finalizeAttempt stamps the terminal fields shared by every exit path:
// timestamps, terminal state, and the finished count. No timeout,
// cgroup, or OOM branch may leave an attempt queued in the manifest.
func finalizeAttempt(m *Manifest, a *Attempt) {
	if a.FinishedAt.IsZero() {
		a.FinishedAt = time.Now().UTC()
	}
	if a.State == "queued" {
		a.State = "infrastructure_failed"
		if a.Error == "" {
			a.Error = "attempt never reached a terminal state"
		}
	}
	m.CompletedAttempts++
}

// compareTrio checks checksum agreement for (case_id, repetition, seed,
// size) once all three language rows are terminal. expected is the
// majority checksum (2 of 3), else the first completed row's; rows that
// disagree become checksum_mismatch and drop out of medians. Benchmark
// workloads are never retried.
func compareTrio(m *Manifest, a *Attempt) {
	var trio []*Attempt
	for i := range m.Attempts {
		b := &m.Attempts[i]
		if b.CaseID == a.CaseID && b.Repetition == a.Repetition && b.Seed == a.Seed && b.Size == a.Size {
			trio = append(trio, b)
		}
	}
	if len(trio) != 3 {
		return
	}
	for _, b := range trio {
		if b.State != "completed" && b.State != "checksum_mismatch" {
			return
		}
	}
	counts := map[string]int{}
	firstCompleted := ""
	for _, b := range trio {
		if b.Checksum != "" {
			counts[b.Checksum]++
			if firstCompleted == "" {
				firstCompleted = b.Checksum
			}
		}
	}
	expected, majority := "", 1
	for _, b := range trio {
		if b.Checksum != "" && counts[b.Checksum] > majority {
			expected, majority = b.Checksum, counts[b.Checksum]
		}
	}
	if expected == "" {
		// no two rows agree: there is no majority, so no row in the
		// trio is a valid median sample; expected records the first
		// completed row's value for the report
		expected = firstCompleted
		for _, b := range trio {
			if b.State == "completed" {
				b.State = "checksum_mismatch"
			}
		}
	}
	for _, b := range trio {
		if b.Checksum != "" && b.Checksum != expected {
			b.State = "checksum_mismatch"
		}
		b.ExpectedChecksum = expected
	}
}
func (r *runner) runAttempt(ctx context.Context, a *Attempt) error {
	base := r.urls[a.Language]
	if a.CaseID == "http-concurrency" {
		return r.runHTTPCase(ctx, a, base)
	}
	if a.CaseID == "queue-storage-e2e" {
		a.Size = cases[0].DefaultSize
	}
	id, e := newID()
	if e != nil {
		return e
	}
	a.RunID = id
	caseID := a.CaseID
	if caseID == "queue-storage-e2e" {
		caseID = "integer-chain"
	}
	body, _ := json.Marshal(Request{id, caseID, a.Seed, a.Size})
	q, e := http.NewRequestWithContext(ctx, "POST", base+"/api/v1/benchmarks", strings.NewReader(string(body)))
	if e != nil {
		return e
	}
	q.Header.Set("Content-Type", "application/json")
	started := time.Now()
	resp, e := r.http.Do(q)
	if e != nil {
		return e
	}
	defer resp.Body.Close()
	if resp.StatusCode != 202 {
		return fmt.Errorf("backend POST %d", resp.StatusCode)
	}
	var record ServiceRecord
	if e = json.NewDecoder(resp.Body).Decode(&record); e != nil {
		return e
	}
	if e = r.poll(ctx, a, base, record.RunID); e != nil {
		return e
	}
	if a.CaseID == "queue-storage-e2e" {
		duration := uint64(time.Since(started))
		a.QueueLatencyNS = &duration
	}
	return nil
}
func (r *runner) runHTTPCase(ctx context.Context, a *Attempt, base string) error {
	const total = 1000
	sem := make(chan struct{}, 32)
	var wg sync.WaitGroup
	var mu sync.Mutex
	done, failed := 0, 0
	checksum := ""
	firstErr := ""
	start := time.Now()
	for range total {
		sem <- struct{}{}
		wg.Add(1)
		go func() {
			defer wg.Done()
			defer func() { <-sem }()
			q, _ := http.NewRequestWithContext(ctx, "POST", base+"/api/v1/benchmarks/internal/http", strings.NewReader(`{"seed":42,"size":1000}`))
			q.Header.Set("Content-Type", "application/json")
			p, e := r.http.Do(q)
			if e != nil {
				mu.Lock()
				failed++
				if firstErr == "" {
					firstErr = e.Error()
				}
				mu.Unlock()
				return
			}
			defer p.Body.Close()
			var result struct {
				Checksum string `json:"checksum"`
			}
			e = json.NewDecoder(p.Body).Decode(&result)
			mu.Lock()
			defer mu.Unlock()
			if e != nil || p.StatusCode != 200 {
				failed++
				if firstErr == "" {
					firstErr = fmt.Sprintf("status %d decode %v", p.StatusCode, e)
				}
				return
			}
			done++
			if checksum == "" {
				checksum = result.Checksum
			} else if result.Checksum != checksum {
				failed++
			}
		}()
	}
	wg.Wait()
	a.CompletedRequests = &done
	a.FailedRequests = &failed
	a.Checksum = checksum
	a.State = "completed"
	if failed > 0 || done != total {
		a.State = "infrastructure_failed"
		a.Error = fmt.Sprintf("HTTP completed %d, failed %d: %s", done, failed, firstErr)
	}
	elapsed := uint64(time.Since(start))
	a.ChildElapsedNS = &elapsed
	return nil
}

const (
	// 30s for the durable row to leave queued, 120s for the child
	// starting once it first reports running, 10s for a terminal
	// record to surface at a deadline. Unstarted queued work is never
	// labeled a workload timeout.
	queueStartTimeout = 30 * time.Second
	pollChildTimeout  = 120 * time.Second
	terminalTimeout   = 10 * time.Second
)

func (r *runner) fetchRecord(ctx context.Context, base, id string) (ServiceRecord, bool) {
	q, e := http.NewRequestWithContext(ctx, "GET", base+"/api/v1/benchmarks/"+id, nil)
	if e != nil {
		return ServiceRecord{}, false
	}
	p, e := r.http.Do(q)
	if e != nil {
		return ServiceRecord{}, false
	}
	defer p.Body.Close()
	var row ServiceRecord
	if e = json.NewDecoder(p.Body).Decode(&row); e != nil {
		return ServiceRecord{}, false
	}
	return row, true
}

// applyTerminal copies a terminal durable row into the attempt,
// propagating the backend error and exit code verbatim.
func applyTerminal(a *Attempt, row *ServiceRecord) {
	if row.State != "completed" {
		a.State = "infrastructure_failed"
		a.Error = row.Error
		if a.Error == "" {
			a.Error = "backend reported " + row.State
		}
		return
	}
	a.State = "completed"
	a.Checksum = row.Checksum
	a.ChildElapsedNS = &row.ChildElapsedNS
	a.ChildCPUUsec = &row.ChildCPUUsec
	a.ChildPeakRSSBytes = &row.ChildPeakRSSBytes
}

// settleAtDeadline fetches the durable row once more at a deadline,
// allowing terminalTimeout for a terminal record to surface. Still
// queued → queue start timeout; still running → child timeout.
func (r *runner) settleAtDeadline(ctx context.Context, a *Attempt, base, id, state string) error {
	until := time.Now().Add(terminalTimeout)
	for {
		if row, ok := r.fetchRecord(ctx, base, id); ok {
			if row.State == "completed" || row.State == "failed" {
				applyTerminal(a, &row)
				return nil
			}
			if row.State == state {
				break
			}
		}
		if time.Now().After(until) {
			break
		}
		select {
		case <-ctx.Done():
			return ctx.Err()
		case <-time.After(250 * time.Millisecond):
		}
	}
	if state == "queued" {
		return errors.New("queue start timeout: attempt never left queued")
	}
	return errors.New("child timeout: attempt never reached a terminal state")
}

func (r *runner) poll(ctx context.Context, a *Attempt, base, id string) error {
	ticker := time.NewTicker(250 * time.Millisecond)
	defer ticker.Stop()
	queueDeadline := time.NewTimer(queueStartTimeout)
	defer queueDeadline.Stop()
	var childDeadline *time.Timer
	defer func() {
		if childDeadline != nil {
			childDeadline.Stop()
		}
	}()
	for {
		if row, ok := r.fetchRecord(ctx, base, id); ok {
			if row.State == "completed" || row.State == "failed" {
				applyTerminal(a, &row)
				return nil
			}
			if row.State == "running" && childDeadline == nil {
				childDeadline = time.NewTimer(pollChildTimeout)
			}
		}
		var childC <-chan time.Time
		if childDeadline != nil {
			childC = childDeadline.C
		}
		select {
		case <-ctx.Done():
			return ctx.Err()
		case <-queueDeadline.C:
			// one more fetch: still queued means the child never started
			if e := r.settleAtDeadline(ctx, a, base, id, "queued"); e != nil {
				return e
			}
		case <-childC:
			if e := r.settleAtDeadline(ctx, a, base, id, "running"); e != nil {
				return e
			}
		case <-ticker.C:
		}
	}
}
func (r *runner) persist(m *Manifest) error {
	dir := filepath.Join(r.output, m.ID)
	if e := os.MkdirAll(dir, 0700); e != nil {
		return e
	}
	data, e := json.MarshalIndent(m, "", "  ")
	if e != nil {
		return e
	}
	if e = os.WriteFile(filepath.Join(dir, "manifest.json"), data, 0600); e != nil {
		return e
	}
	f, e := os.OpenFile(filepath.Join(dir, "attempts.jsonl"), os.O_CREATE|os.O_APPEND|os.O_WRONLY, 0600)
	if e != nil {
		return e
	}
	defer f.Close()
	for _, a := range m.Attempts {
		line, _ := json.Marshal(a)
		if _, e = f.Write(append(line, '\n')); e != nil {
			return e
		}
	}
	return nil
}
func codeRevision() string {
	if v := os.Getenv("COMPARISON_CODE_REVISION"); v != "" {
		return v
	}
	x, _ := exec.Command("git", "rev-parse", "HEAD").Output()
	return strings.TrimSpace(string(x))
}
func configHash() string {
	x := sha256.Sum256([]byte("1cpu:2g:128pids"))
	return hex.EncodeToString(x[:])
}
func hostname() string { x, _ := os.Hostname(); return x }
