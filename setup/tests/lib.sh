# shellcheck shell=bash disable=SC2034  # T_FAILED, OUT, STATUS are read by run.sh
# Hermetic test harness for setup/install.sh. Sourced by setup/tests/run.sh.
#
# Every test runs in its own subshell after t_setup, with HOME and PATH pointing
# into a fresh temporary directory $T. Commands that install things (apt-get,
# sudo, cargo, pixi, uv, curl, wget, git, ...) are never on the hermetic PATH;
# tests replace them with logging stubs.

# Commands linked from the host into $T/sysbin (file and diff because dotdrop requires them). Never add installers or fetchers
# here (apt-get apt-cache dpkg-query sudo id cargo pixi uv curl wget git tmux vim cc make perl).
T_SYSBIN_CMDS="bash sh env cat cp mv rm mkdir chmod ln ls grep sed awk tr cut sort head tail
mktemp dirname basename readlink tee wc uname touch sha256sum file diff"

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
  unset CONDA_PREFIX VIRTUAL_ENV DOTDROP_PROFILE DOTFILES_SKIP_ROLES XDG_CONFIG_HOME
  DOTFILES_ROLES_DIR=$T/roles
  T_CALLS=$T/calls.log
  : >"$T_CALLS"
  # shellcheck disable=SC2034  # read by run.sh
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
  local dir=$1 name=$2 code=0 out='' creates=() p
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

# fake_apt [--installed P...] [--no-candidate P...] [--uid N] [--sudo ok|refuse|absent] [--install-exit N]
# Stubs dpkg-query (backed by $T/dpkg.installed), apt-cache policy, apt-get, sudo and id.
fake_apt() {
  local list='' uid=1000 sudo=ok install_exit=0 p
  : >"$T/dpkg.installed"
  : >"$T/apt.nocandidate"
  while [ $# -gt 0 ]; do
    case $1 in
      --installed) list=$T/dpkg.installed; shift ;;
      --no-candidate) list=$T/apt.nocandidate; shift ;;
      --uid) uid=$2; list=; shift 2 ;;
      --sudo) sudo=$2; list=; shift 2 ;;
      --install-exit) install_exit=$2; list=; shift 2 ;;
      --*) fail "fake_apt: unknown option $1"; return 1 ;;
      *)
        [ -n "$list" ] || { fail "fake_apt: stray argument $1"; return 1; }
        printf '%s\n' "$1" >>"$list"
        shift
        ;;
    esac
  done
  cat >"$T/stubs/dpkg-query" <<EOF
#!/usr/bin/env bash
for pkg; do :; done
if grep -qxF -- "\$pkg" "$T/dpkg.installed"; then printf installed; exit 0; fi
echo "dpkg-query: no packages found matching \$pkg" >&2
exit 1
EOF
  cat >"$T/stubs/apt-cache" <<EOF
#!/usr/bin/env bash
[ "\$1" = policy ] || exit 0
pkg=\$2
printf '%s:\n  Installed: (none)\n' "\$pkg"
if grep -qxF -- "\$pkg" "$T/apt.nocandidate"; then
  echo "  Candidate: (none)"
else
  echo "  Candidate: 1.0"
fi
EOF
  cat >"$T/stubs/apt-get" <<EOF
#!/usr/bin/env bash
printf '%s\n' "apt-get \$* (DEBIAN_FRONTEND=\${DEBIAN_FRONTEND-})" >>"$T_CALLS"
if [ "\$1" = install ]; then
  [ $install_exit = 0 ] || exit $install_exit
  shift
  for a; do case \$a in -*) ;; *) printf '%s\n' "\$a" >>"$T/dpkg.installed" ;; esac; done
fi
exit 0
EOF
  printf '#!/usr/bin/env bash\n[ "$1" = -u ] && echo %d\n' "$uid" >"$T/stubs/id"
  case $sudo in
    ok) printf '#!/usr/bin/env bash\nprintf "%%s\\n" "sudo $*" >>%q\nexec "$@"\n' "$T_CALLS" >"$T/stubs/sudo" ;;
    refuse) printf '#!/usr/bin/env bash\nprintf "%%s\\n" "sudo $*" >>%q\nexit 1\n' "$T_CALLS" >"$T/stubs/sudo" ;;
    absent) ;;
    *) fail "fake_apt: unknown --sudo mode $sudo"; return 1 ;;
  esac
  for p in dpkg-query apt-cache apt-get id sudo; do
    [ -e "$T/stubs/$p" ] && chmod +x "$T/stubs/$p"
  done
  return 0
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
