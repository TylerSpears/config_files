# AGENTS.md

Personal dotfiles and system config repo (`TylerSpears/config_files`), cloned to `~/dotfiles`. Dotfiles are deployed with [dotdrop](https://github.com/deadc0de6/dotdrop), which is vendored as a git submodule.

## Target environment

- **Linux only, across varying distributions.** Do not assume Debian/Ubuntu, `apt`, `dpkg`, or systemd. The existing setup is Debian-centric (the `debian` profile and the `debian-setup` action), but configs should work on other distros too.
- **Root access may be unavailable.** Many target machines (e.g. shared/HPC systems) have no `sudo`. Prefer user-local installs: `~/bin`, `~/.local/bin` (pipx), `~/.cargo/bin` (rustup/cargo), `~/.nvm`. Anything that needs root (`sudo apt`, files under `system/`) must be optional and must not block a non-root install.
- Shell is bash. Guard tool-specific config so it is skipped when the tool is missing (see the templating section below).

## Status: configs are partly outdated and being updated

Much of this repo is stale, and an update is in progress (begun in 4e9a778, which deleted the Docker/Jupyter configs and other unused files). Don't treat existing config as the source of truth for current preferences, and expect to delete or rewrite things. Known issues as of the start of this update:

- `README.md` still says root privileges are required and only `DOTDROP_PROFILE=debian` works.
- `debian-setup` installs `setup/apt_pkglist` with `sudo apt`. It runs from both the profile and the `f_bashrc`/`f_direnvrc` actions, so it can't currently be skipped on non-root or non-Debian machines.
- `git_files/` holds older copies of `.gitignore`/`.gitattributes`/`.gitmessage`. The deployed git message template lives in `dotfiles/git/.gitmessage`.
- The bash aliases reference tools that may not exist on a given machine, which is why most of them are template-guarded.
- `pip-setup` (an `f_gitconfig` action) runs `pip3 install --upgrade` against whichever `pip3` is first on PATH; a PEP 668 system Python refuses it, and the README's `pip3 install --user` bootstrap fails the same way.
- `bash_profile_public` sets `DOTDROP_PROFILE="${DOTDROP_PROFILE:-'debian'}"`, which exports the literal `'debian'` (quotes included) when unset.

When editing, ask before deleting something whose purpose is unclear, rather than assuming it's dead.

## Layout

| Path | Purpose |
| --- | --- |
| `config.yaml` | dotdrop config: dotfile entries (`src` relative to `dotfiles/`, `dst` in `$HOME`) and profiles (`debian`, `debian_cuda`, which includes `debian`) |
| `dotdrop.sh` | Wrapper that updates the `dotdrop` submodule and runs it against `config.yaml` |
| `dotdrop/` | dotdrop submodule (do not edit) |
| `dotfiles/` | Dotfile sources (`dotpath`); `config.yaml` is the authoritative list of what is deployed |
| `setup/setup_actions.yaml` | dotdrop pre/post actions (apt install, pip install, rustup, cargo install, z.sh, tpm, vim-plug, nbdime) |
| `setup/*_pkglist` | One package per line, consumed by `xargs` in the actions (`apt_pkglist`, `cargo_pkglist`, `pip_pkglist`) |
| `system/` | Root-level files copied by hand, not managed by dotdrop: `.bash_profile_template`, `profile.d/cuda_bins.sh`, a syncthing systemd unit, and apt sources |
| `cheat_sheet.md` | Notes on dotdrop template syntax and git ignore conventions |
| `storage/`, `git_files/` | Legacy (see above) |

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

`dotdrop.sh` runs `python3 -m dotdrop.dotdrop` with whatever `python3` is first on PATH (often an active conda env), so that interpreter needs `dotdrop/requirements.txt`. To avoid installing into any environment:

```bash
uv run --no-project --with-requirements dotdrop/requirements.txt ./dotdrop.sh --profile=debian compare
```

Unless `DOTDROP_AUTOUPDATE=no`, each run does `git submodule update --remote dotdrop`, which can move the submodule to upstream HEAD and leave `dotdrop` modified in `git status`.

Actions can call `sudo apt`, `wget`, and the rustup installer:

| Command | Dotfile actions | Profile actions (`debian-setup`, `z-install`) |
| --- | --- | --- |
| `compare`, `files`, `install --dry` | no | no |
| `install -t` (temp dir) | no | **yes** |
| `install` | yes | yes |

To add a dotfile: put it in `dotfiles/`, add an `f_<name>`/`d_<name>` entry under `dotfiles:` in `config.yaml`, and list it under the relevant profile(s). There are no tests. To check a change, run `compare` or `install --dry`. To lint rendered shell files (raw templates are not valid bash), copy `config.yaml` to a scratch dir, delete its profile-level `actions:` block, symlink `dotfiles/` and `setup/` beside it, then from the repo root (prefixed with the `uv run ...` above if needed):

```bash
PYTHONPATH=dotdrop python3 -m dotdrop.dotdrop install -t -f -p debian -c "$SCRATCH/config.yaml" </dev/null
bash -n "${TMPDIR:-/tmp}"/dotdrop-*/"$HOME"/.bashrc   # likewise .bash_aliases, .bash_profile_public
```

`-f` is required non-interactively; otherwise dotdrop prompts and exits on EOF.
