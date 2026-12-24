// Package sshconfig manages SSH keys, ~/.ssh/config managed blocks, and SSH auth checks.
package sshconfig

import (
	"context"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"strings"
	"time"

	"chgh/internal/profiles"
	"chgh/internal/runner"
)

// SSHDir returns ~/.ssh respecting HOME.
func SSHDir() string {
	return filepath.Join(profiles.HomeDir(), ".ssh")
}

// ConfigPath returns ~/.ssh/config respecting HOME.
func ConfigPath() string {
	return filepath.Join(SSHDir(), "config")
}

// BackupPath returns ~/.ssh/config.chgh.bak respecting HOME.
func BackupPath() string {
	return filepath.Join(SSHDir(), "config.chgh.bak")
}

// BlockStart returns the opening marker line for a managed profile block.
func BlockStart(alias string) string {
	return fmt.Sprintf("# >>> chgh:%s >>>", alias)
}

// BlockEnd returns the closing marker line for a managed profile block.
func BlockEnd(alias string) string {
	return fmt.Sprintf("# <<< chgh:%s <<<", alias)
}

// RenderBlock formats the managed SSH config block for a profile.
func RenderBlock(p profiles.Profile) string {
	hostAlias := p.SSHHostAlias
	if hostAlias == "" {
		hostAlias = profiles.DefaultSSHHostAlias(p.Alias)
	}
	keyPath := p.SSHKeyPath
	if keyPath == "" {
		keyPath = profiles.DefaultSSHKeyPath(p.Alias)
	}
	return strings.Join([]string{
		BlockStart(p.Alias),
		fmt.Sprintf("Host %s", hostAlias),
		"  HostName github.com",
		"  User git",
		fmt.Sprintf("  IdentityFile %s", keyPath),
		"  IdentitiesOnly yes",
		BlockEnd(p.Alias),
	}, "\n")
}

// UpsertBlock backs up ~/.ssh/config and idempotently inserts or replaces the profile's block.
func UpsertBlock(p profiles.Profile) error {
	if runner.IsDryRun() {
		return nil
	}
	sshDir := SSHDir()
	if err := os.MkdirAll(sshDir, 0o700); err != nil {
		return fmt.Errorf("create ~/.ssh: %w", err)
	}

	cfgPath := ConfigPath()
	existing := ""
	if data, err := os.ReadFile(cfgPath); err == nil {
		existing = string(data)
		if err := writeFileAtomic(BackupPath(), data, 0o600); err != nil {
			return fmt.Errorf("backup ssh config: %w", err)
		}
	} else if !errors.Is(err, os.ErrNotExist) {
		return fmt.Errorf("read ssh config: %w", err)
	}

	block := RenderBlock(p)
	updated := upsertInContent(existing, p.Alias, block)
	return writeFileAtomic(cfgPath, []byte(updated), 0o600)
}

// RemoveBlock removes the managed SSH config block for alias if present.
func RemoveBlock(alias string) error {
	if runner.IsDryRun() {
		return nil
	}
	cfgPath := ConfigPath()
	data, err := os.ReadFile(cfgPath)
	if err != nil {
		if errors.Is(err, os.ErrNotExist) {
			return nil
		}
		return fmt.Errorf("read ssh config: %w", err)
	}

	if err := writeFileAtomic(BackupPath(), data, 0o600); err != nil {
		return fmt.Errorf("backup ssh config: %w", err)
	}
	updated := removeFromContent(string(data), alias)
	return writeFileAtomic(cfgPath, []byte(updated), 0o600)
}

// HasBlock reports whether ~/.ssh/config contains a managed block for alias.
func HasBlock(alias string) (bool, error) {
	data, err := os.ReadFile(ConfigPath())
	if err != nil {
		if errors.Is(err, os.ErrNotExist) {
			return false, nil
		}
		return false, err
	}
	start := BlockStart(alias)
	end := BlockEnd(alias)
	content := string(data)
	sIdx := strings.Index(content, start)
	if sIdx < 0 {
		return false, nil
	}
	eIdx := strings.Index(content[sIdx:], end)
	return eIdx > 0, nil
}

func upsertInContent(content, alias, block string) string {
	start := BlockStart(alias)
	end := BlockEnd(alias)
	lines := strings.Split(strings.ReplaceAll(content, "\r\n", "\n"), "\n")

	var out []string
	inBlock := false
	replaced := false

	for _, line := range lines {
		trimmed := strings.TrimSpace(line)
		if !inBlock && trimmed == start {
			inBlock = true
			if !replaced {
				out = append(out, block)
				replaced = true
			}
			continue
		}
		if inBlock {
			if trimmed == end {
				inBlock = false
			}
			continue
		}
		out = append(out, line)
	}

	if !replaced {
		// Trim trailing blank lines before appending cleanly.
		for len(out) > 0 && strings.TrimSpace(out[len(out)-1]) == "" {
			out = out[:len(out)-1]
		}
		if len(out) > 0 {
			out = append(out, "")
		}
		out = append(out, block)
	}

	res := strings.Join(out, "\n")
	if !strings.HasSuffix(res, "\n") {
		res += "\n"
	}
	return res
}

func removeFromContent(content, alias string) string {
	start := BlockStart(alias)
	end := BlockEnd(alias)
	lines := strings.Split(strings.ReplaceAll(content, "\r\n", "\n"), "\n")

	var out []string
	inBlock := false
	for _, line := range lines {
		trimmed := strings.TrimSpace(line)
		if !inBlock && trimmed == start {
			inBlock = true
			continue
		}
		if inBlock {
			if trimmed == end {
				inBlock = false
			}
			continue
		}
		out = append(out, line)
	}

	for len(out) > 0 && strings.TrimSpace(out[len(out)-1]) == "" {
		out = out[:len(out)-1]
	}
	if len(out) == 0 {
		return ""
	}
	return strings.Join(out, "\n") + "\n"
}

func writeFileAtomic(path string, data []byte, mode os.FileMode) error {
	dir := filepath.Dir(path)
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return err
	}
	tmp, err := os.CreateTemp(dir, ".tmp-*")
	if err != nil {
		return err
	}
	tmpName := tmp.Name()
	cleanup := true
	defer func() {
		if cleanup {
			_ = os.Remove(tmpName)
		}
	}()

	if err := tmp.Chmod(mode); err != nil {
		_ = tmp.Close()
		return err
	}
	if _, err := tmp.Write(data); err != nil {
		_ = tmp.Close()
		return err
	}
	if err := tmp.Close(); err != nil {
		return err
	}
	if err := os.Rename(tmpName, path); err != nil {
		return err
	}
	cleanup = false
	return nil
}

// KeyExists reports whether the private key file already exists on disk.
func KeyExists(keyPath string) bool {
	_, err := os.Stat(profiles.ExpandHome(keyPath))
	return err == nil
}

// KeyPermissionsTooBroad reports whether the private key has permissions broader than 0600.
func KeyPermissionsTooBroad(keyPath string) (bool, os.FileMode, error) {
	info, err := os.Stat(profiles.ExpandHome(keyPath))
	if err != nil {
		return false, 0, err
	}
	perm := info.Mode().Perm()
	return perm&0o177 != 0, perm, nil
}

// FixKeyPermissions sets the private key file permissions to 0600.
func FixKeyPermissions(keyPath string) error {
	if runner.IsDryRun() {
		return nil
	}
	return os.Chmod(profiles.ExpandHome(keyPath), 0o600)
}

// GenerateKey creates a new ed25519 SSH key pair with an empty passphrase.
// It refuses to overwrite an existing key.
func GenerateKey(ctx context.Context, r runner.Runner, keyPath, email string) error {
	if KeyExists(keyPath) {
		return fmt.Errorf("SSH key already exists at %s", keyPath)
	}
	if runner.IsDryRun() {
		return nil
	}
	expanded := profiles.ExpandHome(keyPath)
	if err := os.MkdirAll(filepath.Dir(expanded), 0o700); err != nil {
		return fmt.Errorf("create ~/.ssh: %w", err)
	}
	res, err := r.Run(ctx, "ssh-keygen", "-t", "ed25519", "-C", email, "-f", expanded, "-N", "")
	if err != nil {
		return fmt.Errorf("ssh-keygen failed: %s", res.Combined())
	}
	return nil
}

// DeleteKeys removes the private key and its .pub counterpart if present.
func DeleteKeys(keyPath string) error {
	if runner.IsDryRun() {
		return nil
	}
	expanded := profiles.ExpandHome(keyPath)
	for _, p := range []string{expanded, expanded + ".pub"} {
		if err := os.Remove(p); err != nil && !errors.Is(err, os.ErrNotExist) {
			return err
		}
	}
	return nil
}

// RenameKeyFiles moves an existing key pair if oldPath exists and newPath does not.
func RenameKeyFiles(oldPath, newPath string) error {
	if runner.IsDryRun() {
		return nil
	}
	oldExp := profiles.ExpandHome(oldPath)
	newExp := profiles.ExpandHome(newPath)
	if oldExp == newExp {
		return nil
	}
	if _, err := os.Stat(oldExp); errors.Is(err, os.ErrNotExist) {
		return nil
	}
	if _, err := os.Stat(newExp); err == nil {
		return fmt.Errorf("target key %s already exists", newPath)
	}
	if err := os.Rename(oldExp, newExp); err != nil {
		return err
	}
	if _, err := os.Stat(oldExp + ".pub"); err == nil {
		if err := os.Rename(oldExp+".pub", newExp+".pub"); err != nil {
			return err
		}
	}
	return nil
}

// ReadPublicKey returns the trimmed contents of <keyPath>.pub.
func ReadPublicKey(keyPath string) (string, error) {
	pubPath := profiles.ExpandHome(keyPath) + ".pub"
	data, err := os.ReadFile(pubPath)
	if err != nil {
		return "", err
	}
	return strings.TrimSpace(string(data)), nil
}

var sshAuthUserRe = regexp.MustCompile(`Hi ([^!\s]+)!`)

// TestAuth tests SSH authentication against GitHub via the given host alias.
func TestAuth(ctx context.Context, r runner.Runner, hostAlias string) (ok bool, username string, raw string, err error) {
	res, runErr := r.Run(ctx, "ssh", "-o", "BatchMode=yes", "-o", "ConnectTimeout=5", "-T", "git@"+hostAlias)
	raw = res.Combined()
	if strings.Contains(raw, "successfully authenticated") {
		if m := sshAuthUserRe.FindStringSubmatch(raw); len(m) == 2 {
			username = m[1]
		}
		return true, username, raw, nil
	}
	if runErr != nil {
		return false, "", raw, runErr
	}
	return false, "", raw, errors.New("unexpected ssh output")
}

// AddToAgent adds the private key to ssh-agent if SSH_AUTH_SOCK is set.
func AddToAgent(ctx context.Context, r runner.Runner, keyPath string) error {
	if runner.IsDryRun() {
		return nil
	}
	if os.Getenv("SSH_AUTH_SOCK") == "" {
		return errors.New("ssh-agent not running")
	}
	res, err := r.Run(ctx, "ssh-add", profiles.ExpandHome(keyPath))
	if err != nil {
		return fmt.Errorf("ssh-add: %s", res.Combined())
	}
	return nil
}

// CopyToClipboard copies text using the first available system clipboard utility.
func CopyToClipboard(ctx context.Context, r runner.Runner, text string) (string, error) {
	if runner.IsDryRun() {
		return "dry-run", nil
	}
	candidates := []struct {
		bin  string
		args []string
	}{
		{"pbcopy", nil},
		{"wl-copy", nil},
		{"xclip", []string{"-selection", "clipboard"}},
		{"clip.exe", nil},
	}
	for _, c := range candidates {
		path, err := r.LookPath(c.bin)
		if err != nil {
			continue
		}
		if isExecRunner(r) {
			if err := runClipboardCmd(ctx, path, c.args, text); err == nil {
				return c.bin, nil
			}
			continue
		}
		if _, err := r.RunWithStdin(ctx, text, c.bin, c.args...); err == nil {
			return c.bin, nil
		}
	}
	return "", errors.New("no clipboard tool found (pbcopy, wl-copy, xclip, clip.exe)")
}

func isExecRunner(r runner.Runner) bool {
	switch r.(type) {
	case runner.ExecRunner, *runner.ExecRunner:
		return true
	default:
		return false
	}
}

func runClipboardCmd(ctx context.Context, bin string, args []string, text string) error {
	cmd := exec.CommandContext(ctx, bin, args...)
	cmd.Stdin = strings.NewReader(text)
	// Do not attach stdout/stderr pipes: wl-copy and xclip fork background
	// daemons that inherit those FDs and keep them open until the clipboard
	// selection is replaced, which would otherwise block cmd.Run() indefinitely.
	cmd.Stdout = nil
	cmd.Stderr = nil
	cmd.WaitDelay = 500 * time.Millisecond
	return cmd.Run()
}
