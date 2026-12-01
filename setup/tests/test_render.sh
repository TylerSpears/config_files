# shellcheck shell=bash
# dotdrop rendering of the real config.yaml (needs uv and the dotdrop submodule).
# Render tests exercise the real toolchain: each test first restores HOME and PATH (tests run in subshells).

# Also drop the hermetic roles dir, so install.sh resolves the real roles.
real_env() { HOME=$REAL_HOME; PATH=$REAL_PATH; unset DOTFILES_ROLES_DIR; }
# A failed render points R at a path that cannot exist, never at the real HOME.
render()   { R=/nonexistent-render; TMPROOT=$(cd "$REPO" && bash setup/tests/render.sh "$1") && [ -n "$TMPROOT" ] || { fail "render $1"; return 1; }; R="$TMPROOT$HOME"; }
dd()       { (cd "$REPO" && DOTFILES_SKIP_ROLES=1 PYTHONPATH=dotdrop uv run --no-project --with-requirements dotdrop/requirements.txt python3 -m dotdrop.dotdrop "$@" -c config.yaml); }
# dotdrop files -G, minus its 'Dotfile(s) for profile "<name>":' header.
profile_files() { dd files -b -G -p "$1" | grep -v '^Dotfile(s) for profile' | sort; }
test_terminal_renders_core_dotfiles() { real_env; render terminal; for f in .bashrc .bash_aliases .bash_profile_public .gitconfig .vimrc; do assert_file "$R/$f"; done; }
# deploy PROFILE: real `dotdrop install` into the throwaway HOME $T/deploy, with
# installers skipped. Needed because `install -t` ignores ignoreempty (dotdrop
# 1.18 install_to_temp drops the flag). Refuses to run unless HOME is inside $T.
deploy() {
  R=$T/deploy
  case $R in "$T"/*) ;; *) fail "deploy: bad HOME $R"; return 1 ;; esac
  [ "$R" != "$REAL_HOME" ] || { fail "deploy: refusing real HOME"; return 1; }
  rm -rf "$R" && mkdir -p "$R"
  # shellcheck disable=SC2016  # expanded by the inner bash
  (cd "$REPO" && env -u DOTDROP_WORKDIR -u XDG_CONFIG_HOME DOTFILES_SKIP_ROLES=1 PYTHONPATH=dotdrop \
    uv run --no-project --with-requirements dotdrop/requirements.txt bash -c '
      py=$(command -v python3); export HOME=$2
      case $HOME in "$3"/*) ;; *) exit 99 ;; esac
      PATH="${RENDER_PATH:-$PATH}" "$py" -m dotdrop.dotdrop install -f -b -p "$1" -c config.yaml </dev/null' _ "$1" "$R" "$T") \
    >"$T/deploy.log" 2>&1 || { fail "deploy $1"; sed 's/^/  | /' "$T/deploy.log"; return 1; }
}
test_tmux_conf_follows_tmux() {
  real_env; RENDER_PATH="$T/sysbin" deploy terminal; assert_file "$R/.bashrc"; assert_no_file "$R/.tmux.conf"; assert_no_file "$R/.direnvrc"
  stub tmux; stub direnv; RENDER_PATH="$T/stubs:$T/sysbin" deploy terminal; assert_file "$R/.tmux.conf"; assert_file "$R/.direnvrc"
}
test_host_profiles_match_terminal_dotfiles() {
  real_env; want=$(profile_files terminal)
  grep -q '^f_bashrc' <<<"$want" || fail "terminal lists no f_bashrc"
  for p in workstation laptop cluster; do [ "$(profile_files "$p")" = "$want" ] || fail "$p"; done
}
test_admin_listed_before_terminal() { grep -q 'include: \[admin, terminal, compute\]' "$REPO/config.yaml" && grep -q 'include: \[admin, terminal\]' "$REPO/config.yaml" || fail order; }
test_old_installer_actions_gone() { ! grep -qE 'debian-setup|pip-setup|rust-install|cargo-setup|z-install|tmux-install' "$REPO/config.yaml" "$REPO/setup/setup_actions.yaml" || fail "stale action"; }
test_rendered_bash_files_parse() { real_env; render terminal; for f in .bashrc .bash_aliases .bash_profile_public; do bash -n "$R/$f" || fail "$f"; done; }
test_dotdrop_alias_points_into_repo() {
  real_env; render terminal; repo=$(cd "$REPO" && pwd -P)
  grep -qxF "alias dotdrop='PATH=\"\$HOME/.cargo/bin:\$HOME/.pixi/bin:\$HOME/.local/bin:\$HOME/bin:\$PATH\" uv run --no-project --with-requirements \"$repo/dotdrop/requirements.txt\" \"$repo/dotdrop.sh\"'" "$R/.bash_aliases" || fail "alias"
}
test_no_dotdrop_profile_default() { real_env; render terminal; ! grep -q DOTDROP_PROFILE "$R/.bash_profile_public" || fail "default still set"; }
test_alias_runs_wrapper() {
  real_env; render terminal
  # Aliases expand only on lines parsed after the definition, hence the newline.
  v=$(DOTDROP_AUTOUPDATE=no bash -c "shopt -s expand_aliases; . '$R/.bash_aliases'
dotdrop --version" 2>/dev/null | tail -1)
  [[ $v =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "got: $v"
}
test_wrapper_matches_upstream() { diff -q "$REPO/dotdrop.sh" "$REPO/dotdrop/dotdrop.sh" >/dev/null || fail "dotdrop.sh differs from upstream"; }
