// Package doctor runs diagnostic checks on tools, SSH keys, SSH config, gh auth, and active state.
package doctor

import (
	"context"
	"fmt"
	"strings"

	"chgh/internal/gh"
	"chgh/internal/gitcfg"
	"chgh/internal/profiles"
	"chgh/internal/runner"
	"chgh/internal/sshconfig"
)

// Status indicates the outcome of a single diagnostic check.
type Status int

const (
	StatusPass Status = iota
	StatusWarn
	StatusFail
)

// CheckResult describes one diagnostic check and an optional auto-fix.
type CheckResult struct {
	Name        string
	Status      Status
	Message     string
	FixHint     string
	Fixable     bool
	FixKind     string
	TargetAlias string
}

const (
	FixChmodKey = "chmod_key"
	FixSSHBlock = "ssh_block"
)

// RunAll executes all diagnostic checks against the environment and profiles store.
func RunAll(ctx context.Context, r runner.Runner, store *profiles.Store) []CheckResult {
	var results []CheckResult

	// 1. Required tools & gh version.
	missing := runner.CheckPrerequisites(ctx, r)
	if len(missing) == 0 {
		results = append(results, CheckResult{
			Name:    "Prerequisites",
			Status:  StatusPass,
			Message: "git, ssh, ssh-keygen, and gh >= 2.40 are available",
		})
	} else {
		for _, m := range missing {
			results = append(results, CheckResult{
				Name:    "Tool: " + m.Name,
				Status:  StatusFail,
				Message: m.Reason,
				FixHint: m.InstallHint,
			})
		}
	}

	// 2. gh auth status.
	accounts, ghErr := gh.AuthStatus(ctx, r)
	if ghErr != nil {
		results = append(results, CheckResult{
			Name:    "gh auth",
			Status:  StatusFail,
			Message: ghErr.Error(),
			FixHint: "Run: gh auth login --hostname github.com",
		})
	} else if len(accounts) == 0 {
		results = append(results, CheckResult{
			Name:    "gh auth",
			Status:  StatusWarn,
			Message: "No GitHub accounts logged in to gh",
			FixHint: "Run: gh auth login --hostname github.com",
		})
	} else {
		results = append(results, CheckResult{
			Name:    "gh auth",
			Status:  StatusPass,
			Message: fmt.Sprintf("%d account(s) logged in (active: %s)", len(accounts), gh.ActiveUser(accounts)),
		})
	}

	// 3. Per-profile checks.
	for _, p := range store.Profiles {
		results = append(results, checkProfile(ctx, r, p, accounts)...)
	}

	// 4. Active profile consistency with real git/gh state.
	if active := store.ActiveProfile(); active != nil {
		activeGH := gh.ActiveUser(accounts)
		_, gitEmail, _ := gitcfg.GlobalIdentity(ctx, r)
		var mismatches []string
		if activeGH != "" && !strings.EqualFold(activeGH, active.GitHubUsername) {
			mismatches = append(mismatches, fmt.Sprintf("gh active=%s (expected %s)", activeGH, active.GitHubUsername))
		}
		if gitEmail != "" && !strings.EqualFold(gitEmail, active.GitEmail) {
			mismatches = append(mismatches, fmt.Sprintf("git email=%s (expected %s)", gitEmail, active.GitEmail))
		}
		if len(mismatches) > 0 {
			results = append(results, CheckResult{
				Name:    "Active state sync",
				Status:  StatusWarn,
				Message: strings.Join(mismatches, "; "),
				FixHint: fmt.Sprintf("Press Enter on %q on the home screen (or run `chgh %s`) to re-sync", active.Alias, active.Alias),
			})
		} else {
			results = append(results, CheckResult{
				Name:    "Active state sync",
				Status:  StatusPass,
				Message: fmt.Sprintf("Active profile %q matches gh & git global config", active.Alias),
			})
		}
	}

	return results
}

func checkProfile(ctx context.Context, r runner.Runner, p profiles.Profile, accounts []gh.AuthAccount) []CheckResult {
	var out []CheckResult
	prefix := fmt.Sprintf("[%s] ", p.Alias)

	// Key file exists & permissions <= 0600.
	if !sshconfig.KeyExists(p.SSHKeyPath) {
		out = append(out, CheckResult{
			Name:    prefix + "SSH key",
			Status:  StatusFail,
			Message: fmt.Sprintf("Missing key file %s", p.SSHKeyPath),
			FixHint: fmt.Sprintf("Generate with: ssh-keygen -t ed25519 -C %s -f %s", p.GitEmail, p.SSHKeyPath),
		})
	} else {
		broad, perm, err := sshconfig.KeyPermissionsTooBroad(p.SSHKeyPath)
		if err != nil {
			out = append(out, CheckResult{
				Name:    prefix + "SSH key permissions",
				Status:  StatusFail,
				Message: err.Error(),
			})
		} else if broad {
			out = append(out, CheckResult{
				Name:        prefix + "SSH key permissions",
				Status:      StatusFail,
				Message:     fmt.Sprintf("%s has permissions %04o (too broad, must be 0600)", p.SSHKeyPath, perm),
				FixHint:     fmt.Sprintf("Press f to auto-fix, or run: chmod 600 %s", p.SSHKeyPath),
				Fixable:     true,
				FixKind:     FixChmodKey,
				TargetAlias: p.Alias,
			})
		} else {
			out = append(out, CheckResult{
				Name:    prefix + "SSH key",
				Status:  StatusPass,
				Message: fmt.Sprintf("%s exists (0600)", p.SSHKeyPath),
			})
		}
	}

	// Managed SSH config block.
	hasBlock, err := sshconfig.HasBlock(p.Alias)
	if err != nil || !hasBlock {
		out = append(out, CheckResult{
			Name:        prefix + "SSH config block",
			Status:      StatusFail,
			Message:     fmt.Sprintf("Managed block # >>> chgh:%s >>> missing in ~/.ssh/config", p.Alias),
			FixHint:     "Press f to auto-fix and write the managed block",
			Fixable:     true,
			FixKind:     FixSSHBlock,
			TargetAlias: p.Alias,
		})
	} else {
		out = append(out, CheckResult{
			Name:    prefix + "SSH config block",
			Status:  StatusPass,
			Message: fmt.Sprintf("Host %s configured", p.SSHHostAlias),
		})
	}

	// SSH auth test.
	ok, user, raw, _ := sshconfig.TestAuth(ctx, r, p.SSHHostAlias)
	if ok {
		if user != "" && !strings.EqualFold(user, p.GitHubUsername) {
			out = append(out, CheckResult{
				Name:    prefix + "SSH auth",
				Status:  StatusWarn,
				Message: fmt.Sprintf("Authenticated as @%s (expected @%s)", user, p.GitHubUsername),
				FixHint: "Verify the right public key is uploaded to the right GitHub account",
			})
		} else {
			out = append(out, CheckResult{
				Name:    prefix + "SSH auth",
				Status:  StatusPass,
				Message: fmt.Sprintf("ssh -T git@%s authenticated as @%s", p.SSHHostAlias, user),
			})
		}
	} else {
		out = append(out, CheckResult{
			Name:    prefix + "SSH auth",
			Status:  StatusFail,
			Message: fmt.Sprintf("ssh -T git@%s failed: %s", p.SSHHostAlias, firstLine(raw)),
			FixHint: "Upload your .pub key at https://github.com/settings/ssh/new",
		})
	}

	// gh logged in for this username.
	if gh.HasUser(accounts, p.GitHubUsername) {
		out = append(out, CheckResult{
			Name:    prefix + "gh login",
			Status:  StatusPass,
			Message: fmt.Sprintf("@%s is logged in to gh", p.GitHubUsername),
		})
	} else {
		out = append(out, CheckResult{
			Name:    prefix + "gh login",
			Status:  StatusFail,
			Message: fmt.Sprintf("@%s is not logged in to gh", p.GitHubUsername),
			FixHint: "Run: gh auth login --hostname github.com --git-protocol ssh",
		})
	}

	return out
}

// AutoFix applies safe automatic fixes (chmod 600 on keys, re-writing missing SSH blocks).
func AutoFix(store *profiles.Store, results []CheckResult) []string {
	var actions []string
	for _, res := range results {
		if !res.Fixable {
			continue
		}
		p := store.Find(res.TargetAlias)
		if p == nil {
			continue
		}
		switch res.FixKind {
		case FixChmodKey:
			if err := sshconfig.FixKeyPermissions(p.SSHKeyPath); err == nil {
				actions = append(actions, fmt.Sprintf("chmod 600 %s", p.SSHKeyPath))
			}
		case FixSSHBlock:
			if err := sshconfig.UpsertBlock(*p); err == nil {
				actions = append(actions, fmt.Sprintf("wrote SSH config block for %s", p.Alias))
			}
		}
	}
	return actions
}

func firstLine(s string) string {
	s = strings.TrimSpace(s)
	if idx := strings.IndexByte(s, '\n'); idx >= 0 {
		return s[:idx]
	}
	if s == "" {
		return "no output"
	}
	return s
}
