# shellcheck shell=bash
# --init (fresh-host bootstrap) and --upgrade.

test_init_requires_git()        { stub_fetchers; run_install --init; assert_status 1; assert_line 'prereq git: missing'; assert_not_called '^curl'; }
test_init_requires_fetcher()    { stub git; run_install --init; assert_status 1; assert_line 'prereq curl or wget: missing'; }
test_init_installs_uv_and_prints_next_steps() {
  stub git; stub_fetchers; serve_url astral.sh/uv <<<'mkdir -p "$HOME/.local/bin"; touch "$HOME/.local/bin/uv"; chmod +x "$HOME/.local/bin/uv"'
  run_install --init
  assert_status 0; assert_line 'prereq cc: missing \(needed for cargo builds\)'; assert_line 'upstream uv: installed'
  assert_line ' +uv run --no-project --with-requirements dotdrop/requirements\.txt \./dotdrop\.sh install'
}
test_init_with_uv_present()     { stub git; stub_fetchers; stub cc; stub uv; run_install --init; assert_line 'upstream uv: present'; assert_not_called '^curl'; }
test_upgrade_runs_available()   {
  stub cargo; stub cargo-install-update; stub uv; run_install --upgrade
  assert_called '^cargo install-update -a$'; assert_called '^uv tool upgrade --all$'; assert_line 'upgrade pixi: skipped \(pixi not found\)'
  assert_line 'upgrade rustup: skipped \(rustup not found\)'; assert_line 'upgrade atuin: skipped \(atuin not found\)'; assert_status 0
}
# The toolchain first, so the cargo tools rebuild with it.
test_upgrade_updates_rustup_first() {
  stub rustup; stub cargo; stub cargo-install-update; run_install --upgrade
  assert_line 'upgrade rustup: done'; assert_status 0
  [ "$(grep -E '^(rustup update|cargo install-update -a)$' "$T_CALLS")" = $'rustup update\ncargo install-update -a' ] ||
    fail "rustup update did not run once, before cargo install-update"
}
# atuin update works only for installs by atuin's standalone installer, which leave a receipt.
test_upgrade_runs_atuin_update_with_receipt() {
  stub atuin; mkdir -p "$HOME/.config/atuin"; touch "$HOME/.config/atuin/atuin-receipt.json"
  run_install --upgrade
  assert_called '^atuin update$'; assert_line 'upgrade atuin: done'; assert_status 0
}
test_upgrade_skips_atuin_without_receipt() {
  stub atuin; run_install --upgrade
  assert_not_called '^atuin'; assert_line 'upgrade atuin: skipped \(not installed by its installer\)'; assert_status 0
}
test_upgrade_finds_atuin_receipt_under_xdg_config_home() {
  stub atuin; mkdir -p "$T/xdg/atuin"; touch "$T/xdg/atuin/atuin-receipt.json"
  XDG_CONFIG_HOME=$T/xdg run_install --upgrade
  assert_called '^atuin update$'
}
# dotdrop refuses to start without file and diff (dependencies_met, diff_command).
test_init_requires_dotdrop_tools() {
  rm -f "$T/sysbin/file" "$T/sysbin/diff"; stub git; stub_fetchers
  run_install --init
  assert_status 1; assert_line 'prereq file: missing \(needed by dotdrop\)'; assert_line 'prereq diff: missing \(needed by dotdrop\)'; assert_not_called '^curl'
}
# Warnings only: the cargo builds need make (fd-find) and perl (cargo-update's vendored OpenSSL).
test_init_warns_about_build_tools() {
  stub git; stub_fetchers; stub uv
  run_install --init
  assert_status 0; assert_line 'prereq make: missing \(needed for cargo builds\)'; assert_line 'prereq perl: missing \(needed for cargo builds\)'
  stub cc; stub make; stub perl; run_install --init
  assert_status 0; assert_no_line 'prereq .*'
}
# RHEL's perl-interpreter, without the full perl package, lacks modules OpenSSL's Configure loads.
test_init_warns_about_incomplete_perl() {
  stub git; stub_fetchers; stub uv; stub cc; stub make; stub perl --exit 2
  run_install --init
  assert_status 0; assert_line 'prereq perl: lacks FindBin, IPC::Cmd, File::Compare or File::Copy \(needed for cargo builds\)'
  assert_called '^perl -MFindBin -MIPC::Cmd -MFile::Compare -MFile::Copy -e1$'
}
