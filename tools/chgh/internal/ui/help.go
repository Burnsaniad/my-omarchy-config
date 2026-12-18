package ui

import (
	"strings"

	tea "github.com/charmbracelet/bubbletea"
)

func (m Model) updateHelp(msg tea.Msg) (tea.Model, tea.Cmd) {
	if kmsg, ok := msg.(tea.KeyMsg); ok {
		switch kmsg.String() {
		case "esc", "q", "enter", "?":
			m.Screen = ScreenHome
			return m, nil
		}
	}
	return m, nil
}

func (m Model) viewHelp() string {
	var b strings.Builder
	b.WriteString(m.Styles.SectionHdr.Render("chgh — Keybindings & Quick Reference"))
	b.WriteString("\n\n")

	rows := [][2]string{
		{"↑/↓ or j/k", "Move selection"},
		{"Enter", "Switch active GitHub account (gh + git + ssh-agent)"},
		{"a", "Add a new GitHub account (key, SSH config, gh login)"},
		{"e", "Edit selected profile"},
		{"d", "Delete selected profile"},
		{"r", "Point current repo's origin remote at selected account"},
		{"l", "Link a folder to selected account via git includeIf"},
		{"c", "Copy selected account's public SSH key to clipboard"},
		{"t", "Re-test SSH authentication for selected account"},
		{"x", "Run diagnostics (Doctor)"},
		{"i", "Import already logged-in gh accounts (when available)"},
		{"?", "Toggle this help screen"},
		{"q / Esc", "Quit"},
	}

	for _, r := range rows {
		b.WriteString("  " + m.Styles.KeyHint.Render(padRight(r[0], 14)) + " " + r[1] + "\n")
	}

	b.WriteString("\n" + m.Styles.Muted.Render("CLI shortcuts: chgh <alias> · chgh --version · chgh --help"))
	b.WriteString("\n" + m.Styles.Muted.Render("Press Esc, Enter, or ? to return"))
	return m.Styles.Box.Render(b.String())
}

func padRight(s string, width int) string {
	if len(s) >= width {
		return s
	}
	return s + strings.Repeat(" ", width-len(s))
}
