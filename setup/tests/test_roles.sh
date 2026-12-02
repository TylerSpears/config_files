# shellcheck shell=bash
# The real role files and the ad hoc installers in setup/lib/adhoc.sh.

count_tool_lines() { grep -cE '^(upstream|cargo|pixi|uv|apt|adhoc) [^:]+: ' <<<"$OUT"; }
test_terminal_dry_run_plan() {
  DOTFILES_ROLES_DIR="$REPO/setup/roles" run_install --role terminal --dry-run
  [ "$(count_tool_lines)" = 18 ] || fail "expected 18 tools"
  assert_line 'cargo fd-find: would install'; assert_line 'uv pre-commit: would install'
  assert_line 'upstream atuin: would install'
  assert_line 'pixi jq: would install'; assert_line 'adhoc tpm: skipped \(tmux not found\)'
}
test_compute_dry_run_plan() { DOTFILES_ROLES_DIR="$REPO/setup/roles" run_install --role compute --dry-run; assert_line 'pixi mrtrix3: would install'; assert_line 'pixi ants: would install'; }
test_admin_dry_run_plan() {
  fake_apt; DOTFILES_ROLES_DIR="$REPO/setup/roles" run_install --role admin --dry-run
  [ "$(grep -c '^apt [^:]*: would install$' <<<"$OUT")" = 30 ] || fail "expected 30 apt packages"
  assert_line 'apt netcat-openbsd: would install'; assert_line 'apt openssh-sftp-server: would install'; assert_line 'uv ansible: would install'
  assert_line 'apt make: would install'; assert_line 'apt perl: would install'; assert_line 'apt pkg-config: would install'; assert_line 'apt libssl-dev: would install'
}
# cargo-update builds its own OpenSSL, so hosts need perl and make rather than OpenSSL headers.
test_terminal_cargo_update_vendors_openssl() {
  stub cargo; DOTFILES_ROLES_DIR="$REPO/setup/roles" run_install --role terminal --soft-fail
  assert_called '^cargo install --locked --features vendored-openssl cargo-update$'; assert_not_called '^cargo install .*atuin$'
}
test_install_z() { stub_fetchers; serve_url rupa/z <<<'echo z'; role_file r <<<'adhoc z.sh install_z'; run_install --role r; assert_file "$HOME/bin/z.sh"; [ -x "$HOME/bin/z.sh" ] || fail "not executable"; run_install --role r; assert_line 'adhoc z.sh: present'; }
test_install_tpm_needs_tmux() { stub git --creates "$HOME/.tmux/plugins/tpm/tpm"; role_file r <<<'adhoc tpm install_tpm --if tmux'; run_install --role r; assert_line 'adhoc tpm: skipped \(tmux not found\)'; stub tmux; run_install --role r; assert_called '^git clone --depth 1 https://github\.com/tmux-plugins/tpm '; assert_line 'adhoc tpm: installed'; }
test_direnv_arch_mapping() { stub_fetchers; serve_url direnv.linux-arm64 <<<'bin'; stub uname --out aarch64; role_file r <<<'adhoc direnv install_direnv_release'; run_install --role r; assert_called 'direnv\.linux-arm64$'; assert_file "$HOME/.local/bin/direnv"; }
test_direnv_unsupported_arch() { stub_fetchers; stub uname --out riscv64; role_file r <<<'adhoc direnv install_direnv_release'; run_install --role r; assert_line '.*unsupported architecture riscv64'; assert_line 'adhoc direnv: failed'; }
test_scripts_parse() { for f in "$REPO"/setup/install.sh "$REPO"/setup/lib/*.sh "$REPO"/setup/roles/*.sh; do bash -n "$f" || fail "$f"; done; }
