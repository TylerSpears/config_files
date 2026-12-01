#!/usr/bin/env bash
# Idempotent, role-based installer for this dotfiles repo.
#
#   install.sh --init                          check prerequisites and install uv (fresh host)
#   install.sh --role ROLE [--role ROLE]...    install whatever the roles list and the host lacks
#   install.sh --upgrade                       upgrade cargo, pixi and uv tools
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

case $MODE in
  roles) run_roles; rc=$? ;;
  *) usage_error "--$MODE is not implemented yet" ;;
esac

[ "$SOFT_FAIL" = 1 ] && exit 0
exit "$rc"
