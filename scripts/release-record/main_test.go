package main

import (
	"archive/zip"
	"bytes"
	"crypto/sha256"
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"testing"
	"time"
)

func TestPromotionReceipt(t *testing.T) {
	for _, version := range []string{"0.1.9", "0.1.10"} {
		spec, err := rehearsal(version)
		if err != nil {
			t.Fatal(err)
		}
		t.Run(version, func(t *testing.T) { checkPromotionReceipt(t, spec) })
	}
	if _, err := rehearsal("0.1.11"); err == nil {
		t.Fatal("accepted an unrelated tag")
	}
}

func checkPromotionReceipt(t *testing.T, spec releaseSpec) {
	version, tag, releaseURL, identity := spec.version, spec.tag, spec.releaseURL, spec.identity
	id := func(c string) string { return "sha256:" + strings.Repeat(c, 64) }
	source := strings.Repeat("a", 40)
	auth := signer{Signed: true, Identity: identity, Issuer: issuer}
	newReceipt := func() (record, page) {
		no := false
		r := record{Version: version, Commit: source, Image: "ghcr.io/" + repo + "/gateway:" + version, Index: id("1"), signer: auth}
		r.Chart.Reference = "oci://ghcr.io/" + repo + "/charts/gateway:" + version
		r.Chart.Digest = id("2")
		r.Platforms = map[string]struct {
			Manifest string `json:"manifest_digest"`
		}{"linux/amd64": {id("3")}, "linux/arm64": {id("4")}}
		r.Assets.signer = auth
		p := page{Tag: tag, URL: releaseURL, Draft: &no, Prerelease: &no, Published: time.Unix(123456789, 0).UTC()}
		for n := range assetNames(version) {
			sum := fmt.Sprintf("%x", sha256.Sum256([]byte(n)))
			r.Assets.Files = append(r.Assets.Files, file{Name: n, Size: 12, SHA: sum})
			p.Assets = append(p.Assets, file{Name: n, Size: 12, State: "uploaded", Digest: "sha256:" + sum})
		}
		return r, p
	}
	for _, tc := range []string{"valid", "artifact-digest", "source", "namespace", "unsigned", "foreign-identity", "missing-platform", "repeated-platform", "draft", "wrong-page", "extra", "duplicate", "remote-bytes", "size", "incomplete", "missing-published-time", "bad-zip"} {
		t.Run(tc, func(t *testing.T) {
			r, p := newReceipt()
			switch tc {
			case "source":
				r.Commit = strings.Repeat("b", 40)
			case "namespace":
				r.Chart.Reference = "oci://ghcr.io/m7gtw/charts/gateway:" + version
			case "unsigned":
				r.Assets.Signed = false
			case "foreign-identity":
				r.Identity = "foreign"
			case "missing-platform":
				delete(r.Platforms, "linux/amd64")
			case "repeated-platform":
				r.Platforms["linux/arm64"] = r.Platforms["linux/amd64"]
			case "draft":
				v := true
				p.Draft = &v
			case "wrong-page":
				p.URL = "https://github.com/m7gtw/gateway/releases/tag/" + tag
			case "extra":
				p.Assets = append(p.Assets, p.Assets[0])
			case "duplicate":
				p.Assets[1] = p.Assets[0]
			case "remote-bytes":
				p.Assets[0].Digest = id("f")
			case "size":
				p.Assets[0].Size++
			case "incomplete":
				p.Assets[0].State = "new"
			case "missing-published-time":
				p.Published = time.Time{}
			}
			var buf bytes.Buffer
			zw := zip.NewWriter(&buf)
			w, err := zw.Create("release.json")
			if err != nil {
				t.Fatal(err)
			}
			if err = json.NewEncoder(w).Encode(r); err != nil {
				t.Fatal(err)
			}
			if err = zw.Close(); err != nil {
				t.Fatal(err)
			}
			if tc == "bad-zip" {
				buf.Truncate(9)
			}
			hash := fmt.Sprintf("sha256:%x", sha256.Sum256(buf.Bytes()))
			if tc == "artifact-digest" {
				hash = id("7")
			}
			pg, err := json.Marshal(p)
			if err != nil {
				t.Fatal(err)
			}
			_, _, sum, err := spec.inputs(buf.Bytes(), pg, hash, source)
			if tc == "valid" {
				if err != nil || len(sum) != 64 {
					t.Fatal(sum, err)
				}
				sec, footer := spec.render(r, p, sum, "123", "456")
				for _, s := range []string{source, r.Chart.Digest, r.Platforms["linux/arm64"].Manifest, sum, identity} {
					if !strings.Contains(sec, s) {
						t.Fatal("section omits", s)
					}
				}
				if !strings.Contains(footer, releaseURL) {
					t.Fatal(footer)
				}
			} else if err == nil {
				t.Fatal("accepted", tc)
			}
		})
	}
}

func TestBaselineReadsNamedFlagsFromTaggedGo(t *testing.T) {
	const version = "0.1.10"
	spec, err := rehearsal(version)
	if err != nil {
		t.Fatal(err)
	}
	var out bytes.Buffer
	commit := strings.Repeat("3", 40)
	if err := spec.writeBaseline(os.DirFS("../.."), commit, &out); err != nil {
		t.Fatal(err)
	}
	var baseline struct {
		Flags   []string
		Commit  string
		Version string
	}
	if err := json.Unmarshal(out.Bytes(), &baseline); err != nil {
		t.Fatal(err)
	}
	if baseline.Commit != commit || baseline.Version != version || len(baseline.Flags) < 480 {
		t.Fatal("invalid feature baseline", len(baseline.Flags))
	}
	for _, flag := range []string{"custom_dashboards", "guardrail_concurrent_checks", "guardrail_presidio_mask", "guardrail_reversible_masking", "subscription_passthrough"} {
		if !slices.Contains(baseline.Flags, flag) {
			t.Fatal("missing flag", flag)
		}
	}
}

func TestReceiptReaderBoundaries(t *testing.T) {
	dir := t.TempDir()
	root, err := os.OpenRoot(dir)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = root.Close() })
	if err := root.WriteFile("record.zip", []byte("known receipt"), 0600); err != nil {
		t.Fatal(err)
	}
	got, err := readReceipt(root, "record.zip")
	if err != nil || string(got) != "known receipt" {
		t.Fatalf("receipt = %q, %v", got, err)
	}
	if err := os.Symlink(filepath.Join(t.TempDir(), "outside"), filepath.Join(dir, "page.json")); err != nil {
		t.Fatal(err)
	}
	if _, err := readReceipt(root, "page.json"); err == nil {
		t.Fatal("accepted symlinked receipt")
	}
	for _, paths := range [][2]string{
		{filepath.Join(dir, "other.zip"), filepath.Join(dir, "page.json")},
		{filepath.Join(dir, "record.zip"), filepath.Join(t.TempDir(), "page.json")},
	} {
		args := []string{"0.1.9", paths[0], paths[1], "unused", "unused", "1", "2", "section"}
		if err := run(args); err == nil || !strings.Contains(err.Error(), "same receipt directory") {
			t.Fatalf("unexpected result for %v: %v", paths, err)
		}
	}
}
