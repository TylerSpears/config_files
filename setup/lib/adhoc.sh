# shellcheck shell=bash
# Ad hoc installers for `adhoc NAME FUNC`. Each takes `check` or `install`.
# Sourced by setup/install.sh; uses has and fetch from methods.sh.

# z.sh into ~/bin, where bashrc sources it from PATH.
install_z() {
  case $1 in
    check) has z.sh ;;
    install)
      mkdir -p "$HOME/bin" &&
        fetch https://raw.githubusercontent.com/rupa/z/master/z.sh "$HOME/bin/z.sh.tmp" &&
        chmod +x "$HOME/bin/z.sh.tmp" &&
        mv "$HOME/bin/z.sh.tmp" "$HOME/bin/z.sh" || {
        rm -f "$HOME/bin/z.sh.tmp"
        return 1
      }
      ;;
  esac
}

# tmux plugin manager into ~/.tmux/plugins/tpm.
install_tpm() {
  case $1 in
    check) [ -d "$HOME/.tmux/plugins/tpm" ] ;;
    install) git clone --depth 1 https://github.com/tmux-plugins/tpm "$HOME/.tmux/plugins/tpm" ;;
  esac
}

# direnv release binary into ~/.local/bin, for hosts without a system direnv.
# The releases publish no checksum asset (checked v2.38.2, 2026-12-01: the
# assets are the 24 per-platform binaries only), so the download is not verified
# beyond HTTPS.
install_direnv_release() {
  local m arch dest=$HOME/.local/bin/direnv
  case $1 in
    check) has direnv ;;
    install)
      m=$(uname -m)
      case $m in
        x86_64) arch=amd64 ;;
        aarch64) arch=arm64 ;;
        *)
          echo "unsupported architecture $m" >&2
          return 1
          ;;
      esac
      mkdir -p "$HOME/.local/bin" &&
        fetch "https://github.com/direnv/direnv/releases/latest/download/direnv.linux-$arch" "$dest.tmp" &&
        chmod +x "$dest.tmp" &&
        mv "$dest.tmp" "$dest" || {
        rm -f "$dest.tmp"
        return 1
      }
      ;;
  esac
}
