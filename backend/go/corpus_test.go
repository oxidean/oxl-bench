package main

// corpus test: the parity workloads must reproduce every checksum in
// ../corpus.json — the shared behavior corpus consumed by the Rust unit
// tests and cross-checked against all three built binaries by
// scripts/corpus.sh verify.
import (
	"encoding/json"
	"os"
	"testing"
)

type corpusFile struct {
	Workloads []struct {
		CaseID   string `json:"case_id"`
		Seed     uint64 `json:"seed"`
		Size     uint64 `json:"size"`
		Checksum string `json:"checksum"`
	} `json:"workloads"`
	InvalidRequests []struct {
		CaseID string `json:"case_id"`
		Seed   uint64 `json:"seed"`
		Size   uint64 `json:"size"`
		Reason string `json:"reason"`
	} `json:"invalid_requests"`
}

func loadCorpus(t *testing.T) corpusFile {
	t.Helper()
	b, err := os.ReadFile("../corpus.json")
	if err != nil {
		t.Fatalf("read corpus: %v", err)
	}
	var c corpusFile
	if err := json.Unmarshal(b, &c); err != nil {
		t.Fatalf("parse corpus: %v", err)
	}
	if len(c.Workloads) == 0 || len(c.InvalidRequests) == 0 {
		t.Fatal("corpus has no vectors")
	}
	return c
}

func TestCorpusWorkloads(t *testing.T) {
	for _, v := range loadCorpus(t).Workloads {
		got, err := workload(v.CaseID, v.Seed, v.Size)
		if err != nil {
			t.Fatalf("%s seed %d size %d: %v", v.CaseID, v.Seed, v.Size, err)
		}
		if got != v.Checksum {
			t.Fatalf("%s seed %d size %d: got %s want %s", v.CaseID, v.Seed, v.Size, got, v.Checksum)
		}
	}
}

func TestCorpusInvalidRequests(t *testing.T) {
	for _, v := range loadCorpus(t).InvalidRequests {
		if err := validateCase(v.CaseID, v.Size); err == nil {
			t.Fatalf("%s size %d (%s): expected rejection", v.CaseID, v.Size, v.Reason)
		}
	}
}
