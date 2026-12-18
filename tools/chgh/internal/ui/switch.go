package ui

import (
	"context"
	"fmt"
	"strings"
	"time"

	"chgh/internal/gh"
	"chgh/internal/gitcfg"
	"chgh/internal/profiles"
	"chgh/internal/sshconfig"

	tea "github.com/charmbracelet/bubbletea"
)

type stepStatus int

const (
	stepPending stepStatus = iota
	stepRunning
	stepOK
	stepWarn
	stepFail
)

type switchStep struct {
	label  string
	status stepStatus
	detail string
}

type switchState struct {
	profile profiles.Profile
	steps   []switchStep
	done    bool
	failed  bool
}

type switchStepMsg struct {
	index  int
	status stepStatus
	detail string
}

func (m Model) startSwitch(p profiles.Profile) (Model, tea.Cmd) {
	m.SwitchState = switchState{
		profile: p,
		steps: []switchStep{
			{label: fmt.Sprintf("gh auth switch --user %s", p.GitHubUsername), status: stepRunning},
			{label: fmt.Sprintf("git config --global (%s <%s>)", p.GitName, p.GitEmail), status: stepPending},
			{label: fmt.Sprintf("ssh-add %s (optional)", p.SSHKeyPath), status: stepPending},
			{label: "Save active profile", status: stepPending},
		},
	}
	m.Screen = ScreenSwitch
	return m, m.runSwitchStepCmd(0, p)
}

func (m Model) runSwitchStepCmd(idx int, p profiles.Profile) tea.Cmd {
	return func() tea.Msg {
		ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()

		switch idx {
		case 0:
			if err := gh.Switch(ctx, m.Runner, p.GitHubUsername); err != nil {
				return switchStepMsg{index: 0, status: stepFail, detail: err.Error()}
			}
			return switchStepMsg{index: 0, status: stepOK}
		case 1:
			if err := gitcfg.SetGlobalIdentity(ctx, m.Runner, p.GitName, p.GitEmail); err != nil {
				return switchStepMsg{index: 1, status: stepFail, detail: err.Error()}
			}
			return switchStepMsg{index: 1, status: stepOK}
		case 2:
			if err := sshconfig.AddToAgent(ctx, m.Runner, p.SSHKeyPath); err != nil {
				return switchStepMsg{index: 2, status: stepWarn, detail: err.Error()}
			}
			return switchStepMsg{index: 2, status: stepOK}
		case 3:
			m.Store.Active = p.Alias
			if err := profiles.Save(m.Store); err != nil {
				return switchStepMsg{index: 3, status: stepFail, detail: err.Error()}
			}
			return switchStepMsg{index: 3, status: stepOK}
		}
		return switchStepMsg{index: idx, status: stepFail, detail: "unknown step"}
	}
}

func (m Model) updateSwitchStep(msg switchStepMsg) (tea.Model, tea.Cmd) {
	if msg.index < 0 || msg.index >= len(m.SwitchState.steps) {
		return m, nil
	}
	m.SwitchState.steps[msg.index].status = msg.status
	m.SwitchState.steps[msg.index].detail = msg.detail

	if msg.status == stepFail {
		m.SwitchState.done = true
		m.SwitchState.failed = true
		return m, nil
	}

	next := msg.index + 1
	if next < len(m.SwitchState.steps) {
		m.SwitchState.steps[next].status = stepRunning
		return m, m.runSwitchStepCmd(next, m.SwitchState.profile)
	}

	// All steps finished cleanly: return to home with toast.
	m.SwitchState.done = true
	m.Screen = ScreenHome
	m.Toast = fmt.Sprintf("Switched to %s (@%s)", m.SwitchState.profile.Alias, m.SwitchState.profile.GitHubUsername)
	m.ToastIsErr = false
	return m, m.refreshEnvCmd()
}

func (m Model) updateSwitch(msg tea.Msg) (tea.Model, tea.Cmd) {
	kmsg, ok := msg.(tea.KeyMsg)
	if !ok {
		return m, nil
	}
	if m.SwitchState.done && (kmsg.String() == "enter" || kmsg.String() == "esc" || kmsg.String() == "q") {
		m.Screen = ScreenHome
		return m, m.refreshEnvCmd()
	}
	return m, nil
}

func (m Model) viewSwitch() string {
	var b strings.Builder
	b.WriteString(m.Styles.SectionHdr.Render(fmt.Sprintf("Switching to %s (@%s)", m.SwitchState.profile.Alias, m.SwitchState.profile.GitHubUsername)))
	b.WriteString("\n\n")

	for _, st := range m.SwitchState.steps {
		var icon string
		switch st.status {
		case stepPending:
			icon = m.Styles.Muted.Render("○")
		case stepRunning:
			icon = m.Spinner.View()
		case stepOK:
			icon = m.Styles.Success.Render("✓")
		case stepWarn:
			icon = m.Styles.Warning.Render("!")
		case stepFail:
			icon = m.Styles.Error.Render("✗")
		}
		line := fmt.Sprintf("  %s %s", icon, st.label)
		if st.detail != "" {
			line += "\n    " + m.Styles.Muted.Render(st.detail)
		}
		b.WriteString(line + "\n")
	}

	if m.SwitchState.failed {
		b.WriteString("\n" + m.Styles.Error.Render("Switch failed.") + " Press Enter or Esc to return.\n")
	}
	return m.Styles.Box.Render(b.String())
}
