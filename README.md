# dotfiles

WildfootW's personal dotfiles. **Linux only** — Ubuntu 24.04 / 26.04 (apt) and
RHEL / Rocky / Alma (dnf). macOS support has been removed.

Installation symlinks the configs in this repo into `$HOME` (e.g.
`Zshell/zshrc` → `~/.zshrc`). The repo is expected to resolve at `~/dotfiles`
(the installer creates that symlink if you cloned it elsewhere).

## Components

| Tool    | What you get |
|---------|--------------|
| Zsh     | oh-my-zsh + **starship** prompt, autosuggestions, syntax highlighting |
| Neovim  | Lua config: **lazy.nvim** + treesitter + native LSP + blink.cmp (see [Neovim/README.md](Neovim/README.md)) |
| Tmux    | [oh-my-tmux](https://github.com/gpakosz/.tmux) (submodule) |
| Git     | global config + aliases |
| SSH     | single `~/.ssh/id_ed25519` key, `AddKeysToAgent yes` |
| Toolchains | **fnm** (Node), **uv** (Python), **rustup** (Rust), Claude Code |
| CLI tools | ansible, sshpass, nmap, mtr, dig, **gh**, **glab** (optional step) |

## Install

```bash
git clone https://github.com/WildfootW/dotfiles.git ~/dotfiles
cd ~/dotfiles
./setup.sh          # first-run one-shot: full install end to end
```

For an unattended install (no prompts), pass `--yes`:

```bash
./setup.sh --yes
```

Every prompt then takes its automatic answer: installers run, conflicting
files are backed up to `*.bak` and replaced by the symlink, and "reinstall?"
questions are answered no. Two things stay deliberate:

- **sudo** may ask for your password once, at the very start (not at all if
  the credentials are cached or sudo is passwordless).
- **No SSH key is generated** — that needs a passphrase from a human. Put an
  existing key at `~/.ssh/id_ed25519` first, or run `./maintenance.sh` → `[9]`
  afterwards.

The run ends with the read-only health check so you can see what landed.

After cloning over HTTPS you can switch the remote to SSH:

```bash
git remote set-url origin git@github.com:WildfootW/dotfiles.git
```

### Maintenance

`maintenance.sh` is an interactive menu (a superset of `setup.sh`) for day-to-day
upkeep — re-run any single step, or audit the environment:

```bash
./maintenance.sh
```

```
[1] Install system packages   [6]  Setup Neovim         [11] Install CLI tools
[2] Init/update submodules     [7]  Setup ZSH + chsh     [M]  Switch APT mirror
[3] Link dotfiles              [8]  Configure git        [A]  Run ALL
[4] Install toolchains         [9]  Setup SSH key        [H]  Health check
[5] Install Nerd Font          [10] Create dirs          [Q]  Quit
```

All actual logic lives in [Misc/lib.sh](Misc/lib.sh); both `setup.sh` and
`maintenance.sh` source it.

### What the installer runs

Package install is distro-aware (`Misc/lib.sh` → `install_packages`):

```bash
# Ubuntu
sudo apt-get update
sudo apt-get install -y zsh tmux git curl xclip build-essential universal-ctags fzf

# RHEL / Rocky / Alma
sudo dnf install -y epel-release
sudo dnf install -y zsh tmux git curl xclip ctags fzf "@Development Tools"
```

Neovim is installed from the **official release tarball** into `~/.local`
(symlinked to `~/.local/bin/nvim`) — *not* via apt/dnf. The Ubuntu
`neovim-ppa/stable` has no `neovim` build for 24.04 (noble), so apt would
silently keep the distro's 0.9.5, which is too old for this Lua config. The
tarball is self-contained and needs no sudo. `~/.local/bin` is first on `PATH`
so it wins over any apt-installed `nvim`. (Ubuntu 26.04 does ship a recent
enough `neovim` in apt, but the tarball is used everywhere for consistency.)

Toolchains are installed via their official installers (printed and confirmed
before running): **fnm**, **uv**, **starship**, **rustup** (with
`--no-modify-path`; `zshrc` adds `~/.cargo/bin` itself) and **Claude Code**.
A **Nerd Font** (Iosevka Term, Nerd Fonts v3) is downloaded to
`~/.local/share/fonts`.

The optional **CLI tools** step (`install_cli_tools`, menu `[11]`) installs
ansible, sshpass, nmap, mtr, dig, python3-venv/pip from the distro, plus `gh`
from the official GitHub CLI apt repo and `glab` from the third-party
[WakeMeOps](https://docs.wakemeops.com/) apt repo — the distro builds of both
lag far behind upstream. WakeMeOps repackages many other tools too, so it is
pinned in `/etc/apt/preferences.d/wakemeops` to supply **only `glab`**;
otherwise `apt upgrade` would switch packages like `fzf` over to it.

**Neovim** is fully set up by the installer: after the plugin sync it runs a
headless bootstrap (`Neovim/lua/config/bootstrap.lua`) that installs the
treesitter parsers and the mason LSP servers listed in
`Neovim/lua/config/tools.lua`, so the first launch has nothing left to
download.

## Troubleshooting

### SSH key

The key uses the default name `~/.ssh/id_ed25519`, which ssh tries
automatically. `~/.ssh/config` sets `AddKeysToAgent yes`, so the agent loads it
on first use — no `ssh-add` in your shell rc. To load it manually:

```bash
ssh-add ~/.ssh/id_ed25519
```

### Submodules out of date

```bash
git submodule update --init --recursive
```

`Tmux/oh-my-tmux` is **WildfootW's fork** (upstream gpakosz/.tmux + the
no-dot file rename + personal `tmux.conf.local`). Do not repoint it at upstream.
To refresh the engine from upstream while keeping your customizations:

```bash
cd Tmux/oh-my-tmux
git remote add upstream https://github.com/gpakosz/.tmux.git   # once
git fetch upstream
git show upstream/master:.tmux.conf > tmux.conf                # engine only
git commit -am "Update tmux.conf engine to upstream $(git rev-parse --short upstream/master)"
git push origin master                                         # publish the fork
cd ../.. && git add Tmux/oh-my-tmux                            # bump the pointer
```

