# shellcheck shell=bash
# sys_pkg: Debian/Ubuntu system packages through apt-get, for the admin role.
# Sourced by setup/install.sh; uses has/report/parse_tool_args from methods.sh.
#
# sys_pkg only records a package. install.sh calls sys_pkg_flush after each role
# file, which installs every missing package in one batch, so there is at most
# one sudo prompt per role and none when nothing is missing.

SYS_PKGS=()
SYS_BINS=()
SYS_IFS=()

# sys_pkg PKG [--bin B] [--if T]
sys_pkg() {
  local bin=''
  parse_tool_args "$@" || { report apt "${1:-?}" "failed (bad arguments)"; return 1; }
  # Only an explicit --bin counts toward presence; otherwise dpkg decides.
  case " $* " in *" --bin "*) bin=$TOOL_BIN ;; esac
  SYS_PKGS+=("$TOOL_NAME")
  SYS_BINS+=("$bin")
  SYS_IFS+=("$TOOL_IF")
}

# dpkg_installed PKG: dpkg reports PKG as installed. Works for packages whose
# binaries are outside a non-root PATH (sshd, xrdp, sftp-server).
dpkg_installed() {
  has dpkg-query && [ "$(dpkg-query -W -f='${db:Status-Status}' "$1" 2>/dev/null)" = installed ]
}

# report_all METHOD STATUS PKG...: report the same status for each package.
report_all() {
  local status=$1 pkg
  shift
  for pkg; do report apt "$pkg" "$status"; done
}

sys_pkg_flush() {
  local i pkg cand missing=() batch=() as_root=()
  for i in ${SYS_PKGS[@]+"${!SYS_PKGS[@]}"}; do
    pkg=${SYS_PKGS[$i]}
    if [ -n "${SYS_IFS[$i]}" ] && ! has "${SYS_IFS[$i]}"; then
      report apt "$pkg" "skipped (${SYS_IFS[$i]} not found)"
    elif dpkg_installed "$pkg" || { [ -n "${SYS_BINS[$i]}" ] && has "${SYS_BINS[$i]}"; }; then
      report apt "$pkg" present
    else
      missing+=("$pkg")
    fi
  done
  SYS_PKGS=() SYS_BINS=() SYS_IFS=()
  [ ${#missing[@]} -gt 0 ] || return 0

  if [ "$DRY_RUN" = 1 ]; then
    report_all 'would install' "${missing[@]}"
    return 0
  fi
  if ! has apt-get; then
    report_all 'skipped (no apt-get)' "${missing[@]}"
    return 0
  fi
  if [ "$(id -u 2>/dev/null)" = 0 ]; then
    as_root=(env DEBIAN_FRONTEND=noninteractive)
  elif has sudo; then
    as_root=(sudo env DEBIAN_FRONTEND=noninteractive)
  else
    report_all 'failed (needs root: no sudo)' "${missing[@]}"
    return 1
  fi
  if ! "${as_root[@]}" apt-get update; then
    report_all 'failed (apt-get update failed)' "${missing[@]}"
    return 1
  fi
  # apt-get refuses a whole batch when one name has no candidate, so drop those first.
  for pkg in "${missing[@]}"; do
    cand=$(apt-cache policy "$pkg" 2>/dev/null | sed -n 's/^[[:space:]]*Candidate:[[:space:]]*//p' | head -n 1)
    if [ -z "$cand" ] || [ "$cand" = '(none)' ]; then
      report apt "$pkg" 'skipped (no install candidate)'
    else
      batch+=("$pkg")
    fi
  done
  [ ${#batch[@]} -gt 0 ] || return 0
  "${as_root[@]}" apt-get install -y "${batch[@]}"
  for pkg in "${batch[@]}"; do
    if dpkg_installed "$pkg"; then
      report apt "$pkg" installed
    else
      report apt "$pkg" failed
    fi
  done
}
