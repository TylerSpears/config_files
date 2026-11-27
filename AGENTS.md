# CLAUDE.md

Personal dotfiles and system config repo (`TylerSpears/config_files`), cloned to `~/dotfiles`. Dotfiles are deployed with [dotdrop](https://github.com/deadc0de6/dotdrop), which is vendored as a git submodule.

## Target environment

- **Linux only, across varying distributions.** Do not assume Debian/Ubuntu, `apt`, `dpkg`, or systemd. The existing setup is Debian-centric (the `debian` profile and the `debian-setup` action), but configs should work on other distros too.
- **Root access may be unavailable.** Many target machines (e.g. shared/HPC systems) have no `sudo`. Prefer user-local installs: `~/bin`, `~/.local/bin` (pipx), `~/.cargo/bin` (rustup/cargo), `~/.nvm`. Anything that needs root (`sudo apt`, files under `system/`) must be optional and must not block a non-root install.
- Shell is bash. Guard tool-specific config so it is skipped when the tool is missing (see the templating section below).

## Status: configs are partly outdated and being updated

Much of this repo is stale, and an update is in progress (see the large uncommitted diff in `git status`). Don't treat existing config as the source of truth for current preferences, and expect to delete or rewrite things. Known issues as of the start of this update:

- `README.md` still says root privileges are required and only `DOTDROP_PROFILE=debian` works.
- `debian-setup` installs `setup/apt_pkglist` with `sudo apt`. It runs from both the profile and the `f_bashrc`/`f_direnvrc` actions, so it can't currently be skipped on non-root or non-Debian machines.
- `git_files/` holds older copies of `.gitignore`/`.gitattributes`/`.gitmessage`. The deployed git message template lives in `dotfiles/git/.gitmessage`.
- The bash aliases reference tools that may not exist on a given machine, which is why most of them are template-guarded.

When editing, ask before deleting something whose purpose is unclear, rather than assuming it's dead.

## Layout

| Path | Purpose |
| --- | --- |
| `config.yaml` | dotdrop config: dotfile entries (`src` relative to `dotfiles/`, `dst` in `$HOME`) and profiles (`debian`, `debian_cuda`, which includes `debian`) |
| `dotdrop.sh` | Wrapper that updates the `dotdrop` submodule and runs it against `config.yaml` |
| `dotdrop/` | dotdrop submodule (do not edit) |
| `dotfiles/` | Dotfile sources (`dotpath`): `bashrc`, `bash_profile_public`, `bash_aliases`, `vimrc`, `tmux.conf`, `gitconfig`, `condarc`, `direnvrc`, `pylintrc`, `cookiecutterrc`, `config/{flake8,pycodestyle}`, `git/.gitmessage`, `vim/colors/solarized.vim` |
| `setup/setup_actions.yaml` | dotdrop pre/post actions (apt install, pip install, rustup, cargo install, z.sh, tpm, vim-plug, nbdime) |
| `setup/*_pkglist` | One package per line, consumed by `xargs` in the actions (`apt_pkglist`, `cargo_pkglist`, `pip_pkglist`) |
| `system/` | Root-level files copied by hand, not managed by dotdrop: `.bash_profile_template`, `profile.d/cuda_bins.sh`, a syncthing systemd unit, and apt sources |
| `cheat_sheet.md` | Notes on dotdrop template syntax and git ignore conventions |
| `docker/`, `storage/`, `git_files/` | Legacy (see above) |

## Bash startup chain

`~/.bash_profile` (per-host and private, not in the repo; started from `system/.bash_profile_template`) → `~/.bash_profile_public` → `~/.bashrc` → `~/.bash_aliases`. Conda init is per-host in `~/.condainitrc`, which `bashrc` sources if present. Each file is wrapped in a re-source guard variable (`_DOT_BASHRC`, `_DOT_BASH_PROFILE_PUBLIC`), so keep new content inside the guard block. Host-specific or secret values belong in `~/.bash_profile`, never in this repo.

## dotdrop templating

Dotfiles are Jinja templates with dotdrop's altered delimiters (see `cheat_sheet.md`):

- `{{@@ header() @@}}` goes at the top of every managed file, behind a comment token.
- `{{@@ env['HOME'] @@}}` inserts an environment variable.
- `{%@@ if exists_in_path('tool') @@%} ... {%@@ endif @@%}` includes a block only if `tool` is on the PATH at install time. `exists('/path')` checks for a path. Use these guards for anything that depends on an optional tool, because the tool may be missing on non-root or other-distro machines.

Templates are evaluated at install time, so after installing a new tool you must rerun `dotdrop install` to pick up its guarded block. `link_dotfile_default: link` symlinks most files, and entries with `link: nolink` are copied. Always edit the source under `dotfiles/`, not the installed copy in `$HOME`.

## Common commands

```bash
# Install/update dotfiles for this host's profile
DOTDROP_PROFILE=debian ./dotdrop.sh install
# or, once bash_aliases is installed:
dotdrop install

# Preview what would change / compare deployed vs repo
./dotdrop.sh --profile=debian compare
./dotdrop.sh --profile=debian install --dry

# Skip the submodule auto-update (e.g. offline)
DOTDROP_AUTOUPDATE=no ./dotdrop.sh ...
```

To add a dotfile: put it in `dotfiles/`, add an `f_<name>`/`d_<name>` entry under `dotfiles:` in `config.yaml`, and list it under the relevant profile(s). There are no tests. To check a change, run `compare` or `install --dry`, and run `bash -n` on shell files (only after rendering, since the raw templates are not valid bash).

## Things not to commit

- `docker/server/` (`notebook.pem` is gitignored, but `hashed_passwd.txt` is not)
- Anything host-specific or secret (that belongs in `~/.bash_profile` or `~/.condainitrc`)
