// Command chgh is an interactive TUI for managing multiple GitHub accounts.
package main

import (
	"context"
	"fmt"
	"os"
	"time"

	"chgh/internal/gh"
	"chgh/internal/gitcfg"
	"chgh/internal/profiles"
	"chgh/internal/runner"
	"chgh/internal/sshconfig"
	"chgh/internal/ui"

	tea "github.com/charmbracelet/bubbletea"
)

func main() {
	if err := run(os.Args[1:]); err != nil {
		fmt.Fprintln(os.Stderr, "chgh:", err)
		os.Exit(1)
	}
}

func run(args []string) error {
	if len(args) > 0 {
		switch args[0] {
		case "--version", "-v":
			fmt.Printf("chgh version %s\n", ui.Version)
			return nil
		case "--help", "-h":
			printHelp()
			return nil
		default:
			if len(args) > 1 || args[0][0] == '-' {
				printHelp()
				return fmt.Errorf("invalid arguments: %v", args)
			}
			return switchDirect(args[0])
		}
	}

	store, err := profiles.Load()
	if err != nil {
		return err
	}
	cwd, _ := os.Getwd()
	m := ui.NewModel(runner.ExecRunner{}, store, cwd)
	p := tea.NewProgram(m, tea.WithAltScreen())
	_, err = p.Run()
	return err
}

func switchDirect(alias string) error {
	store, err := profiles.Load()
	if err != nil {
		return err
	}
	p := store.Find(alias)
	if p == nil {
		return fmt.Errorf("profile %q not found", alias)
	}

	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	r := runner.ExecRunner{}

	if err := gh.Switch(ctx, r, p.GitHubUsername); err != nil {
		return err
	}
	if err := gitcfg.SetGlobalIdentity(ctx, r, p.GitName, p.GitEmail); err != nil {
		return err
	}
	if err := sshconfig.AddToAgent(ctx, r, p.SSHKeyPath); err != nil {
		fmt.Fprintf(os.Stderr, "note: ssh-add skipped (%v)\n", err)
	}
	store.Active = p.Alias
	if err := profiles.Save(store); err != nil {
		return err
	}
	fmt.Printf("Switched to %s (@%s, %s)\n", p.Alias, p.GitHubUsername, p.GitEmail)
	return nil
}

func printHelp() {
	fmt.Print(`chgh — TUI for managing multiple GitHub accounts

Usage:
  chgh              Launch the interactive TUI
  chgh <alias>      Switch directly to <alias> and exit
  chgh --version    Print version and exit
  chgh --help       Print this help and exit

Environment:
  CHGH_DRY_RUN=1    Log/skip mutating operations
  XDG_CONFIG_HOME   Override config directory (default ~/.config)
  NO_COLOR          Disable terminal colors
`)
}
