package profiles

import (
	"os"
	"path/filepath"
	"testing"
)

func TestSaveLoadAndPermissions(t *testing.T) {
	tmp := t.TempDir()
	t.Setenv("HOME", tmp)
	t.Setenv("XDG_CONFIG_HOME", "")

	store := &Store{
		Active: "work",
		Profiles: []Profile{
			{
				Alias:          "work",
				GitHubUsername: "octowork",
				GitName:        "Jane Work",
				GitEmail:       "jane@work.example",
				SSHKeyPath:     DefaultSSHKeyPath("work"),
				SSHHostAlias:   DefaultSSHHostAlias("work"),
			},
		},
	}

	if err := Save(store); err != nil {
		t.Fatalf("Save failed: %v", err)
	}

	dirInfo, err := os.Stat(ConfigDir())
	if err != nil {
		t.Fatalf("Stat config dir: %v", err)
	}
	if dirInfo.Mode().Perm() != 0o700 {
		t.Errorf("expected config dir perm 0700, got %04o", dirInfo.Mode().Perm())
	}

	fileInfo, err := os.Stat(ProfilesPath())
	if err != nil {
		t.Fatalf("Stat profiles.json: %v", err)
	}
	if fileInfo.Mode().Perm() != 0o600 {
		t.Errorf("expected profiles.json perm 0600, got %04o", fileInfo.Mode().Perm())
	}

	loaded, err := Load()
	if err != nil {
		t.Fatalf("Load failed: %v", err)
	}
	if loaded.Active != "work" || len(loaded.Profiles) != 1 || loaded.Profiles[0].GitEmail != "jane@work.example" {
		t.Fatalf("unexpected loaded store: %+v", loaded)
	}
}

func TestXDGConfigHomeAndDryRun(t *testing.T) {
	tmp := t.TempDir()
	xdg := filepath.Join(tmp, "custom-xdg")
	t.Setenv("HOME", tmp)
	t.Setenv("XDG_CONFIG_HOME", xdg)
	t.Setenv("CHGH_DRY_RUN", "1")

	store := &Store{Active: "p1", Profiles: []Profile{{Alias: "p1", GitHubUsername: "u1", GitName: "n1", GitEmail: "u1@example.com"}}}
	if err := Save(store); err != nil {
		t.Fatalf("Save in dry-run failed: %v", err)
	}
	if _, err := os.Stat(filepath.Join(xdg, "chgh", "profiles.json")); !os.IsNotExist(err) {
		t.Fatalf("expected no file written in CHGH_DRY_RUN=1")
	}
}

func TestValidation(t *testing.T) {
	existing := []Profile{{Alias: "work"}}
	if err := ValidateAlias("bad alias!", existing, ""); err == nil {
		t.Error("expected error for invalid alias characters")
	}
	if err := ValidateAlias("work", existing, ""); err == nil {
		t.Error("expected error for duplicate alias")
	}
	if err := ValidateAlias("work", existing, "work"); err != nil {
		t.Errorf("expected edit of same alias to pass, got %v", err)
	}
	if err := ValidateAlias("personal_1", existing, ""); err != nil {
		t.Errorf("expected valid alias to pass, got %v", err)
	}
	if err := ValidateEmail("not-an-email"); err == nil {
		t.Error("expected error for invalid email")
	}
	if err := ValidateEmail("a@b.com"); err != nil {
		t.Errorf("expected valid email to pass, got %v", err)
	}
}
