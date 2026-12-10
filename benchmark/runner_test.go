package main

import (
	"os"
	"path/filepath"
	"testing"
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
	sample, err := readCgroup(root, false)
	if err != nil || sample.cpu != 10 || sample.memory != 4096 {
		t.Fatalf("sample=%+v err=%v", sample, err)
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
