package ui

import (
	"context"
	"fmt"
	"os/exec"
	"runtime"
	"strings"
	"time"

	"chgh/internal/gh"
	"chgh/internal/profiles"
	"chgh/internal/sshconfig"

	"github.com/charmbracelet/bubbles/textinput"
	tea "github.com/charmbracelet/bubbletea"
)

const (
	fieldAlias = iota
	fieldUsername
	fieldGitName
	fieldGitEmail
	fieldCount
)

type formState struct {
	isEdit   bool
	oldAlias string
	inputs   []textinput.Model
	focus    int
	errMsg   string
}

func newAddFormState() formState {
	return newFormState(false, profiles.Profile{})
}

func newEditFormState(p profiles.Profile) formState {
	return newFormState(true, p)
}

func newFormState(isEdit bool, p profiles.Profile) formState {
	inputs := make([]textinput.Model, fieldCount)

	labels := []string{"e.g. work", "e.g. octocat", "e.g. Jane Doe", "e.g. jane@example.com"}
	vals := []string{p.Alias, p.GitHubUsername, p.GitName, p.GitEmail}

	for i := 0; i < fieldCount; i++ {
		ti := textinput.New()
		ti.Placeholder = labels[i]
		ti.CharLimit = 128
		ti.Width = 44
		if isEdit {
			ti.SetValue(vals[i])
		}
		if i == 0 {
			ti.Focus()
		}
		inputs[i] = ti
	}

	return formState{
		isEdit:   isEdit,
		oldAlias: p.Alias,
		inputs:   inputs,
		focus:    0,
	}
}

func (m Model) updateForm(msg tea.Msg) (tea.Model, tea.Cmd) {
	if kmsg, ok := msg.(tea.KeyMsg); ok {
		switch kmsg.String() {
		case "esc":
			m.Screen = ScreenHome
			return m, nil
		case "tab", "down":
			m.FormState.focus = (m.FormState.focus + 1) % fieldCount
			m.syncFormFocus()
			return m, nil
		case "shift+tab", "up":
			m.FormState.focus = (m.FormState.focus - 1 + fieldCount) % fieldCount
			m.syncFormFocus()
			return m, nil
		case "enter":
			if m.FormState.focus < fieldCount-1 && !m.FormState.isEdit {
				m.FormState.focus++
				m.syncFormFocus()
				return m, nil
			}
			return m.submitForm()
		}
	}

	var cmd tea.Cmd
	m.FormState.inputs[m.FormState.focus], cmd = m.FormState.inputs[m.FormState.focus].Update(msg)
	return m, cmd
}

func (m *Model) syncFormFocus() {
	for i := range m.FormState.inputs {
		if i == m.FormState.focus {
			m.FormState.inputs[i].Focus()
		} else {
			m.FormState.inputs[i].Blur()
		}
	}
}

func (m Model) validateForm() (profiles.Profile, error) {
	alias := strings.TrimSpace(m.FormState.inputs[fieldAlias].Value())
	username := strings.TrimSpace(m.FormState.inputs[fieldUsername].Value())
	gitName := strings.TrimSpace(m.FormState.inputs[fieldGitName].Value())
	gitEmail := strings.TrimSpace(m.FormState.inputs[fieldGitEmail].Value())

	ignore := ""
	if m.FormState.isEdit {
		ignore = m.FormState.oldAlias
	}
	if err := profiles.ValidateAlias(alias, m.Store.Profiles, ignore); err != nil {
		return profiles.Profile{}, err
	}
	if username == "" {
		return profiles.Profile{}, fmt.Errorf("GitHub username is required")
	}
	if gitName == "" {
		return profiles.Profile{}, fmt.Errorf("git user.name is required")
	}
	if err := profiles.ValidateEmail(gitEmail); err != nil {
		return profiles.Profile{}, err
	}

	return profiles.Profile{
		Alias:          alias,
		GitHubUsername: username,
		GitName:        gitName,
		GitEmail:       gitEmail,
		SSHKeyPath:     profiles.DefaultSSHKeyPath(alias),
		SSHHostAlias:   profiles.DefaultSSHHostAlias(alias),
	}, nil
}

func (m Model) submitForm() (tea.Model, tea.Cmd) {
	p, err := m.validateForm()
	if err != nil {
		m.FormState.errMsg = err.Error()
		return m, nil
	}
	m.FormState.errMsg = ""

	if m.FormState.isEdit {
		oldAlias := m.FormState.oldAlias
		if oldAlias != p.Alias {
			oldKey := profiles.DefaultSSHKeyPath(oldAlias)
			_ = sshconfig.RenameKeyFiles(oldKey, p.SSHKeyPath)
			_ = sshconfig.RemoveBlock(oldAlias)
		}
		if err := sshconfig.UpsertBlock(p); err != nil {
			m.FormState.errMsg = err.Error()
			return m, nil
		}
		m.Store.Upsert(oldAlias, p)
		if err := profiles.Save(m.Store); err != nil {
			m.FormState.errMsg = err.Error()
			return m, nil
		}
		m.Screen = ScreenHome
		m.Toast = fmt.Sprintf("Updated profile %q", p.Alias)
		m.ToastIsErr = false
		return m, tea.Batch(m.refreshEnvCmd(), m.checkSSHCmd(p))
	}

	// Add wizard: start step-by-step progress.
	return m.startAddProgress(p)
}

func (m Model) viewForm() string {
	var b strings.Builder
	title := "Add GitHub Account"
	if m.FormState.isEdit {
		title = fmt.Sprintf("Edit Profile %q", m.FormState.oldAlias)
	}
	b.WriteString(m.Styles.SectionHdr.Render(title))
	b.WriteString("\n\n")

	labels := []string{"Alias", "GitHub Username", "Git Name", "Git Email"}
	for i, lbl := range labels {
		b.WriteString(m.Styles.InputLabel.Render(fmt.Sprintf("%-16s", lbl+":")) + " " + m.FormState.inputs[i].View() + "\n")
	}

	if m.FormState.errMsg != "" {
		b.WriteString("\n" + m.Styles.Error.Render("✗ "+m.FormState.errMsg) + "\n")
	}
	b.WriteString("\n" + m.Styles.Muted.Render("Tab/Shift+Tab move · Enter continue · Esc cancel"))
	return m.Styles.Box.Render(b.String())
}

// --- Add Wizard Progress ---

type addStep int

const (
	addStepKeygenConfirm addStep = iota
	addStepKeygenRunning
	addStepSSHConfig
	addStepWaitUpload
	addStepVerifySSH
	addStepVerifyResult
	addStepGHLogin
)

type addProgressState struct {
	profile    profiles.Profile
	step       addStep
	pubKey     string
	clipMsg    string
	verifyOK   bool
	verifyUser string
	verifyRaw  string
	errMsg     string
}

type addKeygenMsg struct{ err error }
type addSSHBlockMsg struct {
	pubKey  string
	clipMsg string
	err     error
}
type addSSHVerifyMsg struct {
	ok   bool
	user string
	raw  string
	err  error
}
type addGHLoginDoneMsg struct{ err error }

func (m Model) startAddProgress(p profiles.Profile) (Model, tea.Cmd) {
	m.Screen = ScreenAddProgress
	if sshconfig.KeyExists(p.SSHKeyPath) {
		m.AddState = addProgressState{
			profile: p,
			step:    addStepKeygenConfirm,
		}
		return m, nil
	}
	m.AddState = addProgressState{
		profile: p,
		step:    addStepKeygenRunning,
	}
	return m, m.runAddKeygenCmd(p)
}

func (m Model) runAddKeygenCmd(p profiles.Profile) tea.Cmd {
	return func() tea.Msg {
		ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
		defer cancel()
		return addKeygenMsg{err: sshconfig.GenerateKey(ctx, m.Runner, p.SSHKeyPath, p.GitEmail)}
	}
}

func (m Model) runAddSSHBlockCmd(p profiles.Profile) tea.Cmd {
	return func() tea.Msg {
		if err := sshconfig.UpsertBlock(p); err != nil {
			return addSSHBlockMsg{err: err}
		}
		var pubKey, clipMsg string
		if pub, err := sshconfig.ReadPublicKey(p.SSHKeyPath); err == nil {
			pubKey = pub
			ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
			defer cancel()
			if tool, cErr := sshconfig.CopyToClipboard(ctx, m.Runner, pub); cErr == nil {
				clipMsg = fmt.Sprintf("Copied to clipboard via %s", tool)
			} else {
				clipMsg = "Copy the public key above manually"
			}
		}
		return addSSHBlockMsg{pubKey: pubKey, clipMsg: clipMsg}
	}
}

func (m Model) runAddVerifySSHCmd(p profiles.Profile) tea.Cmd {
	return func() tea.Msg {
		ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
		defer cancel()
		ok, user, raw, err := sshconfig.TestAuth(ctx, m.Runner, p.SSHHostAlias)
		return addSSHVerifyMsg{ok: ok, user: user, raw: raw, err: err}
	}
}

func (m Model) updateAddKeygen(msg addKeygenMsg) (tea.Model, tea.Cmd) {
	if msg.err != nil {
		m.AddState.errMsg = msg.err.Error()
		return m, nil
	}
	m.AddState.step = addStepSSHConfig
	return m, m.runAddSSHBlockCmd(m.AddState.profile)
}

func (m Model) updateAddSSHBlock(msg addSSHBlockMsg) (tea.Model, tea.Cmd) {
	if msg.err != nil {
		m.AddState.errMsg = msg.err.Error()
		return m, nil
	}
	m.AddState.pubKey = msg.pubKey
	m.AddState.clipMsg = msg.clipMsg
	m.AddState.step = addStepWaitUpload
	return m, nil
}

func (m Model) updateAddSSHVerify(msg addSSHVerifyMsg) (tea.Model, tea.Cmd) {
	m.AddState.verifyOK = msg.ok
	m.AddState.verifyUser = msg.user
	m.AddState.verifyRaw = msg.raw
	m.AddState.step = addStepVerifyResult
	return m, nil
}

func (m Model) updateAddGHLoginDone(msg addGHLoginDoneMsg) (tea.Model, tea.Cmd) {
	if msg.err != nil {
		m.AddState.errMsg = fmt.Sprintf("gh auth login failed: %v", msg.err)
		return m, nil
	}
	return m.finishAddProfile()
}

func (m Model) finishAddProfile() (tea.Model, tea.Cmd) {
	p := m.AddState.profile
	m.Store.Upsert("", p)
	if m.Store.Active == "" {
		m.Store.Active = p.Alias
	}
	if err := profiles.Save(m.Store); err != nil {
		m.AddState.errMsg = err.Error()
		return m, nil
	}
	m.Screen = ScreenHome
	m.Toast = fmt.Sprintf("Added profile %q (@%s)", p.Alias, p.GitHubUsername)
	m.ToastIsErr = false
	m.SSHStates[p.Alias] = SSHState{Status: SSHChecking}
	return m, tea.Batch(m.refreshEnvCmd(), m.checkSSHCmd(p))
}

func (m Model) updateAddProgress(msg tea.Msg) (tea.Model, tea.Cmd) {
	kmsg, ok := msg.(tea.KeyMsg)
	if !ok {
		return m, nil
	}

	if kmsg.String() == "esc" {
		m.Screen = ScreenHome
		return m, nil
	}

	switch m.AddState.step {
	case addStepKeygenConfirm:
		switch kmsg.String() {
		case "y", "enter":
			m.AddState.step = addStepSSHConfig
			return m, m.runAddSSHBlockCmd(m.AddState.profile)
		case "n":
			m.Screen = ScreenForm
			m.FormState.errMsg = "Choose a different alias to avoid overwriting the existing key"
			return m, nil
		}

	case addStepWaitUpload:
		switch kmsg.String() {
		case "o":
			openBrowser("https://github.com/settings/ssh/new")
		case "enter":
			m.AddState.step = addStepVerifySSH
			return m, m.runAddVerifySSHCmd(m.AddState.profile)
		}

	case addStepVerifyResult:
		switch kmsg.String() {
		case "r":
			m.AddState.step = addStepVerifySSH
			return m, m.runAddVerifySSHCmd(m.AddState.profile)
		case "enter":
			if gh.HasUser(m.GHAccounts, m.AddState.profile.GitHubUsername) {
				return m.finishAddProfile()
			}
			m.AddState.step = addStepGHLogin
			c := exec.Command("gh", "auth", "login", "--hostname", "github.com", "--git-protocol", "ssh")
			return m, tea.ExecProcess(c, func(err error) tea.Msg {
				return addGHLoginDoneMsg{err: err}
			})
		}

	case addStepGHLogin:
		if kmsg.String() == "enter" {
			return m.finishAddProfile()
		}
	}

	return m, nil
}

func (m Model) viewAddProgress() string {
	var b strings.Builder
	p := m.AddState.profile
	b.WriteString(m.Styles.SectionHdr.Render(fmt.Sprintf("Setting up %s (@%s)", p.Alias, p.GitHubUsername)))
	b.WriteString("\n\n")

	switch m.AddState.step {
	case addStepKeygenConfirm:
		b.WriteString(m.Styles.Warning.Render(fmt.Sprintf("SSH key %s already exists.", p.SSHKeyPath)) + "\n")
		b.WriteString("Reuse this existing key? (y = reuse, n = back to form, Esc = cancel)\n")

	case addStepKeygenRunning:
		b.WriteString(m.Spinner.View() + " Generating ed25519 SSH key...\n")

	case addStepSSHConfig:
		b.WriteString(m.Spinner.View() + " Backing up ~/.ssh/config and writing managed block...\n")

	case addStepWaitUpload:
		b.WriteString(m.Styles.Success.Render("✓ SSH key ready & ~/.ssh/config updated") + "\n\n")
		b.WriteString("Add this public key to GitHub:\n")
		b.WriteString(m.Styles.Muted.Render(m.AddState.pubKey) + "\n\n")
		if m.AddState.clipMsg != "" {
			b.WriteString(m.Styles.BadgeOK.Render("• "+m.AddState.clipMsg) + "\n")
		}
		b.WriteString("• URL: https://github.com/settings/ssh/new\n\n")
		b.WriteString("Press " + m.Styles.KeyHint.Render("o") + " to open browser · Press " + m.Styles.KeyHint.Render("Enter") + " once added · " + m.Styles.KeyHint.Render("Esc") + " cancel\n")

	case addStepVerifySSH:
		b.WriteString(m.Spinner.View() + fmt.Sprintf(" Verifying ssh -T git@%s...\n", p.SSHHostAlias))

	case addStepVerifyResult:
		if m.AddState.verifyOK {
			b.WriteString(m.Styles.Success.Render(fmt.Sprintf("✓ SSH authenticated as @%s", m.AddState.verifyUser)) + "\n")
			if m.AddState.verifyUser != "" && !strings.EqualFold(m.AddState.verifyUser, p.GitHubUsername) {
				b.WriteString(m.Styles.Warning.Render(fmt.Sprintf("⚠ Expected @%s, but authenticated as @%s!", p.GitHubUsername, m.AddState.verifyUser)) + "\n")
			}
		} else {
			b.WriteString(m.Styles.Error.Render("✗ SSH verification failed") + "\n")
			b.WriteString(m.Styles.Muted.Render(m.AddState.verifyRaw) + "\n")
		}
		b.WriteString("\nPress " + m.Styles.KeyHint.Render("r") + " to retry · " + m.Styles.KeyHint.Render("Enter") + " to continue · " + m.Styles.KeyHint.Render("Esc") + " cancel\n")

	case addStepGHLogin:
		b.WriteString("Running `gh auth login`...\n")
	}

	if m.AddState.errMsg != "" {
		b.WriteString("\n" + m.Styles.Error.Render("✗ "+m.AddState.errMsg) + "\n")
	}
	return m.Styles.Box.Render(b.String())
}

func openBrowser(url string) {
	bin := "xdg-open"
	if runtime.GOOS == "darwin" {
		bin = "open"
	}
	_ = exec.Command(bin, url).Start()
}
