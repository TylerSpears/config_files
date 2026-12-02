# shellcheck shell=bash
# Role: terminal. Every host, no root. Sourced by setup/install.sh.
# Names in comments are the executables used for presence checks.
upstream   rustup
upstream   pixi
upstream   uv
upstream   atuin                                 # prebuilt release into ~/.local/bin
cargo_tool bat
cargo_tool eza
cargo_tool fd-find      --bin fd
cargo_tool ripgrep      --bin rg
cargo_tool cargo-update --bin cargo-install-update --features vendored-openssl  # builds OpenSSL: needs perl and make, not its headers
pixi_tool  pandoc
pixi_tool  jq                                   # fallback; admin installs the system package first
uv_tool    nbdime
uv_tool    tldr
uv_tool    ruff
uv_tool    pre-commit --with pre-commit-uv
adhoc      z.sh   install_z                      # ~/bin/z.sh, where bashrc already looks
adhoc      direnv install_direnv_release         # fallback; GitHub release binary into ~/.local/bin
adhoc      tpm    install_tpm --if tmux          # git clone into ~/.tmux/plugins/tpm
