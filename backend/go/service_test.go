package main

import (
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

func TestChildMetricParsing(t *testing.T) {
	m := parseMetric("BENCH_METRICS 0.25 0.10 0.05 4096\n")
	if m.elapsedNS != 250_000_000 || m.cpuUsec != 150_000 || m.rssBytes != 4*1024*1024 {
		t.Fatalf("metrics=%+v", m)
	}
}
func TestVersionedHandlerValidation(t *testing.T) {
	h := newServer().routes()
	cases := []struct {
		method, path, body string
		status             int
	}{{"GET", "/api/v1/health", "", 503}, {"POST", "/api/v1/benchmarks", "{", 400}, {"POST", "/api/v1/benchmarks", `{"run_id":"bad","case_id":"integer-chain","seed":42,"size":1}`, 400}, {"POST", "/api/v1/benchmarks", `{"run_id":"123e4567-e89b-42d3-a456-426614174000","case_id":"unknown","seed":42,"size":1}`, 400}, {"POST", "/api/v1/benchmarks", `{"run_id":"123e4567-e89b-42d3-a456-426614174000","case_id":"integer-chain","seed":42,"size":0}`, 400}}
	for _, tc := range cases {
		req := httptest.NewRequest(tc.method, tc.path, strings.NewReader(tc.body))
		rec := httptest.NewRecorder()
		h.ServeHTTP(rec, req)
		if rec.Code != tc.status {
			t.Errorf("%s status=%d want %d", tc.path, rec.Code, tc.status)
		}
	}
	// a live worker heartbeat flips health to 200
	ready := newServer()
	ready.workerStarted.Store(true)
	ready.workerTick.Store(time.Now().UnixMilli())
	req := httptest.NewRequest("GET", "/api/v1/health", strings.NewReader(""))
	rec := httptest.NewRecorder()
	ready.routes().ServeHTTP(rec, req)
	if rec.Code != 200 {
		t.Errorf("ready health status=%d want 200", rec.Code)
	}
}
