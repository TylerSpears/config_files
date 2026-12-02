#!/usr/bin/env bash
# Idempotent, role-based installer for this dotfiles repo.
#
#   install.sh --init                          check prerequisites and install uv (fresh host)
#   install.sh --role ROLE [--role ROLE]...    install whatever the roles list and the host lacks
#   install.sh --upgrade                       upgrade the Rust toolchain, cargo, pixi and uv tools, and atuin
#   options: --dry-run (print the plan only), --soft-fail (exit 0 even if a tool failed)
#
# A tool already on PATH is never reinstalled or replaced. Role files live in
# setup/roles/ (override with DOTFILES_ROLES_DIR). DOTFILES_SKIP_ROLES=1 makes
# --role a no-op, for redeploying dotfiles without running installers.
# Globals such as REPO_DIR, DRY_RUN and CURRENT_ROLE are read by the sourced lib and role files.
# shellcheck disable=SC2034
set -u -o pipefail

SETUP_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO_DIR=$(dirname "$SETUP_DIR")
: "${DOTFILES_ROLES_DIR:=$SETUP_DIR/roles}"

usage() {
  echo "usage: install.sh (--init | --upgrade | --role ROLE [--role ROLE]...) [--dry-run] [--soft-fail]"
}

usage_error() {
  printf 'install.sh: %s\n' "$1" >&2
  usage >&2
  exit 2
}

# ---- arguments ---------------------------------------------------------------
MODE=
ROLES=()
DRY_RUN=0
SOFT_FAIL=0
while [ $# -gt 0 ]; do
  case $1 in
    --init | --upgrade)
      [ -z "$MODE" ] || [ "$MODE" = "${1#--}" ] || usage_error "--init and --upgrade cannot be combined"
      MODE=${1#--}
      ;;
    --role)
      [ $# -ge 2 ] || usage_error "--role needs a value"
      ROLES+=("$2")
      shift
      ;;
    --role=*) ROLES+=("${1#--role=}") ;;
    --dry-run) DRY_RUN=1 ;;
    --soft-fail) SOFT_FAIL=1 ;;
    -h | --help) usage; exit 0 ;;
    *) usage_error "unknown argument: $1" ;;
  esac
  shift
done

if [ -n "$MODE" ] && [ ${#ROLES[@]} -gt 0 ]; then
  usage_error "--$MODE cannot be combined with --role"
fi
if [ -z "$MODE" ]; then
  [ ${#ROLES[@]} -gt 0 ] || usage_error "nothing to do"
  MODE=roles
fi
if [ "$MODE" = roles ]; then
  for role in "${ROLES[@]}"; do
    case $role in
      *[!A-Za-z0-9_-]* | '') usage_error "unknown role: $role" ;;
    esac
    [ -f "$DOTFILES_ROLES_DIR/$role.sh" ] || usage_error "unknown role: $role"
  done
  if [ "${DOTFILES_SKIP_ROLES:-0}" = 1 ]; then
    echo "== roles skipped (DOTFILES_SKIP_ROLES=1)"
    exit 0
  fi
fi

# ---- environment -------------------------------------------------------------
# Drop an activated conda env or venv (including dotdrop's `uv run` venv) so its
# binaries neither count as installed nor leak into uv/pixi installs.
path_remove() {
  local dir=$1 entry new='' parts
  IFS=: read -ra parts <<<"$PATH"
  for entry in ${parts[@]+"${parts[@]}"}; do
    [ "$entry" = "$dir" ] || new=${new:+$new:}$entry
  done
  PATH=$new
}
[ -n "${CONDA_PREFIX:-}" ] && path_remove "$CONDA_PREFIX/bin"
[ -n "${VIRTUAL_ENV:-}" ] && path_remove "$VIRTUAL_ENV/bin"
unset CONDA_PREFIX VIRTUAL_ENV
# User bin dirs first, so presence checks see earlier user-space installs even
# when the shell startup files do not add them yet.
PATH=$HOME/.cargo/bin:$HOME/.pixi/bin:$HOME/.local/bin:$HOME/bin:$PATH
export PATH
hash -r

for lib in "$SETUP_DIR"/lib/*.sh; do
  # shellcheck source=/dev/null
  . "$lib"
done

# ---- modes -------------------------------------------------------------------
run_roles() {
  local role
  for role in "${ROLES[@]}"; do
    CURRENT_ROLE=$role
    reset_counters
    echo "== role $role"
    # shellcheck source=/dev/null
    . "$DOTFILES_ROLES_DIR/$role.sh"
    sys_pkg_flush
    print_summary "$role"
  done
  if [ ${#FAILED_NAMES[@]} -gt 0 ]; then
    echo "== failed: ${FAILED_NAMES[*]}"
    return 1
  fi
  return 0
}

# --init: make a fresh host ready for its first dotdrop run, and nothing more.
run_init() {
  local ok=1
  has git || { echo "prereq git: missing"; ok=0; }
  has curl || has wget || { echo "prereq curl or wget: missing"; ok=0; }
  # dotdrop refuses to start without these.
  has file || { echo "prereq file: missing (needed by dotdrop)"; ok=0; }
  has diff || { echo "prereq diff: missing (needed by dotdrop)"; ok=0; }
  has cc || echo "prereq cc: missing (needed for cargo builds)"
  has make || echo "prereq make: missing (needed for cargo builds)"
  # Modules that the vendored OpenSSL build loads; RHEL ships them outside perl-interpreter.
  if ! has perl; then
    echo "prereq perl: missing (needed for cargo builds)"
  elif ! perl -MFindBin -MIPC::Cmd -MFile::Compare -MFile::Copy -e1 >/dev/null 2>&1; then
    echo "prereq perl: lacks FindBin, IPC::Cmd, File::Compare or File::Copy (needed for cargo builds)"
  fi
  [ "$ok" = 1 ] || return 1
  upstream uv || return 1
  cat <<EOF

Next steps:
  1. Set DOTDROP_PROFILE in ~/.bash_profile (see system/.bash_profile_template).
  2. From $REPO_DIR, run:
     export DOTDROP_PROFILE=<profile>
     export PATH="\$HOME/.cargo/bin:\$HOME/.pixi/bin:\$HOME/.local/bin:\$HOME/bin:\$PATH"
     uv run --no-project --with-requirements dotdrop/requirements.txt ./dotdrop.sh install
EOF
}

# upgrade_one LABEL REQUIRED_CMD COMMAND...
upgrade_one() {
  local label=$1 req=$2
  shift 2
  if ! has "$req"; then
    echo "upgrade $label: skipped ($req not found)"
  elif [ "$DRY_RUN" = 1 ]; then
    echo "upgrade $label: would run $*"
  elif "$@"; then
    echo "upgrade $label: done"
  else
    echo "upgrade $label: failed"
    return 1
  fi
}

# atuin update works only for installs by atuin's standalone installer, which
# leave this receipt; a package manager's atuin is upgraded by that manager.
upgrade_atuin() {
  if has atuin && [ ! -f "${XDG_CONFIG_HOME:-$HOME/.config}/atuin/atuin-receipt.json" ]; then
    echo "upgrade atuin: skipped (not installed by its installer)"
    return 0
  fi
  upgrade_one atuin atuin atuin update
}

run_upgrade() {
  local rc=0
  # The toolchain first, so the cargo tools rebuild with it.
  upgrade_one rustup rustup rustup update || rc=1
  upgrade_one cargo cargo-install-update cargo install-update -a || rc=1
  upgrade_one pixi pixi pixi global update || rc=1
  upgrade_one uv uv uv tool upgrade --all || rc=1
  upgrade_atuin || rc=1
  return "$rc"
}

case $MODE in
  roles) run_roles; rc=$? ;;
  init) run_init; rc=$? ;;
  upgrade) run_upgrade; rc=$? ;;
esac

[ "$SOFT_FAIL" = 1 ] && exit 0
exit "$rc"
