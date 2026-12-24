#!/usr/bin/env bash
# ╔══════════════════════════════════════════════════════════════════════════╗
# ║   my-config  —  Automated Config & Dotfiles Installer                    ║
# ║   Omarchy / Arch Linux Setup                                             ║
# ╚══════════════════════════════════════════════════════════════════════════╝

set -euo pipefail

DOTFILES_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BACKUP_DIR="$HOME/.config-backups/$(date '+%Y%m%d_%H%M%S')"
MODE="symlink"
DEPS_MODE="prompt" # prompt | install | skip

# Include user and mise shim paths so tools installed outside pacman are detected.
for _extra_path in "$HOME/.local/bin" "$HOME/.local/share/mise/shims"; do
  if [[ -d "$_extra_path" && ":$PATH:" != *":$_extra_path:"* ]]; then
    PATH="$_extra_path:$PATH"
  fi
done
unset _extra_path
export PATH

# Color helpers
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
BOLD='\033[1m'
NC='\033[0m'

info()  { echo -e "${CYAN}ℹ️  $*${NC}"; }
ok()    { echo -e "${GREEN}✔  $*${NC}"; }
warn()  { echo -e "${YELLOW}⚠️  $*${NC}"; }
error() { echo -e "${RED}❌  $*${NC}" >&2; }
bold()  { echo -e "${BOLD}$*${NC}"; }

# Parse arguments
for arg in "$@"; do
  case "$arg" in
    --copy|-c)       MODE="copy" ;;
    --symlink|-s)    MODE="symlink" ;;
    --install-deps)  DEPS_MODE="install" ;;
    --skip-deps)     DEPS_MODE="skip" ;;
    --help|-h)
      echo "Usage: ./install.sh [options]"
      echo "Options:"
      echo "  -s, --symlink      Symlink config files into ~ (default: edits stay in git)"
      echo "  -c, --copy         Copy config files into ~"
      echo "  --install-deps     Automatically install missing Arch packages with pacman"
      echo "  --skip-deps        Check dependencies only; never prompt or run pacman"
      echo "  -h, --help         Show this help"
      exit 0
      ;;
    *)
      error "Unknown option: $arg (use --help for usage)"
      exit 1
      ;;
  esac
done

bold "\n🚀 Installing my-config ($MODE mode) from: $DOTFILES_DIR\n"

# 1. Check required, build, and recommended dependencies BEFORE linking/building
# Format: "command:description:pacman-package"
PACKAGES=(
  # Core shell & CLI tools
  "zsh:Shell:zsh"
  "git:Version control (zinit & dotfiles):git"
  "git-lfs:Git LFS (required by config/git/config):git-lfs"
  "gh:GitHub CLI (git credential helper & chgh):github-cli"
  "jq:JSON processor (hypr-zoom & toggle-bar-style):jq"
  "python3:Python (plugin helpers & hypr-zoom-uninstall):python"
  "flock:File locking (hypr-zoom & loader):util-linux"
  "fzf:Fuzzy finder:fzf"
  "bat:Syntax cat:bat"
  "eza:Modern ls:eza"
  "fd:Fast find:fd"
  "rg:Ripgrep:ripgrep"
  "zoxide:Smart cd:zoxide"
  "mise:Runtime manager:mise"
  "fastfetch:System info:fastfetch"
  "vivid:LS_COLORS generator:vivid"
  # Default desktop apps referenced in config
  "kitty:Default terminal:kitty"
  "nvim:Default editor:neovim"
  "wl-paste:Clipboard helper (download --clipboard):wl-clipboard"
  "notify-send:Desktop notifications:libnotify"
  # Media downloader dependencies
  "yt-dlp:Media downloader:yt-dlp"
  "ffmpeg:Audio/video converter:ffmpeg"
  # Build prerequisites (hypr-zoom-pan & chgh)
  "cmake:CMake (builds hypr-zoom-pan):cmake"
  "pkg-config:pkgconf (builds hypr-zoom-pan):pkgconf"
  "g++:C++ compiler (builds hypr-zoom-pan):gcc"
  "make:Make (builds chgh):make"
  "go:Go compiler (builds chgh):go"
)

check_packages() {
  MISSING_PKGS=()
  local entry bin desc pkg seen=""
  for entry in "${PACKAGES[@]}"; do
    IFS=":" read -r bin desc pkg <<< "$entry"
    if command -v "$bin" >/dev/null 2>&1; then
      echo -e "  ${GREEN}✔${NC}  ${BOLD}${bin}${NC} (${desc})"
    else
      echo -e "  ${YELLOW}⚠️${NC}  ${BOLD}${bin}${NC} (${desc}) - ${YELLOW}not installed${NC}"
      if [[ " $seen " != *" $pkg "* ]]; then
        MISSING_PKGS+=("$pkg")
        seen="$seen $pkg"
      fi
    fi
  done
}

bold "🔍 Checking system dependencies...\n"
check_packages

if (( ${#MISSING_PKGS[@]} > 0 )); then
  echo ""
  if [[ "$DEPS_MODE" == "skip" ]]; then
    info "Skipping dependency installation (--skip-deps)."
  elif command -v pacman >/dev/null 2>&1; then
    if [[ "$DEPS_MODE" == "install" ]]; then
      info "Installing missing packages: ${MISSING_PKGS[*]}"
      sudo pacman -S --needed --noconfirm "${MISSING_PKGS[@]}"
      bold "\n🔍 Re-checking dependencies...\n"
      check_packages
    elif [[ -t 0 ]]; then
      read -r -p "📦 Install missing packages now with pacman (${MISSING_PKGS[*]})? [Y/n]: " _ans
      if [[ -z "$_ans" || "$_ans" =~ ^[Yy]$ ]]; then
        sudo pacman -S --needed "${MISSING_PKGS[@]}"
        bold "\n🔍 Re-checking dependencies...\n"
        check_packages
      fi
      unset _ans
    fi
  fi

  if (( ${#MISSING_PKGS[@]} > 0 )); then
    bold "\n📦 To install remaining missing packages, run:"
    echo -e "   ${CYAN}sudo pacman -S --needed ${MISSING_PKGS[*]}${NC}\n"
  fi
else
  ok "\nAll dependencies are installed!\n"
fi

# Warn specifically if git-lfs is missing because config/git/config sets required = true
if ! command -v git-lfs >/dev/null 2>&1; then
  warn "git-lfs is not installed, and config/git/config enables '[filter \"lfs\"] required = true'."
fi

# Ensure base target directories exist
mkdir -p \
  "$HOME/.local/bin" \
  "$HOME/.local/src" \
  "$HOME/.zfunc" \
  "$HOME/.local/state/zsh" \
  "$HOME/.config/git" \
  "$HOME/.config/kitty" \
  "$HOME/.config/mise" \
  "$HOME/.config/nvim" \
  "$HOME/.config/omarchy/plugins"

backup_file() {
  local target="$1"
  local src="$2"
  local resolved_target="" resolved_src=""
  if [[ -e "$target" || -L "$target" ]]; then
    resolved_target="$(readlink -f "$target" 2>/dev/null || true)"
    resolved_src="$(readlink -f "$src" 2>/dev/null || true)"
    # Skip backup if already symlinked to the exact source
    if [[ -L "$target" && -n "$resolved_target" && "$resolved_target" == "$resolved_src" ]]; then
      return 0
    fi
    # Remove broken symlinks without backing them up
    if [[ -L "$target" && ! -e "$target" ]]; then
      rm -f "$target"
      return 0
    fi
    local rel backup_dest
    if [[ "$target" == "$HOME/"* ]]; then
      rel="${target#"$HOME"/}"
    else
      rel="$(basename "$target")"
    fi
    backup_dest="$BACKUP_DIR/$rel"
    mkdir -p "$(dirname "$backup_dest")"
    cp -a "$target" "$backup_dest" 2>/dev/null || mv "$target" "$backup_dest"
    info "Backed up existing $rel -> $backup_dest"
  fi
}

install_item() {
  local src="$1"
  local dest="$2"

  if [[ ! -e "$src" ]]; then
    warn "Source missing, skipping: $src"
    return 0
  fi

  mkdir -p "$(dirname "$dest")"

  if [[ "$MODE" == "symlink" && -L "$dest" ]]; then
    local resolved_dest resolved_src
    resolved_dest="$(readlink -f "$dest" 2>/dev/null || true)"
    resolved_src="$(readlink -f "$src" 2>/dev/null || true)"
    if [[ -n "$resolved_dest" && "$resolved_dest" == "$resolved_src" ]]; then
      ok "Already linked: $dest -> $src"
      return 0
    fi
  fi

  backup_file "$dest" "$src"
  rm -rf "$dest"

  if [[ "$MODE" == "symlink" ]]; then
    ln -sfn "$src" "$dest"
    ok "Linked: $dest -> $src"
  else
    cp -a "$src" "$dest"
    ok "Copied: $src -> $dest"
  fi
}

# Remove stale broken plugin symlink if present
if [[ -L "$HOME/.config/omarchy/plugins/sheikh-robin.custom-bar" && ! -e "$HOME/.config/omarchy/plugins/sheikh-robin.custom-bar" ]]; then
  rm -f "$HOME/.config/omarchy/plugins/sheikh-robin.custom-bar"
  info "Removed stale symlink: $HOME/.config/omarchy/plugins/sheikh-robin.custom-bar"
fi

# 2. Shell & prompt
SHELL_LINKS=(
  "shell/.zshrc:$HOME/.zshrc"
  "shell/.p10k.zsh:$HOME/.p10k.zsh"
  "shell/zfunc/_download:$HOME/.zfunc/_download"
)

for entry in "${SHELL_LINKS[@]}"; do
  IFS=":" read -r rel_src dest <<< "$entry"
  install_item "$DOTFILES_DIR/$rel_src" "$dest"
done

# 3. XDG configs
CONFIG_LINKS=(
  "config/fcitx5/profile:$HOME/.config/fcitx5/profile"
  "config/git/config:$HOME/.config/git/config"
  "config/hypr:$HOME/.config/hypr"
  "config/kitty/kitty.conf:$HOME/.config/kitty/kitty.conf"
  "config/mimeapps.list:$HOME/.config/mimeapps.list"
  "config/mise/config.toml:$HOME/.config/mise/config.toml"
  "config/nvim/lazyvim.json:$HOME/.config/nvim/lazyvim.json"
  "config/omarchy/shell.json:$HOME/.config/omarchy/shell.json"
  "config/omarchy/shell.toml:$HOME/.config/omarchy/shell.toml"
  "config/xdg-terminals.list:$HOME/.config/xdg-terminals.list"
)

for entry in "${CONFIG_LINKS[@]}"; do
  IFS=":" read -r rel_src dest <<< "$entry"
  install_item "$DOTFILES_DIR/$rel_src" "$dest"
done

# 4. Omarchy plugins
OMARCHY_PLUGINS=(
  "io.github.rafi-sama.audio-priority"
  "io.github.rafi-sama.sleep-doctor"
  "io.github.shrobin13.global-window-tree"
  "rafi.keyboard-layout"
  "rafi.monitor"
  "rafi.notes"
  "rafi.notifications-center"
  "rafi.power"
  "rafi.system-monitor"
  "rafi.update-center"
  "rafi.warp"
  "sheikh-robin.calendar-panel"
  "sheikh-robin.notification-center"
  "sheikh-robin.system-stats"
)

for plugin in "${OMARCHY_PLUGINS[@]}"; do
  src="$DOTFILES_DIR/config/omarchy/plugins/$plugin"
  dest="$HOME/.config/omarchy/plugins/$plugin"
  install_item "$src" "$dest"
  if [[ -f "$src/manage.py" ]]; then
    chmod +x "$src/manage.py" "$dest/manage.py"
  fi
done

# 4b. Omarchy hooks
for hook in "post-update.d/update-center-refresh.hook"; do
  src="$DOTFILES_DIR/config/omarchy/hooks/$hook"
  dest="$HOME/.config/omarchy/hooks/$hook"
  mkdir -p "$(dirname "$dest")"
  install_item "$src" "$dest"
  chmod +x "$src" "$dest"
done

# 5. User binaries
BIN_SCRIPTS=(
  "download"
  "toggle-bar-style"
  "hypr-zoom"
  "hypr-zoom-load"
  "hypr-zoom-rebuild"
  "hypr-zoom-uninstall"
)

for script in "${BIN_SCRIPTS[@]}"; do
  src="$DOTFILES_DIR/bin/$script"
  dest="$HOME/.local/bin/$script"
  install_item "$src" "$dest"
  chmod +x "$src" "$dest"
done

# 6. Tools & native plugins
install_item "$DOTFILES_DIR/tools/hypr-zoom-pan" "$HOME/.local/src/hypr-zoom-pan"

if [[ -d "$HOME/.local/src/hypr-zoom-pan" ]]; then
  missing_hypr_deps=()
  command -v cmake >/dev/null 2>&1 || missing_hypr_deps+=("cmake")
  command -v pkg-config >/dev/null 2>&1 || missing_hypr_deps+=("pkg-config (pkgconf)")
  if ! command -v g++ >/dev/null 2>&1 && ! command -v clang++ >/dev/null 2>&1 && ! command -v c++ >/dev/null 2>&1; then
    missing_hypr_deps+=("C++ compiler (gcc)")
  fi
  if command -v pkg-config >/dev/null 2>&1 && ! pkg-config --exists hyprland 2>/dev/null; then
    missing_hypr_deps+=("hyprland dev headers ($(pkg-config --print-errors --exists hyprland 2>&1 | tr '\n' ' '))")
  fi

  if (( ${#missing_hypr_deps[@]} == 0 )); then
    src_dir="$HOME/.local/src/hypr-zoom-pan"
    build_dir="$src_dir/build"
    # Clear stale CMake cache if the source directory moved (e.g. repo restructured).
    if [[ -f "$build_dir/CMakeCache.txt" ]]; then
      cached_src="$(sed -n 's/^CMAKE_HOME_DIRECTORY:INTERNAL=//p' "$build_dir/CMakeCache.txt" | head -n 1)"
      actual_src="$(readlink -f "$src_dir" 2>/dev/null || printf '%s' "$src_dir")"
      resolved_cached="$(readlink -f "$cached_src" 2>/dev/null || printf '%s' "$cached_src")"
      if [[ -n "$cached_src" && "$resolved_cached" != "$actual_src" && "$cached_src" != "$src_dir" ]]; then
        info "Removing stale CMake build cache ($cached_src -> $src_dir)..."
        rm -rf "$build_dir"
      fi
    fi

    info "Building hypr-zoom-pan plugin..."
    build_log="$(mktemp)"
    if cmake -S "$src_dir" -B "$build_dir" >"$build_log" 2>&1 && \
       cmake --build "$build_dir" -j"$(nproc)" >>"$build_log" 2>&1 && \
       cmake --install "$build_dir" >>"$build_log" 2>&1; then
      ok "Built and installed hypr-zoom-pan.so -> $HOME/.local/lib/hypr-zoom-pan/"
    else
      warn "hypr-zoom-pan build failed (run hypr-zoom-rebuild after fixing):"
      tail -n 20 "$build_log" >&2
    fi
    rm -f "$build_log"
  else
    warn "Skipping hypr-zoom-pan build — missing: ${missing_hypr_deps[*]}"
  fi
fi

if [[ -d "$DOTFILES_DIR/tools/chgh" ]]; then
  missing_chgh_deps=()
  command -v make >/dev/null 2>&1 || missing_chgh_deps+=("make")
  command -v go >/dev/null 2>&1 || missing_chgh_deps+=("go")

  if (( ${#missing_chgh_deps[@]} == 0 )); then
    info "Building and installing chgh..."
    chgh_log="$(mktemp)"
    if make -C "$DOTFILES_DIR/tools/chgh" install >"$chgh_log" 2>&1; then
      ok "Built and installed chgh -> $HOME/.local/bin/chgh"
    else
      warn "chgh build failed (run 'make -C $DOTFILES_DIR/tools/chgh install' after fixing):"
      tail -n 20 "$chgh_log" >&2
    fi
    rm -f "$chgh_log"
  elif [[ -x "$DOTFILES_DIR/tools/chgh/chgh" ]]; then
    install -m 755 "$DOTFILES_DIR/tools/chgh/chgh" "$HOME/.local/bin/chgh"
    ok "Installed prebuilt chgh -> $HOME/.local/bin/chgh"
  else
    warn "Skipping chgh build — missing: ${missing_chgh_deps[*]}"
  fi
fi

# Activate zoom in the current session: reload binds and load the fresh plugin.
# hyprland.start only fires at login, so without this zoom stays inactive after
# a fresh install until the next logout/reboot.
if [[ -f "$HOME/.local/lib/hypr-zoom-pan/hypr-zoom-pan.so" ]]; then
  if [[ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]] && command -v hyprctl >/dev/null 2>&1; then
    info "Reloading Hyprland config and activating hypr-zoom-pan..."
    timeout 5 hyprctl plugin unload "$HOME/.local/lib/hypr-zoom-pan/hypr-zoom-pan.so" >/dev/null 2>&1 || true
    timeout 5 hyprctl reload >/dev/null 2>&1 || true
    HYPR_ZOOM_LOAD_DELAY=0 timeout 15 "$HOME/.local/bin/hypr-zoom-load" >/dev/null 2>&1 || true
  else
    warn "Hyprland not running; zoom activates automatically at next login."
  fi
fi

# 7. Rescan Omarchy shell plugins (layout & enabled plugins come from symlinked shell.json)
if command -v omarchy-shell >/dev/null 2>&1; then
  info "Rescanning Omarchy shell plugins..."
  omarchy-shell shell rescanPlugins >/dev/null 2>&1 || true
fi

bold "\n✅ Setup complete!"
if command -v mise >/dev/null 2>&1; then
  echo -e "   Sync mise toolchains with: ${CYAN}mise install${NC}"
fi
if command -v zsh >/dev/null 2>&1; then
  if [[ "${SHELL:-}" != */zsh ]]; then
    echo -e "   Start zsh with ${CYAN}zsh${NC} (or set default: ${CYAN}chsh -s \"$(command -v zsh)\"${NC})"
  else
    echo -e "   Reload your shell with: ${CYAN}source ~/.zshrc${NC} or restart your terminal."
  fi
fi
echo ""
