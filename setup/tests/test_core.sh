# shellcheck shell=bash
# install.sh core: CLI, environment cleanup, reporting, exit codes, adhoc.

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
