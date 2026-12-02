# shellcheck shell=bash
# User-space methods: upstream, cargo_tool, pixi_tool, uv_tool.
# Served scripts log to $T_CALLS, which t_setup exports.

test_cargo_installs_missing_crate_locked() { stub cargo --creates "$HOME/.cargo/bin/fd"; role_file r <<<'cargo_tool fd-find --bin fd'; run_install --role r; assert_called '^cargo install --locked fd-find$'; assert_line 'cargo fd-find: installed'; }
test_present_tool_is_not_reinstalled()   { stub cargo; stub_at "$HOME/.cargo/bin" rg; role_file r <<<'cargo_tool ripgrep --bin rg'; run_install --role r; assert_line 'cargo ripgrep: present'; assert_not_called '^cargo install'; }
test_wrong_bin_reports_failed()          { stub cargo; role_file r <<<'cargo_tool foo'; run_install --role r; assert_line 'cargo foo: failed \(foo not found after install\)'; assert_status 1; }
test_missing_cargo_bootstraps_rustup() {
  stub_fetchers
  serve_url sh.rustup.rs <<'EOF'
echo "rustup-installer $*" >>"$T_CALLS"; mkdir -p "$HOME/.cargo/bin"
printf '#!/bin/sh\necho "cargo $*" >>"%s"; touch "$HOME/.cargo/bin/bat"; chmod +x "$HOME/.cargo/bin/bat"\n' "$T_CALLS" >"$HOME/.cargo/bin/cargo"; chmod +x "$HOME/.cargo/bin/cargo"
EOF
  role_file r <<<'cargo_tool bat'; run_install --role r
  assert_called '^rustup-installer -y --no-modify-path$'; assert_line 'upstream rustup: installed'; assert_line 'cargo bat: installed'
}
test_upstream_installers_get_no_path_edit_env() {
  stub_fetchers
  serve_url astral.sh/uv  <<<'echo "uv-installer UV_NO_MODIFY_PATH=$UV_NO_MODIFY_PATH" >>"$T_CALLS"; mkdir -p "$HOME/.local/bin"; touch "$HOME/.local/bin/uv"; chmod +x "$HOME/.local/bin/uv"'
  serve_url pixi.sh       <<<'echo "pixi-installer PIXI_NO_PATH_UPDATE=$PIXI_NO_PATH_UPDATE" >>"$T_CALLS"; mkdir -p "$HOME/.pixi/bin"; touch "$HOME/.pixi/bin/pixi"; chmod +x "$HOME/.pixi/bin/pixi"'
  role_file r <<<$'upstream uv\nupstream pixi'; run_install --role r
  assert_called '^uv-installer UV_NO_MODIFY_PATH=1$'; assert_called '^pixi-installer PIXI_NO_PATH_UPDATE=1$'
}
# atuin: the release installer, into ~/.local/bin, with no shell file edits.
test_upstream_atuin_into_local_bin() {
  stub_fetchers
  serve_url atuin-installer.sh <<<'echo "atuin-installer ATUIN_NO_MODIFY_PATH=$ATUIN_NO_MODIFY_PATH ATUIN_INSTALL_DIR=$ATUIN_INSTALL_DIR" >>"$T_CALLS"; mkdir -p "$ATUIN_INSTALL_DIR"; touch "$ATUIN_INSTALL_DIR/atuin"; chmod +x "$ATUIN_INSTALL_DIR/atuin"'
  role_file r <<<'upstream atuin'; run_install --role r
  assert_called '^curl https://github\.com/atuinsh/atuin/releases/latest/download/atuin-installer\.sh$'
  assert_called "^atuin-installer ATUIN_NO_MODIFY_PATH=1 ATUIN_INSTALL_DIR=$HOME/\.local/bin\$"
  assert_line 'upstream atuin: installed'; assert_file "$HOME/.local/bin/atuin"
}
test_failed_download_fails_dependents_only() {
  stub_fetchers; stub uv --creates "$HOME/.local/bin/ruff"
  role_file r <<<$'pixi_tool pandoc\nuv_tool ruff'; run_install --role r --soft-fail
  assert_line 'upstream pixi: failed \(download failed\)'; assert_line 'pixi pandoc: failed \(pixi unavailable\)'
  assert_line 'uv ruff: installed'; assert_status 0
}
test_no_fetcher_reported()      { role_file r <<<'upstream uv'; run_install --role r; assert_line 'upstream uv: failed \(no curl or wget\)'; }
test_wget_fallback()            { stub_fetchers wget; serve_url astral.sh/uv <<<'mkdir -p "$HOME/.local/bin"; touch "$HOME/.local/bin/uv"; chmod +x "$HOME/.local/bin/uv"'; role_file r <<<'upstream uv'; run_install --role r; assert_called '^wget https://astral\.sh/uv/install\.sh$'; }
test_pixi_channels_passed()     { stub pixi --creates "$HOME/.pixi/bin/mrconvert"; role_file r <<<'pixi_tool mrtrix3 --channel mrtrix3 --channel conda-forge --bin mrconvert'; run_install --role r; assert_called '^pixi global install --channel mrtrix3 --channel conda-forge mrtrix3$'; }
test_uv_extra_args_passed()     { stub uv --creates "$HOME/.local/bin/pre-commit"; role_file r <<<'uv_tool pre-commit --with pre-commit-uv'; run_install --role r; assert_called '^uv tool install --with pre-commit-uv pre-commit$'; }
test_dry_run_with_missing_toolchain() { role_file r <<<'cargo_tool bat'; run_install --role r --dry-run; assert_line 'cargo bat: would install'; assert_not_called '.'; }
