package ui

import (
	"fmt"
	"strings"

	"chgh/internal/gitcfg"
	"chgh/internal/profiles"

	"github.com/charmbracelet/bubbles/textinput"
	tea "github.com/charmbracelet/bubbletea"
)

type linkState struct {
	profile profiles.Profile
	input   textinput.Model
	done    bool
	result  string
	errMsg  string
}

type linkDoneMsg struct {
	includePath string
	normDir     string
	err         error
}

func newLinkState(p profiles.Profile, cwd string) linkState {
	ti := textinput.New()
	ti.SetValue(profiles.ContractHome(cwd))
	ti.Focus()
	ti.CharLimit = 256
	ti.Width = 50
	return linkState{
		profile: p,
		input:   ti,
	}
}

func (m Model) updateLink(msg tea.Msg) (tea.Model, tea.Cmd) {
	if kmsg, ok := msg.(tea.KeyMsg); ok {
		switch kmsg.String() {
		case "esc":
			m.Screen = ScreenHome
			return m, nil
		case "enter":
			if m.LinkState.done {
				m.Screen = ScreenHome
				return m, nil
			}
			dir := strings.TrimSpace(m.LinkState.input.Value())
			return m, m.runLinkCmd(dir, m.LinkState.profile)
		}
	}

	var cmd tea.Cmd
	m.LinkState.input, cmd = m.LinkState.input.Update(msg)
	return m, cmd
}

func (m Model) runLinkCmd(dir string, p profiles.Profile) tea.Cmd {
	return func() tea.Msg {
		inc, norm, err := gitcfg.LinkFolder(dir, p)
		return linkDoneMsg{includePath: inc, normDir: norm, err: err}
	}
}

func (m Model) updateLinkDone(msg linkDoneMsg) (tea.Model, tea.Cmd) {
	if msg.err != nil {
		m.LinkState.errMsg = msg.err.Error()
		return m, nil
	}
	m.LinkState.done = true
	m.LinkState.errMsg = ""
	m.LinkState.result = fmt.Sprintf("Linked %s -> %s", msg.normDir, msg.includePath)
	m.Toast = m.LinkState.result
	m.ToastIsErr = false
	return m, nil
}

func (m Model) viewLink() string {
	var b strings.Builder
	b.WriteString(m.Styles.SectionHdr.Render(fmt.Sprintf("Link folder to %s (%s)", m.LinkState.profile.Alias, m.LinkState.profile.GitEmail)))
	b.WriteString("\n\n")
	b.WriteString("Directory (git repos inside will automatically use this git identity):\n\n")
	b.WriteString("  " + m.LinkState.input.View() + "\n\n")

	if m.LinkState.errMsg != "" {
		b.WriteString(m.Styles.Error.Render("✗ "+m.LinkState.errMsg) + "\n\n")
	}
	if m.LinkState.done {
		b.WriteString(m.Styles.Success.Render("✓ "+m.LinkState.result) + "\n\n")
		b.WriteString(m.Styles.Muted.Render("Press Enter or Esc to return"))
	} else {
		b.WriteString(m.Styles.Muted.Render("Enter apply · Esc cancel"))
	}
	return m.Styles.Box.Render(b.String())
}
