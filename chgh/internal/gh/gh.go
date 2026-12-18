// Package gh wraps GitHub CLI (`gh`) authentication queries and account switching.
package gh

import (
	"context"
	"fmt"
	"regexp"
	"strings"

	"chgh/internal/runner"
)

// AuthAccount represents an authenticated GitHub account reported by `gh auth status`.
type AuthAccount struct {
	Username string
	Active   bool
	Protocol string
	Hostname string
}

var accountLineRe = regexp.MustCompile(`Logged in to ([^\s]+) account ([^\s(]+)`)

// AuthStatus queries `gh auth status --hostname github.com` and parses logged-in accounts.
func AuthStatus(ctx context.Context, r runner.Runner) ([]AuthAccount, error) {
	res, err := r.Run(ctx, "gh", "auth", "status", "--hostname", "github.com")
	combined := res.Combined()
	if strings.Contains(combined, "not logged into any GitHub hosts") {
		return nil, nil
	}

	accounts := ParseAuthStatus(combined)
	if len(accounts) == 0 && err != nil {
		return nil, fmt.Errorf("gh auth status: %s", combined)
	}
	return accounts, nil
}

// ParseAuthStatus extracts accounts from `gh auth status` output.
func ParseAuthStatus(output string) []AuthAccount {
	lines := strings.Split(strings.ReplaceAll(output, "\r\n", "\n"), "\n")
	var accounts []AuthAccount
	currentIdx := -1

	for _, line := range lines {
		if m := accountLineRe.FindStringSubmatch(line); len(m) == 3 {
			accounts = append(accounts, AuthAccount{
				Hostname: m[1],
				Username: m[2],
			})
			currentIdx = len(accounts) - 1
			continue
		}
		if currentIdx < 0 {
			continue
		}
		lower := strings.ToLower(line)
		if strings.Contains(lower, "active account:") {
			accounts[currentIdx].Active = strings.Contains(lower, "true")
		}
		if strings.Contains(lower, "git operations protocol:") {
			parts := strings.SplitN(line, ":", 2)
			if len(parts) == 2 {
				accounts[currentIdx].Protocol = strings.TrimSpace(parts[1])
			}
		}
	}

	// Single-account `gh` outputs without an "Active account:" line imply the account is active.
	if len(accounts) == 1 && !accounts[0].Active {
		hasActiveField := strings.Contains(strings.ToLower(output), "active account:")
		if !hasActiveField {
			accounts[0].Active = true
		}
	}

	return accounts
}

// ActiveUser returns the active GitHub username, or empty string if none.
func ActiveUser(accounts []AuthAccount) string {
	for _, a := range accounts {
		if a.Active {
			return a.Username
		}
	}
	return ""
}

// HasUser reports whether username is logged into gh.
func HasUser(accounts []AuthAccount, username string) bool {
	for _, a := range accounts {
		if strings.EqualFold(a.Username, username) {
			return true
		}
	}
	return false
}

// Switch switches the active gh account for github.com.
func Switch(ctx context.Context, r runner.Runner, username string) error {
	if runner.IsDryRun() {
		return nil
	}
	res, err := r.Run(ctx, "gh", "auth", "switch", "--hostname", "github.com", "--user", username)
	if err != nil {
		return fmt.Errorf("gh auth switch: %s", res.Combined())
	}
	return nil
}

// Logout logs out the specified username from github.com.
func Logout(ctx context.Context, r runner.Runner, username string) error {
	if runner.IsDryRun() {
		return nil
	}
	res, err := r.Run(ctx, "gh", "auth", "logout", "--hostname", "github.com", "--user", username)
	if err != nil {
		return fmt.Errorf("gh auth logout: %s", res.Combined())
	}
	return nil
}
