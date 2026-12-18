// Package runner abstracts external command execution for testability and dry-run support.
package runner

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"regexp"
	"strconv"
	"strings"
)

// Result holds the captured output and exit code of a command execution.
type Result struct {
	Stdout   string
	Stderr   string
	ExitCode int
}

// Combined returns stdout and stderr joined cleanly.
func (r Result) Combined() string {
	s := strings.TrimSpace(r.Stdout)
	e := strings.TrimSpace(r.Stderr)
	switch {
	case s != "" && e != "":
		return s + "\n" + e
	case s != "":
		return s
	default:
		return e
	}
}

// Runner executes external commands without a shell.
type Runner interface {
	Run(ctx context.Context, name string, args ...string) (Result, error)
	RunInDir(ctx context.Context, dir, name string, args ...string) (Result, error)
	RunWithStdin(ctx context.Context, stdin, name string, args ...string) (Result, error)
	LookPath(file string) (string, error)
}

// ExecRunner is the production Runner backed by os/exec.
type ExecRunner struct{}

// Run executes a command in the current working directory.
func (ExecRunner) Run(ctx context.Context, name string, args ...string) (Result, error) {
	return runCmd(ctx, "", "", name, args...)
}

// RunInDir executes a command in the specified directory.
func (ExecRunner) RunInDir(ctx context.Context, dir, name string, args ...string) (Result, error) {
	return runCmd(ctx, dir, "", name, args...)
}

// RunWithStdin executes a command with the provided standard input.
func (ExecRunner) RunWithStdin(ctx context.Context, stdin, name string, args ...string) (Result, error) {
	return runCmd(ctx, "", stdin, name, args...)
}

// LookPath searches for an executable in PATH.
func (ExecRunner) LookPath(file string) (string, error) {
	return exec.LookPath(file)
}

func runCmd(ctx context.Context, dir, stdin, name string, args ...string) (Result, error) {
	cmd := exec.CommandContext(ctx, name, args...)
	if dir != "" {
		cmd.Dir = dir
	}
	if stdin != "" {
		cmd.Stdin = strings.NewReader(stdin)
	}
	var stdout, stderr bytes.Buffer
	cmd.Stdout = &stdout
	cmd.Stderr = &stderr

	err := cmd.Run()
	res := Result{
		Stdout: stdout.String(),
		Stderr: stderr.String(),
	}
	if err != nil {
		var exitErr *exec.ExitError
		if errors.As(err, &exitErr) {
			res.ExitCode = exitErr.ExitCode()
			return res, err
		}
		res.ExitCode = -1
		return res, err
	}
	return res, nil
}

// IsDryRun reports whether CHGH_DRY_RUN=1 is enabled.
func IsDryRun() bool {
	return os.Getenv("CHGH_DRY_RUN") == "1"
}

// MissingDep describes a missing or outdated prerequisite tool.
type MissingDep struct {
	Name        string
	Reason      string
	InstallHint string
}

var ghVersionRe = regexp.MustCompile(`gh version (\d+)\.(\d+)\.(\d+)`)

// ParseGHVersion extracts major, minor, patch from `gh --version` output.
func ParseGHVersion(output string) (major, minor, patch int, ok bool) {
	m := ghVersionRe.FindStringSubmatch(output)
	if len(m) != 4 {
		return 0, 0, 0, false
	}
	major, _ = strconv.Atoi(m[1])
	minor, _ = strconv.Atoi(m[2])
	patch, _ = strconv.Atoi(m[3])
	return major, minor, patch, true
}

// CheckPrerequisites verifies git, ssh, ssh-keygen, and gh (>= 2.40.0).
func CheckPrerequisites(ctx context.Context, r Runner) []MissingDep {
	var missing []MissingDep

	tools := []struct {
		name string
		hint string
	}{
		{"git", "Install git: sudo pacman -S git (Linux) or brew install git (macOS)"},
		{"ssh", "Install OpenSSH: sudo pacman -S openssh (Linux) or built-in on macOS"},
		{"ssh-keygen", "Install OpenSSH: sudo pacman -S openssh (Linux) or built-in on macOS"},
	}
	for _, t := range tools {
		if _, err := r.LookPath(t.name); err != nil {
			missing = append(missing, MissingDep{
				Name:        t.name,
				Reason:      fmt.Sprintf("%s not found in PATH", t.name),
				InstallHint: t.hint,
			})
		}
	}

	if _, err := r.LookPath("gh"); err != nil {
		missing = append(missing, MissingDep{
			Name:        "gh",
			Reason:      "GitHub CLI (gh >= 2.40) not found in PATH",
			InstallHint: "Install gh: sudo pacman -S github-cli (Linux) or brew install gh (macOS)",
		})
		return missing
	}

	res, err := r.Run(ctx, "gh", "--version")
	if err != nil {
		missing = append(missing, MissingDep{
			Name:        "gh",
			Reason:      "Failed to run `gh --version`",
			InstallHint: "Reinstall GitHub CLI (gh >= 2.40)",
		})
		return missing
	}

	maj, min, _, ok := ParseGHVersion(res.Combined())
	if !ok || maj < 2 || (maj == 2 && min < 40) {
		missing = append(missing, MissingDep{
			Name:        "gh",
			Reason:      fmt.Sprintf("GitHub CLI >= 2.40.0 required (found: %s)", strings.Split(strings.TrimSpace(res.Combined()), "\n")[0]),
			InstallHint: "Upgrade gh: sudo pacman -Syu github-cli (Linux) or brew upgrade gh (macOS)",
		})
	}

	return missing
}
