package ui

import (
	"context"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"chgh/internal/profiles"
	"chgh/internal/runner"

	tea "github.com/charmbracelet/bubbletea"
)

type recordingRunner struct {
	calls []string
}

func (r *recordingRunner) Run(_ context.Context, name string, args ...string) (runner.Result, error) {
	r.calls = append(r.calls, name+" "+strings.Join(args, " "))
	return runner.Result{}, nil
}

func (r *recordingRunner) RunInDir(ctx context.Context, _ string, name string, args ...string) (runner.Result, error) {
	return r.Run(ctx, name, args...)
}

func (r *recordingRunner) RunWithStdin(ctx context.Context, _ string, name string, args ...string) (runner.Result, error) {
	return r.Run(ctx, name, args...)
}

func (r *recordingRunner) LookPath(file string) (string, error) {
	return "/usr/bin/" + file, nil
}

func keyRune(s string) tea.KeyMsg {
	return tea.KeyMsg{Type: tea.KeyRunes, Runes: []rune(s)}
}

func TestHomeEmptyStateAndNavigation(t *testing.T) {
	tmp := t.TempDir()
	t.Setenv("HOME", tmp)

	m := NewModel(&recordingRunner{}, &profiles.Store{}, tmp)
	view := m.View()
	if !strings.Contains(view, "press") && !strings.Contains(view, "add your first account") {
		t.Errorf("expected empty state message, got:\n%s", view)
	}

	// Add two profiles and test j/k navigation.
	m.Store.Profiles = []profiles.Profile{
		{Alias: "work", GitHubUsername: "u1", GitEmail: "u1@example.com"},
		{Alias: "personal", GitHubUsername: "u2", GitEmail: "u2@example.com"},
	}
	next, _ := m.Update(keyRune("j"))
	m = next.(Model)
	if m.Cursor != 1 {
		t.Fatalf("expected cursor 1 after j, got %d", m.Cursor)
	}
	next, _ = m.Update(keyRune("k"))
	m = next.(Model)
	if m.Cursor != 0 {
		t.Fatalf("expected cursor 0 after k, got %d", m.Cursor)
	}
}

func TestAddFormValidation(t *testing.T) {
	tmp := t.TempDir()
	t.Setenv("HOME", tmp)

	m := NewModel(&recordingRunner{}, &profiles.Store{}, tmp)
	next, _ := m.Update(keyRune("a"))
	m = next.(Model)
	if m.Screen != ScreenForm {
		t.Fatalf("expected ScreenForm, got %v", m.Screen)
	}

	// Enter invalid alias "Bad Alias" and jump to last field to submit.
	m.FormState.inputs[fieldAlias].SetValue("Bad Alias")
	m.FormState.focus = fieldGitEmail
	next, _ = m.Update(tea.KeyMsg{Type: tea.KeyEnter})
	m = next.(Model)

	if m.Screen != ScreenForm {
		t.Fatalf("expected to stay on ScreenForm on validation error")
	}
	if !strings.Contains(m.View(), "alias must match") {
		t.Errorf("expected alias validation error in view, got:\n%s", m.View())
	}
}

func TestDeleteConfirmation(t *testing.T) {
	tmp := t.TempDir()
	t.Setenv("HOME", tmp)

	store := &profiles.Store{
		Active: "work",
		Profiles: []profiles.Profile{
			{Alias: "work", GitHubUsername: "octowork", GitEmail: "w@example.com", SSHKeyPath: "~/.ssh/id_ed25519_work"},
		},
	}
	m := NewModel(&recordingRunner{}, store, tmp)

	next, _ := m.Update(keyRune("d"))
	m = next.(Model)
	if m.Screen != ScreenDelete {
		t.Fatalf("expected ScreenDelete, got %v", m.Screen)
	}
	if !strings.Contains(m.View(), "Delete profile \"work\"") {
		t.Errorf("expected delete prompt in view, got:\n%s", m.View())
	}

	// Toggle first checkbox with space.
	next, _ = m.Update(tea.KeyMsg{Type: tea.KeySpace})
	m = next.(Model)
	if !m.DeleteState.deleteKeys {
		t.Error("expected deleteKeys checkbox to be toggled on")
	}

	// Cancel with Esc.
	next, _ = m.Update(tea.KeyMsg{Type: tea.KeyEsc})
	m = next.(Model)
	if m.Screen != ScreenHome {
		t.Fatalf("expected ScreenHome after Esc, got %v", m.Screen)
	}
	if len(m.Store.Profiles) != 1 {
		t.Errorf("expected profile not to be deleted on Esc")
	}
}

func TestSwitchStepOrdering(t *testing.T) {
	tmp := t.TempDir()
	t.Setenv("HOME", tmp)
	t.Setenv("XDG_CONFIG_HOME", "")
	t.Setenv("SSH_AUTH_SOCK", "/tmp/fake-agent.sock")

	rr := &recordingRunner{}
	store := &profiles.Store{
		Profiles: []profiles.Profile{
			{
				Alias:          "work",
				GitHubUsername: "octowork",
				GitName:        "Jane Work",
				GitEmail:       "jane@work.example",
				SSHKeyPath:     "~/.ssh/id_ed25519_work",
				SSHHostAlias:   "github-work",
			},
		},
	}
	m := NewModel(rr, store, tmp)

	next, cmd := m.Update(tea.KeyMsg{Type: tea.KeyEnter})
	m = next.(Model)
	if m.Screen != ScreenSwitch {
		t.Fatalf("expected ScreenSwitch, got %v", m.Screen)
	}

	// Drive all 4 switch steps to completion.
	for i := 0; i < 4 && cmd != nil; i++ {
		msg := cmd()
		next, cmd = m.Update(msg)
		m = next.(Model)
	}

	if m.Screen != ScreenHome {
		t.Fatalf("expected ScreenHome after switch completed, got %v (failed=%v, steps=%+v)", m.Screen, m.SwitchState.failed, m.SwitchState.steps)
	}
	if m.Store.Active != "work" {
		t.Errorf("expected active profile 'work', got %q", m.Store.Active)
	}

	wantOrder := []string{
		"gh auth switch --hostname github.com --user octowork",
		"git config --global user.name Jane Work",
		"git config --global user.email jane@work.example",
		"ssh-add ",
	}
	if len(rr.calls) != len(wantOrder) {
		t.Fatalf("expected %d runner calls, got %d: %v", len(wantOrder), len(rr.calls), rr.calls)
	}
	for i, prefix := range wantOrder {
		if !strings.HasPrefix(rr.calls[i], prefix) {
			t.Errorf("step %d: got %q, want prefix %q", i, rr.calls[i], prefix)
		}
	}
}

func TestAddSSHBlockCopiesAsync(t *testing.T) {
	tmp := t.TempDir()
	t.Setenv("HOME", tmp)
	t.Setenv("CHGH_DRY_RUN", "")

	keyPath := filepath.Join(tmp, ".ssh", "id_ed25519_work")
	if err := os.MkdirAll(filepath.Dir(keyPath), 0o700); err != nil {
		t.Fatal(err)
	}
	wantPub := "ssh-ed25519 AAAATEST work@example.com"
	if err := os.WriteFile(keyPath+".pub", []byte(wantPub+"\n"), 0o644); err != nil {
		t.Fatal(err)
	}

	rr := &recordingRunner{}
	m := NewModel(rr, &profiles.Store{}, tmp)
	m.Screen = ScreenAddProgress
	p := profiles.Profile{
		Alias:          "work",
		GitHubUsername: "octowork",
		GitEmail:       "work@example.com",
		SSHKeyPath:     keyPath,
		SSHHostAlias:   "github-work",
	}
	m.AddState = addProgressState{profile: p, step: addStepSSHConfig}

	msg := m.runAddSSHBlockCmd(p)()
	blockMsg, ok := msg.(addSSHBlockMsg)
	if !ok {
		t.Fatalf("expected addSSHBlockMsg, got %T", msg)
	}
	if blockMsg.err != nil {
		t.Fatalf("unexpected error: %v", blockMsg.err)
	}
	if blockMsg.pubKey != wantPub {
		t.Fatalf("expected pubKey %q, got %q", wantPub, blockMsg.pubKey)
	}
	if len(rr.calls) == 0 {
		t.Fatalf("expected clipboard copy to run inside runAddSSHBlockCmd")
	}

	callsBeforeUpdate := len(rr.calls)
	next, _ := m.Update(blockMsg)
	m = next.(Model)
	if len(rr.calls) != callsBeforeUpdate {
		t.Fatalf("updateAddSSHBlock executed runner synchronously during Update")
	}
	if m.AddState.step != addStepWaitUpload {
		t.Fatalf("expected addStepWaitUpload, got %v", m.AddState.step)
	}
	if m.AddState.pubKey != wantPub {
		t.Fatalf("expected state pubKey %q, got %q", wantPub, m.AddState.pubKey)
	}
	if !strings.Contains(m.AddState.clipMsg, "Copied to clipboard") {
		t.Fatalf("expected clipboard toast message, got %q", m.AddState.clipMsg)
	}
}
