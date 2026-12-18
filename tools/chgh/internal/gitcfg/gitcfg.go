// Package gitcfg manages git global/local identity, repository remotes, and includeIf folder links.
package gitcfg

import (
	"context"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"regexp"
	"strings"

	"chgh/internal/profiles"
	"chgh/internal/runner"
)

// RepoStatus describes the git repository at the current directory.
type RepoStatus struct {
	Root         string
	Name         string
	OriginURL    string
	IsGitHub     bool
	MatchedAlias string
}

// GlobalIdentity reads user.name and user.email from `git config --global`.
func GlobalIdentity(ctx context.Context, r runner.Runner) (name, email string, err error) {
	nRes, nErr := r.Run(ctx, "git", "config", "--global", "--get", "user.name")
	if nErr == nil {
		name = strings.TrimSpace(nRes.Stdout)
	}
	eRes, eErr := r.Run(ctx, "git", "config", "--global", "--get", "user.email")
	if eErr == nil {
		email = strings.TrimSpace(eRes.Stdout)
	}
	if nErr != nil && eErr != nil && nRes.ExitCode != 1 && eRes.ExitCode != 1 {
		return "", "", nErr
	}
	return name, email, nil
}

// SetGlobalIdentity updates user.name and user.email in global git config.
func SetGlobalIdentity(ctx context.Context, r runner.Runner, name, email string) error {
	if runner.IsDryRun() {
		return nil
	}
	if res, err := r.Run(ctx, "git", "config", "--global", "user.name", name); err != nil {
		return fmt.Errorf("set global user.name: %s", res.Combined())
	}
	if res, err := r.Run(ctx, "git", "config", "--global", "user.email", email); err != nil {
		return fmt.Errorf("set global user.email: %s", res.Combined())
	}
	return nil
}

// SetLocalIdentity updates user.name and user.email in the repository's local git config.
func SetLocalIdentity(ctx context.Context, r runner.Runner, dir, name, email string) error {
	if runner.IsDryRun() {
		return nil
	}
	if res, err := r.RunInDir(ctx, dir, "git", "config", "--local", "user.name", name); err != nil {
		return fmt.Errorf("set local user.name: %s", res.Combined())
	}
	if res, err := r.RunInDir(ctx, dir, "git", "config", "--local", "user.email", email); err != nil {
		return fmt.Errorf("set local user.email: %s", res.Combined())
	}
	return nil
}

// DetectRepo inspects dir for a git repository and its origin remote.
func DetectRepo(ctx context.Context, r runner.Runner, dir string, profs []profiles.Profile) *RepoStatus {
	topRes, err := r.RunInDir(ctx, dir, "git", "rev-parse", "--show-toplevel")
	if err != nil {
		return nil
	}
	root := strings.TrimSpace(topRes.Stdout)
	if root == "" {
		return nil
	}

	status := &RepoStatus{
		Root: root,
		Name: filepath.Base(root),
	}

	remoteRes, err := r.RunInDir(ctx, dir, "git", "remote", "get-url", "origin")
	if err != nil {
		return status
	}
	status.OriginURL = strings.TrimSpace(remoteRes.Stdout)
	if _, _, host, ok := ParseGitHubRemote(status.OriginURL); ok {
		status.IsGitHub = true
		for _, p := range profs {
			if p.SSHHostAlias == host {
				status.MatchedAlias = p.Alias
				break
			}
		}
	}
	return status
}

var (
	httpsGitHubRe = regexp.MustCompile(`^https?://(?:[^@]+@)?(github\.com)/([^/]+)/([^/]+?)(?:\.git)?/?$`)
	sshSCPRe      = regexp.MustCompile(`^git@(github\.com|github-[a-z0-9_-]+):([^/]+)/([^/]+?)(?:\.git)?$`)
	sshSchemeRe   = regexp.MustCompile(`^ssh://git@(github\.com|github-[a-z0-9_-]+)/([^/]+)/([^/]+?)(?:\.git)?/?$`)
)

// ParseGitHubRemote extracts owner, repo, and host from a GitHub HTTPS or SSH remote URL.
func ParseGitHubRemote(rawURL string) (owner, repo, host string, ok bool) {
	u := strings.TrimSpace(rawURL)
	for _, re := range []*regexp.Regexp{httpsGitHubRe, sshSCPRe, sshSchemeRe} {
		if m := re.FindStringSubmatch(u); len(m) == 4 {
			return m[2], m[3], m[1], true
		}
	}
	return "", "", "", false
}

// RewriteGitHubRemote rewrites a GitHub remote URL to `git@<sshHostAlias>:<owner>/<repo>.git`.
func RewriteGitHubRemote(rawURL, sshHostAlias string) (string, bool) {
	owner, repo, _, ok := ParseGitHubRemote(rawURL)
	if !ok || sshHostAlias == "" {
		return "", false
	}
	return fmt.Sprintf("git@%s:%s/%s.git", sshHostAlias, owner, repo), true
}

// SetRemoteOrigin updates the `origin` remote URL in dir.
func SetRemoteOrigin(ctx context.Context, r runner.Runner, dir, newURL string) error {
	if runner.IsDryRun() {
		return nil
	}
	res, err := r.RunInDir(ctx, dir, "git", "remote", "set-url", "origin", newURL)
	if err != nil {
		return fmt.Errorf("git remote set-url: %s", res.Combined())
	}
	return nil
}

// IncludeFilePath returns ~/.gitconfig-chgh-<alias>.
func IncludeFilePath(alias string) string {
	return filepath.Join(profiles.HomeDir(), fmt.Sprintf(".gitconfig-chgh-%s", alias))
}

// GitConfigPath returns ~/.gitconfig respecting HOME.
func GitConfigPath() string {
	return filepath.Join(profiles.HomeDir(), ".gitconfig")
}

// LinkFolder writes ~/.gitconfig-chgh-<alias> and idempotently adds an includeIf block to ~/.gitconfig.
func LinkFolder(dir string, p profiles.Profile) (includePath string, normalizedDir string, err error) {
	expanded := profiles.ExpandHome(strings.TrimSpace(dir))
	if expanded == "" {
		return "", "", errors.New("directory is required")
	}
	absDir, err := filepath.Abs(expanded)
	if err != nil {
		return "", "", err
	}
	if !strings.HasSuffix(absDir, "/") {
		absDir += "/"
	}

	includePath = IncludeFilePath(p.Alias)
	contractedInclude := profiles.ContractHome(includePath)

	if runner.IsDryRun() {
		return includePath, absDir, nil
	}

	includeContent := fmt.Sprintf("[user]\n\tname = %s\n\temail = %s\n", p.GitName, p.GitEmail)
	if err := os.WriteFile(includePath, []byte(includeContent), 0o644); err != nil {
		return "", "", fmt.Errorf("write %s: %w", includePath, err)
	}

	gitCfgPath := GitConfigPath()
	existing := ""
	if data, err := os.ReadFile(gitCfgPath); err == nil {
		existing = string(data)
	} else if !errors.Is(err, os.ErrNotExist) {
		return "", "", fmt.Errorf("read ~/.gitconfig: %w", err)
	}

	header := fmt.Sprintf(`[includeIf "gitdir:%s"]`, absDir)
	updated := upsertIncludeIf(existing, header, contractedInclude)
	if err := os.WriteFile(gitCfgPath, []byte(updated), 0o644); err != nil {
		return "", "", fmt.Errorf("write ~/.gitconfig: %w", err)
	}
	return includePath, absDir, nil
}

func upsertIncludeIf(content, header, includePath string) string {
	lines := strings.Split(strings.ReplaceAll(content, "\r\n", "\n"), "\n")
	var out []string
	inTarget := false
	replaced := false

	for _, line := range lines {
		trimmed := strings.TrimSpace(line)
		if strings.HasPrefix(trimmed, "[") {
			if trimmed == header {
				inTarget = true
				if !replaced {
					out = append(out, header, "\tpath = "+includePath)
					replaced = true
				}
				continue
			}
			inTarget = false
		}
		if inTarget {
			continue
		}
		out = append(out, line)
	}

	if !replaced {
		for len(out) > 0 && strings.TrimSpace(out[len(out)-1]) == "" {
			out = out[:len(out)-1]
		}
		if len(out) > 0 {
			out = append(out, "")
		}
		out = append(out, header, "\tpath = "+includePath)
	}

	res := strings.Join(out, "\n")
	if !strings.HasSuffix(res, "\n") {
		res += "\n"
	}
	return res
}
