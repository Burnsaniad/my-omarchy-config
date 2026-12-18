# chgh

A full-screen terminal UI (TUI) for managing multiple GitHub accounts—handling `gh` CLI switching, Git global/local/folder identities (`includeIf`), SSH key generation, and `~/.ssh/config` managed blocks without commands to remember.

## Requirements

- `git`
- `ssh` & `ssh-keygen`
- GitHub CLI `gh` >= 2.40.0
- Go 1.22+ (to build from source)

## Build & Install

```bash
make build
make install   # installs to ~/.local/bin/chgh
make test      # runs unit and TUI tests
```

## CLI Usage

```bash
chgh              # launch interactive TUI
chgh <alias>      # switch directly to <alias> and exit
chgh --version    # show version
chgh --help       # show help
```

## Keybindings

| Key | Action |
| --- | --- |
| `↑` / `↓` or `j` / `k` | Move selection |
| `Enter` | Switch active account (`gh`, `git`, `ssh-agent`, active profile) |
| `a` | Add a new account (wizard: keygen, SSH config, upload, verify, `gh auth login`) |
| `e` | Edit selected profile |
| `d` | Delete selected profile (with optional key & `gh auth logout` checkboxes) |
| `r` | Point current repo's `origin` remote at selected account |
| `l` | Link a directory to selected account via `git includeIf` |
| `c` | Copy selected account's public SSH key to clipboard |
| `t` | Re-test SSH authentication for selected account |
| `x` | Run Doctor diagnostics (with `f` auto-fix for safe issues) |
| `i` | Import already logged-in `gh` accounts |
| `?` | Help screen |
| `q` / `Esc` / `Ctrl+C` | Quit |
