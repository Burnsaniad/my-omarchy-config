package sshconfig

import (
	"os"
	"strings"
	"testing"

	"chgh/internal/profiles"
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
