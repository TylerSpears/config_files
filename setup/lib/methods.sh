# shellcheck shell=bash
# Method functions for role files, sourced by setup/install.sh.
# Globals from install.sh: DRY_RUN, CURRENT_ROLE, REPO_DIR.

# shellcheck disable=SC2034  # read by role files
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
  TOOL_NAME='' TOOL_BIN='' TOOL_IF=''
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

# fetch URL DEST: download URL to DEST with curl, else wget.
# Returns 3 when neither exists, 1 when the download fails.
fetch() {
  if has curl; then
    curl -fsSL --proto '=https' --tlsv1.2 -o "$2" "$1" || return 1
  elif has wget; then
    wget -qO "$2" "$1" || return 1
  else
    return 3
  fi
}

# upstream_info NAME: set UP_URL, UP_CMD (the command it provides) and UP_BIN (where it lands).
upstream_info() {
  case $1 in
    rustup) UP_URL=https://sh.rustup.rs UP_CMD=cargo UP_BIN=$HOME/.cargo/bin/cargo ;;
    pixi) UP_URL=https://pixi.sh/install.sh UP_CMD=pixi UP_BIN=$HOME/.pixi/bin/pixi ;;
    uv) UP_URL=https://astral.sh/uv/install.sh UP_CMD=uv UP_BIN=$HOME/.local/bin/uv ;;
    atuin) UP_URL=https://github.com/atuinsh/atuin/releases/latest/download/atuin-installer.sh UP_CMD=atuin UP_BIN=$HOME/.local/bin/atuin ;;
    *) return 1 ;;
  esac
}

# upstream NAME: install rustup, pixi, uv or atuin with the official installer script,
# leaving shell startup files untouched.
upstream() {
  local name=$1 tmp rc
  upstream_info "$name" || { report upstream "$name" "failed (unknown installer)"; return 1; }
  if has "$UP_CMD"; then
    report upstream "$name" present
    return 0
  fi
  if [ "$DRY_RUN" = 1 ]; then
    report upstream "$name" 'would install'
    return 0
  fi
  tmp=$(mktemp) || { report upstream "$name" "failed (mktemp failed)"; return 1; }
  fetch "$UP_URL" "$tmp"
  rc=$?
  if [ "$rc" != 0 ]; then
    rm -f "$tmp"
    if [ "$rc" = 3 ]; then
      report upstream "$name" "failed (no curl or wget)"
    else
      report upstream "$name" "failed (download failed)"
    fi
    return 1
  fi
  case $name in
    rustup) sh "$tmp" -y --no-modify-path ;;
    pixi) PIXI_NO_PATH_UPDATE=1 sh "$tmp" ;;
    uv) UV_NO_MODIFY_PATH=1 sh "$tmp" ;;
    # Prebuilt; picks the static musl build when glibc is too old. Also installs atuin-update.
    atuin) ATUIN_NO_MODIFY_PATH=1 ATUIN_INSTALL_DIR=$HOME/.local/bin sh "$tmp" ;;
  esac
  rc=$?
  rm -f "$tmp"
  hash -r
  if [ "$rc" != 0 ]; then
    report upstream "$name" "failed (installer failed)"
    return 1
  fi
  if has "$UP_CMD" || [ -x "$UP_BIN" ]; then
    report upstream "$name" installed
  else
    report upstream "$name" "failed ($UP_CMD not found after install)"
    return 1
  fi
}

# ensure_toolchain NAME: make the command from `upstream NAME` available.
# Silent when it is already present, and in dry-run mode. A failed bootstrap is
# remembered, so later tools fail without a second download attempt.
TOOLCHAINS_FAILED=" "
ensure_toolchain() {
  upstream_info "$1" || return 1
  has "$UP_CMD" && return 0
  [ "$DRY_RUN" = 1 ] && return 0
  case $TOOLCHAINS_FAILED in *" $1 "*) return 1 ;; esac
  upstream "$1" && upstream_info "$1" && has "$UP_CMD" && return 0
  TOOLCHAINS_FAILED="$TOOLCHAINS_FAILED$1 "
  return 1
}

# user_tool METHOD TOOLCHAIN INSTALL_FUNC TOOL_ARGS...: shared flow for cargo/pixi/uv tools.
user_tool() {
  local method=$1 toolchain=$2 install_func=$3 name
  shift 3
  parse_tool_args "$@" || { report "$method" "${1:-?}" "failed (bad arguments)"; return 1; }
  name=$TOOL_NAME
  if [ -n "$TOOL_IF" ] && ! has "$TOOL_IF"; then
    report "$method" "$name" "skipped ($TOOL_IF not found)"
    return 0
  fi
  if has "$TOOL_BIN"; then
    report "$method" "$name" present
    return 0
  fi
  if [ "$DRY_RUN" = 1 ]; then
    report "$method" "$name" 'would install'
    return 0
  fi
  if ! ensure_toolchain "$toolchain"; then
    report "$method" "$name" "failed ($method unavailable)"
    return 1
  fi
  if ! "$install_func"; then
    report "$method" "$name" failed
    return 1
  fi
  hash -r
  if has "$TOOL_BIN"; then
    report "$method" "$name" installed
  else
    report "$method" "$name" "failed ($TOOL_BIN not found after install)"
    return 1
  fi
}

install_with_cargo() { cargo install --locked ${TOOL_EXTRA[@]+"${TOOL_EXTRA[@]}"} "$TOOL_NAME"; }
install_with_uv() { uv tool install ${TOOL_EXTRA[@]+"${TOOL_EXTRA[@]}"} "$TOOL_NAME"; }
install_with_pixi() {
  local args=() c
  for c in ${TOOL_CHANNELS[@]+"${TOOL_CHANNELS[@]}"}; do args+=(--channel "$c"); done
  pixi global install ${args[@]+"${args[@]}"} ${TOOL_EXTRA[@]+"${TOOL_EXTRA[@]}"} "$TOOL_NAME"
}

# cargo_tool CRATE [--bin B] [--if T] [EXTRA...]: cargo install --locked EXTRA... CRATE
cargo_tool() { user_tool cargo rustup install_with_cargo "$@"; }
# pixi_tool PKG [--bin B] [--if T] [--channel C]... [EXTRA...]: pixi global install
pixi_tool() { user_tool pixi pixi install_with_pixi "$@"; }
# uv_tool PKG [--bin B] [--if T] [EXTRA...]: uv tool install EXTRA... PKG
uv_tool() { user_tool uv uv install_with_uv "$@"; }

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
