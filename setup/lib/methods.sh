# shellcheck shell=bash
# Method functions for role files, sourced by setup/install.sh.
# Globals from install.sh: DRY_RUN, CURRENT_ROLE, REPO_DIR.

CURRENT_ROLE=
FAILED_NAMES=()

# has CMD: CMD is on PATH.
has() { command -v "$1" >/dev/null 2>&1; }

reset_counters() {
  N_INSTALLED=0 N_PRESENT=0 N_SKIPPED=0 N_FAILED=0 N_WOULD=0
}
reset_counters

# report METHOD NAME STATUS: print one status line and count it for the role summary.
report() {
  printf '%s %s: %s\n' "$1" "$2" "$3"
  case $3 in
    installed) N_INSTALLED=$((N_INSTALLED + 1)) ;;
    present) N_PRESENT=$((N_PRESENT + 1)) ;;
    'would install') N_WOULD=$((N_WOULD + 1)) ;;
    skipped*) N_SKIPPED=$((N_SKIPPED + 1)) ;;
    failed*)
      N_FAILED=$((N_FAILED + 1))
      FAILED_NAMES+=("$2")
      ;;
  esac
}

print_summary() {
  if [ "$DRY_RUN" = 1 ]; then
    echo "== $1 (dry run): would_install=$N_WOULD present=$N_PRESENT skipped=$N_SKIPPED"
  else
    echo "== $1: installed=$N_INSTALLED present=$N_PRESENT skipped=$N_SKIPPED failed=$N_FAILED"
  fi
}

# parse_tool_args NAME [--bin B] [--if T] [--channel C]... [EXTRA...]
# Sets TOOL_NAME, TOOL_BIN (default NAME), TOOL_IF, TOOL_CHANNELS[] and TOOL_EXTRA[].
parse_tool_args() {
  TOOL_NAME= TOOL_BIN= TOOL_IF=
  TOOL_CHANNELS=()
  TOOL_EXTRA=()
  while [ $# -gt 0 ]; do
    case $1 in
      --bin | --if | --channel)
        if [ $# -lt 2 ]; then
          echo "install.sh: $1 needs a value (tool ${TOOL_NAME:-?})" >&2
          return 2
        fi
        case $1 in
          --bin) TOOL_BIN=$2 ;;
          --if) TOOL_IF=$2 ;;
          --channel) TOOL_CHANNELS+=("$2") ;;
        esac
        shift 2
        ;;
      *)
        if [ -z "$TOOL_NAME" ]; then TOOL_NAME=$1; else TOOL_EXTRA+=("$1"); fi
        shift
        ;;
    esac
  done
  TOOL_BIN=${TOOL_BIN:-$TOOL_NAME}
}

# adhoc NAME FUNC [--if TOOL]: install with a custom function.
# FUNC check returns 0 when NAME is present; FUNC install installs it.
adhoc() {
  local name=$1 func=$2
  shift 2
  parse_tool_args "$name" "$@" || { report adhoc "$name" "failed (bad arguments)"; return 1; }
  if [ -n "$TOOL_IF" ] && ! has "$TOOL_IF"; then
    report adhoc "$name" "skipped ($TOOL_IF not found)"
    return 0
  fi
  if "$func" check; then
    report adhoc "$name" present
  elif [ "$DRY_RUN" = 1 ]; then
    report adhoc "$name" 'would install'
  elif "$func" install; then
    report adhoc "$name" installed
  else
    report adhoc "$name" failed
    return 1
  fi
}
