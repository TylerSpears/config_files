# shellcheck shell=bash
# Hermetic test harness for setup/install.sh. Sourced by setup/tests/run.sh.
#
# Every test runs in its own subshell after t_setup, with HOME and PATH pointing
# into a fresh temporary directory $T. Commands that install things (apt-get,
# sudo, cargo, pixi, uv, curl, wget, git, ...) are never on the hermetic PATH;
# tests replace them with logging stubs.

# Commands linked from the host into $T/sysbin. Never add installers or fetchers
# here (apt-get apt-cache dpkg-query sudo id cargo pixi uv curl wget git tmux vim cc).
T_SYSBIN_CMDS="bash sh env cat cp mv rm mkdir chmod ln ls grep sed awk tr cut sort head tail
mktemp dirname basename readlink tee wc uname touch sha256sum"

t_setup() {
  REAL_HOME=$HOME
  REAL_PATH=$PATH
  REPO=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
  T=$(mktemp -d)
  HOME=$T/home
  mkdir -p "$HOME" "$T/stubs" "$T/sysbin" "$T/roles" "$T/served"
  local c p
  for c in $T_SYSBIN_CMDS; do
    p=$(PATH=$REAL_PATH command -v "$c") && ln -s "$p" "$T/sysbin/$c"
  done
  PATH=$T/stubs:$T/sysbin
  unset CONDA_PREFIX VIRTUAL_ENV DOTDROP_PROFILE DOTFILES_SKIP_ROLES
  DOTFILES_ROLES_DIR=$T/roles
  T_CALLS=$T/calls.log
  : >"$T_CALLS"
  T_FAILED=0
  OUT=
  STATUS=
  export HOME PATH REAL_HOME REAL_PATH REPO T T_CALLS DOTFILES_ROLES_DIR
  cd "$T" || return 1
}

t_teardown() {
  cd / && rm -rf "$T"
}

# fail MSG: mark the current test as failed.
fail() {
  T_FAILED=1
  printf '  FAIL: %s\n' "$*"
}

# stub NAME [--exit N] [--out TEXT] [--creates PATH]...
stub() { stub_at "$T/stubs" "$@"; }

# stub_at DIR NAME [options as for stub]
stub_at() {
  local dir=$1 name=$2 code=0 out= creates=() p
  shift 2
  while [ $# -gt 0 ]; do
    case $1 in
      --exit) code=$2; shift 2 ;;
      --out) out=$2; shift 2 ;;
      --creates) creates+=("$2"); shift 2 ;;
      *) fail "stub_at: unknown option $1"; return 1 ;;
    esac
  done
  mkdir -p "$dir"
  {
    printf '#!/usr/bin/env bash\n'
    printf 'printf "%%s\\n" "%s${*:+ $*}" >>%q\n' "$name" "$T_CALLS"
    [ -n "$out" ] && printf 'printf "%%s\\n" %q\n' "$out"
    for p in ${creates[@]+"${creates[@]}"}; do
      printf 'mkdir -p %q && : >%q && chmod +x %q\n' "${p%/*}" "$p" "$p"
    done
    printf 'exit %d\n' "$code"
  } >"$dir/$name"
  chmod +x "$dir/$name"
}

# serve_url PATTERN <BODY: register BODY as the download for any URL containing PATTERN.
serve_url() {
  local n
  n=$(ls "$T/served" | wc -l)
  n=$((n / 2 + 1))
  printf '%s' "$1" >"$T/served/$n.pat"
  cat >"$T/served/$n.body"
}

# stub_fetchers [curl|wget|both]: curl/wget stubs that serve registered bodies.
# Both log "curl URL" / "wget URL" and exit 22 when no pattern matches.
stub_fetchers() {
  local which=${1:-curl} f
  case $which in
    curl) set -- curl ;;
    wget) set -- wget ;;
    both) set -- curl wget ;;
    *) fail "stub_fetchers: unknown fetcher $which"; return 1 ;;
  esac
  for f in "$@"; do
    cat >"$T/stubs/$f" <<EOF
#!/usr/bin/env bash
dest= url=
while [ \$# -gt 0 ]; do
  case \$1 in
    -o|-O|-qO) dest=\$2; shift 2 ;;
    http://*|https://*) url=\$1; shift ;;
    *) shift ;;
  esac
done
printf '%s %s\n' $f "\$url" >>"$T_CALLS"
for pat in "$T/served"/*.pat; do
  [ -e "\$pat" ] || break
  case \$url in
    *"\$(cat "\$pat")"*) cp "\${pat%.pat}.body" "\$dest"; exit 0 ;;
  esac
done
exit 22
EOF
    chmod +x "$T/stubs/$f"
  done
}

# role_file NAME <BODY: write a role file into $DOTFILES_ROLES_DIR.
role_file() { cat >"$T/roles/$1.sh"; }

# run_install ARGS...: run install.sh, capturing stdout+stderr in OUT and the exit code in STATUS.
run_install() {
  OUT=$(bash "$REPO/setup/install.sh" "$@" 2>&1)
  STATUS=$?
}

assert_status() { [ "$STATUS" = "$1" ] || fail "exit status $STATUS, want $1"; }
assert_line() { grep -qxE -- "$1" <<<"$OUT" || fail "no output line matches: $1"; }
assert_no_line() { ! grep -qxE -- "$1" <<<"$OUT" || fail "unexpected output line matches: $1"; }
assert_called() { grep -qE -- "$1" "$T_CALLS" || fail "no call matches: $1"; }
assert_not_called() { ! grep -qE -- "$1" "$T_CALLS" || fail "unexpected call matches: $1"; }
assert_file() { [ -e "$1" ] || fail "missing file: $1"; }
assert_no_file() { [ ! -e "$1" ] || fail "unexpected file: $1"; }
