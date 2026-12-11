package main

import (
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func TestOrderRotation(t *testing.T) {
	want := [3][3]Language{{Oxl, Rust, Go}, {Rust, Go, Oxl}, {Go, Oxl, Rust}}
	for round := range 30 {
		if got := orderForRound(round); got != want[round%3] {
			t.Fatalf("round %d order=%v want=%v", round, got, want[round%3])
		}
	}
}
func TestPlanOrderCompletesAllAttempts(t *testing.T) {
	attempts := planOrder(cases, 10)
	if len(attempts) != 150 {
		t.Fatalf("attempts=%d want=150", len(attempts))
	}
	for _, c := range cases {
		for round := 1; round <= 10; round++ {
			got := []Language{}
			for _, a := range attempts {
				if a.CaseID == c.ID && a.Repetition == round {
					got = append(got, a.Language)
				}
			}
			order := orderForRound(round - 1)
			if len(got) != 3 || got[0] != order[0] || got[1] != order[1] || got[2] != order[2] {
				t.Fatalf("%s round %d order=%v", c.ID, round, got)
			}
		}
	}
}
func TestCgroupMetricsParse(t *testing.T) {
	metrics, err := parseKV("usage_usec 900\nuser_usec 500\nsystem_usec 400\nnr_periods 1\n")
	if err != nil || metrics["usage_usec"] != 900 || metrics["user_usec"] != 500 {
		t.Fatalf("metrics=%v err=%v", metrics, err)
	}
}
func TestReadCgroupSample(t *testing.T) {
	root := t.TempDir()
	if err := os.WriteFile(filepath.Join(root, "cpu.stat"), []byte("usage_usec 10\nuser_usec 5\nsystem_usec 5\n"), 0600); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(root, "memory.peak"), []byte("4096\n"), 0600); err != nil {
		t.Fatal(err)
	}
	sample, resetOK, err := readCgroup(root, false)
	if err != nil || !resetOK || sample.cpu != 10 || sample.memory != 4096 {
		t.Fatalf("sample=%+v resetOK=%v err=%v", sample, resetOK, err)
	}
}
func TestEnvFileKeys(t *testing.T) {
	dir := t.TempDir()
	if got := envFile(dir, "cgroup-roots.env"); got != nil {
		t.Fatalf("missing file returned %v", got)
	}
	content := "COMPARISON_CGROUP_ROOT_OXL=/c/oxl\nCOMPARISON_CGROUP_ROOT_GO=/c/go\nCOMPARISON_CODE_REVISION=abc123\nIGNORED=1\nbroken-line\n\n"
	if err := os.WriteFile(filepath.Join(dir, "cgroup-roots.env"), []byte(content), 0600); err != nil {
		t.Fatal(err)
	}
	got := envFile(dir, "cgroup-roots.env")
	if got["COMPARISON_CGROUP_ROOT_OXL"] != "/c/oxl" || got["COMPARISON_CGROUP_ROOT_GO"] != "/c/go" {
		t.Fatalf("roots=%v", got)
	}
	if got["COMPARISON_CODE_REVISION"] != "abc123" {
		t.Fatalf("revision=%q", got["COMPARISON_CODE_REVISION"])
	}
	if _, ok := got["COMPARISON_CGROUP_ROOT_RUST"]; ok {
		t.Fatal("unexpected rust root")
	}
}
func TestQueuedManifestMarshalsEmptyArrays(t *testing.T) {
	b, err := json.Marshal(newQueuedManifest("test-id", nil))
	if err != nil {
		t.Fatal(err)
	}
	for _, want := range []string{`"attempts":[]`, `"execution_order":[`, `"cases":[{`} {
		if !strings.Contains(string(b), want) {
			t.Fatalf("queued manifest JSON missing %s:\n%s", want, b)
		}
	}
}
func TestReportRendersParityAndFailures(t *testing.T) {
	m := &Manifest{ID: "abc", Status: "completed", RequestedRepetitions: 2, TotalAttempts: 6, CompletedAttempts: 6, CodeRevision: "0123456789abcdef", CgroupScope: map[Language]string{Oxl: "container", Rust: "container", Go: "machine"}}
	finished := time.Now().UTC()
	for _, l := range languages {
		m.Attempts = append(m.Attempts, Attempt{RunID: "r" + string(l), CaseID: "integer-chain", Language: l, Repetition: 1, State: "completed", Checksum: "1111", Resource: Resource{ChildElapsedNS: new(uint64(1000)), ServiceCPUUsec: new(uint64(100)), ChildPeakRSSBytes: new(uint64(2048))}, FinishedAt: finished})
	}
	for _, l := range languages {
		sum := "2222"
		if l == Go {
			sum = "3333"
		}
		m.Attempts = append(m.Attempts, Attempt{RunID: "j" + string(l), CaseID: "json-roundtrip", Language: l, Repetition: 1, State: "completed", Checksum: sum, Resource: Resource{ChildElapsedNS: new(uint64(500))}, FinishedAt: finished})
	}
	m.Attempts = append(m.Attempts, Attempt{CaseID: "integer-chain", Language: Go, Repetition: 2, State: "infrastructure_failed", Error: "workload exceeded 120 seconds", FinishedAt: finished})
	out, err := renderReport(m)
	if err != nil {
		t.Fatal(err)
	}
	for _, want := range []string{"# Comparison `abc`", "checksum match", "checksum **mismatch**", "1/2", "workload exceeded 120 seconds", "oxl=container", "2 requested (0 warmup discarded)"} {
		if !strings.Contains(out, want) {
			t.Fatalf("report missing %q:\n%s", want, out)
		}
	}
}
func TestCgroupSampleDelta(t *testing.T) {
	cpu, memory, err := subtractSample(cgroupSample{cpu: 120, memory: 400}, cgroupSample{cpu: 180, memory: 900})
	if err != nil || cpu != 60 || memory != 900 {
		t.Fatalf("delta=(%d,%d), %v", cpu, memory, err)
	}
	if _, _, err := subtractSample(cgroupSample{cpu: 2}, cgroupSample{cpu: 1}); err == nil {
		t.Fatal("backwards CPU accepted")
	}
}
func TestMedianAndSpread(t *testing.T) {
	values := []uint64{9, 1, 4, 3}
	if got := median(values); got != 3 {
		t.Fatalf("median=%d", got)
	}
	min, max := spread(values)
	if min != 1 || max != 9 {
		t.Fatalf("spread=%d..%d", min, max)
	}
}
func trioManifest(checksums map[Language]string) *Manifest {
	m := &Manifest{Attempts: []Attempt{}}
	for _, l := range languages {
		m.Attempts = append(m.Attempts, Attempt{RunID: string(l), CaseID: "integer-chain", Language: l, Repetition: 1, Seed: 42, Size: 1000, State: "completed", Checksum: checksums[l]})
	}
	return m
}
func TestCompareTrioAgreement(t *testing.T) {
	same := map[Language]string{Oxl: "c1", Rust: "c1", Go: "c1"}
	m := trioManifest(same)
	for i := range m.Attempts {
		compareTrio(m, &m.Attempts[i])
	}
	for _, a := range m.Attempts {
		if a.State != "completed" || a.ExpectedChecksum != "c1" {
			t.Fatalf("agreeing trio row %s state=%s expected=%q", a.Language, a.State, a.ExpectedChecksum)
		}
	}
}
func TestCompareTrioMajorityMismatch(t *testing.T) {
	m := trioManifest(map[Language]string{Oxl: "c1", Rust: "c1", Go: "cX"})
	for i := range m.Attempts {
		compareTrio(m, &m.Attempts[i])
	}
	for _, a := range m.Attempts {
		if a.Language == Go {
			if a.State != "checksum_mismatch" || a.ExpectedChecksum != "c1" || a.Checksum != "cX" {
				t.Fatalf("odd row state=%s expected=%q actual=%q", a.State, a.ExpectedChecksum, a.Checksum)
			}
		} else if a.State != "completed" || a.ExpectedChecksum != "c1" {
			t.Fatalf("majority row %s state=%s expected=%q", a.Language, a.State, a.ExpectedChecksum)
		}
	}
}
func TestCompareTrioAllDistinct(t *testing.T) {
	m := trioManifest(map[Language]string{Oxl: "c1", Rust: "c2", Go: "c3"})
	for i := range m.Attempts {
		compareTrio(m, &m.Attempts[i])
	}
	for _, a := range m.Attempts {
		if a.State != "checksum_mismatch" || a.ExpectedChecksum != "c1" {
			t.Fatalf("row %s state=%s expected=%q", a.Language, a.State, a.ExpectedChecksum)
		}
	}
}
func TestCompareTrioWaitsForAllTerminal(t *testing.T) {
	m := trioManifest(map[Language]string{Oxl: "c1", Rust: "c1", Go: "c1"})
	m.Attempts[2].State = "queued"
	compareTrio(m, &m.Attempts[0])
	if m.Attempts[0].ExpectedChecksum != "" {
		t.Fatal("incomplete trio compared")
	}
}
func TestFinalizeAttemptQueued(t *testing.T) {
	m := &Manifest{}
	a := &Attempt{State: "queued"}
	finalizeAttempt(m, a)
	if a.State != "infrastructure_failed" || a.Error == "" || a.FinishedAt.IsZero() || m.CompletedAttempts != 1 {
		t.Fatalf("queued finalization state=%s error=%q finished=%v count=%d", a.State, a.Error, a.FinishedAt, m.CompletedAttempts)
	}
}
