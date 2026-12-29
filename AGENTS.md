# AGENTS.md

Personal dotfiles and system config repo (`TylerSpears/config_files`), cloned to `~/dotfiles`. Dotfiles are deployed with [dotdrop](https://github.com/deadc0de6/dotdrop), which is vendored as a git submodule. Tools are installed by `setup/install.sh`, which dotdrop runs once per role.

## Target environment

- **Linux only, across varying distributions.** Do not assume Debian/Ubuntu, `apt`, `dpkg`, or systemd. Only the `admin` role uses the system package manager, and only `apt-get` (Debian and Ubuntu). Every other role must stay distro-agnostic.
- **Root access may be unavailable.** Many target machines (e.g. shared/HPC systems) have no `sudo`. Prefer user-local installs: `~/bin`, `~/.local/bin` (uv tools), `~/.pixi/bin` (pixi), `~/.cargo/bin` (rustup/cargo). Anything that needs root (`admin`, files under `system/`) must be optional and must not block a non-root install.
- Shell is bash, and `setup/` scripts must run on bash 4.2 (no namerefs, no `${var@Q}`, and guard empty arrays under `set -u` with `${a[@]+"${a[@]}"}`). Guard tool-specific config so it is skipped when the tool is missing (see the templating section below).

## Status: configs are partly outdated and being updated

Much of this repo is stale, and an update is in progress (begun in 4e9a778, which deleted the Docker/Jupyter configs and other unused files). Don't treat existing config as the source of truth for current preferences, and expect to delete or rewrite things. Known issues:

- `git_files/` holds older copies of `.gitignore`/`.gitattributes`/`.gitmessage`. The deployed git message template lives in `dotfiles/git/.gitmessage`.
- The bash aliases reference tools that may not exist on a given machine, which is why most of them are template-guarded.

When editing, ask before deleting something whose purpose is unclear, rather than assuming it's dead.

## Layout

| Path | Purpose |
| --- | --- |
| `config.yaml` | dotdrop config: dotfile entries (`src` relative to `dotfiles/`, `dst` in `$HOME`), role profiles (`terminal`, `compute`, `admin`) and host profiles (`workstation`, `laptop`, `cluster`) that `include` roles |
| `dotdrop.sh` | Upstream's wrapper, refreshed by `./dotdrop/bootstrap.sh` (never edit it): updates the `dotdrop` submodule and runs it against `config.yaml` |
| `dotdrop/` | dotdrop submodule (do not edit) |
| `dotfiles/` | Dotfile sources (`dotpath`); `config.yaml` is the authoritative list of what is deployed |
| `setup/install.sh` | Idempotent installer: `--role ROLE`, `--init` (fresh host), `--upgrade`, `--dry-run`, `--soft-fail` |
| `setup/lib/` | Method functions sourced by `install.sh`: `methods.sh` (`upstream`, `cargo_tool`, `pixi_tool`, `uv_tool`, `adhoc`), `sys_pkg.sh` (apt-get), `adhoc.sh` (z.sh, tpm, direnv) |
| `setup/roles/` | One declarative file per role; each line calls a method function |
| `setup/setup_actions.yaml` | dotdrop actions: the `role-install` pre-action and post-install config actions (vim-plug, tpm plugins, nbdime) |
| `setup/sandbox.sh`, `setup/sandbox/` | apptainer sandbox for real install tests, with one definition file per distro |
| `setup/tests/` | Test runner, hermetic harness, test files, and `render.sh` |
| `docs/superpowers/specs/` | Design records explaining `setup/`; read before changing it |
| `system/` | Root-level files copied by hand, not managed by dotdrop: `.bash_profile_template`, `profile.d/cuda_bins.sh`, a syncthing systemd unit, and apt sources |
| `cheat_sheet.md` | Notes on dotdrop template syntax and git ignore conventions |
| `storage/`, `git_files/` | Legacy (see above) |

## Bash startup chain

`~/.bash_profile` (per-host and private, not in the repo; started from `system/.bash_profile_template`) → `~/.bash_profile_public` → `~/.bashrc` → `~/.bash_aliases`. Conda init is per-host in `~/.condainitrc`, which `bashrc` sources if present. Each file is wrapped in a re-source guard variable (`_DOT_BASHRC`, `_DOT_BASH_PROFILE_PUBLIC`), so keep new content inside the guard block. Host-specific or secret values, including `DOTDROP_PROFILE`, belong in `~/.bash_profile`, never in this repo.

## dotdrop templating

Dotfiles are Jinja templates with dotdrop's altered delimiters (see `cheat_sheet.md`):

- `{{@@ header() @@}}` goes at the top of every managed file, behind a comment token.
- `{{@@ env['HOME'] @@}}` inserts an environment variable. An unset variable makes the whole file fail to render, and Jinja evaluates expressions inside shell comments too.
- `{%@@ if exists_in_path('tool') @@%} ... {%@@ endif @@%}` includes a block only if `tool` is on the PATH at install time. `exists('/path')` checks for a path (it expands `$VARS`). Use these guards for anything that depends on an optional tool, because the tool may be missing on non-root or other-distro machines.
- For a dotfile that is useful only with its tool (`tmux.conf`, `direnvrc`): wrap the whole file in the guard and give its entry `link: nolink` and `ignoreempty: true`, so it is not deployed when the tool is missing.

Templates are evaluated at install time, after the role pre-actions, so tools installed by the roles are visible to the guards. `link_dotfile_default: link` symlinks most files, and entries with `link: nolink` are copied. Always edit the source under `dotfiles/`, not the installed copy in `$HOME`.

## Common commands

```bash
# Install missing tools for this host's roles, then deploy dotfiles
dotdrop install                       # the alias from bash_aliases
DOTFILES_SKIP_ROLES=1 dotdrop install # deploy dotfiles only

# Preview what would change / compare deployed vs repo
dotdrop compare
dotdrop install --dry
setup/install.sh --role terminal --dry-run

# Skip the submodule auto-update (e.g. offline)
DOTDROP_AUTOUPDATE=no dotdrop ...
```

The `dotdrop` alias runs the repo's `dotdrop.sh` under `uv run --no-project --with-requirements dotdrop/requirements.txt`, with `~/.cargo/bin`, `~/.pixi/bin`, `~/.local/bin` and `~/bin` prepended to PATH, so it needs no Python environment and its template guards see user-space tools. The profile comes from `DOTDROP_PROFILE`. Before the alias exists, use the first-run commands in the README.

Unless `DOTDROP_AUTOUPDATE=no`, each run does `git submodule update --remote dotdrop`, which can move the submodule to upstream HEAD and leave `dotdrop` modified in `git status`.

**Never run a real install on the host you are working on** (`setup/install.sh` without `--dry-run`, or `dotdrop install`) without the user's go-ahead. Real installs run only in the sandbox:

```bash
setup/sandbox.sh debian --home "$DIR" -- bash -lc 'export DOTDROP_PROFILE=cluster; ./setup/install.sh --role terminal'
setup/sandbox.sh debian --root -- ...   # uid 0 and a throwaway root filesystem, for admin
setup/sandbox.sh debian --bare -- ...   # base image without git, curl or a compiler
```

Images are cached in `${XDG_CACHE_HOME:-~/.cache}/dotfiles-sandbox/`. `DISTRO.sif` is built (`apptainer build --fakeroot`) from `setup/sandbox/DISTRO.def` on first use, and rebuilt automatically whenever the `.def` file is newer. `DISTRO-bare.sif` is pulled from Docker Hub. The base tags (`debian:stable`, `ubuntu:latest`, `rockylinux/rockylinux:9`) move over time, so to rebuild an image on the current base, delete its `.sif` and run any sandbox command:

```bash
rm ~/.cache/dotfiles-sandbox/rocky.sif && setup/sandbox.sh rocky -- true
```

Profile actions run `role-install <role>`, that is `setup/install.sh --role <role> --soft-fail`; `DOTFILES_SKIP_ROLES=1` turns them into no-ops:

| Command | Dotfile actions | Profile actions (`role-install`) |
| --- | --- | --- |
| `compare`, `files`, `install --dry` | no | no |
| `install -t` (temp dir) | no | **yes** |
| `install` | yes | yes |

To add a dotfile: put it in `dotfiles/`, add an `f_<name>`/`d_<name>` entry under `dotfiles:` in `config.yaml`, and list it under the `terminal` profile. To add a tool: add a line to the relevant `setup/roles/<role>.sh`.

## Tests

```bash
bash setup/tests/run.sh                       # all tests (hermetic, plus dotdrop render tests)
bash setup/tests/run.sh setup/tests/test_core.sh
SANDBOX_TESTS=1 bash setup/tests/run.sh setup/tests/test_sandbox.sh   # apptainer + network
```

- The hermetic tests run `install.sh` with HOME and PATH inside a temp dir, and stub installers and fetchers (`stub`, `fake_apt`, `stub_fetchers`, `serve_url` in `setup/tests/lib.sh`); they never install or download anything.
- `bash setup/tests/render.sh PROFILE` renders a profile with `install -t` (installers skipped) and prints the temp dir; a rendered file is at `<dir>$HOME/<dst>`. Check rendered shell files with `bash -n`. `install -t` ignores `ignoreempty` (dotdrop 1.18), so the tmux/direnv guard test does a real install into a throwaway HOME instead.
- Lint with `shellcheck -x` if it is available.
