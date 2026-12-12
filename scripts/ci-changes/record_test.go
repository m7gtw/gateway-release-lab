package main

import "testing"

func TestOnlyExactRecordInventoryHasNoCodeQLSource(t *testing.T) {
	expected := []string{"RELEASED.md", "scripts/release-content-baseline.json", recordPost}
	if !recordPaths(expected) {
		t.Fatal("complete inventory not recognized")
	}
	if g, j := codeQL(expected); g || j {
		t.Fatal("record has no Go or JS sources")
	}
	for _, bad := range [][]string{expected[1:], append(append([]string{}, expected...), "scripts/release_content.py"), {"RELEASED.md", "scripts/release-content-baseline.json", "site/landing/src/content/blog/en/other.md"}} {
		if recordPaths(bad) {
			t.Fatal("unverified inventory", bad)
		}
		if g, j := codeQL(bad); !g || !j {
			t.Fatal("fallback lost", bad)
		}
	}
}
