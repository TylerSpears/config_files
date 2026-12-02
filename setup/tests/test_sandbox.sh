# shellcheck shell=bash disable=SC2034  # OUT is read by assert_line (lib.sh)
# Smoke tests for setup/sandbox.sh. Need apptainer and the network; run only with
# SANDBOX_TESTS=1 (run.sh skips test_sandbox* files otherwise).
# Sandbox tests use the real toolchain: restore HOME and PATH first (tests run in subshells).

sb() { HOME=$REAL_HOME PATH=$REAL_PATH "$REPO/setup/sandbox.sh" "$@"; }
test_sandbox_isolates_and_copies() {
  OUT=$(sb debian -- bash -c 'echo "home=$HOME"; test -f ~/dotfiles/setup/install.sh && echo repo-ok; touch /src/x 2>/dev/null || echo src-ro; echo "conda=${CONDA_PREFIX-unset}"; command -v git cc curl make perl >/dev/null && echo prereqs-ok')
  assert_line "home=/home/$(PATH=$REAL_PATH id -un)"; assert_line repo-ok; assert_line src-ro; assert_line conda=unset; assert_line prereqs-ok
}
test_sandbox_bare_lacks_git()   { OUT=$(sb debian --bare -- bash -c 'command -v git || echo no-git'); assert_line no-git; }
test_sandbox_root()             { OUT=$(sb debian --root -- id -u); assert_line 0; }
test_sandbox_root_apt_works()   { OUT=$(sb debian --root -- bash -c 'apt-get update >/dev/null && echo apt-ok'); assert_line apt-ok; }
test_sandbox_home_persists()    { d="$T/sbhome"; mkdir -p "$d"; sb debian --home "$d" -- bash -c 'touch ~/marker'; assert_file "$d/marker"; OUT=$(sb debian --home "$d" -- bash -c 'test -f ~/marker && echo persisted'); assert_line persisted; }
# cargo builds need far more than apptainer's default 64 MiB session tmpfs.
test_sandbox_tmp_has_room()     { OUT=$(sb debian -- bash -c 'df -Pk /tmp /var/tmp | awk "NR>1 && \$4 < 4194304 {small=1} END {print small ? \"tmp-small\" : \"tmp-ok\"}"'); assert_line tmp-ok; }
