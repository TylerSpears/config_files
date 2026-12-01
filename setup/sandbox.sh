#!/usr/bin/env bash
# Run a command in an isolated apptainer container holding a copy of this repo,
# for testing real installs away from the host.
#
#   setup/sandbox.sh DISTRO [--bare] [--root] [--home DIR] [-- COMMAND...]
#
# DISTRO: debian, ubuntu or rocky. COMMAND runs in a login shell from ~/dotfiles,
# a fresh copy of the repo (mounted read-only at /src); default: an interactive shell.
#   --bare      the official base image, without git, curl or a compiler
#   --root      uid 0 (fakeroot) with a writable, throwaway root filesystem
#   --home DIR  keep the container home in DIR between runs (default: a temp dir)
#
# Built images are cached in ${XDG_CACHE_HOME:-$HOME/.cache}/dotfiles-sandbox/.
# Not a security boundary: the container shares the kernel, network and your uid.
set -u -o pipefail

SETUP_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO=$(dirname "$SETUP_DIR")

usage() { echo "usage: sandbox.sh DISTRO [--bare] [--root] [--home DIR] [-- COMMAND...]"; }
die() { printf 'sandbox.sh: %s\n' "$1" >&2; exit 2; }

[ $# -ge 1 ] || { usage >&2; exit 2; }
DISTRO=$1
shift
case $DISTRO in
  debian) IMAGE=debian:stable ;;
  ubuntu) IMAGE=ubuntu:latest ;;
  rocky) IMAGE=rockylinux/rockylinux:9 ;;
  -h | --help) usage; exit 0 ;;
  *) die "unknown distro: $DISTRO (debian, ubuntu or rocky)" ;;
esac

BARE=0
ROOT=0
HOME_DIR=
while [ $# -gt 0 ]; do
  case $1 in
    --bare) BARE=1 ;;
    --root) ROOT=1 ;;
    --home)
      [ $# -ge 2 ] || die "--home needs a directory"
      [ -d "$2" ] || die "--home: not a directory: $2"
      HOME_DIR=$(cd "$2" && pwd)
      shift
      ;;
    --) shift; break ;;
    *) die "unknown argument: $1" ;;
  esac
  shift
done
[ $# -gt 0 ] || set -- bash -l

command -v apptainer >/dev/null 2>&1 || die "apptainer not found"

CACHE=${XDG_CACHE_HOME:-$HOME/.cache}/dotfiles-sandbox
mkdir -p "$CACHE" || exit 1

# ---- image ---------------------------------------------------------------------
if [ "$BARE" = 1 ]; then
  SIF=$CACHE/$DISTRO-bare.sif
  if [ ! -f "$SIF" ]; then
    apptainer pull "$SIF.tmp" "docker://$IMAGE" && mv "$SIF.tmp" "$SIF" || { rm -f "$SIF.tmp"; exit 1; }
  fi
else
  SIF=$CACHE/$DISTRO.sif
  DEF=$SETUP_DIR/sandbox/$DISTRO.def
  if [ ! -f "$SIF" ] || [ "$DEF" -nt "$SIF" ]; then
    apptainer build --fakeroot --force "$SIF.tmp" "$DEF" && mv "$SIF.tmp" "$SIF" || { rm -f "$SIF.tmp"; exit 1; }
  fi
fi

# ---- throwaway state -----------------------------------------------------------
# Kept on disk under the cache: a --root rootfs and cargo builds take gigabytes,
# and the host's /tmp may be RAM-backed.
TMP=$(mktemp -d "$CACHE/run.XXXXXX") || exit 1
cleanup() {
  if [ -d "$TMP/rootfs" ]; then
    # The fakeroot run can leave files owned by subordinate uids; delete them
    # from inside a user namespace, where those uids are mapped.
    apptainer exec --fakeroot --containall --bind "$TMP:/sandbox-tmp" "$SIF" \
      rm -rf /sandbox-tmp/rootfs /sandbox-tmp/work >/dev/null 2>&1
  fi
  rm -rf "$TMP"
}
trap cleanup EXIT
# The container's /tmp and /var/tmp: by default a tmpfs capped by
# `sessiondir max size` (64 MiB here), too small for cargo builds.
mkdir -p "$TMP/work" || exit 1
if [ -z "$HOME_DIR" ]; then
  HOME_DIR=$TMP/home
  mkdir -p "$HOME_DIR"
fi

TARGET=$SIF
OPTS=(--containall --workdir "$TMP/work" --bind "$REPO:/src:ro")
if [ "$ROOT" = 1 ]; then
  # A writable copy per run: --writable-tmpfs is capped by `sessiondir max size`.
  apptainer --quiet build --fakeroot --sandbox "$TMP/rootfs" "$SIF" || exit 1
  # --writable cannot create bind destinations, so make /src up front.
  mkdir -p "$TMP/rootfs/src" || exit 1
  case $DISTRO in
    debian | ubuntu)
      # apt drops privileges to _apt, which cannot write the container's /tmp
      # under fakeroot. Run apt as root, in this throwaway rootfs only.
      echo 'APT::Sandbox::User "root";' >"$TMP/rootfs/etc/apt/apt.conf.d/99dotfiles-sandbox" || exit 1
      ;;
  esac
  TARGET=$TMP/rootfs
  OPTS+=(--fakeroot --writable --home "$HOME_DIR:/root")
else
  OPTS+=(--home "$HOME_DIR:/home/$USER")
fi

# shellcheck disable=SC2016  # expanded inside the container
apptainer exec "${OPTS[@]}" "$TARGET" \
  bash -lc 'rm -rf ~/dotfiles && cp -a /src ~/dotfiles && cd ~/dotfiles && exec "$@"' _ "$@"
