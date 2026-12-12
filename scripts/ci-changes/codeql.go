package main

import (
	"fmt"
	"io"
	"path"
	"slices"
	"strings"
)

const recordVersion = "0.1.8"

var recordPost = path.Join("site/landing/src/content/blog/en", "m7gtw-"+strings.ReplaceAll(recordVersion, ".", "-")+".md")

func recordPaths(paths []string) bool {
	return slices.Equal(paths, []string{"RELEASED.md", "scripts/release-content-baseline.json", recordPost})
}

// CodeQL analyzes Go and JavaScript/TypeScript independently. Unknown inputs,
// shared build files and an unavailable comparison select both languages.
func codeQL(paths []string) (scanGo, scanJS bool) {
	if recordPaths(paths) {
		return false, false
	} // Only Markdown and a data file.
	if len(paths) == 0 {
		return true, true
	}
	for _, name := range paths {
		a, known := areas(name)
		if !known || a == all {
			return true, true
		}
		if a&areaSite != 0 && (doc.MatchString(name) || measuredPage(name)) {
			continue
		}
		ext := strings.ToLower(path.Ext(name))
		switch {
		case ext == ".go" && anyPrefix(name, "internal/", "cmd/", "ee/", "api/", "web/", "extensions/"):
			scanGo = true
		case anyPrefix(name, "web/", "site/", "docs-site/") && (ext == ".js" || ext == ".mjs" || ext == ".cjs" || ext == ".jsx" || ext == ".ts" || ext == ".tsx" || ext == ".mts" || ext == ".cts"):
			scanJS = true
		default:
			return true, true
		}
	}
	return scanGo, scanJS
}

func writeCodeQL(out io.Writer, paths []string) error {
	goSource, jsSource := codeQL(paths)
	_, err := fmt.Fprintf(out, "go=%t\njs=%t\n", goSource, jsSource)
	return err
}
