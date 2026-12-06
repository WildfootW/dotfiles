#!/usr/bin/env bash
#   WildfootW's dotfiles — shared library
#   GitHub: github.com/WildfootW
#
#   All actionable logic lives here as functions. Both setup.sh (one-shot
#   first-run installer) and maintenance.sh (interactive menu) source this
#   file, so there is a single source of truth for every command that runs.
#
#   Targets: Ubuntu 24.04 / 26.04 (apt) and RHEL/Rocky/Alma (dnf). macOS dropped.

# ---------------------------------------------------------------------------
# Paths & environment
# ---------------------------------------------------------------------------
LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DOTFILES_ROOT="$(dirname "$LIB_DIR")"
# Allow callers (setup.sh) to override; default to the obvious values.
: "${HomeDirectory:=$HOME}"
: "${CurrentUser:=$USER}"

# Tools this installer drops into ~/.local/bin (nvim, fnm, uv, starship, claude)
# and ~/.cargo/bin must be visible to the later steps of the same run. On a
# fresh machine the login PATH has neither yet (Ubuntu's ~/.profile only adds
# ~/.local/bin when it already exists), so e.g. the Node-via-fnm step and
# setup_neovim would be skipped as "not found" right after installing them.
_path_prepend() { case ":$PATH:" in *":$1:"*) ;; *) PATH="$1:$PATH" ;; esac; }
_path_prepend "$HomeDirectory/.cargo/bin"
_path_prepend "$HomeDirectory/.local/bin"
export PATH

GIT_EMAIL="wildfootw@wildfoo.tw"
GIT_NAME="WildfootW"
NERD_FONT_VERSION="v3.5.1"
NERD_FONT_NAME="IosevkaTerm"   # IosevkaTerm.tar.xz from the Nerd Fonts release
APT_MIRROR="https://mirror.twds.com.tw/ubuntu"   # Taiwan mirror (faster locally)

# Detect the distribution (for display) and the package-manager family.
# shellcheck source=check_distribution.sh
source "$LIB_DIR/check_distribution.sh"
if   command -v apt-get >/dev/null 2>&1; then PKG_FAMILY="apt"
elif command -v dnf     >/dev/null 2>&1; then PKG_FAMILY="dnf"
elif command -v yum     >/dev/null 2>&1; then PKG_FAMILY="yum"
else PKG_FAMILY="unknown"; fi

# ---------------------------------------------------------------------------
# Output & interaction helpers
# ---------------------------------------------------------------------------
info()  { printf '\033[1;32m[*]\033[0m %s\n' "$*"; }
warn()  { printf '\033[1;33m[!]\033[0m %s\n' "$*"; }
err()   { printf '\033[1;31m[x]\033[0m %s\n' "$*" >&2; }
title() { printf '\n\033[1;36m==> %s\033[0m\n' "$*"; }

# Unattended mode: `./setup.sh --yes` (or DOTFILES_ASSUME_YES=1) answers every
# prompt with its automatic answer instead of reading the terminal.
assume_yes() { [ "${DOTFILES_ASSUME_YES:-0}" = 1 ]; }

# confirm "message" [auto]  -> returns 0 on yes, 1 on no (default: no)
# `auto` (y|n, default y) is the answer used in unattended mode. Pass n for
# prompts where "yes" means redoing something that is already done.
confirm() {
    local reply auto="${2:-y}"
    if assume_yes; then
        printf '\033[1;34m[?]\033[0m %s [auto: %s]\n' "$1" "$auto"
        [ "$auto" = y ]
        return
    fi
    printf '\033[1;34m[?]\033[0m %s [y/N] ' "$1"
    read -r reply
    [[ "$reply" =~ ^[Yy]$ ]]
}

# run_cmd "description" cmd args...  -> print the command, confirm, then run
run_cmd() {
    local desc="$1"; shift
    printf '    %s\n      $ %s\n' "$desc" "$*"
    if confirm "Run this?"; then
        "$@"
    else
        warn "skipped"
    fi
}

# node lives in fnm's per-shell directory, which only `fnm env` (run by
# zshrc) puts on PATH. Load it for this process, or node / npm read as missing
# whenever we run from setup.sh or any shell that is not the configured zsh.
_load_fnm_env() {
    if ! command -v node >/dev/null 2>&1 && command -v fnm >/dev/null 2>&1; then
        eval "$(fnm env --shell bash 2>/dev/null)"
    fi
}

# pkg_install pkg...  -> install packages with the detected package manager
pkg_install() {
    case "$PKG_FAMILY" in
        apt)
            if assume_yes; then
                # No debconf dialogs (tzdata, service restarts) in unattended mode.
                sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y "$@"
            else
                sudo apt-get install -y "$@"
            fi
            ;;
        dnf) sudo dnf install -y "$@" ;;
        yum) sudo yum install -y "$@" ;;
        *)   err "Unknown package manager; install manually: $*"; return 1 ;;
    esac
}

# ensure_sudo -> in unattended mode, make sure sudo will not stop the run to
# ask for a password halfway through: ask once up front if needed, then keep
# the timestamp fresh until this script exits. No-op in interactive mode.
ensure_sudo() {
    assume_yes || return 0
    if ! sudo -n true 2>/dev/null; then
        info "sudo needs your password once; the rest of the run is unattended."
        if ! sudo -v; then
            err "Could not get sudo. Run from a terminal, or without --yes."
            return 1
        fi
    fi
    # Downloads can outlast sudo's default 15-minute timestamp.
    ( while kill -0 "$$" 2>/dev/null; do sudo -n -v 2>/dev/null; sleep 60; done ) &
    disown 2>/dev/null || true
}

# ---------------------------------------------------------------------------
# Steps
# ---------------------------------------------------------------------------

# [M] Switch the Ubuntu APT mirror to a faster (Taiwan) one.
# Handles both the new deb822 file (24.04: ubuntu.sources) and the legacy
# sources.list. Backs up once before editing; idempotent on re-run.
set_apt_mirror() {
    title "Switch APT mirror -> $APT_MIRROR"
    if [ "$PKG_FAMILY" != "apt" ]; then
        warn "Not an apt-based system; mirror switch skipped."
        return 0
    fi
    local files=() f
    [ -f /etc/apt/sources.list.d/ubuntu.sources ] && files+=("/etc/apt/sources.list.d/ubuntu.sources")
    [ -f /etc/apt/sources.list ] && files+=("/etc/apt/sources.list")
    if [ ${#files[@]} -eq 0 ]; then
        err "No apt sources file found (/etc/apt/sources.list[.d/ubuntu.sources])."
        return 1
    fi
    echo "  Files to rewrite (archive + security hosts -> $APT_MIRROR):"
    printf '    %s\n' "${files[@]}"
    confirm "Back up and switch to $APT_MIRROR?" || return 0
    for f in "${files[@]}"; do
        sudo cp -n "$f" "$f.dotfiles.bak"   # keep the first (pristine) backup
        sudo sed -i -E \
            -e "s#https?://[a-z0-9.-]*archive\.ubuntu\.com/ubuntu#$APT_MIRROR#g" \
            -e "s#https?://security\.ubuntu\.com/ubuntu#$APT_MIRROR#g" \
            "$f"
        info "updated $f (backup: $f.dotfiles.bak)"
    done
    run_cmd "Refresh package lists from the new mirror" sudo apt-get update
}

# [1] System packages (distro-aware)
install_packages() {
    title "Install system packages ($distribution / $PKG_FAMILY)"
    case "$PKG_FAMILY" in
        apt)
            info "Refreshing package lists..."
            sudo apt-get update
            pkg_install zsh tmux git curl unzip xclip build-essential universal-ctags fzf
            ;;
        dnf|yum)
            run_cmd "Enable EPEL (universal-ctags, neovim, fzf live here)" \
                pkg_install epel-release
            pkg_install zsh tmux git curl unzip xclip "@Development Tools" ctags fzf
            ;;
        *) err "Unsupported distro for automatic package install."; return 1 ;;
    esac
    ensure_locale
    install_neovim
}

# zshrc exports LANG/LC_ALL=en_US.UTF-8 — make sure that locale actually exists,
# otherwise perl/locale-aware tools warn and fall back to the C locale.
ensure_locale() {
    # NOTE (applies to every `cmd | grep` test in this file): the entry points
    # run with `set -o pipefail`, so never use `grep -q` on a pipe. It exits at
    # the first match, the producer dies of SIGPIPE (141) and the whole test
    # reads as "no match". Let grep drain its input: `grep ... >/dev/null`.
    if locale -a 2>/dev/null | grep -iE 'en_US\.utf-?8' >/dev/null; then
        info "locale en_US.UTF-8 already generated"
        return 0
    fi
    title "Generate en_US.UTF-8 locale"
    case "$PKG_FAMILY" in
        apt)
            pkg_install locales
            sudo sed -i 's/^# *en_US.UTF-8 UTF-8/en_US.UTF-8 UTF-8/' /etc/locale.gen 2>/dev/null
            sudo locale-gen en_US.UTF-8
            sudo update-locale LANG=en_US.UTF-8
            ;;
        dnf|yum)
            pkg_install glibc-langpack-en
            ;;
    esac
}

# Neovim: official release tarball into ~/.local (reliable & current on every
# distro). We do NOT use the apt PPA: neovim-ppa/stable has no `neovim` build
# for Ubuntu 24.04 (noble) — only libvterm — so apt would silently keep the
# distro's 0.9.5, which is too old for this Lua config (blink.cmp/treesitter).
# The tarball is self-contained (bundles its runtime) and needs no sudo/FUSE.
install_neovim() {
    title "Install Neovim (official release tarball -> ~/.local)"
    if command -v nvim >/dev/null 2>&1; then
        info "nvim found: $(nvim --version | head -1)"
        confirm "Reinstall / upgrade to latest release anyway?" n || return 0
    fi
    local url="https://github.com/neovim/neovim/releases/latest/download/nvim-linux-x86_64.tar.gz"
    local dest="$HomeDirectory/.local/share/nvim-release"
    local tmp
    tmp="$(mktemp -d)"
    info "Downloading $url"
    if ! curl -fL "$url" -o "$tmp/nvim.tar.gz"; then
        err "Download failed."
        rm -rf "$tmp"
        return 1
    fi
    rm -rf "$dest"
    mkdir -p "$dest" "$HomeDirectory/.local/bin"
    tar -xzf "$tmp/nvim.tar.gz" -C "$dest" --strip-components=1
    ln -sf "$dest/bin/nvim" "$HomeDirectory/.local/bin/nvim"
    rm -rf "$tmp"
    info "Installed $("$HomeDirectory/.local/bin/nvim" --version | head -1) -> ~/.local/bin/nvim"
    info "Ensure ~/.local/bin precedes /usr/bin in PATH (zshrc already does this)."
}

# [2] Submodules (oh-my-zsh, oh-my-tmux)
init_submodules() {
    title "Init & update git submodules"
    git -C "$DOTFILES_ROOT" submodule sync --recursive
    git -C "$DOTFILES_ROOT" submodule update --init --recursive
}

# [3] Symlink dotfiles into $HOME. Single source-of-truth table.
link_dotfiles() {
    title "Link dotfiles into $HomeDirectory"
    # The shell config references $HOME/dotfiles, so make sure it resolves here
    # (no-op when the repo already lives at ~/dotfiles).
    if [ "$(readlink -f "$DOTFILES_ROOT")" != "$(readlink -f "$HomeDirectory/dotfiles")" ]; then
        _link_one "$DOTFILES_ROOT" "$HomeDirectory/dotfiles"
    fi
    # src (relative to repo)            : dst (relative to $HomeDirectory)
    local links=(
        "Zshell/zshrc:.zshrc"
        "Zshell/starship.toml:.config/starship.toml"
        "Tmux/tmux.conf:.tmux.conf"
        "Tmux/tmux.conf.local:.tmux.conf.local"
        "SecureShell/ssh-config:.ssh/config"
        "Neovim:.config/nvim"
    )
    local pair src dst
    for pair in "${links[@]}"; do
        src="$DOTFILES_ROOT/${pair%%:*}"
        dst="$HomeDirectory/${pair##*:}"
        _link_one "$src" "$dst"
    done
}

_link_one() {
    local src="$1" dst="$2"
    if [ -L "$dst" ]; then
        if [ "$(readlink -f "$dst")" = "$(readlink -f "$src")" ]; then
            info "already linked: $dst"
            return
        fi
        warn "conflict: $dst is a symlink to $(readlink "$dst")"
    elif [ -e "$dst" ]; then
        warn "conflict: $dst already exists and is not our symlink"
    else
        mkdir -p "$(dirname "$dst")"
        ln -s "$src" "$dst"
        info "linked $dst -> $src"
        return
    fi
    # Conflicting file/symlink: offer to back it up and replace, so a stray rc
    # (e.g. one an installer created) can't silently shadow the dotfile.
    if confirm "Back up to ${dst}.bak and replace with the dotfiles symlink?"; then
        mv "$dst" "$dst.bak"
        ln -s "$src" "$dst"
        info "backed up to $dst.bak and linked $dst -> $src"
    else
        warn "left in place: $dst"
    fi
}

# [4] Toolchains: fnm (node), uv (python), rustup (rust), starship (prompt),
#     Claude Code
install_toolchains() {
    title "Install toolchains (fnm / uv / rustup / starship / claude)"
    mkdir -p "$HomeDirectory/.local/bin"

    if command -v fnm >/dev/null 2>&1; then
        info "fnm already installed"
    else
        # Install into ~/.local/bin (on PATH) and skip the installer's shell
        # edits — zshrc already runs `fnm env`. Without --install-dir the binary
        # lands in ~/.local/share/fnm, which is NOT on PATH.
        run_cmd "Install fnm (Node version manager)" \
            bash -c "curl -fsSL https://fnm.vercel.app/install | bash -s -- --install-dir '$HomeDirectory/.local/bin' --skip-shell"
    fi

    if command -v uv >/dev/null 2>&1; then
        info "uv already installed"
    else
        # INSTALLER_NO_MODIFY_PATH stops uv from creating/appending to ~/.zshrc
        # (zshrc already has ~/.local/bin on PATH).
        run_cmd "Install uv (Python toolchain)" \
            bash -c 'curl -LsSf https://astral.sh/uv/install.sh | INSTALLER_NO_MODIFY_PATH=1 sh'
    fi

    # Node LTS via fnm — needed by Node-based LSP servers (pyright,
    # bash-language-server) that mason installs inside Neovim.
    if command -v fnm >/dev/null 2>&1; then
        if fnm ls 2>/dev/null | grep -E 'v[0-9]+\.' >/dev/null; then
            info "fnm: a Node version is already installed"
        else
            run_cmd "Install Node LTS via fnm and set it as the default" \
                bash -c 'eval "$(fnm env)"; fnm install --lts && fnm default "$(fnm ls | grep -oE "v[0-9]+\.[0-9]+\.[0-9]+" | tail -1)"'
        fi
    fi

    # tree-sitter CLI — nvim-treesitter (main branch) builds parsers with it.
    if command -v tree-sitter >/dev/null 2>&1; then
        info "tree-sitter CLI already installed"
    else
        run_cmd "Install tree-sitter CLI to ~/.local/bin" \
            bash -c 'curl -fL https://github.com/tree-sitter/tree-sitter/releases/latest/download/tree-sitter-linux-x64.gz -o /tmp/ts.gz && gunzip -f /tmp/ts.gz && install -m755 /tmp/ts "$HOME/.local/bin/tree-sitter" && rm -f /tmp/ts'
    fi

    if command -v starship >/dev/null 2>&1; then
        info "starship already installed"
    else
        run_cmd "Install starship prompt to ~/.local/bin" \
            bash -c "curl -fsSL https://starship.rs/install.sh | sh -s -- -y -b '$HomeDirectory/.local/bin'"
    fi

    # Rust via rustup. --no-modify-path: zshrc already puts ~/.cargo/bin on
    # PATH, so the installer must not append `. ~/.cargo/env` to ~/.profile,
    # ~/.bashrc and ~/.zshenv (it did on the previous machine).
    if command -v rustup >/dev/null 2>&1 || [ -x "$HomeDirectory/.cargo/bin/rustup" ]; then
        info "rustup already installed"
    else
        run_cmd "Install Rust (rustup + stable toolchain) to ~/.cargo" \
            bash -c "curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --no-modify-path"
    fi

    # Claude Code — native installer, lands in ~/.local/bin/claude.
    if command -v claude >/dev/null 2>&1 || [ -x "$HomeDirectory/.local/bin/claude" ]; then
        info "claude already installed"
    else
        run_cmd "Install Claude Code (native installer) to ~/.local/bin" \
            bash -c 'curl -fsSL https://claude.ai/install.sh | bash'
    fi
}

# [11] Everyday ops / network CLI tools. Not needed to bootstrap the shell, so
# this is its own step. Plain packages come from the distro; gh and glab come
# from upstream apt repos because the distro builds lag far behind (Ubuntu
# 26.04 ships gh 2.46 / glab 1.53).
install_cli_tools() {
    title "Install CLI tools (ansible / network utils / gh / glab)"
    case "$PKG_FAMILY" in
        apt)
            # bind9-dnsutils = dig / nslookup (the old `dnsutils` name is gone
            # in 26.04). mtr-tiny = mtr without the GTK dependencies.
            pkg_install ansible sshpass nmap mtr-tiny bind9-dnsutils wget gnupg \
                python3-venv python3-pip
            _install_gh_apt
            _install_glab_apt
            ;;
        dnf|yum)
            pkg_install ansible-core sshpass nmap mtr bind-utils wget gnupg2
            warn "gh / glab are not automated on $PKG_FAMILY — add their upstream repos by hand."
            ;;
        *) err "Unsupported distro for automatic package install."; return 1 ;;
    esac
}

# gh from the official GitHub CLI apt repo (cli.github.com).
_install_gh_apt() {
    if command -v gh >/dev/null 2>&1 && [ -f /etc/apt/sources.list.d/github-cli.list ]; then
        info "gh already installed from the GitHub CLI repo"
        return 0
    fi
    run_cmd "Add the official GitHub CLI apt repo and install gh" bash -c '
        set -e
        sudo mkdir -p -m 755 /etc/apt/keyrings
        out=$(mktemp)
        wget -nv -O"$out" https://cli.github.com/packages/githubcli-archive-keyring.gpg
        sudo install -m 644 "$out" /etc/apt/keyrings/githubcli-archive-keyring.gpg
        rm -f "$out"
        echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/githubcli-archive-keyring.gpg] https://cli.github.com/packages stable main" \
            | sudo tee /etc/apt/sources.list.d/github-cli.list >/dev/null
        sudo apt-get update
        sudo apt-get install -y gh'
}

# glab from WakeMeOps, a third-party apt repo that tracks upstream releases.
# Its install script writes /etc/apt/sources.list.d/wakemeops.sources and the
# key to /etc/apt/keyrings, but does not create that directory itself.
_install_glab_apt() {
    if command -v glab >/dev/null 2>&1 && [ -f /etc/apt/sources.list.d/wakemeops.sources ]; then
        _pin_wakemeops
        info "glab already installed from WakeMeOps"
        return 0
    fi
    run_cmd "Add the WakeMeOps apt repo (third-party)" bash -c '
        set -e
        sudo mkdir -p -m 755 /etc/apt/keyrings
        curl -sSL https://raw.githubusercontent.com/upciti/wakemeops/main/assets/install_repository | sudo bash'
    # Declined or failed: do not fall back to the distro's old glab.
    [ -f /etc/apt/sources.list.d/wakemeops.sources ] || return 0
    # Pin before installing anything, so the repo never gets a chance to
    # replace other packages.
    _pin_wakemeops
    pkg_install glab
}

# WakeMeOps repackages a lot more than glab (fzf, gh, kubectl, ...) and its
# builds outrank the distro's, so a plain `apt upgrade` would quietly swap
# those packages over to it. Only glab may come from there: everything else
# from that origin is pinned below 100, which apt never picks over an
# installed or distro version. (`apt install pkg` still works for a package
# that exists nowhere else.)
_pin_wakemeops() {
    local pin=/etc/apt/preferences.d/wakemeops want
    want='# Managed by dotfiles (Misc/lib.sh). Only glab may come from WakeMeOps.
Package: *
Pin: origin deb.wakemeops.com
Pin-Priority: 1

Package: glab
Pin: origin deb.wakemeops.com
Pin-Priority: 500'
    if [ -f "$pin" ] && [ "$(cat "$pin")" = "$want" ]; then
        info "WakeMeOps already pinned to glab only"
        return 0
    fi
    info "Pinning WakeMeOps to glab only -> $pin"
    printf '%s\n' "$want" | sudo tee "$pin" >/dev/null
}

# [5] Nerd Font (Iosevka Term, Nerd Fonts v3 release archive)
install_font() {
    title "Install $NERD_FONT_NAME Nerd Font ($NERD_FONT_VERSION)"
    if grep -qi microsoft /proc/version 2>/dev/null; then
        warn "WSL detected: this installs the font inside Linux, but your terminal"
        warn "(Windows Terminal / VS Code) renders with WINDOWS fonts. Install the"
        warn "Nerd Font on Windows too, then set it as the terminal font."
    fi
    if fc-list 2>/dev/null | grep -i "$NERD_FONT_NAME Nerd Font" >/dev/null; then
        info "$NERD_FONT_NAME Nerd Font already installed"
        confirm "Reinstall anyway?" n || return 0
    fi
    local fontdir="$HomeDirectory/.local/share/fonts/$NERD_FONT_NAME"
    local url="https://github.com/ryanoasis/nerd-fonts/releases/download/$NERD_FONT_VERSION/$NERD_FONT_NAME.tar.xz"
    local tmp
    tmp="$(mktemp -d)"
    info "Downloading $url"
    if curl -fL "$url" -o "$tmp/font.tar.xz"; then
        mkdir -p "$fontdir"
        tar -xJf "$tmp/font.tar.xz" -C "$fontdir"
        fc-cache -f "$fontdir" >/dev/null 2>&1
        info "Installed to $fontdir"
    else
        err "Download failed; check the Nerd Fonts release for the current asset name."
    fi
    rm -rf "$tmp"
}

# [6] Neovim plugins, treesitter parsers and LSP servers (config is symlinked
# by link_dotfiles). Everything Neovim would otherwise download in the
# background on its first launch is installed here, headlessly.
setup_neovim() {
    title "Setup Neovim (plugins, treesitter parsers, LSP servers)"
    if ! command -v nvim >/dev/null 2>&1; then
        warn "nvim not found; run 'Install system packages' first."
        return 1
    fi
    run_cmd "Bootstrap & sync plugins (lazy.nvim)" \
        nvim --headless "+Lazy! sync" +qa

    # mason installs pyright and bash-language-server through npm.
    _load_fnm_env
    if ! command -v node >/dev/null 2>&1; then
        warn "node not found — pyright / bashls will not install (run 'Install toolchains' first)."
    fi
    # Lists live in Neovim/lua/config/tools.lua; logic in config/bootstrap.lua.
    if ! run_cmd "Install treesitter parsers + LSP servers (headless; a few minutes the first time)" \
            nvim --headless "+lua require('config.bootstrap').run()" +qa; then
        warn "Neovim bootstrap reported a failure — open nvim and check :Mason / :checkhealth."
    fi
}

# [7] ZSH plugins + default shell
setup_zsh() {
    title "Setup ZSH custom plugins + default shell"
    local custom="$DOTFILES_ROOT/Zshell/ohmyzsh/custom/plugins"
    _clone_if_absent "https://github.com/zsh-users/zsh-autosuggestions" \
        "$custom/zsh-autosuggestions"
    _clone_if_absent "https://github.com/zsh-users/zsh-syntax-highlighting.git" \
        "$custom/zsh-syntax-highlighting"

    if [ "$(basename "$SHELL")" = "zsh" ]; then
        info "default shell is already zsh"
    elif confirm "Change default shell to zsh for $CurrentUser?"; then
        if assume_yes; then
            # Plain chsh asks for the user's password; via sudo it does not.
            sudo chsh -s "$(command -v zsh)" "$CurrentUser"
        else
            chsh -s "$(command -v zsh)" "$CurrentUser"
        fi
    fi
}

_clone_if_absent() {
    local url="$1" dst="$2"
    if [ -d "$dst" ]; then
        info "already present: $(basename "$dst")"
    else
        git clone --depth 1 "$url" "$dst"
    fi
}

# [8] Git global configuration
configure_git() {
    title "Configure git (global)"
    git config --global user.email "$GIT_EMAIL"
    git config --global user.name "$GIT_NAME"
    git config --global color.ui true
    git config --global core.editor nvim
    git config --global alias.co commit
    git config --global alias.lg "log --color --graph --all --pretty=format:'%Cred%h%Creset -%C(yellow)%d%Creset %s %Cgreen(%cr) %C(bold blue)<%an>%Creset' --abbrev-commit"
    git config --global push.default simple
    git config --global pull.rebase false
    git config --global init.defaultBranch main
    git config --global core.excludesfile "$DOTFILES_ROOT/Git/gitignore"
    info "git global config applied"
}

# [9] SSH key — single default-named ed25519 used everywhere
setup_ssh() {
    title "Setup SSH key (~/.ssh/id_ed25519)"
    local keyfile="$HomeDirectory/.ssh/id_ed25519"
    mkdir -p "$HomeDirectory/.ssh"
    chmod 700 "$HomeDirectory/.ssh"

    if [ -f "$keyfile" ]; then
        info "Key already exists: $keyfile (not overwriting)"
    elif assume_yes; then
        # A key needs a passphrase typed by a human; never make one unattended.
        warn "No SSH key at $keyfile — not generating one in unattended mode."
        warn "Copy an existing key there, or run ./maintenance.sh -> [9]."
        return 0
    elif confirm "Generate a new ed25519 key (you will be asked for a passphrase)?"; then
        # No -N "" : prompt interactively so the key is passphrase-protected.
        ssh-keygen -t ed25519 -C "$GIT_EMAIL" -f "$keyfile"
    else
        return 0
    fi

    if [ -f "$keyfile.pub" ]; then
        echo "  Public key (add to GitHub / authorized_keys):"
        echo "  +--------------------------------------------------------------+"
        sed 's/^/    /' "$keyfile.pub"
        echo "  +--------------------------------------------------------------+"
        echo "  ssh-config uses the default name + 'AddKeysToAgent yes', so the"
        echo "  agent loads it on first use — no ssh-add in your shell rc needed."
    fi
}

# [10] Directory structure
make_dirs() {
    title "Create directory structure"
    "$LIB_DIR/make_my_workplace_dir.sh"
}

# Read-only audit — safe to run anytime, writes nothing.
health_check() {
    title "Health check (read-only)"

    _load_fnm_env

    echo "Binaries:"
    local bin
    for bin in zsh tmux nvim git curl fzf ctags fnm node uv tree-sitter starship cargo claude; do
        if command -v "$bin" >/dev/null 2>&1; then
            printf '  \033[1;32m✓\033[0m %-10s %s\n' "$bin" "$(command -v "$bin")"
        else
            printf '  \033[1;31m✗\033[0m %-10s missing\n' "$bin"
        fi
    done

    # Installed by "Install CLI tools" — optional, so a miss is only a warning.
    echo "CLI tools (optional):"
    for bin in ansible sshpass nmap mtr dig gh glab; do
        if command -v "$bin" >/dev/null 2>&1; then
            printf '  \033[1;32m✓\033[0m %-10s %s\n' "$bin" "$(command -v "$bin")"
        else
            printf '  \033[1;33m!\033[0m %-10s not installed\n' "$bin"
        fi
    done

    echo "Submodules:"
    _check_path "oh-my-zsh"  "$DOTFILES_ROOT/Zshell/ohmyzsh/oh-my-zsh.sh"
    _check_path "oh-my-tmux" "$DOTFILES_ROOT/Tmux/oh-my-tmux/tmux.conf"

    echo "Symlinks:"
    # dst : expected source (relative to repo) — verify it really points to ours,
    # not just that something exists there (a stray file would be a false pass).
    local links=(
        ".zshrc:Zshell/zshrc"
        ".config/starship.toml:Zshell/starship.toml"
        ".tmux.conf:Tmux/tmux.conf"
        ".tmux.conf.local:Tmux/tmux.conf.local"
        ".ssh/config:SecureShell/ssh-config"
        ".config/nvim:Neovim"
    )
    local pair dst want
    for pair in "${links[@]}"; do
        dst="$HomeDirectory/${pair%%:*}"
        want="$DOTFILES_ROOT/${pair##*:}"
        if [ ! -e "$dst" ] && [ ! -L "$dst" ]; then
            printf '  \033[1;31m✗\033[0m %s (missing)\n' "$dst"
        elif [ -L "$dst" ] && [ "$(readlink -f "$dst")" = "$(readlink -f "$want")" ]; then
            printf '  \033[1;32m✓\033[0m %s\n' "$dst"
        else
            printf '  \033[1;33m!\033[0m %s (exists but is NOT our symlink — run Link dotfiles)\n' "$dst"
        fi
    done

    echo "Neovim:"
    local nvim_data="$HomeDirectory/.local/share/nvim" what dir n
    for what in "plugins:lazy" "treesitter parsers:site/parser" "LSP servers (mason):mason/packages"; do
        dir="$nvim_data/${what##*:}"
        n=0
        [ -d "$dir" ] && n="$(find "$dir" -mindepth 1 -maxdepth 1 | wc -l)"
        if [ "$n" -gt 0 ]; then
            printf '  \033[1;32m✓\033[0m %-22s %s\n' "${what%%:*}" "$n"
        else
            printf '  \033[1;31m✗\033[0m %-22s none (run Setup Neovim)\n' "${what%%:*}"
        fi
    done

    echo "Fonts:"
    if fc-list 2>/dev/null | grep -i "Nerd Font" >/dev/null; then
        printf '  \033[1;32m✓\033[0m Nerd Font present\n'
    else
        printf '  \033[1;31m✗\033[0m no Nerd Font found\n'
    fi
}

_check_path() {
    if [ -e "$2" ]; then
        printf '  \033[1;32m✓\033[0m %-12s initialized\n' "$1"
    else
        printf '  \033[1;31m✗\033[0m %-12s not initialized (run submodule update)\n' "$1"
    fi
}

# Full install used by setup.sh and the [A] menu entry.
run_all() {
    ensure_sudo || return 1
    set_apt_mirror
    install_packages
    init_submodules
    # Link BEFORE installing toolchains: some installers (uv) would otherwise
    # create a plain ~/.zshrc first, which the non-destructive link step then
    # skips, leaving the shell unconfigured.
    link_dotfiles
    install_toolchains
    if confirm "Install ops / network CLI tools (ansible, nmap, mtr, dig, gh, glab)?"; then
        install_cli_tools
    fi
    install_font
    setup_zsh
    configure_git
    setup_ssh
    make_dirs
    setup_neovim
    title "All steps complete"
    # Nobody watched an unattended run scroll by, so end with the audit.
    if assume_yes; then
        health_check
    fi
    info "Open a new terminal (or 'exec zsh') to pick up the new shell config."
}
