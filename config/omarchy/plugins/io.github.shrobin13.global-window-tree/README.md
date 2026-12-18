# Global Window Tree

[![Omarchy Plugin](https://img.shields.io/badge/Omarchy-Plugin-blue.svg)](https://omarchy.org)
[![Author](https://img.shields.io/badge/Author-Sheikh%20Robin-informational.svg)](https://github.com/shrobin13)
[![GitHub Repository](https://img.shields.io/badge/GitHub-omarchy--global--window--tree-lightgrey.svg)](https://github.com/shrobin13/omarchy-global-window-tree)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

**Global Window Tree** (`io.github.shrobin13.global-window-tree`) is a fast, keyboard-centric modal overlay for [Omarchy](https://omarchy.org/) Linux and Hyprland. It organizes and displays every open window across all connected monitors and workspaces into an intuitive visual hierarchy (`Monitor → Workspace → Window`), providing instant navigation, fuzzy filtering, and single-keystroke window switching.

---

<p align="center">
  <img src="assets/preview.png" alt="Global Window Tree Preview" width="900">
</p>

---

## Features & Highlights

- **Multi-Monitor Hierarchy Panes:**
  - Automatically queries Hyprland's IPC state (`hyprctl monitors -j`, `workspaces -j`, `clients -j`, `activewindow -j`).
  - Lays out monitors side-by-side ordered left-to-right by physical geometry.
  - Groups windows by workspace slots with active status pills and window counters.
  - Renders application window class, window title, desktop theme icon, and hex window addresses connected by visual spine and branch elbows.

- **Vim-Inspired Navigation:**
  - Smooth cursor movement across selectable rows (`j` / `k` or Down / Up).
  - Half-page navigation jumps with `Ctrl + d` / `Ctrl + u`.
  - Instant jump to top (`gg`) and jump to bottom (`G`).
  - Seamless monitor column hopping with `Ctrl + h` / `Ctrl + l` or `Tab` / `Shift + Tab`.
  - Workspace folding/unfolding with `h` and `l`.
  - Jump to window or workspace with `Enter` (dismisses overlay automatically).

- **Real-Time Interactive Search:**
  - Press `/` to enter search mode at any time.
  - Live query filtering across window titles, application classes, and workspace names.
  - Cycle through matching search results forward and backward with `n` and `N`.
  - Press `Enter` to focus the matched item, or `Esc` to clear search and restore cursor position.

- **Theme & Compositor Integration:**
  - Native Quickshell overlay (`WlrLayershell.layer: Overlay`, `namespace: "global-window-tree"`).
  - Inherits system theme colors, typography, and animation curves live via `qs.Commons` (`Commons.Color` and `Style`).
  - Compositor glass blur and scrim dimming backdrop with mouse-to-dismiss support.

- **Accessibility & Performance Modes:**
  - **Reduced Motion:** Set `GLOBAL_WINDOW_TREE_REDUCED_MOTION=1` or `OMARCHY_TREE_REDUCED_MOTION=1` to disable animations for instant zero-latency HUD rendering.
  - **High Contrast:** Set `GLOBAL_WINDOW_TREE_HC=1` or `OMARCHY_TREE_HC=1` for solid opaque backgrounds, high-contrast borders, and zero blur dependency.

---

## Prerequisites

Global Window Tree runs natively on the Omarchy desktop environment:
- **Omarchy Quattro** (with `omarchy-shell` / Quickshell runtime)
- **Hyprland** (0.56+ or IPC-compatible compositor)
- **`hyprctl`** (standard Hyprland command-line tool)

No native compilation or external npm packages required (pure QML and JavaScript).

---

## Installation

### Method 1: The Omarchy CLI Way (Recommended)

Install directly from GitHub via the native Omarchy plugin manager:

```bash
# Add, clone, and automatically enable the plugin
omarchy plugin add https://github.com/shrobin13/omarchy-global-window-tree.git --enable --yes
```

*(Note: `omarchy plugin install` is also supported as an alias for `omarchy plugin add`)*

To verify the installation:

```bash
omarchy plugin list
# You should see: io.github.shrobin13.global-window-tree
```

---

### Method 2: Using the Installation Script

Run the automated [install.sh](install.sh) script:

```bash
# Standard installation from the repository directory
./install.sh

# Or install for local development (creates a symbolic link)
./install.sh --link
```

The script copies (or symlinks) the plugin into `~/.config/omarchy/plugins/io.github.shrobin13.global-window-tree`, validates the manifest, rescans plugins in `omarchy-shell`, and auto-enables the plugin.

---

### Method 3: Manual Installation

```bash
# 1. Clone into your user plugins directory
git clone https://github.com/shrobin13/omarchy-global-window-tree.git \
  ~/.config/omarchy/plugins/io.github.shrobin13.global-window-tree

# 2. Rescan plugins in Omarchy Shell
omarchy-shell shell rescanPlugins

# 3. Enable the plugin
omarchy plugin enable io.github.shrobin13.global-window-tree
```

---

## Removal & Uninstallation

### Method 1: Using the Omarchy CLI (Recommended)

```bash
omarchy plugin remove io.github.shrobin13.global-window-tree --yes
```

### Method 2: Using the Removal Script

```bash
# From the repository directory:
./remove.sh --yes
```

### Method 3: Manual Removal

```bash
# 1. Disable the plugin
omarchy-shell shell setPluginEnabled io.github.shrobin13.global-window-tree false

# 2. Delete the plugin directory
rm -rf ~/.config/omarchy/plugins/io.github.shrobin13.global-window-tree

# 3. Refresh Omarchy Shell
omarchy-shell shell rescanPlugins
```

---

## Configuration

### 1. Hyprland Keybinding

Add a keybinding in `~/.config/hypr/bindings.lua` to summon the overlay:

```lua
-- Toggle Global Window Tree overlay (e.g. Super + Shift + V)
o.bind("SUPER + SHIFT + V", "Global Window Tree",
  "omarchy-shell -q shell toggle io.github.shrobin13.global-window-tree")
```

After editing, reload Hyprland to activate:

```bash
hyprctl reload
```

### 2. Glass Backdrop Blur (Optional)

To enable compositor blur behind the overlay window, add this layer rule to your `~/.config/hypr/bindings.lua` (or `~/.config/hypr/hyprland.lua`):

```lua
hl.layer_rule({
  name = "global-window-tree-blur",
  match = { namespace = "^global-window-tree$" },
  blur = true,
  ignore_alpha = 0.5,
  no_anim = true,
})
```

---

## Keymap Reference

### Navigation Mode

| Key | Action |
| --- | --- |
| `j` / `↓` | Move cursor down to next item |
| `k` / `↑` | Move cursor up to previous item |
| `Ctrl + d` | Jump down 5 rows |
| `Ctrl + u` | Jump up 5 rows |
| `g g` | Jump to the very top item |
| `G` (`Shift + g`) | Jump to the very bottom item |
| `h` / `←` | Fold (collapse) current workspace |
| `l` / `→` | Unfold (expand) workspace, or jump into its first child window |
| `Ctrl + h` / `Shift + Tab` | Switch cursor to the previous monitor column |
| `Ctrl + l` / `Tab` | Switch cursor to the next monitor column |
| `/` | Enter interactive search mode |
| `Enter` | Focus selected window in Hyprland and dismiss overlay |
| `q` / `Esc` | Close / dismiss overlay |

### Search Mode (`/`)

| Key | Action |
| --- | --- |
| `Typing` | Dynamically filters window titles, classes, and workspace names |
| `n` | Jump cursor to next search match |
| `N` | Jump cursor to previous search match |
| `Enter` | Accept search selection and switch to normal navigation |
| `Esc` | Clear search query and restore previous cursor position |

### Mouse Interactions

| Action | Description |
| --- | --- |
| Click Window Row | Immediately focus window via Hyprland IPC and dismiss overlay |
| Click Workspace Header | Toggle workspace folded/unfolded state |
| Click Dim Backdrop | Dismiss overlay |

---

## Directory Structure

```
omarchy-global-window-tree/
├── manifest.json              # Omarchy shell plugin manifest
├── GlobalWindowTree.qml       # Main Quickshell overlay entry point
├── Model.js                   # Hyprland IPC snapshot parser & data normalizer
├── Tree.js                    # Tree state machine, row flattener, and search
├── install.sh                 # Quick installer script
├── remove.sh                  # Quick uninstaller script
├── assets/
│   └── preview.png            # Plugin preview image
├── components/
│   ├── AppIcon.qml            # Client icon loader from desktop themes
│   ├── Elbow.qml              # Shape-drawn connector elbow
│   ├── Footer.qml             # Bottom keybind hints and status bar
│   ├── MonitorColumn.qml      # Display monitor root container
│   ├── SearchBar.qml          # Live search query input widget
│   ├── Spine.qml              # Vertical tree trunk line
│   ├── WindowRow.qml          # Window client entry row
│   └── WorkspaceNode.qml      # Workspace slot header node
├── hyprland/
│   └── layer-rule.lua         # Hyprland blur and layer-shell rules
├── tests/
│   ├── model.test.js          # Unit tests for Model.js snapshot parsing
│   ├── tree.test.js           # Unit tests for Tree.js state & navigation
│   └── fixtures/              # Mock Hyprland JSON dumps
│       ├── activewindow.json
│       ├── clients.json
│       ├── monitors.json
│       └── workspaces.json
├── LICENSE                    # MIT License
└── README.md                  # Plugin documentation
```

---

## Testing & Development

Validate the plugin manifest against Omarchy's schema:

```bash
omarchy plugin validate .
```

Run JavaScript unit test suites:

```bash
node tests/model.test.js
node tests/tree.test.js
```

Direct shell IPC commands for testing:

```bash
# Toggle the overlay
omarchy-shell -q shell toggle io.github.shrobin13.global-window-tree

# Force show the overlay
omarchy-shell -q shell show io.github.shrobin13.global-window-tree

# Force hide the overlay
omarchy-shell -q shell hide io.github.shrobin13.global-window-tree
```

---

## License

This project is licensed under the [MIT License](LICENSE).

---

## Author

- **Author:** Sheikh Robin
- **GitHub:** [@shrobin13](https://github.com/shrobin13)
- **Repository:** [shrobin13/omarchy-global-window-tree](https://github.com/shrobin13/omarchy-global-window-tree)
