package ui

import (
	"context"
	"strings"
	"time"

	"chgh/internal/doctor"
	"chgh/internal/gh"
	"chgh/internal/gitcfg"
	"chgh/internal/profiles"
	"chgh/internal/runner"
	"chgh/internal/sshconfig"

	"github.com/charmbracelet/bubbles/spinner"
	tea "github.com/charmbracelet/bubbletea"
)

// ScreenID identifies the active TUI screen.
type ScreenID int

const (
	ScreenHome ScreenID = iota
	ScreenMissingDeps
	ScreenSwitch
	ScreenForm
	ScreenAddProgress
	ScreenDelete
	ScreenRemote
	ScreenLink
	ScreenDoctor
	ScreenHelp
)

// SSHStatusValue represents the cached background SSH check result for a profile.
type SSHStatusValue int

const (
	SSHUnknown SSHStatusValue = iota
	SSHChecking
	SSHOK
	SSHFail
)

// SSHState caches the SSH authentication check result for a profile.
type SSHState struct {
	Status   SSHStatusValue
	Username string
}

// Model is the root Bubble Tea model for chgh.
type Model struct {
	Runner runner.Runner
	Store  *profiles.Store
	Cwd    string
	Styles Styles
	Width  int
	Height int

	Screen  ScreenID
	Spinner spinner.Model

	// Real environment state
	MissingDeps    []runner.MissingDep
	GHAccounts     []gh.AuthAccount
	ActiveGHUser   string
	GitGlobalName  string
	GitGlobalEmail string
	RepoStatus     *gitcfg.RepoStatus
	SSHStates      map[string]SSHState

	// Home screen state
	Cursor     int
	Toast      string
	ToastIsErr bool

	// Sub-screen states
	SwitchState switchState
	FormState   formState
	AddState    addProgressState
	DeleteState deleteState
	RemoteState remoteState
	LinkState   linkState
	DoctorState doctorState
}

// NewModel constructs the root TUI model.
func NewModel(r runner.Runner, store *profiles.Store, cwd string) Model {
	sp := spinner.New()
	sp.Spinner = spinner.Dot
	if store == nil {
		store = &profiles.Store{}
	}
	return Model{
		Runner:    r,
		Store:     store,
		Cwd:       cwd,
		Styles:    DefaultStyles(),
		Width:     80,
		Height:    24,
		Screen:    ScreenHome,
		Spinner:   sp,
		SSHStates: make(map[string]SSHState),
	}
}

// Async messages.
type prereqMsg struct {
	missing []runner.MissingDep
}

type envStateMsg struct {
	accounts  []gh.AuthAccount
	activeGH  string
	gitName   string
	gitEmail  string
	repo      *gitcfg.RepoStatus
}

type sshCheckMsg struct {
	alias    string
	ok       bool
	username string
}

type toastMsg struct {
	text  string
	isErr bool
}

// Init kicks off prerequisite checks, environment state loading, and background SSH checks.
func (m Model) Init() tea.Cmd {
	cmds := []tea.Cmd{
		m.Spinner.Tick,
		m.checkPrereqsCmd(),
		m.refreshEnvCmd(),
	}
	for _, p := range m.Store.Profiles {
		m.SSHStates[p.Alias] = SSHState{Status: SSHChecking}
		cmds = append(cmds, m.checkSSHCmd(p))
	}
	return tea.Batch(cmds...)
}

func (m Model) checkPrereqsCmd() tea.Cmd {
	return func() tea.Msg {
		ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		return prereqMsg{missing: runner.CheckPrerequisites(ctx, m.Runner)}
	}
}

func (m Model) refreshEnvCmd() tea.Cmd {
	profs := append([]profiles.Profile(nil), m.Store.Profiles...)
	cwd := m.Cwd
	return func() tea.Msg {
		ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		accounts, _ := gh.AuthStatus(ctx, m.Runner)
		name, email, _ := gitcfg.GlobalIdentity(ctx, m.Runner)
		repo := gitcfg.DetectRepo(ctx, m.Runner, cwd, profs)
		return envStateMsg{
			accounts: accounts,
			activeGH: gh.ActiveUser(accounts),
			gitName:  name,
			gitEmail: email,
			repo:     repo,
		}
	}
}

func (m Model) checkSSHCmd(p profiles.Profile) tea.Cmd {
	return func() tea.Msg {
		ctx, cancel := context.WithTimeout(context.Background(), 8*time.Second)
		defer cancel()
		ok, user, _, _ := sshconfig.TestAuth(ctx, m.Runner, p.SSHHostAlias)
		return sshCheckMsg{
			alias:    p.Alias,
			ok:       ok,
			username: user,
		}
	}
}

// Update handles all Bubble Tea messages and delegates to the active screen.
func (m Model) Update(msg tea.Msg) (tea.Model, tea.Cmd) {
	switch msg := msg.(type) {
	case tea.WindowSizeMsg:
		m.Width = msg.Width
		m.Height = msg.Height
		return m, nil

	case spinner.TickMsg:
		var cmd tea.Cmd
		m.Spinner, cmd = m.Spinner.Update(msg)
		return m, cmd

	case prereqMsg:
		m.MissingDeps = msg.missing
		if len(msg.missing) > 0 {
			m.Screen = ScreenMissingDeps
		}
		return m, nil

	case envStateMsg:
		m.GHAccounts = msg.accounts
		m.ActiveGHUser = msg.activeGH
		m.GitGlobalName = msg.gitName
		m.GitGlobalEmail = msg.gitEmail
		m.RepoStatus = msg.repo
		return m, nil

	case sshCheckMsg:
		if msg.ok {
			m.SSHStates[msg.alias] = SSHState{Status: SSHOK, Username: msg.username}
		} else {
			m.SSHStates[msg.alias] = SSHState{Status: SSHFail}
		}
		return m, nil

	case toastMsg:
		m.Toast = msg.text
		m.ToastIsErr = msg.isErr
		return m, nil

	case switchStepMsg:
		return m.updateSwitchStep(msg)

	case addKeygenMsg:
		return m.updateAddKeygen(msg)

	case addSSHBlockMsg:
		return m.updateAddSSHBlock(msg)

	case addSSHVerifyMsg:
		return m.updateAddSSHVerify(msg)

	case addGHLoginDoneMsg:
		return m.updateAddGHLoginDone(msg)

	case deleteDoneMsg:
		return m.updateDeleteDone(msg)

	case remoteDoneMsg:
		return m.updateRemoteDone(msg)

	case linkDoneMsg:
		return m.updateLinkDone(msg)

	case doctorDoneMsg:
		return m.updateDoctorDone(msg)

	case tea.KeyMsg:
		if msg.String() == "ctrl+c" {
			return m, tea.Quit
		}
	}

	switch m.Screen {
	case ScreenMissingDeps:
		return m.updateMissingDeps(msg)
	case ScreenHome:
		return m.updateHome(msg)
	case ScreenSwitch:
		return m.updateSwitch(msg)
	case ScreenForm:
		return m.updateForm(msg)
	case ScreenAddProgress:
		return m.updateAddProgress(msg)
	case ScreenDelete:
		return m.updateDelete(msg)
	case ScreenRemote:
		return m.updateRemote(msg)
	case ScreenLink:
		return m.updateLink(msg)
	case ScreenDoctor:
		return m.updateDoctor(msg)
	case ScreenHelp:
		return m.updateHelp(msg)
	}
	return m, nil
}

// View renders the active screen.
func (m Model) View() string {
	switch m.Screen {
	case ScreenMissingDeps:
		return m.viewMissingDeps()
	case ScreenHome:
		return m.viewHome()
	case ScreenSwitch:
		return m.viewSwitch()
	case ScreenForm:
		return m.viewForm()
	case ScreenAddProgress:
		return m.viewAddProgress()
	case ScreenDelete:
		return m.viewDelete()
	case ScreenRemote:
		return m.viewRemote()
	case ScreenLink:
		return m.viewLink()
	case ScreenDoctor:
		return m.viewDoctor()
	case ScreenHelp:
		return m.viewHelp()
	default:
		return m.viewHome()
	}
}

func (m Model) selectedProfile() *profiles.Profile {
	if len(m.Store.Profiles) == 0 || m.Cursor < 0 || m.Cursor >= len(m.Store.Profiles) {
		return nil
	}
	return &m.Store.Profiles[m.Cursor]
}

func (m Model) stateMismatch() string {
	active := m.Store.ActiveProfile()
	if active == nil {
		return ""
	}
	var diffs []string
	if m.ActiveGHUser != "" && !strings.EqualFold(m.ActiveGHUser, active.GitHubUsername) {
		diffs = append(diffs, "gh=@"+m.ActiveGHUser)
	}
	if m.GitGlobalEmail != "" && !strings.EqualFold(m.GitGlobalEmail, active.GitEmail) {
		diffs = append(diffs, "git="+m.GitGlobalEmail)
	}
	return strings.Join(diffs, ", ")
}

// doctorCheckMsg is kept in package ui via doctor.RunAll.
type doctorDoneMsg struct {
	results []doctor.CheckResult
	toast   string
}
