package main

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
)

func TestWorkloadVectors(t *testing.T) {
	tests := []struct {
		name, caseID string
		seed, size   uint64
		checksum     string
	}{
		{"integer small", "integer-chain", 42, 1, "10481999410520546993"},
		{"allocation", "allocation-scan", 42, 4, "354"},
		{"json", "json-roundtrip", 42, 2, "1490"},
		{"queue chain", "queue-storage-e2e", 42, 1, "10481999410520546993"},
		{"http handler", "http-concurrency", 42, 1000, "31042"},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			got, err := workload(tt.caseID, tt.seed, tt.size)
			if err != nil {
				t.Fatalf("workload: %v", err)
			}
			if got != tt.checksum {
				t.Fatalf("checksum = %s, want %s", got, tt.checksum)
			}
		})
	}
}

func TestValidateCaseRejectsBadInput(t *testing.T) {
	for _, tt := range []struct {
		caseID string
		size   uint64
	}{
		{"other", 1}, {"integer-chain", maxIntegerChain + 1}, {"allocation-scan", maxAllocation + 1}, {"json-roundtrip", maxJSONRecords + 1}, {"http-concurrency", 999}, {"integer-chain", 0},
	} {
		if err := validateCase(tt.caseID, tt.size); err == nil {
			t.Errorf("validateCase(%q, %d) accepted invalid input", tt.caseID, tt.size)
		}
	}
}

func TestHTTPBenchmarkPayload(t *testing.T) {
	handler := http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		var input struct {
			Seed uint64 `json:"seed"`
			Size uint64 `json:"size"`
		}
		if err := json.NewDecoder(r.Body).Decode(&input); err != nil {
			t.Fatal(err)
		}
		if input.Seed != 42 || input.Size != 1000 {
			t.Fatalf("payload: %+v", input)
		}
		_, _ = w.Write([]byte(`{"checksum":"31042"}`))
	})
	request := httptest.NewRequest(http.MethodPost, "/", bytes.NewBufferString(`{"seed":42,"size":1000}`))
	response := httptest.NewRecorder()
	handler.ServeHTTP(response, request)
	if response.Code != http.StatusOK {
		t.Fatalf("status = %d", response.Code)
	}
}
