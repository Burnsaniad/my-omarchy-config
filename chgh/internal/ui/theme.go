// Package ui implements the Bubble Tea terminal user interface for chgh.
package ui

import (
	"os"

	"github.com/charmbracelet/lipgloss"
)

// Version is the application version, overridden at build time via ldflags.
var Version = "0.1.0"

// Styles holds the adaptive lipgloss styles used across all screens.
type Styles struct {
	AppTitle    lipgloss.Style
	HeaderBox   lipgloss.Style
	RepoBar     lipgloss.Style
	SectionHdr  lipgloss.Style
	SelectedRow lipgloss.Style
	NormalRow   lipgloss.Style
	ActiveDot   lipgloss.Style
	BadgeOK     lipgloss.Style
	BadgeErr    lipgloss.Style
	BadgeWarn   lipgloss.Style
	BadgeMuted  lipgloss.Style
	Success     lipgloss.Style
	Warning     lipgloss.Style
	Error       lipgloss.Style
	Muted       lipgloss.Style
	Footer      lipgloss.Style
	KeyHint     lipgloss.Style
	Box         lipgloss.Style
	InputLabel  lipgloss.Style
}

// DefaultStyles builds an adaptive light/dark theme respecting NO_COLOR.
func DefaultStyles() Styles {
	noColor := os.Getenv("NO_COLOR") != ""
	if noColor {
		return Styles{
			AppTitle:    lipgloss.NewStyle().Bold(true),
			HeaderBox:   lipgloss.NewStyle().Border(lipgloss.RoundedBorder()).Padding(0, 1),
			RepoBar:     lipgloss.NewStyle().Padding(0, 1),
			SectionHdr:  lipgloss.NewStyle().Bold(true),
			SelectedRow: lipgloss.NewStyle().Bold(true).Reverse(true).Padding(0, 1),
			NormalRow:   lipgloss.NewStyle().Padding(0, 1),
			ActiveDot:   lipgloss.NewStyle().Bold(true),
			BadgeOK:     lipgloss.NewStyle().Bold(true),
			BadgeErr:    lipgloss.NewStyle().Bold(true),
			BadgeWarn:   lipgloss.NewStyle().Bold(true),
			BadgeMuted:  lipgloss.NewStyle(),
			Success:     lipgloss.NewStyle().Bold(true),
			Warning:     lipgloss.NewStyle().Bold(true),
			Error:       lipgloss.NewStyle().Bold(true),
			Muted:       lipgloss.NewStyle(),
			Footer:      lipgloss.NewStyle().BorderTop(true).BorderStyle(lipgloss.NormalBorder()).Padding(0, 1),
			KeyHint:     lipgloss.NewStyle().Bold(true),
			Box:         lipgloss.NewStyle().Border(lipgloss.RoundedBorder()).Padding(1, 2),
			InputLabel:  lipgloss.NewStyle().Bold(true),
		}
	}

	accent := lipgloss.AdaptiveColor{Light: "#0969DA", Dark: "#58A6FF"}
	green := lipgloss.AdaptiveColor{Light: "#1A7F37", Dark: "#3FB950"}
	red := lipgloss.AdaptiveColor{Light: "#CF222E", Dark: "#F85149"}
	yellow := lipgloss.AdaptiveColor{Light: "#9A6700", Dark: "#D29922"}
	muted := lipgloss.AdaptiveColor{Light: "#57606A", Dark: "#8B949E"}
	border := lipgloss.AdaptiveColor{Light: "#D0D7DE", Dark: "#30363D"}
	selBg := lipgloss.AdaptiveColor{Light: "#DDF4FF", Dark: "#1F2937"}

	return Styles{
		AppTitle:    lipgloss.NewStyle().Bold(true).Foreground(accent),
		HeaderBox:   lipgloss.NewStyle().Border(lipgloss.RoundedBorder()).BorderForeground(border).Padding(0, 1),
		RepoBar:     lipgloss.NewStyle().Foreground(muted).Padding(0, 1),
		SectionHdr:  lipgloss.NewStyle().Bold(true).Foreground(accent),
		SelectedRow: lipgloss.NewStyle().Bold(true).Background(selBg).Padding(0, 1),
		NormalRow:   lipgloss.NewStyle().Padding(0, 1),
		ActiveDot:   lipgloss.NewStyle().Bold(true).Foreground(green),
		BadgeOK:     lipgloss.NewStyle().Foreground(green),
		BadgeErr:    lipgloss.NewStyle().Foreground(red),
		BadgeWarn:   lipgloss.NewStyle().Foreground(yellow),
		BadgeMuted:  lipgloss.NewStyle().Foreground(muted),
		Success:     lipgloss.NewStyle().Foreground(green).Bold(true),
		Warning:     lipgloss.NewStyle().Foreground(yellow).Bold(true),
		Error:       lipgloss.NewStyle().Foreground(red).Bold(true),
		Muted:       lipgloss.NewStyle().Foreground(muted),
		Footer:      lipgloss.NewStyle().BorderTop(true).BorderStyle(lipgloss.NormalBorder()).BorderForeground(border).Padding(0, 1),
		KeyHint:     lipgloss.NewStyle().Bold(true).Foreground(accent),
		Box:         lipgloss.NewStyle().Border(lipgloss.RoundedBorder()).BorderForeground(border).Padding(1, 2),
		InputLabel:  lipgloss.NewStyle().Bold(true),
	}
}
