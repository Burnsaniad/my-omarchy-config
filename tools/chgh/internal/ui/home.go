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
	"github.com/charmbracelet/lipgloss"
)

func (m Model) updateHome(msg tea.Msg) (tea.Model, tea.Cmd) {
	kmsg, ok := msg.(tea.KeyMsg)
	if !ok {
		return m, nil
	}

	switch kmsg.String() {
	case "q", "esc":
		return m, tea.Quit

	case "?":
		m.Screen = ScreenHelp
		return m, nil

	case "up", "k":
		if m.Cursor > 0 {
			m.Cursor--
		}
		return m, nil

	case "down", "j":
		if m.Cursor < len(m.Store.Profiles)-1 {
			m.Cursor++
		}
		return m, nil

	case "a":
		m.FormState = newAddFormState()
		m.Screen = ScreenForm
		return m, nil

	case "i":
		if len(m.GHAccounts) > 0 {
			return m.importGHAccounts()
		}
		return m, nil

	case "x":
		m.Screen = ScreenDoctor
		m.DoctorState = doctorState{running: true}
		return m, m.runDoctorCmd()

	case "enter":
		p := m.selectedProfile()
		if p == nil {
			return m, nil
		}
		return m.startSwitch(*p)

	case "e":
		p := m.selectedProfile()
		if p == nil {
			return m, nil
		}
		m.FormState = newEditFormState(*p)
		m.Screen = ScreenForm
		return m, nil

	case "d":
		p := m.selectedProfile()
		if p == nil {
			return m, nil
		}
		m.DeleteState = deleteState{profile: *p}
		m.Screen = ScreenDelete
		return m, nil

	case "r":
		p := m.selectedProfile()
		if p == nil {
			return m, nil
		}
		if m.RepoStatus == nil || !m.RepoStatus.IsGitHub {
			m.Toast = "Not inside a GitHub git repository with an origin remote"
			m.ToastIsErr = true
			return m, nil
		}
		m.RemoteState = newRemoteState(*p, m.RepoStatus.OriginURL)
		m.Screen = ScreenRemote
		return m, nil

	case "l":
		p := m.selectedProfile()
		if p == nil {
			return m, nil
		}
		m.LinkState = newLinkState(*p, m.Cwd)
		m.Screen = ScreenLink
		return m, nil

	case "c":
		p := m.selectedProfile()
		if p == nil {
			return m, nil
		}
		return m, m.copyPubKeyCmd(*p)

	case "t":
		p := m.selectedProfile()
		if p == nil {
			return m, nil
		}
		m.SSHStates[p.Alias] = SSHState{Status: SSHChecking}
		m.Toast = fmt.Sprintf("Testing SSH for %s...", p.Alias)
		m.ToastIsErr = false
		return m, m.checkSSHCmd(*p)
	}

	return m, nil
}

func (m Model) copyPubKeyCmd(p profiles.Profile) tea.Cmd {
	return func() tea.Msg {
		pub, err := sshconfig.ReadPublicKey(p.SSHKeyPath)
		if err != nil {
			return toastMsg{text: fmt.Sprintf("Cannot read public key: %v", err), isErr: true}
		}
		ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
		defer cancel()
		tool, err := sshconfig.CopyToClipboard(ctx, m.Runner, pub)
		if err != nil {
			return toastMsg{text: err.Error(), isErr: true}
		}
		return toastMsg{text: fmt.Sprintf("Copied %s.pub to clipboard (%s)", p.Alias, tool)}
	}
}

func (m Model) importGHAccounts() (tea.Model, tea.Cmd) {
	added := 0
	var cmds []tea.Cmd
	for _, acc := range m.GHAccounts {
		alias := strings.ToLower(acc.Username)
		if m.Store.Find(alias) != nil {
			continue
		}
		p := profiles.Profile{
			Alias:          alias,
			GitHubUsername: acc.Username,
			GitName:        m.GitGlobalName,
			GitEmail:       m.GitGlobalEmail,
			SSHKeyPath:     profiles.DefaultSSHKeyPath(alias),
			SSHHostAlias:   profiles.DefaultSSHHostAlias(alias),
		}
		if p.GitName == "" {
			p.GitName = acc.Username
		}
		if p.GitEmail == "" {
			p.GitEmail = fmt.Sprintf("%s@users.noreply.github.com", acc.Username)
		}
		m.Store.Upsert("", p)
		if acc.Active && m.Store.Active == "" {
			m.Store.Active = p.Alias
		}
		m.SSHStates[p.Alias] = SSHState{Status: SSHChecking}
		cmds = append(cmds, m.checkSSHCmd(p))
		added++
	}
	if added > 0 {
		if err := profiles.Save(m.Store); err != nil {
			m.Toast = err.Error()
			m.ToastIsErr = true
			return m, nil
		}
		m.Toast = fmt.Sprintf("Imported %d account(s) from gh", added)
		m.ToastIsErr = false
	} else {
		m.Toast = "All logged-in gh accounts are already imported"
		m.ToastIsErr = false
	}
	return m, tea.Batch(cmds...)
}

func (m Model) viewHome() string {
	var b strings.Builder

	// Header
	ghDisplay := m.ActiveGHUser
	if ghDisplay == "" {
		ghDisplay = "none"
	} else {
		ghDisplay = "@" + ghDisplay
	}
	gitDisplay := m.GitGlobalEmail
	if gitDisplay == "" {
		gitDisplay = "unset"
	}

	headerLine := fmt.Sprintf("%s  %s",
		m.Styles.AppTitle.Render("chgh"),
		m.Styles.Muted.Render(fmt.Sprintf("gh: %s · git: %s", ghDisplay, gitDisplay)),
	)
	if diff := m.stateMismatch(); diff != "" {
		active := m.Store.ActiveProfile()
		headerLine += "\n" + m.Styles.Error.Render(fmt.Sprintf("⚠ Active profile %q differs from real state (%s) — press Enter to sync", active.Alias, diff))
	}
	w := m.Width - 2
	if w < 40 {
		w = 40
	}
	b.WriteString(m.Styles.HeaderBox.Width(w).Render(headerLine))
	b.WriteString("\n")

	// Repo status line
	if m.RepoStatus != nil {
		origin := m.RepoStatus.OriginURL
		if origin == "" {
			origin = "no origin"
		}
		profLabel := "unmanaged"
		if m.RepoStatus.MatchedAlias != "" {
			profLabel = m.RepoStatus.MatchedAlias
		}
		b.WriteString(m.Styles.RepoBar.Render(fmt.Sprintf("Repo: %s · origin: %s · profile: %s", m.RepoStatus.Name, origin, profLabel)))
		b.WriteString("\n")
	}

	b.WriteString("\n")

	// Body: Empty state or Account list
	if len(m.Store.Profiles) == 0 {
		var empty strings.Builder
		empty.WriteString(m.Styles.SectionHdr.Render("No GitHub profiles configured yet."))
		empty.WriteString("\n\n")
		empty.WriteString("Press " + m.Styles.KeyHint.Render("a") + " to add your first account.")
		if len(m.GHAccounts) > 0 {
			empty.WriteString("\n")
			empty.WriteString(fmt.Sprintf("Detected %d logged-in gh account(s). Press ", len(m.GHAccounts)) + m.Styles.KeyHint.Render("i") + " to import them.")
		}
		b.WriteString(m.Styles.Box.Render(empty.String()))
		b.WriteString("\n")
	} else {
		for i, p := range m.Store.Profiles {
			b.WriteString(m.renderProfileRow(i, p))
			b.WriteString("\n")
		}
	}

	// Toast
	if m.Toast != "" {
		b.WriteString("\n")
		if m.ToastIsErr {
			b.WriteString(m.Styles.Error.Render("✗ " + m.Toast))
		} else {
			b.WriteString(m.Styles.Success.Render("✓ " + m.Toast))
		}
		b.WriteString("\n")
	}

	// Footer
	b.WriteString("\n")
	b.WriteString(m.renderHomeFooter())
	return b.String()
}

func (m Model) renderProfileRow(idx int, p profiles.Profile) string {
	marker := " "
	if p.Alias == m.Store.Active {
		marker = m.Styles.ActiveDot.Render("●")
	}

	ghBadge := m.Styles.BadgeErr.Render("gh ✗")
	if gh.HasUser(m.GHAccounts, p.GitHubUsername) {
		ghBadge = m.Styles.BadgeOK.Render("gh ✓")
	}

	sshBadge := m.Styles.BadgeMuted.Render("ssh ?")
	if st, ok := m.SSHStates[p.Alias]; ok {
		switch st.Status {
		case SSHChecking:
			sshBadge = m.Styles.BadgeMuted.Render("ssh " + m.Spinner.View())
		case SSHOK:
			sshBadge = m.Styles.BadgeOK.Render("ssh ✓")
		case SSHFail:
			sshBadge = m.Styles.BadgeErr.Render("ssh ✗")
		}
	}

	row := fmt.Sprintf("%s %-12s @%-16s %-26s %s  %s",
		marker,
		p.Alias,
		p.GitHubUsername,
		p.GitEmail,
		ghBadge,
		sshBadge,
	)

	if idx == m.Cursor {
		return m.Styles.SelectedRow.Render(row)
	}
	return m.Styles.NormalRow.Render(row)
}

func (m Model) renderHomeFooter() string {
	hints := []string{
		m.Styles.KeyHint.Render("↑/↓,j/k") + " move",
		m.Styles.KeyHint.Render("Enter") + " switch",
		m.Styles.KeyHint.Render("a") + " add",
		m.Styles.KeyHint.Render("e") + " edit",
		m.Styles.KeyHint.Render("d") + " delete",
		m.Styles.KeyHint.Render("r") + " remote",
		m.Styles.KeyHint.Render("l") + " link dir",
		m.Styles.KeyHint.Render("c") + " copy key",
		m.Styles.KeyHint.Render("t") + " test ssh",
		m.Styles.KeyHint.Render("x") + " doctor",
		m.Styles.KeyHint.Render("?") + " help",
		m.Styles.KeyHint.Render("q/Esc") + " quit",
	}
	line := strings.Join(hints, " · ")
	w := m.Width
	if w < 40 {
		w = 40
	}
	return lipgloss.NewStyle().Width(w).Render(m.Styles.Footer.Render(line))
}
