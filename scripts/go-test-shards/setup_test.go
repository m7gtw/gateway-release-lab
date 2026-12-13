package main

import (
	"os"
	"slices"
	"strings"
	"testing"

	"go.yaml.in/yaml/v3"
)

// Unit runs the portable Kubernetes renders in internal/deploytest. The
// PostgreSQL matrix runs database packages and needs only the owned services.
func TestWorkflowInstallsRenderToolsInUnit(t *testing.T) {
	source, err := os.ReadFile("../../.github/workflows/ci.yml")
	if err != nil {
		t.Fatal(err)
	}
	var workflow struct {
		Jobs map[string]struct {
			Steps []struct {
				Uses string
				With map[string]string
			}
		}
	}
	if err := yaml.Unmarshal(source, &workflow); err != nil {
		t.Fatal(err)
	}
	for _, name := range []string{"go", "postgres"} {
		setups := 0
		for _, step := range workflow.Jobs[name].Steps {
			if step.Uses != "./.github/actions/setup" {
				continue
			}
			setups++
			tools := strings.Fields(step.With["tools"])
			for _, tool := range []string{"helm", "kubectl"} {
				if slices.Contains(tools, tool) != (name == "go") {
					t.Errorf("%s setup has unexpected tools: %q", name, tools)
				}
			}
			if name == "postgres" && step.With["services"] != "true" {
				t.Error("PostgreSQL shards need the real database services")
			}
		}
		if setups != 1 {
			t.Errorf("%s has %d setup steps", name, setups)
		}
	}
}
