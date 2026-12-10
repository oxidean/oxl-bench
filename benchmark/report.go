package main

import (
	"encoding/json"
	"flag"
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"time"
)

// reportCLI prints a Markdown summary of one comparison manifest. It reads the
// manifest.json that run persists, so it works against the mounted output
// directory from CI and locally without any service access.
func reportCLI(args []string) {
	flags := flag.NewFlagSet("report", flag.ExitOnError)
	dir := flags.String("dir", env("COMPARISON_OUTPUT_DIR", ".local/comparisons"), "comparison output directory")
	id := flags.String("id", "", "comparison id (default: latest)")
	_ = flags.Parse(args)
	manifest, err := loadManifest(*dir, *id)
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
	out, err := renderReport(manifest)
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
	fmt.Print(out)
}

func loadManifest(dir, id string) (*Manifest, error) {
	if id == "" {
		entries, e := os.ReadDir(dir)
		if e != nil {
			return nil, fmt.Errorf("read comparisons dir: %w", e)
		}
		var newest string
		var newestMod time.Time
		for _, entry := range entries {
			if !entry.IsDir() {
				continue
			}
			info, e := entry.Info()
			if e != nil {
				continue
			}
			if newest == "" || info.ModTime().After(newestMod) {
				newest = entry.Name()
				newestMod = info.ModTime()
			}
		}
		if newest == "" {
			return nil, fmt.Errorf("no comparisons under %s", dir)
		}
		id = newest
	}
	path := filepath.Join(dir, id, "manifest.json")
	b, e := os.ReadFile(path)
	if e != nil {
		return nil, e
	}
	var m Manifest
	if e = json.Unmarshal(b, &m); e != nil {
		return nil, fmt.Errorf("parse %s: %w", path, e)
	}
	return &m, nil
}

func renderReport(m *Manifest) (string, error) {
	var b strings.Builder
	fmt.Fprintf(&b, "# Comparison `%s`\n\n", m.ID)
	fmt.Fprintf(&b, "| | |\n|---|---|\n")
	fmt.Fprintf(&b, "| Status | %s |\n", m.Status)
	fmt.Fprintf(&b, "| Revision | `%s` |\n", shortRev(m.CodeRevision))
	fmt.Fprintf(&b, "| Repetitions | %d requested (%d warmup discarded) |\n", m.RequestedRepetitions, m.WarmupRepetitions)
	fmt.Fprintf(&b, "| Attempts | %d/%d completed |\n", m.CompletedAttempts, m.TotalAttempts)
	fmt.Fprintf(&b, "| Architecture | %s/%s |\n", m.OS, m.Architecture)
	if len(m.CgroupScope) > 0 {
		fmt.Fprintf(&b, "| Cgroup scope | %s |\n", joinScopes(m.CgroupScope))
	}
	if m.PeakResetSupported != nil && !*m.PeakResetSupported {
		b.WriteString("| Memory peak reset | unsupported: memory.peak values are cumulative maxima |\n")
	}
	b.WriteString("\n## Per-case results\n\n")
	byCase := map[string]map[Language][]Attempt{}
	for _, a := range m.Attempts {
		if byCase[a.CaseID] == nil {
			byCase[a.CaseID] = map[Language][]Attempt{}
		}
		byCase[a.CaseID][a.Language] = append(byCase[a.CaseID][a.Language], a)
	}
	caseIDs := make([]string, 0, len(byCase))
	for id := range byCase {
		caseIDs = append(caseIDs, id)
	}
	sort.Slice(caseIDs, func(i, j int) bool {
		return caseIndex(caseIDs[i]) < caseIndex(caseIDs[j])
	})
	for _, caseID := range caseIDs {
		perLang := byCase[caseID]
		checksums := map[string]bool{}
		for _, l := range languages {
			for _, a := range perLang[l] {
				if validAttempt(a) {
					checksums[a.Checksum] = true
				}
			}
		}
		status := "match"
		if len(checksums) > 1 {
			status = "**mismatch**"
		} else if len(checksums) == 0 {
			status = "no valid rows"
		}
		fmt.Fprintf(&b, "### `%s` — checksum %s\n\n", caseID, status)
		b.WriteString("| Language | Valid | Median child | Spread (min–max) | Service CPU | Child peak RSS | Checksum |\n")
		b.WriteString("|---|---|---|---|---|---|---|\n")
		for _, l := range languages {
			rows := perLang[l]
			var valid []Attempt
			var failures []string
			for _, a := range rows {
				if validAttempt(a) {
					valid = append(valid, a)
				} else {
					failures = append(failures, a.Error)
				}
			}
			if len(valid) == 0 {
				reason := "—"
				if len(failures) > 0 {
					reason = failures[0]
				}
				fmt.Fprintf(&b, "| %s | 0/%d | — | — | — | — | %s |\n", l, len(rows), reason)
				continue
			}
			elapsed := make([]uint64, 0, len(valid))
			var cpuSum, peakMax uint64
			for _, a := range valid {
				elapsed = append(elapsed, deref(a.ChildElapsedNS))
				cpuSum += deref(a.ServiceCPUUsec)
				if p := deref(a.ChildPeakRSSBytes); p > peakMax {
					peakMax = p
				}
			}
			lo, hi := spread(append([]uint64(nil), elapsed...))
			checksum := valid[0].Checksum
			short := checksum
			if len(checksum) >= 12 {
				short = checksum[:8] + "…" + checksum[len(checksum)-4:]
			}
			fmt.Fprintf(&b, "| %s | %d/%d | %s | %s–%s | %s | %s | `%s` |\n",
				l, len(valid), len(rows),
				formatNS(median(elapsed)), formatNS(lo), formatNS(hi),
				formatCPU(cpuSum/uint64(len(valid))), formatMiB(peakMax), short)
		}
	}
	failed := 0
	for _, a := range m.Attempts {
		if !validAttempt(a) {
			failed++
		}
	}
	if failed > 0 {
		fmt.Fprintf(&b, "\n## Failures\n\n%d attempt(s) excluded from medians:\n\n", failed)
		for _, a := range m.Attempts {
			if !validAttempt(a) {
				fmt.Fprintf(&b, "- `%s` %s round %d: %s\n", a.Language, a.CaseID, a.Repetition, a.Error)
			}
		}
	}
	return b.String(), nil
}

func validAttempt(a Attempt) bool {
	return a.State == "completed" && a.Checksum != ""
}

func deref(v *uint64) uint64 {
	if v == nil {
		return 0
	}
	return *v
}

func caseIndex(id string) int {
	for i, c := range cases {
		if c.ID == id {
			return i
		}
	}
	return len(cases)
}

func shortRev(rev string) string {
	if len(rev) > 12 {
		return rev[:12]
	}
	if rev == "" {
		return "unknown"
	}
	return rev
}

func joinScopes(scope map[Language]string) string {
	parts := make([]string, 0, len(languages))
	for _, l := range languages {
		parts = append(parts, fmt.Sprintf("%s=%s", l, scope[l]))
	}
	return strings.Join(parts, ", ")
}

// formatNS renders nanoseconds (child elapsed) as milliseconds.
func formatNS(ns uint64) string {
	return fmt.Sprintf("%.1f ms", float64(ns)/1e6)
}

// formatCPU renders microseconds of service CPU time as milliseconds.
func formatCPU(usec uint64) string {
	return fmt.Sprintf("%.1f ms", float64(usec)/1e3)
}

func formatMiB(bytes uint64) string {
	return fmt.Sprintf("%.1f MiB", float64(bytes)/(1024*1024))
}
