package ui

import (
	"context"
	"fmt"
	"strings"
	"time"

	"chgh/internal/gh"
	"chgh/internal/profiles"
	"chgh/internal/sshconfig"

	tea "github.com/charmbracelet/bubbletea"
)

type deleteState struct {
	profile     profiles.Profile
	deleteKeys  bool
	ghLogout    bool
	cursor      int // 0: deleteKeys, 1: ghLogout
	running     bool
}

type deleteDoneMsg struct {
	err   error
	alias string
}

func (m Model) updateDelete(msg tea.Msg) (tea.Model, tea.Cmd) {
	kmsg, ok := msg.(tea.KeyMsg)
	if !ok || m.DeleteState.running {
		return m, nil
	}

	switch kmsg.String() {
	case "esc", "n":
		m.Screen = ScreenHome
		return m, nil
	case "up", "k":
		if m.DeleteState.cursor > 0 {
			m.DeleteState.cursor--
		}
	case "down", "j":
		if m.DeleteState.cursor < 1 {
			m.DeleteState.cursor++
		}
	case " ":
		if m.DeleteState.cursor == 0 {
			m.DeleteState.deleteKeys = !m.DeleteState.deleteKeys
		} else {
			m.DeleteState.ghLogout = !m.DeleteState.ghLogout
		}
	case "enter", "y":
		m.DeleteState.running = true
		return m, m.runDeleteCmd()
	}
	return m, nil
}

func (m Model) runDeleteCmd() tea.Cmd {
	st := m.DeleteState
	return func() tea.Msg {
		if err := sshconfig.RemoveBlock(st.profile.Alias); err != nil {
			return deleteDoneMsg{err: err, alias: st.profile.Alias}
		}
		if st.deleteKeys {
			if err := sshconfig.DeleteKeys(st.profile.SSHKeyPath); err != nil {
				return deleteDoneMsg{err: err, alias: st.profile.Alias}
			}
		}
		if st.ghLogout {
			ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
			defer cancel()
			_ = gh.Logout(ctx, m.Runner, st.profile.GitHubUsername)
		}
		m.Store.Remove(st.profile.Alias)
		if err := profiles.Save(m.Store); err != nil {
			return deleteDoneMsg{err: err, alias: st.profile.Alias}
		}
		return deleteDoneMsg{alias: st.profile.Alias}
	}
}

func (m Model) updateDeleteDone(msg deleteDoneMsg) (tea.Model, tea.Cmd) {
	m.Screen = ScreenHome
	if msg.err != nil {
		m.Toast = msg.err.Error()
		m.ToastIsErr = true
		return m, nil
	}
	if m.Cursor >= len(m.Store.Profiles) && m.Cursor > 0 {
		m.Cursor = len(m.Store.Profiles) - 1
	}
	m.Toast = fmt.Sprintf("Deleted profile %q", msg.alias)
	m.ToastIsErr = false
	return m, m.refreshEnvCmd()
}

func (m Model) viewDelete() string {
	var b strings.Builder
	b.WriteString(m.Styles.Error.Render(fmt.Sprintf("Delete profile %q (@%s)?", m.DeleteState.profile.Alias, m.DeleteState.profile.GitHubUsername)))
	b.WriteString("\n\n")
	b.WriteString("This removes the profile and its managed ~/.ssh/config block.\n\n")

	opts := []struct {
		label   string
		checked bool
	}{
		{"Also delete SSH key files (" + m.DeleteState.profile.SSHKeyPath + ")", m.DeleteState.deleteKeys},
		{"Also run gh auth logout for @" + m.DeleteState.profile.GitHubUsername, m.DeleteState.ghLogout},
	}
	for i, o := range opts {
		box := "[ ]"
		if o.checked {
			box = "[x]"
		}
		line := fmt.Sprintf("  %s %s", box, o.label)
		if i == m.DeleteState.cursor {
			line = m.Styles.SelectedRow.Render(line)
		}
		b.WriteString(line + "\n")
	}

	b.WriteString("\n")
	b.WriteString(m.Styles.Muted.Render("Space toggle · Enter/y confirm · Esc/n cancel"))
	return m.Styles.Box.Render(b.String())
}
