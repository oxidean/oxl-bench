package main

import (
	"bytes"
	"context"
	"encoding/json"
	"encoding/xml"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"os"
	"os/exec"
	"os/signal"
	"regexp"
	"sort"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"syscall"
	"time"
)

const tableName = "comparison-runs-go"
const queueName = "comparison-runs-go"
const topicName = "comparison-runs-go"
const childTimeout = 120 * time.Second

// staleRunningError marks attempts left running by a worker restart;
// ambiguous work is never replayed, queued rows stay reconcilable.
const staleRunningError = "worker restarted while attempt was running"

type request struct {
	RunID  string `json:"run_id"`
	CaseID string `json:"case_id"`
	Seed   uint64 `json:"seed"`
	Size   uint64 `json:"size"`
}
type record struct {
	RunID             string     `json:"run_id"`
	CaseID            string     `json:"case_id"`
	Seed              uint64     `json:"seed"`
	Size              uint64     `json:"size"`
	Language          string     `json:"language"`
	BuildVersion      string     `json:"build_version"`
	State             string     `json:"state"`
	CreatedAt         time.Time  `json:"created_at"`
	StartedAt         *time.Time `json:"started_at"`
	FinishedAt        *time.Time `json:"finished_at"`
	Checksum          string     `json:"checksum,omitempty"`
	ExitCode          int        `json:"exit_code"`
	Error             string     `json:"error,omitempty"`
	ChildElapsedNS    uint64     `json:"child_elapsed_ns"`
	ChildCPUUsec      uint64     `json:"child_cpu_usec"`
	ChildPeakRSSBytes uint64     `json:"child_peak_rss_bytes"`
}
type server struct {
	endpoint string
	queueURL string
	client   *http.Client
	language string
	version  string
	mu       sync.Mutex
	claimed  map[string]bool
	// worker readiness: started flips once the worker loop runs and
	// the tick heartbeat must stay fresher than workerTickStale or
	// health reports the worker gone
	workerStarted atomic.Bool
	workerTick    atomic.Int64
}

const workerTickStale = 5 * time.Second

var uuidPattern = regexp.MustCompile(`^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[1-8][0-9a-fA-F]{3}-[89abAB][0-9a-fA-F]{3}-[0-9a-fA-F]{12}$`)

func newServer() *server {
	e := os.Getenv("FLOCI_ENDPOINT")
	if e == "" {
		e = "http://127.0.0.1:4566"
	}
	return &server{endpoint: e, client: &http.Client{Timeout: 8 * time.Second}, language: envOr("BENCHMARK_LANGUAGE", "go"), version: envOr("BENCHMARK_VERSION", "go-1.26.1"), claimed: make(map[string]bool)}
}
func envOr(k, d string) string {
	if v := os.Getenv(k); v != "" {
		return v
	}
	return d
}
func (s *server) post(ctx context.Context, target, content string, body io.Reader, headers map[string]string) ([]byte, int, error) {
	q, e := http.NewRequestWithContext(ctx, http.MethodPost, target, body)
	if e != nil {
		return nil, 0, e
	}
	q.Header.Set("content-type", content)
	for k, v := range headers {
		q.Header.Set(k, v)
	}
	p, e := s.client.Do(q)
	if e != nil {
		return nil, 0, e
	}
	defer p.Body.Close()
	b, e := io.ReadAll(io.LimitReader(p.Body, 8<<20))
	return b, p.StatusCode, e
}
func (s *server) awsQuery(ctx context.Context, target string, v url.Values) ([]byte, error) {
	b, status, e := s.post(ctx, target, "application/x-www-form-urlencoded", strings.NewReader(v.Encode()), nil)
	if e != nil {
		return nil, e
	}
	if status < 200 || status >= 300 {
		return nil, fmt.Errorf("AWS query returned %d: %s", status, b)
	}
	return b, nil
}
func (s *server) ddb(ctx context.Context, op string, value any, out any) error {
	b, e := json.Marshal(value)
	if e != nil {
		return e
	}
	data, status, e := s.post(ctx, s.endpoint, "application/x-amz-json-1.0", bytes.NewReader(b), map[string]string{"X-Amz-Target": "DynamoDB_20120810." + op})
	if e != nil {
		return e
	}
	if status < 200 || status >= 300 {
		return fmt.Errorf("DynamoDB %s returned %d: %s", op, status, data)
	}
	if out != nil {
		return json.Unmarshal(data, out)
	}
	return nil
}
func (s *server) init(ctx context.Context) error {
	var unused map[string]any
	err := s.ddb(ctx, "CreateTable", map[string]any{"TableName": tableName, "KeySchema": []map[string]string{{"AttributeName": "id", "KeyType": "HASH"}}, "AttributeDefinitions": []map[string]string{{"AttributeName": "id", "AttributeType": "S"}}, "ProvisionedThroughput": map[string]int{"ReadCapacityUnits": 5, "WriteCapacityUnits": 5}}, &unused)
	if err != nil && !strings.Contains(err.Error(), "ResourceInUseException") {
		return err
	}
	created, err := s.awsQuery(ctx, s.endpoint, url.Values{"Action": {"CreateQueue"}, "Version": {"2012-11-05"}, "QueueName": {queueName}, "Attribute.1.Name": {"VisibilityTimeout"}, "Attribute.1.Value": {"900"}, "Attribute.2.Name": {"ReceiveMessageWaitTimeSeconds"}, "Attribute.2.Value": {"1"}})
	if err != nil {
		return err
	}
	var q struct {
		QueueURL string `xml:"CreateQueueResult>QueueUrl"`
	}
	if err := xml.Unmarshal(created, &q); err != nil {
		return err
	}
	if q.QueueURL == "" {
		return errors.New("CreateQueue returned no QueueUrl")
	}
	s.queueURL = q.QueueURL
	topic, err := s.awsQuery(ctx, s.endpoint, url.Values{"Action": {"CreateTopic"}, "Version": {"2010-03-31"}, "Name": {topicName}})
	if err != nil {
		return err
	}
	topicArn := xmlValue(string(topic), "TopicArn")
	if topicArn == "" {
		topicArn = "arn:aws:sns:us-east-1:000000000000:" + topicName
	}
	_, err = s.awsQuery(ctx, s.endpoint, url.Values{"Action": {"Subscribe"}, "Version": {"2010-03-31"}, "TopicArn": {topicArn}, "Protocol": {"sqs"}, "Endpoint": {"arn:aws:sqs:us-east-1:000000000000:" + queueName}, "Attributes.entry.1.key": {"RawMessageDelivery"}, "Attributes.entry.1.value": {"true"}})
	return err
}
func item(r record) map[string]map[string]string {
	b, _ := json.Marshal(r)
	return map[string]map[string]string{"id": {"S": r.RunID}, "record": {"S": string(b)}, "created_at": {"N": strconv.FormatInt(r.CreatedAt.UnixMilli(), 10)}, "gsi1pk": {"S": "comparison"}}
}
func (s *server) get(ctx context.Context, id string) (record, error) {
	var out struct {
		Item map[string]map[string]json.RawMessage `json:"Item"`
	}
	if e := s.ddb(ctx, "GetItem", map[string]any{"TableName": tableName, "Key": map[string]map[string]string{"id": {"S": id}}, "ConsistentRead": true}, &out); e != nil {
		return record{}, e
	}
	raw := out.Item["record"]["S"]
	if len(raw) == 0 {
		return record{}, errors.New("not found")
	}
	var blob string
	if e := json.Unmarshal(raw, &blob); e != nil {
		return record{}, e
	}
	var r record
	e := json.Unmarshal([]byte(blob), &r)
	return r, e
}
func (s *server) save(ctx context.Context, r record, conditional bool) error {
	payload := map[string]any{"TableName": tableName, "Item": item(r)}
	if conditional {
		payload["ConditionExpression"] = "attribute_not_exists(id)"
	}
	return s.ddb(ctx, "PutItem", payload, nil)
}
func (s *server) publish(ctx context.Context, id string) error {
	_, e := s.awsQuery(ctx, s.endpoint, url.Values{"Action": {"Publish"}, "Version": {"2010-03-31"}, "TopicArn": {"arn:aws:sns:us-east-1:000000000000:" + topicName}, "Message": {"{\"run_id\":\"" + id + "\"}"}})
	return e
}
func (s *server) sqs(ctx context.Context, action string, args url.Values) ([]byte, error) {
	if s.queueURL == "" {
		return nil, errors.New("QueueUrl unavailable")
	}
	args.Set("Action", action)
	args.Set("Version", "2012-11-05")
	b, status, e := s.post(ctx, s.queueURL, "application/x-www-form-urlencoded", strings.NewReader(args.Encode()), nil)
	if e != nil {
		return nil, e
	}
	if status < 200 || status >= 300 {
		return nil, fmt.Errorf("SQS %s %d: %s", action, status, b)
	}
	return b, nil
}
func (s *server) routes() http.Handler {
	m := http.NewServeMux()
	m.HandleFunc("GET /api/v1/health", func(w http.ResponseWriter, r *http.Request) {
		ready := s.workerReady()
		status := 200
		if !ready {
			status = 503
		}
		writeJSON(w, status, map[string]any{"status": map[bool]string{true: "ready", false: "not_ready"}[ready], "service": "fullstack-bench", "language": s.language, "build_version": s.version, "worker_ready": ready})
	})
	m.HandleFunc("POST /api/v1/benchmarks", s.create)
	m.HandleFunc("GET /api/v1/benchmarks", s.list)
	m.HandleFunc("GET /api/v1/benchmarks/{id}", s.detail)
	m.HandleFunc("POST /api/v1/benchmarks/internal/http", s.httpWorkload)
	return m
}
func writeJSON(w http.ResponseWriter, status int, v any) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(v)
}
func writeError(w http.ResponseWriter, status int, msg string) {
	writeJSON(w, status, map[string]string{"error": msg})
}
func decode(r *http.Request, out any) error {
	d := json.NewDecoder(http.MaxBytesReader(nil, r.Body, 1<<20))
	d.DisallowUnknownFields()
	if e := d.Decode(out); e != nil {
		return e
	}
	var extra any
	if d.Decode(&extra) != io.EOF {
		return errors.New("expected one JSON object")
	}
	return nil
}
func (s *server) create(w http.ResponseWriter, r *http.Request) {
	var in request
	if e := decode(r, &in); e != nil {
		writeError(w, 400, e.Error())
		return
	}
	if !uuidPattern.MatchString(in.RunID) {
		writeError(w, 400, "run_id must be UUID")
		return
	}
	if e := validateCase(in.CaseID, in.Size); e != nil {
		writeError(w, 400, e.Error())
		return
	}
	ctx, cancel := context.WithTimeout(r.Context(), 8*time.Second)
	defer cancel()
	old, e := s.get(ctx, in.RunID)
	if e == nil {
		if old.CaseID != in.CaseID || old.Seed != in.Seed || old.Size != in.Size {
			writeError(w, 409, "run_id conflicts with prior input")
			return
		}
		writeJSON(w, 202, old)
		return
	}
	if e.Error() != "not found" {
		writeError(w, 503, e.Error())
		return
	}
	rec := record{RunID: in.RunID, CaseID: in.CaseID, Seed: in.Seed, Size: in.Size, Language: s.language, BuildVersion: s.version, State: "queued", CreatedAt: time.Now().UTC()}
	if e = s.save(ctx, rec, true); e != nil {
		if strings.Contains(e.Error(), "ConditionalCheckFailed") {
			if old, e = s.get(ctx, in.RunID); e == nil && old.CaseID == in.CaseID && old.Seed == in.Seed && old.Size == in.Size {
				writeJSON(w, 202, old)
				return
			}
			writeError(w, 409, "run_id already exists")
			return
		}
		writeError(w, 503, e.Error())
		return
	}
	if e = s.publish(ctx, in.RunID); e != nil {
		writeError(w, 503, "persisted but publish failed: "+e.Error())
		return
	}
	writeJSON(w, 202, rec)
}
func (s *server) list(w http.ResponseWriter, r *http.Request) {
	var out struct {
		Items []map[string]map[string]json.RawMessage `json:"Items"`
	}
	if e := s.ddb(r.Context(), "Scan", map[string]any{"TableName": tableName, "Limit": 500}, &out); e != nil {
		writeError(w, 503, e.Error())
		return
	}
	rows := []record{}
	for _, item := range out.Items {
		raw := item["record"]["S"]
		var blob string
		if json.Unmarshal(raw, &blob) == nil {
			var row record
			if json.Unmarshal([]byte(blob), &row) == nil {
				rows = append(rows, row)
			}
		}
	}
	sort.Slice(rows, func(i, j int) bool { return rows[i].CreatedAt.After(rows[j].CreatedAt) })
	writeJSON(w, 200, map[string]any{"benchmarks": rows})
}
func (s *server) detail(w http.ResponseWriter, r *http.Request) {
	row, e := s.get(r.Context(), r.PathValue("id"))
	if e != nil {
		writeError(w, 404, "benchmark not found")
		return
	}
	writeJSON(w, 200, row)
}
func (s *server) httpWorkload(w http.ResponseWriter, r *http.Request) {
	var v struct {
		Seed uint64 `json:"seed"`
		Size uint64 `json:"size"`
	}
	if e := decode(r, &v); e != nil {
		writeError(w, 400, e.Error())
		return
	}
	if v.Seed != 42 || v.Size != 1000 {
		writeError(w, 400, "payload must use seed 42 and size 1000")
		return
	}
	sum, _ := workload("http-concurrency", v.Seed, v.Size)
	writeJSON(w, 200, map[string]string{"checksum": sum})
}
func (s *server) workerReady() bool {
	if !s.workerStarted.Load() {
		return false
	}
	tick := time.UnixMilli(s.workerTick.Load())
	return time.Since(tick) < workerTickStale
}
func (s *server) worker(ctx context.Context) {
	s.workerStarted.Store(true)
	s.workerTick.Store(time.Now().UnixMilli())
	t := time.NewTicker(500 * time.Millisecond)
	defer t.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-t.C:
			s.workerTick.Store(time.Now().UnixMilli())
			s.receive(ctx)
			s.reconcile(ctx)
		}
	}
}
func (s *server) receive(ctx context.Context) {
	b, e := s.sqs(ctx, "ReceiveMessage", url.Values{"WaitTimeSeconds": {"1"}, "MaxNumberOfMessages": {"1"}})
	if e != nil {
		return
	}
	text := string(b)
	start := strings.Index(text, "<Message>")
	if start < 0 {
		return
	}
	end := strings.Index(text[start:], "</Message>")
	if end < 0 {
		return
	}
	message := text[start : start+end]
	body := xmlValue(message, "Body")
	receipt := xmlValue(message, "ReceiptHandle")
	var event struct {
		RunID string `json:"run_id"`
	}
	_ = json.Unmarshal([]byte(body), &event)
	if event.RunID != "" {
		s.process(ctx, event.RunID)
	}
	if receipt != "" {
		_, _ = s.sqs(ctx, "DeleteMessage", url.Values{"ReceiptHandle": {receipt}})
	}
}
func xmlValue(text, tag string) string {
	start := strings.Index(text, "<"+tag+">")
	if start < 0 {
		return ""
	}
	start += len(tag) + 2
	end := strings.Index(text[start:], "</"+tag+">")
	if end < 0 {
		return ""
	}
	return text[start : start+end]
}
func (s *server) reconcile(ctx context.Context) {
	var out struct {
		Items []map[string]map[string]json.RawMessage `json:"Items"`
	}
	if s.ddb(ctx, "Scan", map[string]any{"TableName": tableName, "Limit": 500}, &out) != nil {
		return
	}
	cut := time.Now().Add(-10 * time.Second)
	for _, item := range out.Items {
		var blob string
		if json.Unmarshal(item["record"]["S"], &blob) != nil {
			continue
		}
		var row record
		if json.Unmarshal([]byte(blob), &row) == nil && row.State == "queued" && row.CreatedAt.Before(cut) {
			s.process(ctx, row.RunID)
		}
	}
}

// failStaleRunning marks durable records left running by a worker
// restart as terminal failed; it walks every Scan page. Queued rows
// stay untouched and remain eligible for reconciliation.
func (s *server) failStaleRunning(ctx context.Context) int {
	failed := 0
	start := map[string]map[string]json.RawMessage(nil)
	for {
		payload := map[string]any{"TableName": tableName}
		if start != nil {
			payload["ExclusiveStartKey"] = start
		}
		var out struct {
			Items            []map[string]map[string]json.RawMessage `json:"Items"`
			LastEvaluatedKey map[string]map[string]json.RawMessage   `json:"LastEvaluatedKey"`
		}
		if s.ddb(ctx, "Scan", payload, &out) != nil {
			return failed
		}
		for _, itm := range out.Items {
			var blob string
			if json.Unmarshal(itm["record"]["S"], &blob) != nil {
				continue
			}
			var row record
			if json.Unmarshal([]byte(blob), &row) != nil || row.State != "running" {
				continue
			}
			row.State = "failed"
			row.Error = staleRunningError
			row.ExitCode = 0
			finished := time.Now().UTC()
			row.FinishedAt = &finished
			if s.save(ctx, row, false) == nil {
				failed++
			}
		}
		if len(out.LastEvaluatedKey) == 0 {
			return failed
		}
		start = out.LastEvaluatedKey
	}
}
func (s *server) process(ctx context.Context, id string) {
	s.mu.Lock()
	if s.claimed[id] {
		s.mu.Unlock()
		return
	}
	s.claimed[id] = true
	s.mu.Unlock()
	defer func() { s.mu.Lock(); delete(s.claimed, id); s.mu.Unlock() }()
	job, cancel := context.WithTimeout(ctx, childTimeout)
	defer cancel()
	row, e := s.get(job, id)
	if e != nil || row.State != "queued" {
		return
	}
	row.State = "running"
	started := time.Now().UTC()
	row.StartedAt = &started
	if s.save(job, row, false) != nil {
		return
	}
	checksum, metrics, err := s.child(job, row.CaseID, row.Seed, row.Size)
	row.Checksum = checksum
	if err != nil {
		row.State = "failed"
		row.Error = err.Error()
		row.ExitCode = 1
	} else {
		row.State = "completed"
		row.ExitCode = 0
		row.ChildElapsedNS = metrics.elapsedNS
		row.ChildCPUUsec = metrics.cpuUsec
		row.ChildPeakRSSBytes = metrics.rssBytes
	}
	finished := time.Now().UTC()
	row.FinishedAt = &finished
	_ = s.save(context.WithoutCancel(job), row, false)
}

type metric struct{ elapsedNS, cpuUsec, rssBytes uint64 }

func (s *server) child(ctx context.Context, caseID string, seed, size uint64) (string, metric, error) {
	exe, e := os.Executable()
	if e != nil {
		return "", metric{}, e
	}
	cmd := exec.CommandContext(ctx, "/usr/bin/time", "-f", "BENCH_METRICS %e %U %S %M", exe, "child", caseID, strconv.FormatUint(seed, 10), strconv.FormatUint(size, 10))
	var out, stderr bytes.Buffer
	cmd.Stdout = &out
	cmd.Stderr = &stderr
	e = cmd.Run()
	m := parseMetric(stderr.String())
	if ctx.Err() != nil {
		return "", m, ctx.Err()
	}
	return strings.TrimSpace(out.String()), m, e
}
func parseMetric(text string) metric {
	var m metric
	for _, line := range strings.Split(text, "\n") {
		if !strings.HasPrefix(line, "BENCH_METRICS ") {
			continue
		}
		p := strings.Fields(line)
		if len(p) == 5 {
			elapsed, _ := strconv.ParseFloat(p[1], 64)
			user, _ := strconv.ParseFloat(p[2], 64)
			sys, _ := strconv.ParseFloat(p[3], 64)
			rss, _ := strconv.ParseUint(p[4], 10, 64)
			m = metric{uint64(elapsed * 1e9), uint64((user + sys) * 1e6), rss * 1024}
		}
	}
	return m
}
func (s *server) serve(ctx context.Context) error {
	ctx, stop := signal.NotifyContext(ctx, os.Interrupt, syscall.SIGTERM)
	defer stop()
	if e := s.init(ctx); e != nil {
		return e
	}
	if n := s.failStaleRunning(ctx); n > 0 {
		fmt.Printf("marked %d interrupted comparison attempts failed\n", n)
	}
	go s.worker(ctx)
	server := &http.Server{Addr: "0.0.0.0:8080", Handler: s.routes(), ReadHeaderTimeout: 5 * time.Second, ReadTimeout: 10 * time.Second, WriteTimeout: 30 * time.Second, IdleTimeout: 120 * time.Second}
	ch := make(chan error, 1)
	go func() { ch <- server.ListenAndServe() }()
	select {
	case e := <-ch:
		if e == http.ErrServerClosed {
			return nil
		}
		return e
	case <-ctx.Done():
		shutdown, cancel := context.WithTimeout(context.Background(), 15*time.Second)
		defer cancel()
		return server.Shutdown(shutdown)
	}
}
