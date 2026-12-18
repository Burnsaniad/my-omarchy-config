#!/usr/bin/env bash
# ╔══════════════════════════════════════════════════════════════════════════╗
# ║   my-config  —  Automated Config & Dotfiles Installer                    ║
# ║   Omarchy / Arch Linux Setup                                             ║
# ╚══════════════════════════════════════════════════════════════════════════╝

set -euo pipefail

DOTFILES_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BACKUP_DIR="$HOME/.config-backups/$(date '+%Y%m%d_%H%M%S')"
MODE="symlink"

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
    --copy|-c)    MODE="copy" ;;
    --symlink|-s) MODE="symlink" ;;
    --help|-h)
      echo "Usage: ./install.sh [options]"
      echo "Options:"
      echo "  -s, --symlink   Symlink config files into ~ (default: edits stay in git)"
      echo "  -c, --copy      Copy config files into ~"
      echo "  -h, --help      Show this help"
      exit 0
      ;;
    *)
      warn "Unknown option: $arg"
      ;;
  esac
done

bold "\n🚀 Installing my-config ($MODE mode) from: $DOTFILES_DIR\n"

# Ensure target directories exist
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
  if [[ -e "$target" || -L "$target" ]]; then
    # Skip backup if already symlinked to the exact source
    if [[ -L "$target" ]] && [[ "$(readlink -f "$target")" == "$(readlink -f "$src")" ]]; then
      return 0
    fi
    # Remove broken symlinks without backing them up
    if [[ -L "$target" && ! -e "$target" ]]; then
      rm -f "$target"
      return 0
    fi
    mkdir -p "$BACKUP_DIR"
    cp -d "$target" "$BACKUP_DIR/" 2>/dev/null || mv "$target" "$BACKUP_DIR/"
    info "Backed up existing $(basename "$target") -> $BACKUP_DIR/"
  fi
}

install_item() {
  local src="$1"
  local dest="$2"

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
if [[ -L "$HOME/.config/omarchy/plugins/user.custom-bar" && ! -e "$HOME/.config/omarchy/plugins/user.custom-bar" ]]; then
  rm -f "$HOME/.config/omarchy/plugins/user.custom-bar"
  info "Removed stale symlink: $HOME/.config/omarchy/plugins/user.custom-bar"
fi

# 1. Shell & prompt
SHELL_LINKS=(
  "shell/.zshrc:$HOME/.zshrc"
  "shell/.p10k.zsh:$HOME/.p10k.zsh"
  "shell/zfunc/_download:$HOME/.zfunc/_download"
)

for entry in "${SHELL_LINKS[@]}"; do
  IFS=":" read -r rel_src dest <<< "$entry"
  install_item "$DOTFILES_DIR/$rel_src" "$dest"
done

# 2. XDG configs
CONFIG_LINKS=(
  "config/git/config:$HOME/.config/git/config"
  "config/hypr:$HOME/.config/hypr"
  "config/kitty/kitty.conf:$HOME/.config/kitty/kitty.conf"
  "config/mimeapps.list:$HOME/.config/mimeapps.list"
  "config/mise/config.toml:$HOME/.config/mise/config.toml"
  "config/nvim/lazyvim.json:$HOME/.config/nvim/lazyvim.json"
  "config/omarchy/shell.json:$HOME/.config/omarchy/shell.json"
  "config/xdg-terminals.list:$HOME/.config/xdg-terminals.list"
)

for entry in "${CONFIG_LINKS[@]}"; do
  IFS=":" read -r rel_src dest <<< "$entry"
  install_item "$DOTFILES_DIR/$rel_src" "$dest"
done

# 3. Omarchy plugins
OMARCHY_PLUGINS=(
  "io.github.shrobin13.global-window-tree"
  "user.calendar-panel"
  "user.notification-center"
  "user.system-stats"
)

for plugin in "${OMARCHY_PLUGINS[@]}"; do
  src="$DOTFILES_DIR/config/omarchy/plugins/$plugin"
  dest="$HOME/.config/omarchy/plugins/$plugin"
  install_item "$src" "$dest"
  if [[ -f "$src/manage.py" ]]; then
    chmod +x "$src/manage.py" "$dest/manage.py"
  fi
done

# 4. User binaries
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

# 5. Tools & native plugins
install_item "$DOTFILES_DIR/tools/hypr-zoom-pan" "$HOME/.local/src/hypr-zoom-pan"

if [[ -d "$HOME/.local/src/hypr-zoom-pan" ]]; then
  if command -v cmake >/dev/null 2>&1 && \
     command -v pkg-config >/dev/null 2>&1 && \
     pkg-config --exists hyprland 2>/dev/null && \
     (command -v g++ >/dev/null 2>&1 || command -v clang++ >/dev/null 2>&1 || command -v c++ >/dev/null 2>&1); then
    info "Building hypr-zoom-pan plugin..."
    if cmake -S "$HOME/.local/src/hypr-zoom-pan" -B "$HOME/.local/src/hypr-zoom-pan/build" >/dev/null && \
       cmake --build "$HOME/.local/src/hypr-zoom-pan/build" -j"$(nproc)" >/dev/null && \
       cmake --install "$HOME/.local/src/hypr-zoom-pan/build" >/dev/null; then
      ok "Built and installed hypr-zoom-pan.so -> $HOME/.local/lib/hypr-zoom-pan/"
    else
      warn "hypr-zoom-pan build failed; skipping plugin build (run hypr-zoom-rebuild later)."
    fi
  else
    warn "Missing build prerequisites (cmake, pkg-config, hyprland headers, or C++ compiler); skipping hypr-zoom-pan build."
  fi
fi

if [[ -d "$DOTFILES_DIR/tools/chgh" ]]; then
  if command -v go >/dev/null 2>&1; then
    info "Building and installing chgh..."
    if make -C "$DOTFILES_DIR/tools/chgh" install >/dev/null 2>&1; then
      ok "Built and installed chgh -> $HOME/.local/bin/chgh"
    else
      warn "chgh build failed; run 'make -C $DOTFILES_DIR/tools/chgh install' later."
    fi
  elif [[ -x "$DOTFILES_DIR/tools/chgh/chgh" ]]; then
    install -m 755 "$DOTFILES_DIR/tools/chgh/chgh" "$HOME/.local/bin/chgh"
    ok "Installed prebuilt chgh -> $HOME/.local/bin/chgh"
  else
    warn "Go not found; skipping chgh build."
  fi
fi

# 6. Rescan Omarchy shell plugins (layout & enabled plugins come from symlinked shell.json)
if command -v omarchy-shell >/dev/null 2>&1; then
  info "Rescanning Omarchy shell plugins..."
  omarchy-shell shell rescanPlugins >/dev/null 2>&1 || true
fi

# 7. Check for required & recommended CLI tools
bold "\n🔍 Checking system packages...\n"

PACKAGES=(
  "zsh:Shell:zsh"
  "fzf:Fuzzy finder:fzf"
  "bat:Syntax cat:bat"
  "eza:Modern ls:eza"
  "fd:Fast find:fd"
  "rg:Ripgrep:ripgrep"
  "zoxide:Smart cd:zoxide"
  "mise:Runtime manager:mise"
  "fastfetch:System info:fastfetch"
  "yt-dlp:Media downloader:yt-dlp"
  "ffmpeg:Audio/video converter:ffmpeg"
  "vivid:LS_COLORS generator:vivid"
)

MISSING_PKGS=()

for entry in "${PACKAGES[@]}"; do
  IFS=":" read -r bin desc pkg <<< "$entry"
  if command -v "$bin" >/dev/null 2>&1; then
    echo -e "  ${GREEN}✔${NC}  ${BOLD}${bin}${NC} (${desc})"
  else
    echo -e "  ${YELLOW}⚠️${NC}  ${BOLD}${bin}${NC} (${desc}) - ${YELLOW}not installed${NC}"
    MISSING_PKGS+=("$pkg")
  fi
done

if (( ${#MISSING_PKGS[@]} > 0 )); then
  bold "\n📦 To install missing tools, run:"
  echo -e "   ${CYAN}sudo pacman -S --needed ${MISSING_PKGS[*]}${NC}\n"
else
  bold "\n🎉 All core tools are installed!"
fi

bold "\n✅ Setup complete! Reload your shell with:"
echo -e "   ${CYAN}source ~/.zshrc${NC} or restart your terminal.\n"
