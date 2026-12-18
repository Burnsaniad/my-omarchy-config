package gitcfg

import (
	"os"
	"path/filepath"
	"strings"
	"testing"

	"chgh/internal/profiles"
)

func TestRewriteGitHubRemote(t *testing.T) {
	cases := []struct {
		in   string
		host string
		want string
		ok   bool
	}{
		{"https://github.com/octocat/hello-world", "github-work", "git@github-work:octocat/hello-world.git", true},
		{"https://github.com/octocat/hello-world.git", "github-work", "git@github-work:octocat/hello-world.git", true},
		{"git@github.com:octocat/hello-world", "github-pers", "git@github-pers:octocat/hello-world.git", true},
		{"git@github.com:octocat/hello-world.git", "github-pers", "git@github-pers:octocat/hello-world.git", true},
		{"git@github-work:octocat/hello-world.git", "github-pers", "git@github-pers:octocat/hello-world.git", true},
		{"ssh://git@github.com/octocat/hello-world.git", "github-work", "git@github-work:octocat/hello-world.git", true},
		{"https://gitlab.com/octocat/hello-world.git", "github-work", "", false},
	}

	for _, tc := range cases {
		got, ok := RewriteGitHubRemote(tc.in, tc.host)
		if ok != tc.ok || got != tc.want {
			t.Errorf("RewriteGitHubRemote(%q, %q) = (%q, %v), want (%q, %v)", tc.in, tc.host, got, ok, tc.want, tc.ok)
		}
	}
}

func TestLinkFolderIdempotency(t *testing.T) {
	tmp := t.TempDir()
	t.Setenv("HOME", tmp)

	workDir := filepath.Join(tmp, "code", "work")
	if err := os.MkdirAll(workDir, 0o755); err != nil {
		t.Fatal(err)
	}

	p := profiles.Profile{
		Alias:    "work",
		GitName:  "Jane Work",
		GitEmail: "jane@work.example",
	}

	inc1, norm1, err := LinkFolder("~/code/work", p)
	if err != nil {
		t.Fatalf("first LinkFolder failed: %v", err)
	}
	if !strings.HasSuffix(norm1, "/") {
		t.Errorf("expected trailing slash on normalized dir, got %q", norm1)
	}

	// Second call must be idempotent.
	if _, _, err := LinkFolder(workDir, p); err != nil {
		t.Fatalf("second LinkFolder failed: %v", err)
	}

	incData, err := os.ReadFile(inc1)
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(string(incData), "email = jane@work.example") {
		t.Errorf("unexpected include file contents: %s", string(incData))
	}

	gitCfgData, err := os.ReadFile(GitConfigPath())
	if err != nil {
		t.Fatal(err)
	}
	header := `[includeIf "gitdir:` + norm1 + `"]`
	if count := strings.Count(string(gitCfgData), header); count != 1 {
		t.Errorf("expected 1 includeIf block, got %d:\n%s", count, string(gitCfgData))
	}
}
