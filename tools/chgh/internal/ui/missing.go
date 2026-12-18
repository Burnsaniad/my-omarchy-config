package ui

import (
	"fmt"
	"strings"

	tea "github.com/charmbracelet/bubbletea"
)

func (m Model) updateMissingDeps(msg tea.Msg) (tea.Model, tea.Cmd) {
	if kmsg, ok := msg.(tea.KeyMsg); ok {
		switch kmsg.String() {
		case "q", "esc", "enter":
			return m, tea.Quit
		}
	}
	return m, nil
}

func (m Model) viewMissingDeps() string {
	var b strings.Builder
	b.WriteString(m.Styles.Error.Render("Missing Required Tools"))
	b.WriteString("\n\n")
	b.WriteString("chgh requires git, ssh, ssh-keygen, and GitHub CLI (gh >= 2.40):\n\n")

	for _, dep := range m.MissingDeps {
		b.WriteString(fmt.Sprintf("  %s %s: %s\n", m.Styles.Error.Render("✗"), dep.Name, dep.Reason))
		b.WriteString("    " + m.Styles.Muted.Render("→ "+dep.InstallHint) + "\n")
	}

	b.WriteString("\n" + m.Styles.Muted.Render("Press Enter, q, or Esc to exit"))
	return m.Styles.Box.Render(b.String())
}
