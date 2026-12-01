#!/usr/bin/env bash
# Render PROFILE's dotfiles with `dotdrop install -t`, without running the role
# installers (DOTFILES_SKIP_ROLES=1), and print only the temporary directory.
# A rendered file is at <dir>$HOME/<dst>. Uses the real config.yaml, so
# _dotdrop_cfgpath resolves into the repo.
#
#   bash setup/tests/render.sh PROFILE
#
# RENDER_PATH, if set, is the PATH that dotdrop's template guards see.
set -u -o pipefail

[ $# = 1 ] || { echo "usage: render.sh PROFILE" >&2; exit 2; }
cd "$(dirname "${BASH_SOURCE[0]}")/../.." || exit 1

# shellcheck disable=SC2016  # expanded by the inner bash
out=$(DOTFILES_SKIP_ROLES=1 PYTHONPATH=dotdrop uv run --no-project --with-requirements dotdrop/requirements.txt \
  bash -c 'py=$(command -v python3); PATH="${RENDER_PATH:-$PATH}" "$py" -m dotdrop.dotdrop install -t -f -b -p "$1" -c config.yaml </dev/null' _ "$1" 2>&1)
rc=$?
# dotdrop ends a temporary install with: installed to tmp "<dir>".
dir=$(printf '%s\n' "$out" | sed 's/\x1b\[[0-9;]*m//g' | sed -n 's/^installed to tmp "\(.*\)"\.$/\1/p' | tail -n 1)
if [ "$rc" != 0 ] || [ -z "$dir" ]; then
  printf '%s\n' "$out" >&2
  exit 1
fi
printf '%s\n' "$dir"
