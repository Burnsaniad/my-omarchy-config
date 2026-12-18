// Package profiles manages persistent GitHub account profiles in ~/.config/chgh/profiles.json.
package profiles

import (
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"regexp"
	"strings"

	"chgh/internal/runner"
)

// Profile represents a single managed GitHub account configuration.
type Profile struct {
	Alias          string `json:"alias"`
	GitHubUsername string `json:"github_username"`
	GitName        string `json:"git_name"`
	GitEmail       string `json:"git_email"`
	SSHKeyPath     string `json:"ssh_key_path"`
	SSHHostAlias   string `json:"ssh_host_alias"`
}

// Store holds all configured profiles and the currently active alias.
type Store struct {
	Active   string    `json:"active"`
	Profiles []Profile `json:"profiles"`
}

var aliasRe = regexp.MustCompile(`^[a-z0-9_-]+$`)

// HomeDir returns the user's home directory, respecting the HOME env var.
func HomeDir() string {
	if h := os.Getenv("HOME"); h != "" {
		return h
	}
	h, _ := os.UserHomeDir()
	return h
}

// ExpandHome replaces a leading ~/ with the current HOME directory.
func ExpandHome(p string) string {
	if p == "~" {
		return HomeDir()
	}
	if strings.HasPrefix(p, "~/") {
		return filepath.Join(HomeDir(), p[2:])
	}
	return p
}

// ContractHome replaces a leading HOME directory prefix with ~/.
func ContractHome(p string) string {
	home := HomeDir()
	if home == "" {
		return p
	}
	if p == home {
		return "~"
	}
	prefix := home + string(filepath.Separator)
	if strings.HasPrefix(p, prefix) {
		return "~/" + strings.TrimPrefix(p, prefix)
	}
	return p
}

// ConfigDir returns the chgh config directory, respecting XDG_CONFIG_HOME and HOME.
func ConfigDir() string {
	if xdg := os.Getenv("XDG_CONFIG_HOME"); xdg != "" {
		return filepath.Join(xdg, "chgh")
	}
	return filepath.Join(HomeDir(), ".config", "chgh")
}

// ProfilesPath returns the full path to profiles.json.
func ProfilesPath() string {
	return filepath.Join(ConfigDir(), "profiles.json")
}

// DefaultSSHKeyPath returns the default private key path for an alias.
func DefaultSSHKeyPath(alias string) string {
	return fmt.Sprintf("~/.ssh/id_ed25519_%s", alias)
}

// DefaultSSHHostAlias returns the default SSH Host alias for an alias.
func DefaultSSHHostAlias(alias string) string {
	return fmt.Sprintf("github-%s", alias)
}

// Load reads profiles.json from disk, returning an empty Store if it does not exist.
func Load() (*Store, error) {
	path := ProfilesPath()
	data, err := os.ReadFile(path)
	if err != nil {
		if errors.Is(err, os.ErrNotExist) {
			return &Store{}, nil
		}
		return nil, fmt.Errorf("read profiles: %w", err)
	}
	var s Store
	if err := json.Unmarshal(data, &s); err != nil {
		return nil, fmt.Errorf("parse profiles: %w", err)
	}
	for i := range s.Profiles {
		if s.Profiles[i].SSHHostAlias == "" {
			s.Profiles[i].SSHHostAlias = DefaultSSHHostAlias(s.Profiles[i].Alias)
		}
		if s.Profiles[i].SSHKeyPath == "" {
			s.Profiles[i].SSHKeyPath = DefaultSSHKeyPath(s.Profiles[i].Alias)
		}
	}
	return &s, nil
}

// Save atomically writes profiles.json with 0700 directory and 0600 file permissions.
func Save(s *Store) error {
	if runner.IsDryRun() {
		return nil
	}
	dir := ConfigDir()
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return fmt.Errorf("create config dir: %w", err)
	}
	if err := os.Chmod(dir, 0o700); err != nil {
		return fmt.Errorf("chmod config dir: %w", err)
	}

	data, err := json.MarshalIndent(s, "", "  ")
	if err != nil {
		return fmt.Errorf("marshal profiles: %w", err)
	}
	data = append(data, '\n')

	tmp, err := os.CreateTemp(dir, ".profiles.*.json.tmp")
	if err != nil {
		return fmt.Errorf("create temp file: %w", err)
	}
	tmpName := tmp.Name()
	cleanup := true
	defer func() {
		if cleanup {
			_ = os.Remove(tmpName)
		}
	}()

	if err := tmp.Chmod(0o600); err != nil {
		_ = tmp.Close()
		return fmt.Errorf("chmod temp file: %w", err)
	}
	if _, err := tmp.Write(data); err != nil {
		_ = tmp.Close()
		return fmt.Errorf("write temp file: %w", err)
	}
	if err := tmp.Close(); err != nil {
		return fmt.Errorf("close temp file: %w", err)
	}

	if err := os.Rename(tmpName, ProfilesPath()); err != nil {
		return fmt.Errorf("rename profiles: %w", err)
	}
	cleanup = false
	return nil
}

// Find returns a pointer to the profile with the given alias, or nil if not found.
func (s *Store) Find(alias string) *Profile {
	for i := range s.Profiles {
		if s.Profiles[i].Alias == alias {
			return &s.Profiles[i]
		}
	}
	return nil
}

// ActiveProfile returns the currently active profile, or nil if none is active.
func (s *Store) ActiveProfile() *Profile {
	if s.Active == "" {
		return nil
	}
	return s.Find(s.Active)
}

// Upsert adds a new profile or updates an existing one matched by oldAlias.
func (s *Store) Upsert(oldAlias string, p Profile) {
	if p.SSHHostAlias == "" {
		p.SSHHostAlias = DefaultSSHHostAlias(p.Alias)
	}
	if p.SSHKeyPath == "" {
		p.SSHKeyPath = DefaultSSHKeyPath(p.Alias)
	}
	for i := range s.Profiles {
		if s.Profiles[i].Alias == oldAlias || (oldAlias == "" && s.Profiles[i].Alias == p.Alias) {
			s.Profiles[i] = p
			if s.Active == oldAlias && oldAlias != "" {
				s.Active = p.Alias
			}
			return
		}
	}
	s.Profiles = append(s.Profiles, p)
}

// Remove deletes the profile with the given alias and clears Active if it matched.
func (s *Store) Remove(alias string) {
	out := s.Profiles[:0]
	for _, p := range s.Profiles {
		if p.Alias != alias {
			out = append(out, p)
		}
	}
	s.Profiles = out
	if s.Active == alias {
		s.Active = ""
	}
}

// ValidateAlias checks that alias matches [a-z0-9_-]+ and is unique (ignoring ignoreAlias).
func ValidateAlias(alias string, existing []Profile, ignoreAlias string) error {
	alias = strings.TrimSpace(alias)
	if alias == "" {
		return errors.New("alias is required")
	}
	if !aliasRe.MatchString(alias) {
		return errors.New("alias must match [a-z0-9_-]+")
	}
	for _, p := range existing {
		if p.Alias == alias && p.Alias != ignoreAlias {
			return fmt.Errorf("alias %q already exists", alias)
		}
	}
	return nil
}

// ValidateEmail performs a basic format check on an email address.
func ValidateEmail(email string) error {
	email = strings.TrimSpace(email)
	if email == "" {
		return errors.New("email is required")
	}
	at := strings.Index(email, "@")
	if at <= 0 || at >= len(email)-1 {
		return errors.New("invalid email format")
	}
	domain := email[at+1:]
	if !strings.Contains(domain, ".") || strings.HasPrefix(domain, ".") || strings.HasSuffix(domain, ".") {
		return errors.New("invalid email domain")
	}
	return nil
}
