package main

import (
	"context"
	"encoding/json"
	"flag"
	"fmt"
	"io"
	"net/http"
	"os"
	"os/signal"
	"syscall"
	"time"
)

func main() {
	if len(os.Args) < 2 {
		fmt.Fprintln(os.Stderr, "usage: benchmark run|serve|report")
		os.Exit(2)
	}
	switch os.Args[1] {
	case "run":
		runCLI(os.Args[2:])
	case "serve":
		serve()
	case "report":
		reportCLI(os.Args[2:])
	default:
		fmt.Fprintln(os.Stderr, "usage: benchmark run|serve|report")
		os.Exit(2)
	}
}
func runCLI(args []string) {
	flags := flag.NewFlagSet("run", flag.ExitOnError)
	caseID := flags.String("case", "", "single case (optional)")
	repetitions := flags.Int("repetitions", 10, "repetitions per case/language (1..10)")
	warmup := flags.Int("warmup", 0, "discarded warmup rounds per case (0..10)")
	seed := flags.Uint64("seed", 42, "workload seed")
	_ = flags.Parse(args)
	r := &runner{http: &http.Client{Timeout: 10 * time.Second}, urls: defaultURLs(), output: env("COMPARISON_OUTPUT_DIR", ".local/comparisons")}
	ctx, cancel := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer cancel()
	manifest, err := r.run(ctx, *caseID, *repetitions, *seed, *warmup)
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
	fmt.Printf("comparison %s %s (%d attempts)\n", manifest.ID, manifest.Status, len(manifest.Attempts))
}
func serve() {
	r := &runner{http: &http.Client{Timeout: 10 * time.Second}, urls: serviceURLs(), output: env("COMPARISON_OUTPUT_DIR", "/data")}
	mux := http.NewServeMux()
	mux.HandleFunc("POST /api/v1/comparisons", func(w http.ResponseWriter, req *http.Request) {
		r.mu.Lock()
		if r.active != nil && (r.active.Status == "queued" || r.active.Status == "running" || r.active.Status == "cancelling") {
			r.mu.Unlock()
			writeError(w, 409, "comparison already active")
			return
		}
		id, err := newID()
		if err != nil {
			r.mu.Unlock()
			writeError(w, 500, err.Error())
			return
		}
		ctx, cancel := context.WithCancel(context.Background())
		m := newQueuedManifest(id, r.urls)
		r.active, r.cancel = m, cancel
		r.mu.Unlock()
		writeJSON(w, 202, m)
		go func() {
			if _, err := r.runWith(ctx, m, "", 10, 42, 1); err != nil {
				r.mu.Lock()
				defer r.mu.Unlock()
				m.Status = "failed"
				m.Error = err.Error()
			}
		}()
	})
	mux.HandleFunc("GET /api/v1/comparisons", func(w http.ResponseWriter, req *http.Request) {
		r.mu.Lock()
		m := r.active
		r.mu.Unlock()
		if m == nil {
			writeJSON(w, 200, map[string]any{"comparisons": []any{}})
			return
		}
		writeJSON(w, 200, map[string]any{"comparisons": []*Manifest{m}})
	})
	mux.HandleFunc("GET /api/v1/comparisons/latest", func(w http.ResponseWriter, req *http.Request) { getManifest(r, w, "") })
	mux.HandleFunc("GET /api/v1/comparisons/{id}", func(w http.ResponseWriter, req *http.Request) { getManifest(r, w, req.PathValue("id")) })
	mux.HandleFunc("POST /api/v1/comparisons/latest/cancel", func(w http.ResponseWriter, req *http.Request) { cancelManifest(r, w, "") })
	mux.HandleFunc("POST /api/v1/comparisons/{id}/cancel", func(w http.ResponseWriter, req *http.Request) { cancelManifest(r, w, req.PathValue("id")) })
	mux.HandleFunc("GET /api/v1/benchmarks", func(w http.ResponseWriter, req *http.Request) {
		lang := Language(req.URL.Query().Get("language"))
		if !validLanguage(lang) {
			writeError(w, 400, "language must be oxl, rust, or go")
			return
		}
		proxy(w, req, r, lang, "/api/v1/benchmarks")
	})
	mux.HandleFunc("GET /api/v1/benchmarks/{language}/{id}", func(w http.ResponseWriter, req *http.Request) {
		lang := Language(req.PathValue("language"))
		if !validLanguage(lang) {
			writeError(w, 400, "language must be oxl, rust, or go")
			return
		}
		proxy(w, req, r, lang, "/api/v1/benchmarks/"+req.PathValue("id"))
	})
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	server := &http.Server{Addr: "0.0.0.0:8090", Handler: mux, ReadHeaderTimeout: 5 * time.Second, ReadTimeout: 10 * time.Second, WriteTimeout: 30 * time.Second, IdleTimeout: 120 * time.Second}
	defer stop()
	defer func() {
		r.mu.Lock()
		cancel := r.cancel
		r.mu.Unlock()
		if cancel != nil {
			cancel()
		}
	}()
	errCh := make(chan error, 1)
	go func() { errCh <- server.ListenAndServe() }()
	select {
	case err := <-errCh:
		if err != nil && err != http.ErrServerClosed {
			fmt.Fprintln(os.Stderr, err)
			os.Exit(1)
		}
	case <-ctx.Done():
		shutdown, cancel := context.WithTimeout(context.Background(), 10*time.Second)
		defer cancel()
		_ = server.Shutdown(shutdown)
	}
}
func getManifest(r *runner, w http.ResponseWriter, id string) {
	r.mu.Lock()
	m := r.active
	r.mu.Unlock()
	if m == nil || (id != "" && m.ID != id) {
		writeError(w, 404, "comparison not found")
		return
	}
	writeJSON(w, 200, m)
}
func cancelManifest(r *runner, w http.ResponseWriter, id string) {
	r.mu.Lock()
	defer r.mu.Unlock()
	if r.active == nil || (id != "" && r.active.ID != id) {
		writeError(w, 404, "comparison not found")
		return
	}
	if r.active.Status != "queued" && r.active.Status != "running" && r.active.Status != "cancelling" {
		writeError(w, 409, "comparison is not active")
		return
	}
	// "cancel after current run" is literal: the active request context
	// is NOT cancelled. The flag makes the runner dispatch no further
	// attempts once the current row finishes or hits its deadline; the
	// runner then marks undispatched rows cancelled. SIGTERM shutdown
	// cancellation stays on r.cancel().
	r.cancelRequested.Store(true)
	r.active.Status = "cancelling"
	writeJSON(w, 200, map[string]string{"status": "cancelling"})
}

// newQueuedManifest builds the accepted-but-not-started manifest returned by
// POST /api/v1/comparisons. Slices are non-nil so the JSON contract sends []
// instead of null; SPA array consumers would otherwise crash on null.
func newQueuedManifest(id string, urls map[Language]string) *Manifest {
	return &Manifest{ID: id, Status: "queued", RequestedRepetitions: 10, TotalAttempts: len(cases) * 30, Cases: cases, Attempts: []Attempt{}, ExecutionOrder: []Language{Oxl, Rust, Go, Rust, Go, Oxl, Go, Oxl, Rust}, CreatedAt: time.Now().UTC(), ServiceURLs: urls}
}
func validLanguage(lang Language) bool { return lang == Oxl || lang == Rust || lang == Go }
func serviceURLs() map[Language]string {
	return map[Language]string{Oxl: env("COMPARISON_OXL_URL", "http://bench-oxl:8080"), Rust: env("COMPARISON_RUST_URL", "http://bench-rust:8080"), Go: env("COMPARISON_GO_URL", "http://bench-go:8080")}
}
func proxy(w http.ResponseWriter, req *http.Request, r *runner, lang Language, path string) {
	proxyReq, err := http.NewRequestWithContext(req.Context(), req.Method, r.urls[lang]+path, req.Body)
	if err != nil {
		writeError(w, 500, err.Error())
		return
	}
	resp, err := r.http.Do(proxyReq)
	if err != nil {
		writeError(w, 502, err.Error())
		return
	}
	defer resp.Body.Close()
	w.Header().Set("Content-Type", resp.Header.Get("Content-Type"))
	w.WriteHeader(resp.StatusCode)
	_, _ = io.Copy(w, resp.Body)
}
func writeJSON(w http.ResponseWriter, status int, value any) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(value)
}
func writeError(w http.ResponseWriter, status int, message string) {
	writeJSON(w, status, map[string]string{"error": message})
}
