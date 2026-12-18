package doctor

import (
	"context"
	"errors"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"chgh/internal/profiles"
	"chgh/internal/runner"
	"chgh/internal/sshconfig"
)

type mockRunner struct {
	lookPathErr map[string]error
	responses   map[string]runner.Result
	errs        map[string]error
}

func (m *mockRunner) Run(_ context.Context, name string, args ...string) (runner.Result, error) {
	key := name + " " + strings.Join(args, " ")
	if res, ok := m.responses[key]; ok {
		return res, m.errs[key]
	}
	return runner.Result{}, nil
}

func (m *mockRunner) RunInDir(ctx context.Context, _ string, name string, args ...string) (runner.Result, error) {
	return m.Run(ctx, name, args...)
}

func (m *mockRunner) RunWithStdin(ctx context.Context, _ string, name string, args ...string) (runner.Result, error) {
	return m.Run(ctx, name, args...)
}

func (m *mockRunner) LookPath(file string) (string, error) {
	if err, ok := m.lookPathErr[file]; ok {
		return "", err
	}
	return "/usr/bin/" + file, nil
}

func TestDoctorChecksAndAutoFix(t *testing.T) {
	tmp := t.TempDir()
	t.Setenv("HOME", tmp)

	// Create a key with overly broad permissions (0644) and omit the SSH block.
	sshDir := filepath.Join(tmp, ".ssh")
	if err := os.MkdirAll(sshDir, 0o700); err != nil {
		t.Fatal(err)
	}
	keyPath := filepath.Join(sshDir, "id_ed25519_work")
	if err := os.WriteFile(keyPath, []byte("FAKE-PRIVATE-KEY"), 0o644); err != nil {
		t.Fatal(err)
	}

	store := &profiles.Store{
		Active: "work",
		Profiles: []profiles.Profile{
			{
				Alias:          "work",
				GitHubUsername: "octowork",
				GitName:        "Jane",
				GitEmail:       "jane@work.example",
				SSHKeyPath:     "~/.ssh/id_ed25519_work",
				SSHHostAlias:   "github-work",
			},
		},
	}

	mr := &mockRunner{
		responses: map[string]runner.Result{
			"gh --version": {Stdout: "gh version 2.45.0 (2024-01-01)"},
			"gh auth status --hostname github.com": {
				Stdout: "github.com\n  ✓ Logged in to github.com account octowork (keyring)\n  - Active account: true\n",
			},
			"ssh -o BatchMode=yes -o ConnectTimeout=5 -T git@github-work": {
				Stderr:   "Hi octowork! You've successfully authenticated, but GitHub does not provide shell access.",
				ExitCode: 1,
			},
			"git config --global --get user.name":  {Stdout: "Jane\n"},
			"git config --global --get user.email": {Stdout: "jane@work.example\n"},
		},
		errs: map[string]error{
			"ssh -o BatchMode=yes -o ConnectTimeout=5 -T git@github-work": errors.New("exit status 1"),
		},
	}

	results := RunAll(context.Background(), mr, store)

	var foundBroadPerm, foundMissingBlock bool
	for _, r := range results {
		if r.FixKind == FixChmodKey && r.Status == StatusFail {
			foundBroadPerm = true
		}
		if r.FixKind == FixSSHBlock && r.Status == StatusFail {
			foundMissingBlock = true
		}
	}
	if !foundBroadPerm || !foundMissingBlock {
		t.Fatalf("expected broad perm and missing block failures, got: %+v", results)
	}

	actions := AutoFix(store, results)
	if len(actions) != 2 {
		t.Fatalf("expected 2 auto-fix actions, got %v", actions)
	}

	info, err := os.Stat(keyPath)
	if err != nil {
		t.Fatal(err)
	}
	if info.Mode().Perm() != 0o600 {
		t.Errorf("expected key chmod 0600, got %04o", info.Mode().Perm())
	}
	hasBlock, err := sshconfig.HasBlock("work")
	if err != nil || !hasBlock {
		t.Errorf("expected SSH block to exist after AutoFix (err=%v, hasBlock=%v)", err, hasBlock)
	}
}
