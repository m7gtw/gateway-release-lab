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
			Services map[string]struct {
				Image string
				Ports []string
			}
			Steps []struct {
				Name string
				Uses string
				With map[string]string
				Env  map[string]string
			}
		}
	}
	if err := yaml.Unmarshal(source, &workflow); err != nil {
		t.Fatal(err)
	}
	for _, name := range []string{"go", "postgres", "guards"} {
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
			if name == "guards" && step.With["services"] != "" {
				t.Error("guards must not pull the four-service matrix")
			}
		}
		if setups != 1 {
			t.Errorf("%s has %d setup steps", name, setups)
		}
	}
	guards := workflow.Jobs["guards"]
	database := guards.Services["postgres"]
	compose, err := os.ReadFile("../../deploy/validation/test-services/compose.yaml")
	if err != nil {
		t.Fatal(err)
	}
	if len(guards.Services) != 1 || !slices.Equal(database.Ports, []string{"127.0.0.1::5432"}) ||
		!strings.Contains(database.Image, "@sha256:") || !strings.Contains(string(compose), "${GATEWAY_TEST_POSTGRES_IMAGE:-"+database.Image+"}") {
		t.Fatal("guards need the common pinned PostgreSQL image on a disposable loopback port")
	}
	for _, step := range guards.Steps {
		if step.Name == "scripts/ci/go.sh guards" && step.Env["CI_GUARD_POSTGRES"] == "${{ job.services.postgres.id }}" {
			return
		}
	}
	t.Fatal("guards must obtain their database from the job-owned container")
}
