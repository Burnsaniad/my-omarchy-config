package sshconfig

import (
	"context"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"chgh/internal/profiles"
	"chgh/internal/runner"
)

func TestUpsertBlockIdempotencyAndBackup(t *testing.T) {
	tmp := t.TempDir()
	t.Setenv("HOME", tmp)

	if err := os.MkdirAll(SSHDir(), 0o700); err != nil {
		t.Fatal(err)
	}
	initial := "Host custom\n  HostName example.com\n"
	if err := os.WriteFile(ConfigPath(), []byte(initial), 0o600); err != nil {
		t.Fatal(err)
	}

	p := profiles.Profile{
		Alias:          "work",
		GitHubUsername: "octowork",
		SSHKeyPath:     "~/.ssh/id_ed25519_work",
		SSHHostAlias:   "github-work",
	}

	if err := UpsertBlock(p); err != nil {
		t.Fatalf("first UpsertBlock failed: %v", err)
	}

	bak, err := os.ReadFile(BackupPath())
	if err != nil {
		t.Fatalf("expected backup file at %s: %v", BackupPath(), err)
	}
	if string(bak) != initial {
		t.Errorf("backup mismatch: got %q, want %q", string(bak), initial)
	}

	// Second upsert must not duplicate.
	if err := UpsertBlock(p); err != nil {
		t.Fatalf("second UpsertBlock failed: %v", err)
	}

	cfgBytes, err := os.ReadFile(ConfigPath())
	if err != nil {
		t.Fatal(err)
	}
	cfg := string(cfgBytes)
	if !strings.Contains(cfg, "Host custom") {
		t.Error("existing unmanaged lines were lost")
	}
	if count := strings.Count(cfg, BlockStart("work")); count != 1 {
		t.Errorf("expected exactly 1 managed block, found %d\n%s", count, cfg)
	}

	// RemoveBlock must remove only the managed block.
	if err := RemoveBlock("work"); err != nil {
		t.Fatalf("RemoveBlock failed: %v", err)
	}
	afterRemove, _ := os.ReadFile(ConfigPath())
	if strings.Contains(string(afterRemove), BlockStart("work")) {
		t.Error("managed block still present after RemoveBlock")
	}
	if !strings.Contains(string(afterRemove), "Host custom") {
		t.Error("unmanaged lines lost after RemoveBlock")
	}
}

func TestCopyToClipboardDoesNotBlockOnDaemonizedChild(t *testing.T) {
	binDir := t.TempDir()
	captured := filepath.Join(binDir, "captured.txt")
	// Simulate wl-copy / xclip: consume stdin, spawn a background child that
	// inherits stdout/stderr and stays alive, then exit 0 immediately.
	script := "#!/bin/sh\ncat > " + captured + "\n(sleep 5) &\nexit 0\n"
	fakeWlCopy := filepath.Join(binDir, "wl-copy")
	if err := os.WriteFile(fakeWlCopy, []byte(script), 0o755); err != nil {
		t.Fatal(err)
	}
	t.Setenv("PATH", binDir+string(os.PathListSeparator)+os.Getenv("PATH"))
	t.Setenv("CHGH_DRY_RUN", "")

	ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
	defer cancel()

	start := time.Now()
	tool, err := CopyToClipboard(ctx, runner.ExecRunner{}, "ssh-ed25519 AAAA test@example")
	elapsed := time.Since(start)
	if err != nil {
		t.Fatalf("CopyToClipboard failed: %v", err)
	}
	if tool != "wl-copy" {
		t.Fatalf("expected tool wl-copy, got %q", tool)
	}
	if elapsed > 2*time.Second {
		t.Fatalf("CopyToClipboard blocked on background child (%v)", elapsed)
	}

	got, err := os.ReadFile(captured)
	if err != nil {
		t.Fatalf("failed reading captured clipboard payload: %v", err)
	}
	if string(got) != "ssh-ed25519 AAAA test@example" {
		t.Fatalf("clipboard payload mismatch: got %q", string(got))
	}
}
