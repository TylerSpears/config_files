# Role-based Installers Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace the Debian/sudo-bound dotdrop setup actions with a standalone, idempotent installer that dotdrop runs once per role, so one `dotdrop install` sets up any Linux host by its roles.

**Architecture:**

- `setup/install.sh` sources one declarative role file per `--role`. Each line in a role file calls a method function (`cargo_tool`, `pixi_tool`, `uv_tool`, `sys_pkg`, `adhoc`, `upstream`).
- Each method skips a tool that is already present and reports one status line for it.
- dotdrop calls the installer through one profile pre-action per role profile. Host profiles `include` their roles, listing `admin` first.
- PATH and dotdrop's Python requirements are supplied from outside the unmodified upstream `dotdrop.sh`: by the README for the first run, and by the `dotdrop` alias after that.

**Tech Stack:** bash (4.2-compatible), dotdrop 1.18 (git submodule), uv, pixi, rustup/cargo, apt-get, apptainer 1.4 (test sandbox).

**Spec:** `docs/superpowers/specs/2026-11-29-role-installers-design.md`. Read it before Task 1. Sections are cited below as "spec §Name".

## Global Constraints

- **Platforms and privilege.**
  - Linux only.
  - Nothing outside the `admin` role may need root or assume a distro.
  - `admin` uses `apt-get` and `apt-cache` only, never `apt`, and always as `DEBIAN_FRONTEND=noninteractive apt-get ...`.
  - When uid ≠ 0, apt commands run as `sudo env DEBIAN_FRONTEND=noninteractive apt-get ...`.
- **User bin directories.** They are always listed in this order: `$HOME/.cargo/bin:$HOME/.pixi/bin:$HOME/.local/bin:$HOME/bin`.
- **Profile names.** Roles are `terminal`, `compute` and `admin`. Host profiles are `workstation` = [admin, terminal, compute], `laptop` = [admin, terminal] and `cluster` = [terminal, compute].
- **Shell code.**
  - Scripts start with `#!/usr/bin/env bash` and use `set -u -o pipefail`, never `set -e`; failures are handled per tool.
  - Write for bash 4.2: no namerefs (`declare -n`), no `${var@Q}`, no `mapfile -d`.
- **dotdrop files.**
  - Never edit anything under `dotdrop/`.
  - `dotdrop.sh` changes only by running `./dotdrop/bootstrap.sh` (Task 7).
  - dotdrop action strings that take arguments (`{0}`) must not contain any other literal `{` or `}` after templating.
- **Never install on this host.**
  - Never run `setup/install.sh` without `--dry-run`, or `dotdrop install`/`./dotdrop.sh install`, directly on this host. Real installs run only through `setup/sandbox.sh` (Task 8) or in the hermetic tests.
  - Never disable TLS verification. If downloads or image pulls fail with certificate errors inside the agent sandbox, stop and ask the user to run the command.
- **Status lines and summaries.**
  - Each tool's status line reads `<method> <name>: <status>`.
  - `<method>` is one of `upstream`, `cargo`, `pixi`, `uv`, `apt` or `adhoc`.
  - `<status>` is one of `present`, `installed`, `would install`, `failed`, `failed (<reason>)` or `skipped (<reason>)`.
  - Each role starts with a header line `== role <name>`.
  - Each role ends with `== <name>: installed=N present=N skipped=N failed=N`, or `== <name> (dry run): would_install=N present=N skipped=N` in dry-run mode.
  - After all roles, `== failed: <name> <name>...` is printed if anything failed.
- **Exit codes.**
  - 0 when every tool succeeded, or always with `--soft-fail`.
  - 1 when any tool failed.
  - 2 on a usage error, even with `--soft-fail`. Usage errors print `install.sh: <message>` to stderr.
- **Git.**
  - Work on branch `role-installers`.
  - Every commit message ends with the trailer `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`, added as a second `-m` paragraph.

## Review Focus

1. **Running inside dotdrop's `uv run` environment.** There, `VIRTUAL_ENV` points at uv's temporary venv under `~/.cache/uv/builds-v0/`, and that venv's `bin` comes first on PATH. Its contents must not count as installed, and uv tools must not be built on its interpreter. Covered by the Task 1 test `test_strips_transient_envs_and_prepends_user_bins` and the Task 10 interpreter check.
2. **`sudo` refused or absent on a host whose profile includes `admin`.** `admin` reports the missing packages as failed, `terminal` still installs its user-space fallbacks, and with `--soft-fail` the exit status is 0, so dotdrop keeps going. Covered by Task 3 `test_sudo_refused_fails_admin_but_later_roles_run`.
3. **One package in the admin batch has no install candidate**, for example `apptainer` on a release that lacks it. That package is skipped, and the rest of the batch still installs. Covered by Task 3 `test_skips_package_without_candidate`.
4. **An upstream installer download fails** (no network, or a TLS proxy). Tools that depend on it fail immediately with a reason, and the other methods proceed. Covered by Task 2 `test_failed_download_fails_dependents_only`.
5. **A wrong `--bin` mapping**, where a crate installs a differently named executable. It is reported as `failed (<bin> not found after install)`, never as `installed`. Covered by Task 2 `test_wrong_bin_reports_failed`.

---

### Task 1: Test harness and `install.sh` core (CLI, environment, reporting, `adhoc`)

**Files:**

- Create: `setup/tests/lib.sh`, `setup/tests/run.sh`, `setup/tests/test_core.sh`
- Create: `setup/install.sh`, `setup/lib/methods.sh`

**Interfaces:**

- Produces (test harness, `setup/tests/lib.sh`):
  - **`t_setup`**:
    - saves the caller's environment as `REAL_HOME` and `REAL_PATH`, and sets `REPO` to the repo root;
    - creates `$T` (via `mktemp -d`) and sets `HOME=$T/home`;
    - creates `$T/stubs`, plus `$T/sysbin` with symlinks to the host's `bash sh env cat cp mv rm mkdir chmod ln ls grep sed awk tr cut sort head tail mktemp dirname basename readlink tee wc uname touch sha256sum`;
    - sets `PATH=$T/stubs:$T/sysbin`;
    - unsets `CONDA_PREFIX VIRTUAL_ENV DOTDROP_PROFILE DOTFILES_SKIP_ROLES`;
    - sets `DOTFILES_ROLES_DIR=$T/roles`;
    - creates an empty `$T/calls.log` and exports its path as `T_CALLS`.

    Never add `apt-get apt-cache dpkg-query sudo id cargo pixi uv curl wget git tmux vim cc` to `sysbin`. Tests stub those individually.
  - **`fail MSG`** marks the current test as failed with MSG.
  - **Stubs:**
    - `stub NAME [--exit N] [--out TEXT] [--creates PATH]...` writes `$T/stubs/NAME`. The stub appends `NAME <args>` to `$T/calls.log`, prints TEXT, creates each PATH as an executable file, and exits N (default 0).
    - `stub_at DIR NAME` creates a stub in another directory.
  - **Served downloads:**
    - `serve_url PATTERN` reads a script body from stdin and registers it for any URL containing PATTERN.
    - `stub_fetchers [curl|wget|both]` (default `curl`) installs fetcher stubs. `curl ... -o DEST URL` and `wget -qO DEST URL` copy the first matching served body to DEST, log `curl URL` or `wget URL`, and exit 22 when nothing matches.
  - **`role_file NAME`** reads a role file body from stdin into `$T/roles/NAME.sh`.
  - **`run_install ARGS...`** runs `bash "$REPO/setup/install.sh" ARGS` and sets `OUT` (stdout and stderr together) and `STATUS`.
  - **Assertions:** `assert_status N`; `assert_line ERE` (some line of `$OUT` matches the whole-line regex); `assert_no_line ERE`; `assert_called ERE` and `assert_not_called ERE` (against `calls.log` lines); `assert_file PATH`; `assert_no_file PATH`.
- Produces (runner): `bash setup/tests/run.sh [FILE...]` runs every `test_*` function in the given files (default `setup/tests/test_*.sh`), each in a subshell after `t_setup`. It prints `ok FILE::TEST` or `not ok FILE::TEST` plus the failing assertion, ends with `N passed, M failed`, and exits 1 if any test failed. Test files whose name starts with `test_sandbox` are skipped unless `SANDBOX_TESTS=1` is set.
- Produces (`setup/install.sh`):
  - **CLI:** `install.sh (--init | --upgrade | --role ROLE [--role ROLE]...) [--dry-run] [--soft-fail]`. `--init` and `--upgrade` cannot be combined with each other or with `--role`. Roles run in the order given.
  - **Environment variables:**
    - `DOTFILES_ROLES_DIR` (default `<dir of install.sh>/roles`);
    - `DOTFILES_SKIP_ROLES=1`, which makes `--role` print `== roles skipped (DOTFILES_SKIP_ROLES=1)` and exit 0 without sourcing anything. It is used by render tests and for quick redeploys.
  - **Globals visible to role files:** `DRY_RUN` (0 or 1), `CURRENT_ROLE`, `REPO_DIR`.
- Produces (`setup/lib/methods.sh`):
  - **`has CMD`**: true when `command -v CMD` succeeds; prints nothing.
  - **`report METHOD NAME STATUS`**: prints the status line and updates the role counters and the failed-name list.
  - **`parse_tool_args ARGS...`**: sets `TOOL_NAME` (the first positional), `TOOL_BIN` (from `--bin`, default `TOOL_NAME`), `TOOL_IF` (from `--if`), `TOOL_CHANNELS` (an array, from repeated `--channel`) and `TOOL_EXTRA` (an array of all remaining arguments, in order).
  - **`adhoc NAME FUNC [--if TOOL]`**:
    - Reports `skipped (TOOL not found)` when the `--if` tool is missing.
    - Otherwise `FUNC check` returning 0 means `present`.
    - In dry-run mode, it reports `would install`.
    - Otherwise `FUNC install` returning 0 means `installed`, and any other return means `failed`.

- [ ] **Step 1: Write the harness and the failing tests in `setup/tests/test_core.sh`**

```bash
test_no_args_is_usage_error()        { run_install; assert_status 2; }
test_unknown_role_is_usage_error()   { run_install --role nosuch; assert_status 2; assert_line 'install\.sh: unknown role: nosuch'; }
test_upgrade_with_role_is_usage_error() { role_file r </dev/null; run_install --upgrade --role r; assert_status 2; }
test_skip_roles_env() {
  role_file r <<<'echo SOURCED'
  DOTFILES_SKIP_ROLES=1 run_install --role r
  assert_status 0; assert_line '== roles skipped \(DOTFILES_SKIP_ROLES=1\)'; assert_no_line 'SOURCED'
}
test_strips_transient_envs_and_prepends_user_bins() {
  mkdir -p "$T/conda/bin" "$T/venv/bin" "$HOME/.local/bin"
  stub_at "$T/conda/bin" bat; stub_at "$T/venv/bin" eza; stub_at "$HOME/.local/bin" fd
  role_file r <<'EOF'
probe() { [ "$1" = check ] && has "$PROBE"; }
PROBE=bat; adhoc bat probe
PROBE=eza; adhoc eza probe
PROBE=fd;  adhoc fd probe
echo "env:${CONDA_PREFIX-unset}:${VIRTUAL_ENV-unset}"
EOF
  CONDA_PREFIX="$T/conda" VIRTUAL_ENV="$T/venv" PATH="$T/conda/bin:$T/venv/bin:$PATH" run_install --role r --dry-run
  assert_line 'adhoc bat: would install'; assert_line 'adhoc eza: would install'
  assert_line 'adhoc fd: present'; assert_line 'env:unset:unset'
}
test_failures_set_exit_status_unless_soft_fail() {
  role_file r <<'EOF'
ok()  { [ "$1" = install ]; }
bad() { return 1; }
adhoc good ok
adhoc broken bad
EOF
  run_install --role r
  assert_status 1; assert_line 'adhoc good: installed'; assert_line 'adhoc broken: failed'
  assert_line '== r: installed=1 present=0 skipped=0 failed=1'; assert_line '== failed: broken'
  run_install --role r --soft-fail; assert_status 0
}
test_if_tool_missing_skips()  { role_file r <<<'f(){ return 1; }; adhoc tpm f --if tmux'; run_install --role r; assert_line 'adhoc tpm: skipped \(tmux not found\)'; assert_status 0; }
test_dry_run_never_installs() {
  role_file r <<<'f(){ [ "$1" = install ] && touch "$HOME/marker"; return 1; }; adhoc x f'
  run_install --role r --dry-run
  assert_line 'adhoc x: would install'; assert_no_file "$HOME/marker"
  assert_line '== r \(dry run\): would_install=1 present=0 skipped=0'
}
test_roles_run_in_given_order() { role_file a </dev/null; role_file b </dev/null; run_install --role b --role a; assert_line '== role b'; [ "$(grep -n '== role' <<<"$OUT" | head -1)" = "1:== role b" ] || fail "b not first"; }
```

- [ ] **Step 2: Run the tests and confirm they fail**

Run: `bash setup/tests/run.sh setup/tests/test_core.sh`
Expected: every test fails (`install.sh` is missing), and the last line reads `0 passed, 9 failed`.

- [ ] **Step 3: Implement `setup/install.sh` and `setup/lib/methods.sh`**

`install.sh` does the following, in order:

1. Resolves `REPO_DIR` (the parent of `setup/`).
2. Parses the flags.
3. Removes `$CONDA_PREFIX/bin` and `$VIRTUAL_ENV/bin` from PATH, then unsets both variables.
4. Prepends the four user bin directories, in the global order.
5. Sources `setup/lib/*.sh`.
6. For each role, prints `== role <name>`, sources `$DOTFILES_ROLES_DIR/<role>.sh`, then prints that role's summary.
7. Prints the failed list, if any, and exits according to the global exit-code rules.

An unknown role is a usage error, detected before any role runs.

- [ ] **Step 4: Run the tests and confirm they pass**

Run: `bash setup/tests/run.sh setup/tests/test_core.sh`
Expected: `9 passed, 0 failed`.

- [ ] **Step 5: Commit**

```bash
git add setup/install.sh setup/lib/methods.sh setup/tests/
git commit -m "Add install.sh core and hermetic test harness" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

### Task 2: User-space methods (`upstream`, `cargo_tool`, `pixi_tool`, `uv_tool`)

**Files:**

- Modify: `setup/lib/methods.sh`
- Create: `setup/tests/test_methods.sh`

**Interfaces:**

- Consumes: `report`, `parse_tool_args` and `has` from Task 1, plus the harness helpers.
- Produces:
  - **`fetch URL DEST`**:
    - If `curl` exists, runs `curl -fsSL --proto '=https' --tlsv1.2 -o DEST URL`; otherwise, if `wget` exists, runs `wget -qO DEST URL`.
    - Returns 3 when neither exists, and 1 when the download fails.
  - **`upstream NAME`**, where NAME is `rustup`, `pixi` or `uv`. The installer is fetched to a temporary file, then run with `sh`:

    | NAME | URL | Run as | Provides |
    | --- | --- | --- | --- |
    | `rustup` | `https://sh.rustup.rs` | `sh FILE -y --no-modify-path` | `$HOME/.cargo/bin/cargo` |
    | `pixi` | `https://pixi.sh/install.sh` | `PIXI_NO_PATH_UPDATE=1 sh FILE` | `$HOME/.pixi/bin/pixi` |
    | `uv` | `https://astral.sh/uv/install.sh` | `UV_NO_MODIFY_PATH=1 sh FILE` | `$HOME/.local/bin/uv` |

    It reports one of:
    - `present`;
    - `installed`;
    - `would install`;
    - `failed (no curl or wget)`;
    - `failed (download failed)`;
    - `failed (installer failed)`;
    - `failed (<bin> not found after install)`.
  - **`ensure_toolchain NAME`**, where NAME is `rustup`, `pixi` or `uv`. It returns 0 when the toolchain's command (`cargo`, `pixi` or `uv`) is available. When it is missing, it calls `upstream NAME`, which prints a status line. It prints nothing when the command is already present, and in dry-run mode it prints nothing and returns 0. Only explicit `upstream` lines in role files appear in a dry-run plan.
  - **`cargo_tool CRATE [--bin B] [--if T] [EXTRA...]`** runs `cargo install --locked EXTRA... CRATE`.
  - **`pixi_tool PKG [--bin B] [--if T] [--channel C]... [EXTRA...]`** runs `pixi global install --channel C... EXTRA... PKG`.
  - **`uv_tool PKG [--bin B] [--if T] [EXTRA...]`** runs `uv tool install EXTRA... PKG`.
  - **Shared rules for the three tool functions:**
    - `present` if `has $TOOL_BIN`.
    - `failed (<toolchain> unavailable)` if `ensure_toolchain` fails.
    - After installing, `installed` only if `has $TOOL_BIN`; otherwise `failed (<bin> not found after install)`.
    - A non-zero exit from the installer is reported as `failed`.

- [ ] **Step 1: Write the failing tests**

```bash
test_cargo_installs_missing_crate_locked() { stub cargo --creates "$HOME/.cargo/bin/fd"; role_file r <<<'cargo_tool fd-find --bin fd'; run_install --role r; assert_called '^cargo install --locked fd-find$'; assert_line 'cargo fd-find: installed'; }
test_present_tool_is_not_reinstalled()   { stub cargo; stub_at "$HOME/.cargo/bin" rg; role_file r <<<'cargo_tool ripgrep --bin rg'; run_install --role r; assert_line 'cargo ripgrep: present'; assert_not_called '^cargo install'; }
test_wrong_bin_reports_failed()          { stub cargo; role_file r <<<'cargo_tool foo'; run_install --role r; assert_line 'cargo foo: failed \(foo not found after install\)'; assert_status 1; }
test_missing_cargo_bootstraps_rustup() {
  stub_fetchers
  serve_url sh.rustup.rs <<'EOF'
echo "rustup-installer $*" >>"$T_CALLS"; mkdir -p "$HOME/.cargo/bin"
printf '#!/bin/sh\necho "cargo $*" >>"%s"; touch "$HOME/.cargo/bin/bat"; chmod +x "$HOME/.cargo/bin/bat"\n' "$T_CALLS" >"$HOME/.cargo/bin/cargo"; chmod +x "$HOME/.cargo/bin/cargo"
EOF
  role_file r <<<'cargo_tool bat'; run_install --role r
  assert_called '^rustup-installer -y --no-modify-path$'; assert_line 'upstream rustup: installed'; assert_line 'cargo bat: installed'
}
test_upstream_installers_get_no_path_edit_env() {
  stub_fetchers
  serve_url astral.sh/uv  <<<'echo "uv-installer UV_NO_MODIFY_PATH=$UV_NO_MODIFY_PATH" >>"$T_CALLS"; mkdir -p "$HOME/.local/bin"; touch "$HOME/.local/bin/uv"; chmod +x "$HOME/.local/bin/uv"'
  serve_url pixi.sh       <<<'echo "pixi-installer PIXI_NO_PATH_UPDATE=$PIXI_NO_PATH_UPDATE" >>"$T_CALLS"; mkdir -p "$HOME/.pixi/bin"; touch "$HOME/.pixi/bin/pixi"; chmod +x "$HOME/.pixi/bin/pixi"'
  role_file r <<<$'upstream uv\nupstream pixi'; run_install --role r
  assert_called '^uv-installer UV_NO_MODIFY_PATH=1$'; assert_called '^pixi-installer PIXI_NO_PATH_UPDATE=1$'
}
test_failed_download_fails_dependents_only() {
  stub_fetchers; stub uv --creates "$HOME/.local/bin/ruff"
  role_file r <<<$'pixi_tool pandoc\nuv_tool ruff'; run_install --role r --soft-fail
  assert_line 'upstream pixi: failed \(download failed\)'; assert_line 'pixi pandoc: failed \(pixi unavailable\)'
  assert_line 'uv ruff: installed'; assert_status 0
}
test_no_fetcher_reported()      { role_file r <<<'upstream uv'; run_install --role r; assert_line 'upstream uv: failed \(no curl or wget\)'; }
test_wget_fallback()            { stub_fetchers wget; serve_url astral.sh/uv <<<'mkdir -p "$HOME/.local/bin"; touch "$HOME/.local/bin/uv"; chmod +x "$HOME/.local/bin/uv"'; role_file r <<<'upstream uv'; run_install --role r; assert_called '^wget https://astral\.sh/uv/install\.sh$'; }
test_pixi_channels_passed()     { stub pixi --creates "$HOME/.pixi/bin/mrconvert"; role_file r <<<'pixi_tool mrtrix3 --channel mrtrix3 --channel conda-forge --bin mrconvert'; run_install --role r; assert_called '^pixi global install --channel mrtrix3 --channel conda-forge mrtrix3$'; }
test_uv_extra_args_passed()     { stub uv --creates "$HOME/.local/bin/pre-commit"; role_file r <<<'uv_tool pre-commit --with pre-commit-uv'; run_install --role r; assert_called '^uv tool install --with pre-commit-uv pre-commit$'; }
test_dry_run_with_missing_toolchain() { role_file r <<<'cargo_tool bat'; run_install --role r --dry-run; assert_line 'cargo bat: would install'; assert_not_called '.'; }
```

(Served scripts log to `$T_CALLS`, which `t_setup` exports.)

- [ ] **Step 2: Run the tests and confirm they fail**

Run: `bash setup/tests/run.sh setup/tests/test_methods.sh`
Expected: all 11 tests fail.

- [ ] **Step 3: Implement the functions in `setup/lib/methods.sh`, using the signatures from the Interfaces block above**

- [ ] **Step 4: Confirm the installer options against the real scripts**

Download each installer to the scratchpad and read it, without running it. Confirm that `UV_NO_MODIFY_PATH` and `PIXI_NO_PATH_UPDATE` are the variables that skip editing shell startup files, and that rustup accepts `--no-modify-path`. If a name differs, fix `methods.sh` and the test, and record the difference in the commit message.

- [ ] **Step 5: Run the whole suite and confirm it passes**

Run: `bash setup/tests/run.sh`
Expected: `20 passed, 0 failed`.

- [ ] **Step 6: Commit**

```bash
git add setup/lib/methods.sh setup/tests/test_methods.sh
git commit -m "Add upstream, cargo, pixi and uv install methods" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

### Task 3: `sys_pkg` (apt-get, admin role only)

**Files:**

- Create: `setup/lib/sys_pkg.sh`, `setup/tests/test_sys_pkg.sh`
- Modify: `setup/install.sh`, so that it calls `sys_pkg_flush` after sourcing each role file and before printing that role's summary.
- Modify: `setup/tests/lib.sh`, adding `fake_apt`.

**Interfaces:**

- Consumes: `report`, `parse_tool_args` and `has` from Task 1.
- Produces:
  - **`sys_pkg PKG [--bin B] [--if T]`** only records the package; nothing is installed until `sys_pkg_flush` runs.
  - **`sys_pkg_flush`** processes the recorded packages and reports each one as `apt <pkg>: ...`, in this order:
    1. **Presence.** A package is present if `dpkg-query -W -f='${db:Status-Status}' PKG` prints `installed`, or if `--bin` was given and that executable is on PATH.
    2. **Nothing missing** means stop, with no `sudo` and no apt commands at all.
    3. **Dry run:** every missing package is reported as `would install`, then stop.
    4. **No `apt-get`:** every missing package is reported as `skipped (no apt-get)`.
    5. **Privilege.** If uid is 0 (from `id -u`), apt commands run directly. Otherwise they run through `sudo env DEBIAN_FRONTEND=noninteractive`. If there is no `sudo`, every missing package is reported as `failed (needs root: no sudo)`.
    6. **Update.** Run `apt-get update`. If it fails, every missing package is reported as `failed (apt-get update failed)`.
    7. **Candidates.** Read the `Candidate:` value from `apt-cache policy PKG`. If the output is empty or the value is `(none)`, report `skipped (no install candidate)`.
    8. **Install.** Run one `apt-get install -y PKG...` with every remaining package.
    9. **Re-check.** Each remaining package that `dpkg-query` now reports as installed is `installed`; the others are `failed`.
- Produces (harness): **`fake_apt [--installed P...] [--no-candidate P...] [--uid N] [--sudo ok|refuse|absent] [--install-exit N]`** sets up these stubs:
  - `dpkg-query` reads `$T/dpkg.installed`.
  - `apt-cache policy` prints `Candidate: 1.0`, or `Candidate: (none)` for packages listed in `--no-candidate`.
  - `apt-get` logs `apt-get <args> (DEBIAN_FRONTEND=<value>)`, and its `install` subcommand appends the package names to `dpkg.installed`.
  - `sudo` logs `sudo <args>` and then either runs the command (`ok`) or exits 1 (`refuse`); with `absent`, no `sudo` stub is created.
  - `id -u` prints N (default 1000).

- [ ] **Step 1: Write the failing tests**

```bash
test_batches_missing_through_sudo() {
  fake_apt --installed rsync; role_file r <<<$'sys_pkg tree\nsys_pkg rsync\nsys_pkg sshfs'; run_install --role r
  assert_called '^sudo env DEBIAN_FRONTEND=noninteractive apt-get update$'
  assert_called '^apt-get install -y tree sshfs \(DEBIAN_FRONTEND=noninteractive\)$'
  [ "$(grep -c '^apt-get install' "$T/calls.log")" = 1 ] || fail "install not batched"
  assert_line 'apt tree: installed'; assert_line 'apt rsync: present'; assert_line 'apt sshfs: installed'
}
test_nothing_missing_never_calls_sudo() { fake_apt --installed tree; role_file r <<<'sys_pkg tree'; run_install --role r; assert_not_called '^(sudo|apt-get)'; }
test_off_path_binary_counts_via_dpkg()  { fake_apt --installed openssh-server; role_file r <<<'sys_pkg openssh-server'; run_install --role r; assert_line 'apt openssh-server: present'; }
test_bin_on_path_counts_as_present()     { fake_apt; stub docker; role_file r <<<'sys_pkg docker.io --bin docker'; run_install --role r; assert_line 'apt docker.io: present'; }
test_skips_package_without_candidate()   {
  fake_apt --no-candidate apptainer; role_file r <<<$'sys_pkg apptainer\nsys_pkg tree'; run_install --role r
  assert_line 'apt apptainer: skipped \(no install candidate\)'; assert_called '^apt-get install -y tree \('; assert_line 'apt tree: installed'
}
test_root_runs_without_sudo()            { fake_apt --uid 0 --sudo absent; role_file r <<<'sys_pkg tree'; run_install --role r; assert_not_called '^sudo'; assert_called '^apt-get install -y tree \(DEBIAN_FRONTEND=noninteractive\)$'; }
test_no_sudo_non_root()                  { fake_apt --sudo absent; role_file r <<<'sys_pkg tree'; run_install --role r; assert_line 'apt tree: failed \(needs root: no sudo\)'; }
test_sudo_refused_fails_admin_but_later_roles_run() {
  fake_apt --sudo refuse; role_file adm <<<'sys_pkg direnv'; role_file term <<<'f(){ [ "$1" = install ]; }; adhoc direnv f'
  run_install --role adm --role term --soft-fail
  assert_line 'apt direnv: failed \(apt-get update failed\)'; assert_line 'adhoc direnv: installed'; assert_status 0
}
test_without_apt_get_skips()             { role_file r <<<'sys_pkg tree'; run_install --role r; assert_line 'apt tree: skipped \(no apt-get\)'; assert_status 0; }
test_dry_run_has_no_side_effects()       { fake_apt; role_file r <<<'sys_pkg tree'; run_install --role r --dry-run; assert_line 'apt tree: would install'; assert_not_called '^(sudo|apt-get)'; }
test_failed_install_reports_failed()     { fake_apt --install-exit 100; role_file r <<<'sys_pkg tree'; run_install --role r; assert_line 'apt tree: failed'; assert_status 1; }
```

- [ ] **Step 2: Run the tests and confirm they fail**

Run: `bash setup/tests/run.sh setup/tests/test_sys_pkg.sh`
Expected: all 11 tests fail.

- [ ] **Step 3: Implement `sys_pkg`, `sys_pkg_flush` and `fake_apt`, and add the flush call to `install.sh`**

- [ ] **Step 4: Run the whole suite and confirm it passes**

Run: `bash setup/tests/run.sh`
Expected: `31 passed, 0 failed`.

- [ ] **Step 5: Commit**

```bash
git add setup/lib/sys_pkg.sh setup/install.sh setup/tests/
git commit -m "Add apt-get system package method for the admin role" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

### Task 4: `--init` and `--upgrade`

**Files:**

- Modify: `setup/install.sh`
- Create: `setup/tests/test_modes.sh`

**Interfaces:**

- Consumes: `upstream` and `has` from Task 2.
- Produces:
  - **`--init`:**
    1. Prints `prereq git: missing` if git is missing. Prints `prereq curl or wget: missing` if neither is present. Prints `prereq cc: missing (needed for cargo builds)` as a warning only.
    2. If git, or both of curl and wget, are missing, it exits 1 without installing anything.
    3. Otherwise it runs `upstream uv`, prints the next-steps block below with `<repo>` replaced by `REPO_DIR`, and exits 0 if uv is present or was installed (1 if not).

    Next-steps block:

    ```text
    Next steps:
      1. Set DOTDROP_PROFILE in ~/.bash_profile (see system/.bash_profile_template).
      2. From <repo>, run:
         export DOTDROP_PROFILE=<profile>
         export PATH="$HOME/.cargo/bin:$HOME/.pixi/bin:$HOME/.local/bin:$HOME/bin:$PATH"
         uv run --no-project --with-requirements dotdrop/requirements.txt ./dotdrop.sh install
    ```

  - **`--upgrade`** runs three upgrades, each only when its command exists:

    | Upgrade | Requires | Command |
    | --- | --- | --- |
    | cargo | `cargo-install-update` | `cargo install-update -a` |
    | pixi | `pixi` | `pixi global update` |
    | uv | `uv` | `uv tool upgrade --all` |

    Each prints `upgrade <cargo|pixi|uv>: done`, `upgrade <...>: failed` or `upgrade <...>: skipped (<cmd> not found)`. The exit status is 1 if any upgrade failed.

- [ ] **Step 1: Write the failing tests**

```bash
test_init_requires_git()        { stub_fetchers; run_install --init; assert_status 1; assert_line 'prereq git: missing'; assert_not_called '^curl'; }
test_init_requires_fetcher()    { stub git; run_install --init; assert_status 1; assert_line 'prereq curl or wget: missing'; }
test_init_installs_uv_and_prints_next_steps() {
  stub git; stub_fetchers; serve_url astral.sh/uv <<<'mkdir -p "$HOME/.local/bin"; touch "$HOME/.local/bin/uv"; chmod +x "$HOME/.local/bin/uv"'
  run_install --init
  assert_status 0; assert_line 'prereq cc: missing \(needed for cargo builds\)'; assert_line 'upstream uv: installed'
  assert_line ' +uv run --no-project --with-requirements dotdrop/requirements\.txt \./dotdrop\.sh install'
}
test_init_with_uv_present()     { stub git; stub_fetchers; stub cc; stub uv; run_install --init; assert_line 'upstream uv: present'; assert_not_called '^curl'; }
test_upgrade_runs_available()   {
  stub cargo; stub cargo-install-update; stub uv; run_install --upgrade
  assert_called '^cargo install-update -a$'; assert_called '^uv tool upgrade --all$'; assert_line 'upgrade pixi: skipped \(pixi not found\)'; assert_status 0
}
```

- [ ] **Step 2: Run the tests and confirm they fail**

Run: `bash setup/tests/run.sh setup/tests/test_modes.sh`
Expected: all 5 tests fail.

- [ ] **Step 3: Implement both modes in `setup/install.sh`**

- [ ] **Step 4: Run the whole suite and confirm it passes**

Run: `bash setup/tests/run.sh`
Expected: `36 passed, 0 failed`.

- [ ] **Step 5: Commit**

```bash
git add setup/install.sh setup/tests/test_modes.sh
git commit -m "Add --init bootstrap and --upgrade modes" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

### Task 5: Role files and ad hoc installers

**Files:**

- Create: `setup/roles/terminal.sh`, `setup/roles/compute.sh`, `setup/roles/admin.sh`, with contents exactly as in the three role blocks of spec §Method functions and role files. In `admin.sh`, the only `--bin` flags are `snapd --bin snap`, `docker.io --bin docker` and `ansible --bin ansible`; no package has `--bin -`.
- Create: `setup/lib/adhoc.sh`, `setup/tests/test_roles.sh`

**Interfaces:**

- Consumes: every method from Tasks 1 to 3.
- Produces (`setup/lib/adhoc.sh`). Each function takes `check` or `install`:
  - **`install_z`:**
    - *check:* `has z.sh`.
    - *install:* fetches `https://raw.githubusercontent.com/rupa/z/master/z.sh` to `$HOME/bin/z.sh` and runs `chmod +x` on it.
  - **`install_tpm`:**
    - *check:* the directory `$HOME/.tmux/plugins/tpm` exists.
    - *install:* `git clone --depth 1 https://github.com/tmux-plugins/tpm "$HOME/.tmux/plugins/tpm"`.
  - **`install_direnv_release`:**
    - *check:* `has direnv`.
    - *install:*
      1. Maps `uname -m` to an architecture: `x86_64` becomes `amd64` and `aarch64` becomes `arm64`. Anything else makes it print `unsupported architecture <m>` and return 1.
      2. Fetches `https://github.com/direnv/direnv/releases/latest/download/direnv.linux-<arch>` to `$HOME/.local/bin/direnv` and runs `chmod +x` on it.
      3. If the release publishes a checksum asset, it verifies the download with `sha256sum`. Check the release page; if there is no checksum asset, note that in a comment.
  - **Failure reasons.** When an ad hoc install fails, the `adhoc` status line is `failed`. The function's own stderr, for example `unsupported architecture riscv64`, is printed just before that line.
  - **Checksum test.** If checksum verification is added, extend `test_direnv_arch_mapping` so that it also serves the checksum asset.

- [ ] **Step 1: Write the failing tests**

```bash
count_tool_lines() { grep -cE '^(upstream|cargo|pixi|uv|apt|adhoc) [^:]+: ' <<<"$OUT"; }
test_terminal_dry_run_plan() {
  DOTFILES_ROLES_DIR="$REPO/setup/roles" run_install --role terminal --dry-run
  [ "$(count_tool_lines)" = 18 ] || fail "expected 18 tools"
  assert_line 'cargo fd-find: would install'; assert_line 'uv pre-commit: would install'
  assert_line 'pixi jq: would install'; assert_line 'adhoc tpm: skipped \(tmux not found\)'
}
test_compute_dry_run_plan() { DOTFILES_ROLES_DIR="$REPO/setup/roles" run_install --role compute --dry-run; assert_line 'pixi mrtrix3: would install'; assert_line 'pixi ants: would install'; }
test_admin_dry_run_plan() {
  fake_apt; DOTFILES_ROLES_DIR="$REPO/setup/roles" run_install --role admin --dry-run
  [ "$(grep -c '^apt [^:]*: would install$' <<<"$OUT")" = 26 ] || fail "expected 26 apt packages"
  assert_line 'apt netcat-openbsd: would install'; assert_line 'apt openssh-sftp-server: would install'; assert_line 'uv ansible: would install'
}
test_install_z() { stub_fetchers; serve_url rupa/z <<<'echo z'; role_file r <<<'adhoc z.sh install_z'; run_install --role r; assert_file "$HOME/bin/z.sh"; [ -x "$HOME/bin/z.sh" ] || fail "not executable"; run_install --role r; assert_line 'adhoc z.sh: present'; }
test_install_tpm_needs_tmux() { stub git --creates "$HOME/.tmux/plugins/tpm/tpm"; role_file r <<<'adhoc tpm install_tpm --if tmux'; run_install --role r; assert_line 'adhoc tpm: skipped \(tmux not found\)'; stub tmux; run_install --role r; assert_called '^git clone --depth 1 https://github\.com/tmux-plugins/tpm '; assert_line 'adhoc tpm: installed'; }
test_direnv_arch_mapping() { stub_fetchers; serve_url direnv.linux-arm64 <<<'bin'; stub uname --out aarch64; role_file r <<<'adhoc direnv install_direnv_release'; run_install --role r; assert_called 'direnv\.linux-arm64$'; assert_file "$HOME/.local/bin/direnv"; }
test_direnv_unsupported_arch() { stub_fetchers; stub uname --out riscv64; role_file r <<<'adhoc direnv install_direnv_release'; run_install --role r; assert_line '.*unsupported architecture riscv64'; assert_line 'adhoc direnv: failed'; }
test_scripts_parse() { for f in "$REPO"/setup/install.sh "$REPO"/setup/lib/*.sh "$REPO"/setup/roles/*.sh; do bash -n "$f" || fail "$f"; done; }
```

- [ ] **Step 2: Run the tests and confirm they fail**

Run: `bash setup/tests/run.sh setup/tests/test_roles.sh`
Expected: all 8 tests fail.

- [ ] **Step 3: Write the three role files and `setup/lib/adhoc.sh`**

- [ ] **Step 4: Run the whole suite and confirm it passes**

Run: `bash setup/tests/run.sh`
Expected: `44 passed, 0 failed`.

- [ ] **Step 5: Dry-run every role on this host**

Run: `setup/install.sh --role admin --role terminal --role compute --dry-run`
Expected: exit 0, no password prompt, and on this host:

- `uv nbdime: present`;
- `upstream uv: present`;
- `cargo atuin: present` (from `~/.atuin/bin`, if that directory is on your PATH).

- [ ] **Step 6: Commit**

```bash
git add setup/roles/ setup/lib/adhoc.sh setup/tests/test_roles.sh
git commit -m "Add terminal, compute and admin role files and ad hoc installers" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

### Task 6: dotdrop profiles, actions and conditional dotfiles

**Files:**

- Replace: `setup/setup_actions.yaml` (full content below)
- Modify: `config.yaml`, the dotfile `actions` entries at lines 12-13, 29-31, 41-46, 51-52 and 57-59, and the `profiles:` block at lines 72-94.
- Modify: `dotfiles/tmux.conf` and `dotfiles/direnvrc`, wrapping each whole file.
- Delete: `setup/apt_pkglist`, `setup/cargo_pkglist`, `setup/pip_pkglist`
- Create: `setup/tests/render.sh`, `setup/tests/test_render.sh`

**Interfaces:**

- Consumes: `DOTFILES_SKIP_ROLES` from Task 1.
- Produces: **`setup/tests/render.sh PROFILE`**:
  - Runs from the repo root, with `DOTFILES_SKIP_ROLES=1`: `PYTHONPATH=dotdrop uv run --no-project --with-requirements dotdrop/requirements.txt bash -c 'py=$(command -v python3); PATH="${RENDER_PATH:-$PATH}" "$py" -m dotdrop.dotdrop install -t -f -p "$1" -c config.yaml </dev/null' _ PROFILE`.
  - Prints only the temporary directory that dotdrop installed into; parse it from dotdrop's output and confirm the exact wording. A rendered file is found at `<tmpdir>$HOME/<dst>`.
  - Because the real `config.yaml` is used, `_dotdrop_cfgpath` resolves into the repo.

`setup/setup_actions.yaml` (exact):

```yaml
actions:
  pre:
    role-install: '"{{@@ dirname(_dotdrop_cfgpath) @@}}/setup/install.sh" --role {0} --soft-fail'
  post:
    nbdime-vcs-setup: 'if command -v nbdime >/dev/null 2>&1; then nbdime config-git --enable --global || true; fi'
    vim-plug-setup: 'if command -v vim >/dev/null 2>&1; then vim +PlugInstall +qall || true; fi'
    tmux-tpm-setup: |
      if command -v tmux >/dev/null 2>&1 && [ -x "$HOME/.tmux/plugins/tpm/bin/install_plugins" ]; then
        TMUX_PLUGIN_MANAGER_PATH="$HOME/.tmux/plugins/tpm" "$HOME/.tmux/plugins/tpm/bin/install_plugins" >/dev/null 2>&1 || true
        tmux source "$HOME/.tmux.conf" >/dev/null 2>&1 || true
      fi
```

`config.yaml` `profiles:` block (exact; the `terminal` dotfiles list is the current `debian` list, unchanged):

```yaml
profiles:
  # Roles. admin and compute have no dotfiles, so they only run through a
  # host profile that also includes terminal.
  terminal:
    actions:
    - role-install terminal
    dotfiles:
    - f_vimrc
    - f_bash_aliases
    - f_pylintrc
    - f_condarc
    - f_cookiecutterrc
    - f_gitconfig
    - d_git
    - f_solarized.vim
    - f_bashrc
    - f_direnvrc
    - f_tmux.conf
    - f_bash_profile_public
    - f_config_flake8
    - f_pycodestyle
  compute:
    actions:
    - role-install compute
  admin:
    actions:
    - role-install admin
  # Hosts. Keep admin first so system packages win over terminal's fallbacks.
  workstation:
    include: [admin, terminal, compute]
  laptop:
    include: [admin, terminal]
  cluster:
    include: [terminal, compute]
```

Changes to the dotfile entries:

| Entry | `actions` after the change |
| --- | --- |
| `f_vimrc` | `[vim-plug-setup]` |
| `f_gitconfig` | `[nbdime-vcs-setup]` |
| `f_bashrc` | none (delete the key) |
| `f_direnvrc` | none (delete the key) |
| `f_tmux.conf` | `[tmux-tpm-setup]` |

In addition, add `ignoreempty: true` to both `f_tmux.conf` and `f_direnvrc`; both already have `link: nolink`.

In `tmux.conf`, insert `{%@@ if exists_in_path('tmux') @@%}` before line 1 and `{%@@ endif @@%}` after the last line. Do the same in `direnvrc` with `direnv`.

- [ ] **Step 1: Write the failing tests in `setup/tests/test_render.sh`**

```bash
# Render tests exercise the real toolchain: each test first restores HOME and PATH (tests run in subshells).
real_env() { HOME=$REAL_HOME; PATH=$REAL_PATH; }
render()   { TMPROOT=$(cd "$REPO" && bash setup/tests/render.sh "$1") || fail "render $1"; R="$TMPROOT$HOME"; }
dd()       { (cd "$REPO" && DOTFILES_SKIP_ROLES=1 PYTHONPATH=dotdrop uv run --no-project --with-requirements dotdrop/requirements.txt python3 -m dotdrop.dotdrop "$@" -c config.yaml); }
test_terminal_renders_core_dotfiles() { real_env; render terminal; for f in .bashrc .bash_aliases .bash_profile_public .gitconfig .vimrc; do assert_file "$R/$f"; done; }
test_tmux_conf_follows_tmux() {
  real_env; RENDER_PATH="$T/sysbin" render terminal; assert_no_file "$R/.tmux.conf"; assert_no_file "$R/.direnvrc"
  stub tmux; stub direnv; RENDER_PATH="$T/stubs:$T/sysbin" render terminal; assert_file "$R/.tmux.conf"; assert_file "$R/.direnvrc"
}
test_host_profiles_match_terminal_dotfiles() {
  real_env; want=$(dd files -b -G -p terminal | sort)
  for p in workstation laptop cluster; do [ "$(dd files -b -G -p "$p" | sort)" = "$want" ] || fail "$p"; done
}
test_admin_listed_before_terminal() { grep -q 'include: \[admin, terminal, compute\]' "$REPO/config.yaml" && grep -q 'include: \[admin, terminal\]' "$REPO/config.yaml" || fail order; }
test_old_installer_actions_gone() { ! grep -qE 'debian-setup|pip-setup|rust-install|cargo-setup|z-install|tmux-install' "$REPO/config.yaml" "$REPO/setup/setup_actions.yaml" || fail "stale action"; }
```

- [ ] **Step 2: Run the tests and confirm they fail**

Run: `bash setup/tests/run.sh setup/tests/test_render.sh`
Expected: failures, because `render.sh` and the profiles do not exist yet.

- [ ] **Step 3: Apply the edits listed under Files above, and write `render.sh`**

- [ ] **Step 4: Run the whole suite and confirm it passes**

Run: `bash setup/tests/run.sh`
Expected: `49 passed, 0 failed`.

- [ ] **Step 5: Commit**

```bash
git add config.yaml setup/setup_actions.yaml dotfiles/tmux.conf dotfiles/direnvrc setup/tests/render.sh setup/tests/test_render.sh
git rm setup/apt_pkglist setup/cargo_pkglist setup/pip_pkglist
git commit -m "Switch dotdrop to role profiles with a single role-install action" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

### Task 7: Shell dotfiles, `dotdrop` alias and wrapper refresh

**Files:**

- Modify: `dotfiles/bash_aliases`:
  - lines 13-17 (pandoc alias guard);
  - lines 37-39 (the commented-out alias and its TODO).
- Modify: `dotfiles/bash_profile_public`:
  - line 12 (delete the `DOTDROP_PROFILE` default);
  - after line 17 (add a pixi block).
- Modify: `system/.bash_profile_template`, lines 16-17.
- Modify: `dotdrop.sh`, refreshed by running `./dotdrop/bootstrap.sh` from the repo root.
- Modify: `setup/tests/test_render.sh`, adding tests.

**Interfaces:**

- Consumes: `render.sh` from Task 6.
- Produces (`dotfiles/bash_aliases`). Replace lines 37-39 with this exact text:

```text
# dotdrop, run from this repo's submodule with the user bin dirs on PATH
{%@@ if exists_in_path('uv') @@%}
alias dotdrop='PATH="$HOME/.cargo/bin:$HOME/.pixi/bin:$HOME/.local/bin:$HOME/bin:$PATH" uv run --no-project --with-requirements "{{@@ dirname(_dotdrop_cfgpath) @@}}/dotdrop/requirements.txt" "{{@@ dirname(_dotdrop_cfgpath) @@}}/dotdrop.sh"'
{%@@ else @@%}
alias dotdrop='"{{@@ dirname(_dotdrop_cfgpath) @@}}/dotdrop.sh"'
{%@@ endif @@%}
```

- Produces (pandoc alias). Change the guard on lines 13-17 from `exists_in_path('pandoc')` to `exists('/usr/bin/pandoc')`. Otherwise, on hosts where pandoc comes from pixi, the alias would point at a `/usr/bin/pandoc` that does not exist. The alias's original purpose, preferring the system pandoc over anaconda's, is kept wherever a system pandoc exists.
- Produces (`dotfiles/bash_profile_public`). After the cargo block, insert this block with the same indentation:

```text
{%@@ if exists('$HOME/.pixi/bin') @@%}
export PATH="$HOME/.pixi/bin:$PATH"
{%@@ endif @@%}
```

- Produces (`system/.bash_profile_template`). Replace lines 16-17 with:

```text
# Environment variable for this machine's dotdrop profile: terminal, cluster (terminal + compute),
# laptop (admin + terminal) or workstation (admin + terminal + compute).
# export DOTDROP_PROFILE=cluster
```

- [ ] **Step 1: Add the failing tests to `setup/tests/test_render.sh`**

```bash
test_rendered_bash_files_parse() { real_env; render terminal; for f in .bashrc .bash_aliases .bash_profile_public; do bash -n "$R/$f" || fail "$f"; done; }
test_dotdrop_alias_points_into_repo() {
  real_env; render terminal; repo=$(cd "$REPO" && pwd -P)
  grep -qxF "alias dotdrop='PATH=\"\$HOME/.cargo/bin:\$HOME/.pixi/bin:\$HOME/.local/bin:\$HOME/bin:\$PATH\" uv run --no-project --with-requirements \"$repo/dotdrop/requirements.txt\" \"$repo/dotdrop.sh\"'" "$R/.bash_aliases" || fail "alias"
}
test_no_dotdrop_profile_default() { real_env; render terminal; ! grep -q DOTDROP_PROFILE "$R/.bash_profile_public" || fail "default still set"; }
test_alias_runs_wrapper() {
  real_env; render terminal
  v=$(DOTDROP_AUTOUPDATE=no bash -c "shopt -s expand_aliases; . '$R/.bash_aliases'; dotdrop --version" 2>/dev/null | tail -1)
  [[ $v =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "got: $v"
}
test_wrapper_matches_upstream() { diff -q "$REPO/dotdrop.sh" "$REPO/dotdrop/dotdrop.sh" >/dev/null || fail "dotdrop.sh differs from upstream"; }
```

- [ ] **Step 2: Run the tests and confirm they fail**

Run: `bash setup/tests/run.sh setup/tests/test_render.sh`
Expected: these 5 new tests fail; the Task 6 tests still pass.

- [ ] **Step 3: Apply the edits above, then run `./dotdrop/bootstrap.sh` from the repo root**

Running `bootstrap.sh` only copies the wrapper, because `config.yaml` exists.

- [ ] **Step 4: Run the whole suite and confirm it passes**

Run: `bash setup/tests/run.sh`
Expected: `54 passed, 0 failed`.

- [ ] **Step 5: Commit**

```bash
git add dotfiles/bash_aliases dotfiles/bash_profile_public system/.bash_profile_template dotdrop.sh setup/tests/test_render.sh
git commit -m "Add dotdrop alias, drop profile default, refresh upstream wrapper" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

### Task 8: Apptainer sandbox

**Files:**

- Create: `setup/sandbox.sh`
- Create: `setup/sandbox/debian.def`, `setup/sandbox/ubuntu.def`, `setup/sandbox/rocky.def`, `setup/sandbox/centos7.def`
- Create: `setup/tests/test_sandbox.sh`, which runs only with `SANDBOX_TESTS=1`.

**Interfaces:**

- Produces: `setup/sandbox.sh DISTRO [--bare] [--root] [--home DIR] [-- COMMAND...]`, as in spec §Sandbox.
  - **Images:**

    | DISTRO | Image (`From:` line and `--bare` image) |
    | --- | --- |
    | `debian` | `debian:stable` |
    | `ubuntu` | `ubuntu:latest` |
    | `rocky` | `rockylinux/rockylinux:9` |
    | `centos7` | `centos:7` |

  - **Definition files.** Each `.def` file uses `Bootstrap: docker`, and its `%post` installs git, curl and a C compiler with libc headers:
    - on Debian and Ubuntu, with `apt-get install -y git curl ca-certificates gcc libc6-dev`;
    - on Rocky and CentOS, with `dnf`/`yum install -y git gcc`, making sure `curl` exists (Rocky 9 ships `curl-minimal`).
  - **Image cache.**
    - Built images are stored at `${XDG_CACHE_HOME:-$HOME/.cache}/dotfiles-sandbox/<distro>.sif`, built with `apptainer build --fakeroot` whenever the `.def` file is newer than the image.
    - `--bare` images are stored at `<distro>-bare.sif`, created with `apptainer pull ... docker://<image>`.
  - **Normal run.** `apptainer exec --containall --home "$HOME_DIR:/home/$USER" --bind "$REPO:/src:ro" "$SIF" bash -lc 'rm -rf ~/dotfiles && cp -a /src ~/dotfiles && cd ~/dotfiles && exec "$@"' _ COMMAND...`. The default COMMAND is `bash -l`.
  - **`--root`.** Builds a fresh `apptainer build --fakeroot --sandbox "$TMP/rootfs" "$SIF"` and runs it with `--fakeroot --writable --containall`, using home destination `/root`.
  - **`--home`.** With no `--home`, `HOME_DIR` is a `mktemp -d` that is deleted on exit, together with any `--root` rootfs.
  - **apt under `--fakeroot`.** If `test_sandbox_root_apt_works` fails because apt cannot drop privileges to its `_apt` user, the `--root` mode must write `APT::Sandbox::User "root";` to `etc/apt/apt.conf.d/99dotfiles-sandbox` inside the throwaway rootfs (debian and ubuntu only), and nowhere else.

- [ ] **Step 1: Write the failing smoke tests (these need the network)**

```bash
# Sandbox tests use the real toolchain: restore HOME and PATH first (tests run in subshells).
sb() { HOME=$REAL_HOME PATH=$REAL_PATH "$REPO/setup/sandbox.sh" "$@"; }
test_sandbox_isolates_and_copies() {
  OUT=$(sb debian -- bash -c 'echo "home=$HOME"; test -f ~/dotfiles/setup/install.sh && echo repo-ok; touch /src/x 2>/dev/null || echo src-ro; echo "conda=${CONDA_PREFIX-unset}"; command -v git cc curl >/dev/null && echo prereqs-ok')
  assert_line "home=/home/$(PATH=$REAL_PATH id -un)"; assert_line repo-ok; assert_line src-ro; assert_line conda=unset; assert_line prereqs-ok
}
test_sandbox_bare_lacks_git()   { OUT=$(sb debian --bare -- bash -c 'command -v git || echo no-git'); assert_line no-git; }
test_sandbox_root()             { OUT=$(sb debian --root -- id -u); assert_line 0; }
test_sandbox_root_apt_works()   { OUT=$(sb debian --root -- bash -c 'apt-get update >/dev/null && echo apt-ok'); assert_line apt-ok; }
test_sandbox_home_persists()    { d="$T/sbhome"; mkdir -p "$d"; sb debian --home "$d" -- bash -c 'touch ~/marker'; assert_file "$d/marker"; OUT=$(sb debian --home "$d" -- bash -c 'test -f ~/marker && echo persisted'); assert_line persisted; }
```

- [ ] **Step 2: Run the tests and confirm they fail**

Run: `SANDBOX_TESTS=1 bash setup/tests/run.sh setup/tests/test_sandbox.sh`
Expected: all 5 tests fail, because `sandbox.sh` does not exist yet. If image pulls fail with certificate errors once the script exists, stop and ask the user to run this command (see Global Constraints).

- [ ] **Step 3: Implement `setup/sandbox.sh` and the four definition files**

- [ ] **Step 4: Run the sandbox tests and the whole suite**

Run: `SANDBOX_TESTS=1 bash setup/tests/run.sh setup/tests/test_sandbox.sh && bash setup/tests/run.sh`
Expected: `5 passed, 0 failed`, then `54 passed, 0 failed`.

- [ ] **Step 5: Commit**

```bash
git add setup/sandbox.sh setup/sandbox/ setup/tests/test_sandbox.sh
git commit -m "Add apptainer sandbox for install tests" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

### Task 9: README and AGENTS.md

**Files:**

- Modify: `README.md`, replacing the `## Installation` section (lines 6-38).
- Modify: `AGENTS.md`

**Interfaces:** none; documentation only. Write in the repo's existing register and avoid em dashes.

- [ ] **Step 1: Rewrite `README.md` §Installation as specified in spec §README**

It must contain:

- **Requirements:** bash, git, curl or wget, a C compiler and linker; root (Debian or Ubuntu) only for `admin`.
- **The six steps, in order:**
  1. `git clone --recurse-submodules https://github.com/TylerSpears/config_files.git ~/dotfiles && cd ~/dotfiles`
  2. `./dotdrop/bootstrap.sh`
  3. `./setup/install.sh --init`
  4. Copy the template and set `DOTDROP_PROFILE`.
  5. The three first-run commands from Task 4's next-steps block.
  6. Open a new shell, after which `dotdrop install` works.
- **A note** that `bootstrap.sh` refreshes the upstream wrapper and may leave `dotdrop.sh` modified, just as the autoupdate does for the `dotdrop` submodule.
- **A roles and profiles table** listing `terminal`, `compute`, `admin`, `cluster`, `laptop` and `workstation`, with each profile's members.
- **Redeploy without installers:** `DOTFILES_SKIP_ROLES=1 dotdrop install`.
- **Migrating an existing host:** set `DOTDROP_PROFILE` in `~/.bash_profile` to one of the new profiles, since `debian` no longer exists. Tools that are already installed are left alone.
- **Upgrades:** `setup/install.sh --upgrade`.

- [ ] **Step 2: Update `AGENTS.md` as listed in spec §README (the AGENTS.md list)**

Make these changes:

- **Target environment:** `admin` is apt-only, and every other role is distro-agnostic.
- **Status:** delete the known-issue bullets for:
  - the README's root claim;
  - `debian-setup`;
  - `pip-setup`;
  - the `DOTDROP_PROFILE` quotes.
- **Layout table:** add `setup/install.sh`, `setup/lib/`, `setup/roles/`, `setup/tests/` and `setup/sandbox.sh`. Remove the `setup/*_pkglist` row. Describe `setup/setup_actions.yaml` as "role-install pre-action and post-install config actions".
- **Common commands:**
  - Replace the `uv run ... ./dotdrop.sh` advice with the `dotdrop` alias.
  - Add `bash setup/tests/run.sh` and `setup/install.sh --role R --dry-run`.
  - Add the rule that real installs run only via `setup/sandbox.sh`.
- **Actions table:** profile actions are now `role-install <role>`, and `DOTFILES_SKIP_ROLES=1` disables them.
- **Lint workflow:** replace the scratch-config recipe with `setup/tests/render.sh PROFILE`.
- **"There are no tests":** replace this sentence with the test commands.

- [ ] **Step 3: Check that the documentation is consistent with the code**

Run: `grep -nE 'debian-setup|pip-setup|DOTDROP_PROFILE=debian|pip3 install|root privileges' README.md AGENTS.md`
Expected: no output.

- [ ] **Step 4: Commit**

```bash
git add README.md AGENTS.md
git commit -m "Document role-based install, sandbox and tests" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

### Task 10: End-to-end verification in the sandbox

**Files:** none, unless a check fails. A fix goes in the task that owns the failing code, together with a new hermetic test that reproduces the failure.

The checks below build cargo crates and download real tools, so expect several minutes per distro. `FIRST_RUN` stands for the README's first-run sequence:

```bash
FIRST_RUN='./setup/install.sh --init && export PATH="$HOME/.cargo/bin:$HOME/.pixi/bin:$HOME/.local/bin:$HOME/bin:$PATH" && uv run --no-project --with-requirements dotdrop/requirements.txt ./dotdrop.sh install -f'
```

- [ ] **Step 1: Check that `--init` reports missing prerequisites**

Run: `setup/sandbox.sh debian --bare -- ./setup/install.sh --init`
Expected: exit 1, and the output includes `prereq git: missing`.

- [ ] **Step 2: Run a fresh non-root host on each distro**

For each `d` in `debian ubuntu rocky`, with `H=$(mktemp -d)`:

Run: `setup/sandbox.sh $d --home $H -- bash -lc "export DOTDROP_PROFILE=cluster; $FIRST_RUN"`

Expected:

- The output includes `== terminal: installed=` with `failed=0`, and `== compute: installed=` with `failed=0`.
- The output includes `adhoc tpm: skipped (tmux not found)`.
- `$H/.bash_aliases` exists and contains `alias dotdrop=`.
- `$H/.tmux.conf` does not exist.
- `$H/.direnvrc` exists.

- [ ] **Step 3: Check the uv tool interpreters (Review Focus 1)**

Run: `grep -l 'builds-v0' $H/.local/share/uv/tools/*/pyvenv.cfg`, using the debian `H` from Step 2.
Expected: no output.

- [ ] **Step 4: Check that a second run installs nothing**

Run: `setup/sandbox.sh debian --home $H -- ./setup/install.sh --role terminal --role compute`, using the same debian `H`.
Expected: `installed=0` and `failed=0` for both roles.

- [ ] **Step 5: Run the admin role as root**

For each `d` in `debian ubuntu`:

Run: `setup/sandbox.sh $d --root -- bash -lc "export DOTDROP_PROFILE=workstation; $FIRST_RUN"`

Expected:

- `== admin:` with `failed=0`. `skipped (no install candidate)` is acceptable only for `apptainer`; anything else that is skipped must be reported to the user.
- `apt direnv: installed` and `apt jq: installed`.
- In the terminal role, `adhoc direnv: present` and `pixi jq: present`.

- [ ] **Step 6: CentOS 7, only if the user confirms a cluster still runs it**

Run Step 2 with `d=centos7`. Report any glibc failures to the user; do not try to fix them.

- [ ] **Step 7: Report**

Summarise each step's result to the user, with the summary lines as evidence. There is nothing to commit unless fixes were made, and those were committed within their own tasks.
