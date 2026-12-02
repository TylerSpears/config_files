# shellcheck shell=bash
# Role: admin. Root (directly or via sudo), Debian and Ubuntu only. Sourced by setup/install.sh.
# sys_pkg packages are batched into one apt-get install after this file runs.
# openssh-server and xrdp start their services on install (ports 22 and 3389).
sys_pkg tree
sys_pkg rsync
sys_pkg curl
sys_pkg wget
sys_pkg git
sys_pkg make
sys_pkg perl
sys_pkg pkg-config
sys_pkg libssl-dev
sys_pkg llvm
sys_pkg clang
sys_pkg openssh-client
sys_pkg openssh-server
sys_pkg openssh-sftp-server
sys_pkg sshfs
sys_pkg xrdp
sys_pkg tcpdump
sys_pkg traceroute
sys_pkg netcat-openbsd
sys_pkg nmap
sys_pkg arp-scan
sys_pkg tmux
sys_pkg vim
sys_pkg apptainer
sys_pkg flatpak
sys_pkg snapd     --bin snap
sys_pkg rclone
sys_pkg docker.io --bin docker
sys_pkg direnv
sys_pkg jq
uv_tool ansible --with-executables-from ansible-core --bin ansible
