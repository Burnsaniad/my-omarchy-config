package ui

import (
	"context"
	"fmt"
	"strings"
	"time"

	"chgh/internal/gitcfg"
	"chgh/internal/profiles"

	tea "github.com/charmbracelet/bubbletea"
)

type remoteState struct {
	profile       profiles.Profile
	oldURL        string
	newURL        string
	setLocalIdent bool
	errMsg        string
}

type remoteDoneMsg struct {
	err    error
	newURL string
}

func newRemoteState(p profiles.Profile, oldURL string) remoteState {
	newURL, _ := gitcfg.RewriteGitHubRemote(oldURL, p.SSHHostAlias)
	return remoteState{
		profile:       p,
		oldURL:        oldURL,
		newURL:        newURL,
		setLocalIdent: true,
	}
}

func (m Model) updateRemote(msg tea.Msg) (tea.Model, tea.Cmd) {
	kmsg, ok := msg.(tea.KeyMsg)
	if !ok {
		return m, nil
	}
	switch kmsg.String() {
	case "esc", "n":
		m.Screen = ScreenHome
		return m, nil
	case " ":
		m.RemoteState.setLocalIdent = !m.RemoteState.setLocalIdent
	case "enter", "y":
		if m.RemoteState.newURL == "" {
			m.RemoteState.errMsg = "Could not rewrite origin URL"
			return m, nil
		}
		return m, m.runRemoteCmd()
	}
	return m, nil
}

func (m Model) runRemoteCmd() tea.Cmd {
	st := m.RemoteState
	cwd := m.Cwd
	return func() tea.Msg {
		ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		if err := gitcfg.SetRemoteOrigin(ctx, m.Runner, cwd, st.newURL); err != nil {
			return remoteDoneMsg{err: err}
		}
		if st.setLocalIdent {
			if err := gitcfg.SetLocalIdentity(ctx, m.Runner, cwd, st.profile.GitName, st.profile.GitEmail); err != nil {
				return remoteDoneMsg{err: err}
			}
		}
		return remoteDoneMsg{newURL: st.newURL}
	}
}

func (m Model) updateRemoteDone(msg remoteDoneMsg) (tea.Model, tea.Cmd) {
	if msg.err != nil {
		m.RemoteState.errMsg = msg.err.Error()
		return m, nil
	}
	m.Screen = ScreenHome
	m.Toast = fmt.Sprintf("Updated origin remote -> %s", msg.newURL)
	m.ToastIsErr = false
	return m, m.refreshEnvCmd()
}

func (m Model) viewRemote() string {
	var b strings.Builder
	b.WriteString(m.Styles.SectionHdr.Render(fmt.Sprintf("Point repo origin at %s (@%s)", m.RemoteState.profile.Alias, m.RemoteState.profile.GitHubUsername)))
	b.WriteString("\n\n")
	b.WriteString("  Before: " + m.Styles.Muted.Render(m.RemoteState.oldURL) + "\n")
	b.WriteString("  After:  " + m.Styles.Success.Render(m.RemoteState.newURL) + "\n\n")

	box := "[ ]"
	if m.RemoteState.setLocalIdent {
		box = "[x]"
	}
	b.WriteString(fmt.Sprintf("  %s Also set local git user.name (%s) & user.email (%s)\n", box, m.RemoteState.profile.GitName, m.RemoteState.profile.GitEmail))

	if m.RemoteState.errMsg != "" {
		b.WriteString("\n" + m.Styles.Error.Render("✗ "+m.RemoteState.errMsg) + "\n")
	}

	b.WriteString("\n" + m.Styles.Muted.Render("Space toggle local identity · Enter confirm · Esc cancel"))
	return m.Styles.Box.Render(b.String())
}
