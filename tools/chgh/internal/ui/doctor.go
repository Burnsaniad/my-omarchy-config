package ui

import (
	"context"
	"fmt"
	"strings"
	"time"

	"chgh/internal/doctor"

	tea "github.com/charmbracelet/bubbletea"
)

type doctorState struct {
	running bool
	results []doctor.CheckResult
	toast   string
}

func (m Model) runDoctorCmd() tea.Cmd {
	return func() tea.Msg {
		ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
		defer cancel()
		return doctorDoneMsg{results: doctor.RunAll(ctx, m.Runner, m.Store)}
	}
}

func (m Model) runDoctorFixCmd() tea.Cmd {
	results := append([]doctor.CheckResult(nil), m.DoctorState.results...)
	return func() tea.Msg {
		actions := doctor.AutoFix(m.Store, results)
		ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
		defer cancel()
		fresh := doctor.RunAll(ctx, m.Runner, m.Store)
		toast := "Nothing fixable found"
		if len(actions) > 0 {
			toast = "Fixed: " + strings.Join(actions, "; ")
		}
		return doctorDoneMsg{results: fresh, toast: toast}
	}
}

func (m Model) updateDoctorDone(msg doctorDoneMsg) (tea.Model, tea.Cmd) {
	m.DoctorState.running = false
	m.DoctorState.results = msg.results
	if msg.toast != "" {
		m.DoctorState.toast = msg.toast
	}
	return m, nil
}

func (m Model) updateDoctor(msg tea.Msg) (tea.Model, tea.Cmd) {
	kmsg, ok := msg.(tea.KeyMsg)
	if !ok {
		return m, nil
	}
	switch kmsg.String() {
	case "esc", "q", "enter":
		m.Screen = ScreenHome
		return m, m.refreshEnvCmd()
	case "r":
		m.DoctorState.running = true
		m.DoctorState.toast = ""
		return m, m.runDoctorCmd()
	case "f":
		m.DoctorState.running = true
		return m, m.runDoctorFixCmd()
	}
	return m, nil
}

func (m Model) viewDoctor() string {
	var b strings.Builder
	b.WriteString(m.Styles.SectionHdr.Render("chgh Doctor"))
	b.WriteString("\n\n")

	if m.DoctorState.running {
		b.WriteString(m.Spinner.View() + " Running diagnostics...\n")
		return m.Styles.Box.Render(b.String())
	}

	hasFixable := false
	for _, r := range m.DoctorState.results {
		var icon string
		switch r.Status {
		case doctor.StatusPass:
			icon = m.Styles.Success.Render("✓")
		case doctor.StatusWarn:
			icon = m.Styles.Warning.Render("!")
		case doctor.StatusFail:
			icon = m.Styles.Error.Render("✗")
		}
		b.WriteString(fmt.Sprintf("  %s %s: %s\n", icon, r.Name, r.Message))
		if r.Status != doctor.StatusPass && r.FixHint != "" {
			b.WriteString("    " + m.Styles.Muted.Render("→ "+r.FixHint) + "\n")
		}
		if r.Fixable {
			hasFixable = true
		}
	}

	if m.DoctorState.toast != "" {
		b.WriteString("\n" + m.Styles.Success.Render("✓ "+m.DoctorState.toast) + "\n")
	}

	var hints []string
	if hasFixable {
		hints = append(hints, m.Styles.KeyHint.Render("f")+" auto-fix")
	}
	hints = append(hints, m.Styles.KeyHint.Render("r")+" re-run", m.Styles.KeyHint.Render("Enter/Esc")+" back")
	b.WriteString("\n" + strings.Join(hints, " · "))
	return m.Styles.Box.Render(b.String())
}
