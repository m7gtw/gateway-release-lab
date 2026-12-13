package main

import (
	"bytes"
	"io"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestLandingLabelInventory(t *testing.T) {
	base := "{\n  \"secondary\": \"See the benchmark\",\n  \"tour\": \"Watch the tour\"\n}\n"
	for _, raw := range []string{
		strings.Replace(base, "secondary", "SECONDARY", 1),
		strings.Replace(base, "  \"tour\"", "  \"secondary\": \"Duplicate\",\n  \"tour\"", 1),
		strings.Replace(base, "tour\":", "url\":", 1),
		strings.Replace(base, "See the benchmark", "<b>Benchmark</b>", 1),
		strings.Replace(base, "See the benchmark", "https://example.org", 1),
		strings.Replace(base, "See the benchmark", "", 1), base + "{}",
	} {
		if validLabels(raw) {
			t.Fatalf("accepted %q", raw)
		}
	}
	root := t.TempDir()
	g := func(args ...string) string {
		t.Helper()
		out, err := git(root, args...)
		if err != nil {
			t.Fatal(err)
		}
		return strings.TrimSpace(out)
	}
	write := func(name, raw string) {
		t.Helper()
		if err := os.MkdirAll(filepath.Dir(filepath.Join(root, name)), 0700); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(filepath.Join(root, name), []byte(raw), 0600); err != nil {
			t.Fatal(err)
		}
	}
	commit := func() string { g("add", "-A"); g("commit", "-qm", "fixture"); return g("rev-parse", "HEAD") }
	g("init", "-q")
	g("config", "user.name", "Test")
	g("config", "user.email", "test@example.invalid")
	g("commit", "--allow-empty", "-qm", "empty")
	empty := g("rev-parse", "HEAD")
	fixture, err := os.ReadFile("../../site/landing/src/components/HeroLabel.astro")
	if err != nil {
		t.Fatal(err)
	}
	write("site/landing/src/components/HeroLabel.astro", string(fixture))
	write(labelPath, base)
	first := commit()
	write(labelPath, strings.Replace(base, "See the benchmark", "Explore the gateway benchmark", 1))
	second := commit()
	check := func(from, to string, expected bool) {
		t.Helper()
		var out bytes.Buffer
		r := run(root, []string{"--verify-landing-labels", "--base", from, "--head", to}, &out, io.Discard)
		if (r == 0) != expected {
			t.Fatalf("proof %s..%s: %d", from, to, r)
		}
		out.Reset()
		if run(root, []string{"--codeql", "--base", from, "--head", to}, &out, io.Discard) != 0 || (out.String() == "go=false\njs=false\n") != expected {
			t.Fatal(out.String())
		}
		out.Reset()
		if run(root, []string{"--profile", "delivery", "--base", from, "--head", to}, &out, io.Discard) != 0 || strings.Contains(out.String(), `"landing_labels":true`) != expected {
			t.Fatal(out.String())
		}
		if expected && (!strings.Contains(out.String(), `"unit_parts":["landing"]`) || !strings.Contains(out.String(), "site=true\n") || !strings.Contains(out.String(), `"static_parts":[]`)) {
			t.Fatal(out.String())
		}
		out.Reset()
		if run(root, []string{"--profile", "extended", "--base", from, "--head", to}, &out, io.Discard) != 0 || strings.Contains(out.String(), `"landing_labels":true`) {
			t.Fatal(out.String())
		}
	}
	const page = "docs-site/src/content/docs/performance/trajectory-routing.md"
	const original = "---\ntitle: Page\n---\n\n# Timing\n\nThe gateway reports the latency in `gateway_seconds`.\n\nNext paragraph.\n"
	g("checkout", "-q", "--detach", first)
	write(page, original)
	docBase := commit()
	write(labelPath, strings.Replace(base, "See the benchmark", "View the benchmark", 1))
	write(page, strings.Replace(original, "The gateway reports the latency", "The gateway reports measured latency", 1))
	joint := commit()
	check(docBase, joint, true)
	var policy bytes.Buffer
	if run(root, []string{"--base", docBase, "--head", joint, "--profile", "delivery"}, &policy, io.Discard) != 0 || !strings.Contains(policy.String(), `"landing_docs":true`) || !strings.Contains(policy.String(), `"performance_tables":true`) {
		t.Fatal(policy.String())
	}
	write(page, strings.Replace(original, "title: Page", "title: Renamed", 1))
	check(docBase, commit(), false)
	g("checkout", "-q", "--detach", second)
	check(empty, first, false)
	check(first, second, true)
	write("site/landing/src/copy.ts", "export const heading = 'Copy'\n")
	mixed := commit()
	check(first, mixed, false)
	if err := os.Chmod(filepath.Join(root, labelPath), 0700); err != nil {
		t.Fatal(err)
	}
	executable := commit()
	check(mixed, executable, false)
	if err := os.Remove(filepath.Join(root, labelPath)); err != nil {
		t.Fatal(err)
	}
	if err := os.Symlink("copy.ts", filepath.Join(root, labelPath)); err != nil {
		t.Fatal(err)
	}
	link := commit()
	check(executable, link, false)
	g("checkout", "-q", "--detach", first)
	write("site/landing/src/extra.ts", "import more from './hero-labels.json';")
	extra := commit()
	write(labelPath, strings.Replace(base, "See the benchmark", "View the benchmark", 1))
	check(extra, commit(), false)
	g("checkout", "-q", "--detach", first)
	write("site/landing/src/components/HeroLabel.astro", strings.Replace(string(fixture), "{labels[name]}", "<span set:html={labels[name]} />", 1))
	differentSink := commit()
	write(labelPath, strings.Replace(base, "See the benchmark", "View the benchmark", 1))
	check(differentSink, commit(), false)
}

func TestParagraphEditFallsBackToNormalCI(t *testing.T) {
	const paragraph = "Gateway reports the latency in `gateway_seconds`."
	page := func(s string) string {
		return "---\ntitle: Page\n---\n\n# Measurements\n\n" + s + "\n\nRead the report.\n"
	}
	for _, next := range []string{"Visit WWW.example.invalid.", "[Read more](https://example.invalid)", "<span>Text</span>", "Gateway reports a different `metric`.", "The code {value}", "New paragraph.\n\nAnother paragraph."} {
		if paragraphEdit(page(paragraph), page(next)) {
			t.Errorf("accepted %q", next)
		}
	}
	for _, marker := range []string{"<script>", "<!--", "~~~", "```go"} {
		old := page(marker + "\n\n" + paragraph + "\n\n" + marker)
		if paragraphEdit(old, strings.Replace(old, "reports", "measures", 1)) {
			t.Errorf("accepted %q", marker)
		}
	}
}
