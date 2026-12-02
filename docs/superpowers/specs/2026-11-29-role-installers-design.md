# Role-based installers: design

Date: 2026-11-29. Status: draft, awaiting approval.

## Intent

Setup in this repo assumes Debian, `apt` and `sudo`, and the install steps hang off individual dotfiles (`f_bashrc` alone triggers rustup, cargo, apt, z.sh and tpm). As a result, `dotdrop install` fails on hosts without root, on other distributions, and on hosts whose shell config is managed by someone else. The aim is that a single `dotdrop install` sets up any Linux host according to the roles it plays:

- user-space tools are installed without root;
- the system package manager is used only on hosts the user administers;
- a program that is already installed is never replaced.

This document covers refactor goals 1, 2, 3 and 5 (user-space installs, role profiles, idempotent installers, multi-distro support). It does not cover:

- goal 4, moving the `.bashrc` content into a separately sourced file;
- per-tool configuration, such as completions, the atuin shell hook, rootless docker, the docker-ce and VS Code repositories, and ansible collections.

Both are later, separate pieces of work (see Deferred).

## Goals

- **Roles.** Three roles, combined per host through one dotdrop profile:
  - `terminal`: every host, no root;
  - `compute`: no root;
  - `admin`: root, Debian and Ubuntu only.
- **Portability.** `terminal` and `compute` need neither root nor a particular distribution; they must work on Debian, Ubuntu, Rocky Linux, CentOS and RHEL. Only `admin` touches the system package manager, and only through `apt`.
- **Idempotence.** Every installer skips a tool whose executable is already on PATH. A rerun with nothing missing installs nothing and asks for no password.
- **Bootstrap.** A fresh host is set up with a short, documented sequence that starts with `setup/install.sh --init`.
- **Conditional dotfiles.** The dotfiles for an optional tool are deployed only when that tool is present.
- **One command.** After the bootstrap, the `dotdrop` alias runs both the role installers and dotfile deployment.
- **Upstream dotdrop stays current.** The repo's `dotdrop.sh` remains upstream's wrapper, unmodified, and keeps updating the submodule to upstream on every run.

## Non-goals

- Upgrading tools during `install`, since skip-if-present never upgrades. A separate `--upgrade` mode covers upgrades (see Interface).
- Pinning tool versions. Per-project tools such as pre-commit hooks stay pinned in each project (`rev:` in `.pre-commit-config.yaml`).
- System packages on non-apt distributions.
- Uninstalling tools, or removing a dotfile when its tool disappears.
- macOS, and shells other than bash.

## Anti-goals

The design has failed, even if it technically works, if any of these happen:

- A non-root host stops, errors out, or prompts for a password because of a root-only step.
- An installer replaces or shadows a tool the host already provides, such as a system `tmux` or a cluster-provided binary.
- A failure to install one tool prevents dotfiles from being deployed.

## Constraints

These were verified in the vendored dotdrop source (v1.18.0) or on this host, unless noted.

1. **When profile pre-actions run.** They run on every `install`, including `install -t`, before any dotfile is deployed. The order is the profile's own actions first, then each included profile's actions in `include:` order (`cfg_yaml.py`, `_rec_resolve_profile_include`).
2. **A failed profile pre-action aborts the install.** If one exits non-zero, dotdrop returns before deploying anything, and later profile actions do not run (`dotdrop.py`, `action_executor` and the `if not ret: return False, 0` that follows it).
3. **A profile with no dotfiles runs no actions.** It returns with "no dotfile to install" before its pre-actions run (`dotdrop.py`, the `if not dotfiles` check). `admin` and `compute` are therefore usable only through a profile that also includes `terminal`.
4. **How actions execute.** Actions run through `subprocess.call(cmd, shell=True, executable=$SHELL)` with the dotdrop process's working directory, which `dotdrop.sh` sets to the repo root. Action strings are templated, and arguments substitute `{0}`, `{1}`, and so on.
5. **Guards see dotdrop's own PATH.** Template guards (`exists_in_path`) call `shutil.which` when the template renders, which is after the profile pre-actions. `shutil.which` reads PATH each time it is called. A PATH entry for a directory that does not exist when dotdrop starts therefore works once a role action creates that directory, which was tested on this host. A tool installed into a directory missing from PATH is invisible to the guards.
6. **`ignoreempty` works only for copied dotfiles.** It skips a template that renders empty, and the skip happens before that dotfile's pre-actions (`installer.py`, the empty check before `_write`); post-actions run only for dotfiles that were installed. Symlinked dotfiles (`link: link`) never check it.
7. **Built-in helpers.** Templates and actions can use `_dotdrop_cfgpath` (the config path) and a `dirname()` helper (`jhelpers.py`).
8. **The committed wrapper is outdated.** The repo's `dotdrop.sh` is an older copy of `dotdrop/dotdrop.sh`. Upstream's current wrapper adds `DOTDROP_VIRTUALENV` support and Python detection, and keeps any existing `PYTHONPATH`. `dotdrop/bootstrap.sh` copies upstream's wrapper into place and, since `config.yaml` exists, does nothing else.
9. **`uv run` works with the unmodified wrapper.** `uv run --no-project --with-requirements dotdrop/requirements.txt` puts its own `python3`, with the requirements installed, first on PATH. The wrapper's `python3` lookup finds it even when a conda environment is active, which was tested on this host.
10. **No platform assumptions** (from AGENTS.md). Root may be unavailable. Outside the `admin` role, nothing may assume `apt`, `dpkg` or systemd.

## Approaches considered

**A. Installers as dotdrop actions in `setup_actions.yaml`.** Rejected, for three reasons:

- The install logic would be shell code embedded in YAML and passed through dotdrop's Jinja.
- It cannot be run or tested without dotdrop.
- It cannot bootstrap uv, which dotdrop itself needs in order to run.

**B. A standalone installer, with dotdrop deploying only dotfiles.** Rejected, because it takes two commands per update and defines each host's roles twice (once as installer flags, once as dotdrop profiles).

**C. A standalone installer called by one profile action per role profile. Chosen.**

- It keeps one command for day-to-day use.
- A host's roles are defined once, in `config.yaml`.
- The install logic lives in a bash script that can be run, dry-run and linted on its own.

Simple post-install configuration that depends on a deployed dotfile stays as dotfile actions in dotdrop: plugin installation for vim and tmux, and nbdime's git integration.

**Getting dotdrop the right PATH and Python.** dotdrop needs `~/.cargo/bin`, `~/.pixi/bin`, `~/.local/bin` and `~/bin` on its PATH (constraint 5), and it needs its Python requirements. Two ways were considered:

- *Modify `dotdrop.sh` to set both.* Rejected. The wrapper would drift from upstream, and `bootstrap.sh` would overwrite the changes.
- *Keep upstream's wrapper and pass PATH and `uv run` from the outside. Chosen.* For the first run, the README gives the commands to run by hand. Every later run uses the `dotdrop` alias, which contains them.

## Design

### Files

| Path | Change |
| --- | --- |
| `setup/install.sh` | New. The entry point: parses flags, sets PATH, detects root and `apt`, defines the method functions, sources one role file per `--role`, and prints a summary. |
| `setup/roles/terminal.sh`, `compute.sh`, `admin.sh` | New. Role contents, with one declarative line per tool. |
| `setup/sandbox.sh`, `setup/sandbox/<distro>.def` | New. An apptainer sandbox for running install tests away from the host, with one definition file per test distro (see Verification). |
| `setup/setup_actions.yaml` | Replaced. It keeps one pre-action, `role-install`, plus the three post-actions `vim-plug-setup`, `tmux-tpm-setup` and `nbdime-vcs-setup`. Each post-action is guarded on its tool being present and tolerates failure. |
| `setup/apt_pkglist`, `cargo_pkglist`, `pip_pkglist` | Deleted. Their contents move into the role files. |
| `config.yaml` | Role and host profiles (below). Installer actions are removed from the dotfile entries. Conditional-dotfile settings are added. |
| `dotdrop.sh` | Refreshed to upstream's current wrapper by running `./dotdrop/bootstrap.sh` once, then committed. No local edits. |
| `dotfiles/bash_aliases` | The `dotdrop` alias is changed (below). |
| `dotfiles/bash_profile_public` | Remove the `DOTDROP_PROFILE` default, which exports the literal `'debian'`. Make sure all four user bin directories are on PATH when they exist; `~/.pixi/bin` is the one missing today. |
| `system/.bash_profile_template` | An `export DOTDROP_PROFILE=` line, with the available profile names in a comment. |
| `README.md`, `AGENTS.md` | Updated install instructions, layout and known issues. |

Whether the method functions live in `install.sh` or in a sourced `setup/lib.sh` is left to the builder.

### `install.sh` interface

```text
setup/install.sh --init                     # fresh host: check prerequisites, install uv
setup/install.sh --role ROLE [--role ROLE]  # install everything missing for the given roles
setup/install.sh --role ROLE --dry-run      # print each tool, its status, and the method that would install it
setup/install.sh --upgrade                  # rustup update; cargo install-update -a; pixi global update; uv tool upgrade --all; atuin update
setup/install.sh ... --soft-fail            # exit 0 even if some tools failed (used by dotdrop)
```

**Failure handling.** One tool's failure never stops the run. At the end, `install.sh` prints one summary line per role, giving counts of tools installed, already present, skipped and failed, and then names each failed tool. Run on its own, it exits non-zero if any tool failed. The dotdrop action passes `--soft-fail`, because a non-zero exit would abort the entire dotdrop install (constraint 2).

**`--init`.** This makes a fresh host ready to run dotdrop, and does as little as possible:

1. It checks for `git`, for `curl` or `wget`, and for a C compiler and linker (`cc`). It fails on a missing download tool or git. It only warns about `cc`, which the `terminal` role's cargo builds will need later.
2. It installs uv if uv is not on PATH.
3. It prints the remaining first-run commands from the README, with the repo path filled in (see First run).

It installs nothing else, so it finishes in seconds. Everything else is installed by the role actions on the first `dotdrop install`.

### Environment set up by `install.sh`

- **PATH.** Prepend `~/.cargo/bin`, `~/.pixi/bin`, `~/.local/bin` and `~/bin`, so presence checks see user-space installs from earlier runs even on a host whose shell startup files do not add them yet.
- **Transient environments.** Remove `$CONDA_PREFIX/bin` and `$VIRTUAL_ENV/bin` from PATH, and unset `CONDA_PREFIX` and `VIRTUAL_ENV`. This stops an activated conda environment or venv from counting as "installed" (for example, an env that happens to contain `pandoc`), and stops it leaking into uv or pixi installs. Under dotdrop, the caller is the `uv run` environment of constraint 9, so the same cleanup removes that environment's `bin` directory. The builder confirms which variables `uv run` sets and which ones `uv tool install` and `pixi global install` actually consult.
- **Privilege.** If `id -u` is 0, commands run directly. Otherwise they run through `sudo`, and only when something is actually missing. If `sudo` is absent or fails, the `admin` role reports that it failed and installs nothing.
- **Package manager.** `apt-get` only. On a host without it, the `admin` role reports that system packages are unsupported and skips them, and the other roles are unaffected.

### Method functions and role files

A role file is a sequence of calls to the method functions. Each call takes a package name and the following options:

- `--bin NAME`, the executable used for the presence check (default: the package name; `sys_pkg` checks differently, see its row);
- `--if TOOL`, to install only when `TOOL` is on PATH;
- extra arguments, passed through to the underlying installer.

| Function | Installs with | Presence check | Notes |
| --- | --- | --- | --- |
| `upstream NAME` | Official installer script for rustup, pixi, uv or atuin | `command -v` | Each runs with its option to leave shell startup files unmodified. rustup's is `--no-modify-path`; the builder confirms the pixi and uv equivalents. |
| `cargo_tool` | `cargo install --locked` | `command -v BIN` | Ensures rustup first. |
| `pixi_tool` | `pixi global install` | `command -v BIN` | Ensures pixi first. Takes `--channel` arguments. |
| `uv_tool` | `uv tool install` | `command -v BIN` | Ensures uv first. Takes `--with` and `--with-executables-from` arguments. |
| `sys_pkg` | `DEBIAN_FRONTEND=noninteractive apt-get install -y` | Installed according to `dpkg-query`, or, when `--bin` is given, that executable on PATH (an install by another route, such as docker-ce for `docker`) | Presence is checked through `dpkg` because several admin binaries are outside a non-root user's default PATH on Debian (`/usr/sbin/sshd`, `/usr/sbin/xrdp`, `/usr/lib/openssh/sftp-server`); a PATH-only check would see them as missing, and ask for sudo, on every run. Missing packages are batched into one `apt-get update` plus one install, giving one password prompt. Before batching, it checks that each package has an install candidate (`apt-cache policy`) and skips any without one, with a notice, because `apt-get install` refuses the whole batch if one name cannot be found. The noninteractive frontend, passed through `sudo`, makes any debconf question take its default instead of stopping the dotdrop run. |
| `adhoc NAME FUNC` | A function defined in `install.sh` | The function's own check (a file, directory or binary) | For z.sh, tpm and the direnv release binary. |

Because each method installs its own toolchain first, the role order matters in only one case: on an administered host, `admin` must run before `terminal`, so the system package wins for the two tools the table gives both a system and a user-space path (direnv and jq). If `admin` fails, for example because `sudo` is refused, `terminal` still installs the user-space versions.

Role contents, following the approved table (names in comments are the executables used for presence checks):

```bash
# setup/roles/terminal.sh
upstream   rustup
upstream   pixi
upstream   uv
upstream   atuin                                 # prebuilt release into ~/.local/bin
cargo_tool bat
cargo_tool eza
cargo_tool fd-find      --bin fd
cargo_tool ripgrep      --bin rg
cargo_tool cargo-update --bin cargo-install-update --features vendored-openssl  # builds OpenSSL: needs perl and make, not its headers
pixi_tool  pandoc
pixi_tool  jq                                   # fallback; admin installs the system package first
uv_tool    nbdime
uv_tool    tldr
uv_tool    ruff
uv_tool    pre-commit --with pre-commit-uv
adhoc      z.sh   install_z                      # ~/bin/z.sh, where bashrc already looks
adhoc      direnv install_direnv_release         # fallback; GitHub release binary into ~/.local/bin
adhoc      tpm    install_tpm --if tmux          # git clone into ~/.tmux/plugins/tpm
```

```bash
# setup/roles/compute.sh
pixi_tool mrtrix3 --channel mrtrix3 --channel conda-forge --bin mrconvert
pixi_tool ants    --bin antsRegistration
```

```bash
# setup/roles/admin.sh   (Debian/Ubuntu package names; the builder verifies each on both)
sys_pkg tree
sys_pkg rsync
sys_pkg curl
sys_pkg wget
sys_pkg git
sys_pkg make
sys_pkg perl
sys_pkg pkg-config
sys_pkg libssl-dev
sys_pkg llvm
sys_pkg clang
sys_pkg openssh-client
sys_pkg openssh-server
sys_pkg openssh-sftp-server
sys_pkg sshfs
sys_pkg xrdp
sys_pkg tcpdump
sys_pkg traceroute
sys_pkg netcat-openbsd
sys_pkg nmap
sys_pkg arp-scan
sys_pkg tmux
sys_pkg vim
sys_pkg apptainer
sys_pkg flatpak
sys_pkg snapd     --bin snap
sys_pkg rclone
sys_pkg docker.io --bin docker
sys_pkg direnv
sys_pkg jq
uv_tool ansible --with-executables-from ansible-core --bin ansible
```

- **Network and remote-access packages** (from `openssh-client` through `arp-scan`):
  - **Same names on both distros.** All ten names are identical on Debian 12 and 13 and on every Ubuntu release from 14.04 through the newest the archive lists, according to the Debian and Ubuntu madison indexes, queried 2026-11-30.
  - **No install-time questions.** The maintainer scripts of the current Debian packages contain no debconf questions and no terminal reads. openssh-server's debconf script only syncs stored answers with an existing `sshd_config`. Its `ucf` merge of `sshd_config` can ask a question during a later upgrade if the file was edited locally, but never on a fresh install. Ubuntu's packages are derived from Debian's but were not inspected separately.
  - **Services start on install.** openssh-server and xrdp enable and start their services as soon as they are installed. sshd listens on port 22 with password login enabled by default (the debconf default), and xrdp listens on port 3389.
  - **netcat.** `netcat` is a virtual package on Debian, provided by both `netcat-openbsd` and `netcat-traditional`, so `apt-get install netcat` fails. `netcat-openbsd` is used because:
    - its priority is `important` on Debian, and it is Ubuntu's default;
    - its description lists support for IPv6, proxies and Unix sockets;
    - `netcat-traditional` is described as the "classic" netcat, which "lacks many" of those features.

    Both provide `nc` through `update-alternatives`.
- **apptainer** is in Debian unstable on this host (1.4.5). Whether Debian stable and Ubuntu carry it is unverified. If they don't, the candidate check skips it with a notice.
- **vim-plug** has no installer, because `dotfiles/vimrc` downloads `plug.vim` itself when it is missing. The `vim-plug-setup` post-action (`vim +PlugInstall +qall`) triggers that download.
- **Deferred admin items.** VS Code, AppImageLauncher, the docker-ce repository and the service units in `system/` all need repository or system-file work, so they are left for the deferred work.

### `config.yaml`

```yaml
profiles:
  # Roles. admin and compute have no dotfiles of their own, so they are
  # usable only through a host profile that also includes terminal (constraint 3).
  terminal:
    actions: [role-install terminal]
    dotfiles: [ ...all currently deployed dotfiles... ]
  compute:
    actions: [role-install compute]
  admin:
    actions: [role-install admin]

  # Hosts. List admin first so system packages take precedence over the
  # user-space fallbacks in terminal.
  workstation: {include: [admin, terminal, compute]}
  laptop:      {include: [admin, terminal]}
  cluster:     {include: [terminal, compute]}
  # A host with no other role uses `terminal` directly.
```

The action is defined in `setup_actions.yaml` as:

```yaml
role-install: '"{{@@ dirname(_dotdrop_cfgpath) @@}}/setup/install.sh" --role {0} --soft-fail'
```

**Profile selection.** The profile comes from `DOTDROP_PROFILE`, set per host in `~/.bash_profile`. Hostnames do not work as profile names here, because login nodes that share one home directory have different hostnames. If `DOTDROP_PROFILE` is unset, dotdrop falls back to the hostname and reports that there are no dotfiles for that profile.

**Profiles removed.** `debian` and `debian_cuda` are removed. `debian_cuda` adds nothing over `debian` today, and `system/profile.d/cuda_bins.sh` remains a manual copy. A `gpu` role can be added later if CUDA setup is automated.

**Dotfile actions.** Installer actions are removed from the dotfile entries:

- from `f_bashrc`: `rust-install`, `cargo-setup`, `debian-setup`, `z-install` and `tmux-install`;
- from `f_direnvrc`: `debian-setup`;
- from `f_gitconfig`: `pip-setup`;
- from `f_tmux.conf`: `tmux-install`.

### Conditional dotfiles

For a dotfile that is useful only when its tool exists:

1. Wrap the whole file, header line included, in `{%@@ if exists_in_path('TOOL') @@%} ... {%@@ endif @@%}`.
2. Set `link: nolink` and `ignoreempty: true` on its entry.

When the tool is missing, the file is not deployed and its actions do not run (constraint 6).

In this phase, the guard applies to:

- `tmux.conf` (on `tmux`);
- `direnvrc` (on `direnv`).

Both are already copied (`nolink`), so nothing changes in how they are edited.

`vimrc` and `solarized.vim` stay symlinked and are always deployed, since they are harmless without vim. Only their `vim-plug-setup` action is guarded on vim being present. Converting them to copies would mean edits to `~/.vimrc` no longer reach the repo.

The remaining dotfiles are unchanged in this phase and are revisited one at a time during the per-config work: `condarc`, `cookiecutterrc`, `pylintrc`, `flake8` and `pycodestyle`.

### Running dotdrop

`dotdrop.sh` stays upstream's wrapper. It keeps `git submodule update --init --recursive` and `git submodule update --remote dotdrop` on every run unless `DOTDROP_AUTOUPDATE=no`, so dotdrop tracks upstream as it does today. The PATH and the Python environment are supplied by whatever calls the wrapper.

**First run** (from the README, also printed by `--init`):

```bash
export DOTDROP_PROFILE=<profile>
export PATH="$HOME/.cargo/bin:$HOME/.pixi/bin:$HOME/.local/bin:$HOME/bin:$PATH"
uv run --no-project --with-requirements dotdrop/requirements.txt ./dotdrop.sh install
```

The PATH entries may point at directories that do not exist yet. The role actions create them, and the guards that render afterwards find tools in them (constraint 5).

**Later runs** use the alias in `dotfiles/bash_aliases`, which repeats the PATH prefix and the `uv run` call:

```bash
alias dotdrop='PATH="$HOME/.cargo/bin:$HOME/.pixi/bin:$HOME/.local/bin:$HOME/bin:$PATH" uv run --no-project --with-requirements "{{@@ dirname(_dotdrop_cfgpath) @@}}/dotdrop/requirements.txt" "{{@@ dirname(_dotdrop_cfgpath) @@}}/dotdrop.sh"'
```

Putting PATH in the alias, as well as in the shell startup files, means the rendered dotfiles never depend on the PATH of the shell that started dotdrop. A run from a non-login shell, or from a compute node whose startup files are not set up yet, still sees every user-space tool. Without it, such a run would silently drop the guarded blocks for tools that are in fact installed.

Further details:

- The alias no longer bakes in `--profile` or `--cfg`.
- The paths resolve to wherever the repo is cloned, so the alias still works if the clone is not at `~/dotfiles`.
- The alias is wrapped in an `exists_in_path('uv')` guard, with a plain `alias dotdrop='.../dotdrop.sh'` as the fallback.

### README

Replace the installation section. It follows upstream's submodule quickstart, with `uv run` taking the place of `pip3 install -r dotdrop/requirements.txt --user`:

- **Requirements:** bash, git, curl or wget, and a C compiler and linker for the cargo builds. Root (Debian or Ubuntu) is needed only for the `admin` role. Remove python3, pip3 and "root privileges".
- **Steps:**
  1. `git clone --recurse-submodules ... ~/dotfiles && cd ~/dotfiles`
  2. `./dotdrop/bootstrap.sh`
  3. `./setup/install.sh --init`
  4. `cp system/.bash_profile_template ~/.bash_profile`, then set `DOTDROP_PROFILE` in it.
  5. The three first-run commands above.
  6. Open a new shell, after which `dotdrop install` works.
- **Why step 2:** it refreshes `dotdrop.sh` to upstream's current wrapper and is otherwise a no-op. When upstream has changed the wrapper since the last commit, it leaves `dotdrop.sh` modified in `git status`, just as the submodule autoupdate does for `dotdrop`.
- **Roles and profiles:** add a short table of the roles and host profiles.

`AGENTS.md` gets matching updates:

- the layout table;
- the actions table (the profile actions become `role-install`);
- the target-environment note (admin is apt-only; all other roles stay distro-agnostic);
- the replacement of its `uv run ... ./dotdrop.sh` advice with the alias;
- `setup/sandbox.sh` as the way to test real installs;
- removal of the known issues this work resolves: the README's root claim, `debian-setup`, `pip-setup`, and the `DOTDROP_PROFILE` quoting bug.

## Verification

- **Lint:** `bash -n` on every script, and `shellcheck` if it is available.
- **Dry run:** `install.sh --role R --dry-run` prints the plan for each role on this host without changing anything.
- **Fresh host, non-root:** in the sandbox on `debian`, `ubuntu` and `rocky`, run the README's first-run sequence as a non-root user with `DOTDROP_PROFILE=cluster`. The images have no `sudo`.
  - conda-forge packages and the upstream binaries each require some minimum glibc version, so also test the oldest RHEL-family release actually in use. CentOS 7, if any cluster still runs it, ships glibc 2.17.
- **Prerequisites:** with `--bare`, `install.sh --init` reports the missing git, download tool and compiler.
- **Idempotence:** run `setup/sandbox.sh debian --home DIR -- ./setup/install.sh --role terminal` twice with the same `DIR`. The second run reports every tool as present and installs nothing.
- **Admin:** with `--root`, run the first-run sequence on `debian` and `ubuntu` with `DOTDROP_PROFILE=workstation`.
- **dotdrop:**
  - check the rendered templates and the alias using the scratch-config workflow in AGENTS.md;
  - confirm that `tmux.conf` is not deployed when `tmux` is absent;
  - confirm that the refreshed wrapper runs under the alias.
- **No unsupervised installs here:** real installs run only in the sandbox. Never run `dotdrop install` or `install.sh` without `--dry-run` directly on this host without the user's go-ahead (see AGENTS.md).

### Sandbox (`setup/sandbox.sh`)

apptainer 1.4.5 is installed on this host. It runs without root and without a daemon, as the invoking user.

```text
setup/sandbox.sh DISTRO [--bare] [--root] [--home DIR] [-- COMMAND...]
```

- **DISTRO** is `debian`, `ubuntu` or `rocky`, plus `centos7` only if a cluster still runs it.
- **Images.** Each image is built once from `setup/sandbox/<distro>.def`, which adds git, curl and a C compiler to the official base image to resemble a typical host, and cached as a SIF file under `${XDG_CACHE_HOME:-$HOME/.cache}/dotfiles-sandbox/`. `--bare` uses the base image unchanged.
- **COMMAND** runs in a login shell in the copied repo. Without one, `sandbox.sh` opens an interactive shell there.

The core of the script:

```bash
apptainer exec --containall \
  --home "$HOME_DIR:/home/$USER" \
  --bind "$REPO:/src:ro" \
  "$IMAGE" bash -lc 'rm -rf ~/dotfiles && cp -a /src ~/dotfiles && cd ~/dotfiles && exec "$@"' _ "${COMMAND[@]}"
```

- **Isolation.** `--containall` gives each run an empty home and a clean environment: no host PATH, no conda, no `DOTDROP_PROFILE`, so the command must set it. Each run also gets its own PID and IPC namespaces. The network stays shared, which the installers need for downloads.
- **Read-only mount and copy.** The repo is mounted read-only and copied into the sandbox home. A test run would otherwise change the repo it runs from: the submodule autoupdate moves `dotdrop`, the symlinked dotfiles point into the repo, and `nbdime config-git --global` writes through the symlinked gitconfig. The copy also includes uncommitted work.
- **`--home DIR`** keeps the sandbox home between runs, which the idempotence test needs. The default is a new temporary directory, deleted on exit.
- **`--root`** is for admin tests, which need uid 0 and a writable root filesystem.
  - `--writable-tmpfs` cannot be used, because its size is capped by `sessiondir max size` (64 MiB on this host). That is too small for llvm and clang.
  - Instead, `--root` builds a fresh sandbox directory (`apptainer build --sandbox`) for each run and runs it with `--fakeroot --writable`.
  - `--fakeroot` needs a subordinate uid range in `/etc/subuid`, which this account has.
- **Limits.**
  - Containers have no systemd, so sshd and xrdp are installed but not started, and service behaviour goes untested.
  - The sandbox is not a security boundary. It shares the kernel, the network and your uid. It keeps the installers away from the host's home directory and system, which is all these tests need.

## Migration on existing hosts

- Set `DOTDROP_PROFILE` in `~/.bash_profile` to one of the new profiles.
- Tools that are already installed count as present and are left alone. On this host, that includes atuin in `~/.atuin/bin` (from atuin's own installer) and the tools under `~/.cargo/bin`.

## Deferred (separate work)

- **Goal 4:** move the `.bashrc` content into a separately sourced file, including where the user bin PATH entries finally live.
- **Per-tool configuration:**
  - shell completions and the atuin hook;
  - rootless docker;
  - the docker-ce and VS Code repositories, and AppImageLauncher;
  - ansible collections;
  - the `system/` service units.
- **`nbdime-vcs-setup`:** `nbdime config-git --enable --global` writes to `~/.gitconfig`, which is a symlink into the repo, and `dotfiles/gitconfig` contains no nbdime sections. During the gitconfig work, check whether git writes through the symlink or replaces it, and settle where nbdime's settings should live.

## Left to the builder

- **Installers:** the exact upstream installer URLs and the options that leave shell startup files unmodified.
- **direnv release download:** asset naming, architecture detection (x86_64 and aarch64), and checksum verification where releases provide checksums.
- **Package names:** verify the remaining `admin` package names on current Debian stable and Ubuntu LTS. The network and remote-access packages are already verified.
- **Channel arguments:** confirm the arguments needed for mrtrix3 and ANTs under `pixi global install`.
- **Code layout:** the summary output format, and whether the functions go in one file or two.
- **apt under `--fakeroot`:** check that apt works there. apt downloads as its unprivileged `_apt` user, which may fail inside a user namespace. If it does, set `APT::Sandbox::User` to `root` for sandbox runs only.
- **Sandbox images:** the base image tags (current Debian stable, newest Ubuntu LTS, Rocky Linux 9).

## Decisions made in review

- **Admin is apt-only.** Root is expected only on Debian and Ubuntu hosts. Compute nodes (Rocky, CentOS, RHEL, Debian, Ubuntu) never use the system package manager.
- **dotdrop auto-updates.** dotdrop keeps following upstream on every run, `dotdrop.sh` stays upstream's wrapper, and PATH and `uv run` are passed in by the README and the alias, without editing the wrapper.
- **Opening ports is accepted.** Admin hosts get sshd (port 22, password login on) and xrdp (port 3389) running as soon as they are installed.
- **`apt-get` stays in the scripts.** The apt(8) man page, under "Script usage and differences from other APT tools", says `apt` "may change behavior between versions" and that scripts "should prefer" `apt-get` and `apt-cache`, which "keep backward compatibility as much as possible".
- **Tests run in an apptainer sandbox** (see Verification).
- **No cargo build needs OpenSSL headers** (decided 2026-12-02, after the sandbox runs showed atuin and cargo-update failing in `openssl-sys` and fd-find failing without `make`). atuin comes from its release installer (`ATUIN_NO_MODIFY_PATH=1`, `ATUIN_INSTALL_DIR=~/.local/bin`), which falls back to the static musl build on glibc older than 2.39. `--upgrade` upgrades it with `atuin update`, which works only for installs that left the installer's receipt (`${XDG_CONFIG_HOME:-~/.config}/atuin/atuin-receipt.json`), so `--upgrade` skips an atuin without one; a package manager's atuin is upgraded by that manager. cargo-update builds with `--features vendored-openssl`, which needs `perl` and `make`. The cargo build requirements are therefore `cc`, `make` and `perl` with its core modules (on RHEL-family systems, the `perl` package, because `perl-interpreter` alone lacks `FindBin` and `IPC::Cmd`), which `--init` reports when missing or incomplete, and `admin` installs `make`, `perl`, `pkg-config` and `libssl-dev`.
- **Bundled TLS libraries are accepted** (decided 2026-12-02). cargo-update keeps its vendored OpenSSL rather than the system one: the prebuilt atuin and the official rustup and cargo binaries already carry their own OpenSSL, and uv and pixi use rustls, so using the system OpenSSL for cargo-update alone would bring back the root-only header requirement for little gain. To keep those copies current, `--upgrade` runs `rustup update` first, so the cargo tools also rebuild with the updated toolchain, and `atuin update`.
