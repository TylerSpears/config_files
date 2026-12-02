# Configuration Files

Repository for my commonly-used configuration files, including dotfiles,
(non-sensitive) system files, configurations, and more.

## Installation

Requirements:

* bash
* git
* curl or wget
* `file` and `diff`, which dotdrop requires
* a C compiler and linker (`cc`), `make` and `perl` with its core modules, for the
  `cargo install` builds (on RHEL-family systems, the `perl` package: `perl-interpreter`
  alone lacks modules that the OpenSSL build loads)
* root (directly or through `sudo`), on Debian or Ubuntu, only for the `admin` role

Everything else installs into your home directory: `~/.cargo/bin` (rustup and
cargo), `~/.pixi/bin` (pixi), `~/.local/bin` (uv, uv tools and atuin) and `~/bin`.

To set up a fresh host:

1. Clone the repo with its dotdrop submodule:

   ```bash
   git clone --recurse-submodules https://github.com/TylerSpears/config_files.git ~/dotfiles && cd ~/dotfiles
   ```

2. Refresh the dotdrop wrapper:

   ```bash
   ./dotdrop/bootstrap.sh
   ```

3. Check the prerequisites and install uv:

   ```bash
   ./setup/install.sh --init
   ```

4. Create `~/.bash_profile`, which holds host-specific and private settings, from
   the template, then set `DOTDROP_PROFILE` in it (see [Roles and profiles](#roles-and-profiles)):

   ```bash
   cp system/.bash_profile_template ~/.bash_profile
   ```

5. Run dotdrop for the first time, from `~/dotfiles`:

   ```bash
   export DOTDROP_PROFILE=<profile>
   export PATH="$HOME/.cargo/bin:$HOME/.pixi/bin:$HOME/.local/bin:$HOME/bin:$PATH"
   uv run --no-project --with-requirements dotdrop/requirements.txt ./dotdrop.sh install
   ```

6. Open a new shell. From then on, `dotdrop install` installs any missing tools
   and deploys the dotfiles.

`bootstrap.sh` copies upstream's current `dotdrop.sh` over the committed one and
does nothing else, because `config.yaml` exists. If upstream has changed the
wrapper, `dotdrop.sh` then shows as modified in `git status`, just as each
dotdrop run's submodule autoupdate can leave `dotdrop` modified.

### Roles and profiles

Each host sets one profile in `DOTDROP_PROFILE`. A role profile installs tools;
a host profile combines roles.

| Profile | Kind | Contents |
| --- | --- | --- |
| `terminal` | role | Every host, no root. rustup, pixi, uv and atuin (official installers); bat, eza, fd, ripgrep and cargo-update (cargo); pandoc and jq (pixi); nbdime, tldr, ruff and pre-commit (uv); z.sh, direnv and tpm. Deploys all dotfiles. |
| `compute` | role | No root. mrtrix3 and ANTs (pixi). |
| `admin` | role | Root, Debian or Ubuntu. System packages through `apt-get`, including the build tools `make`, `perl`, `pkg-config` and `libssl-dev`, and ansible (uv). |
| `cluster` | host | `terminal` + `compute` |
| `laptop` | host | `admin` + `terminal` |
| `workstation` | host | `admin` + `terminal` + `compute` |

A host that needs only the basics uses `terminal` directly. The role contents
are in `setup/roles/`.

Installing `admin` starts the openssh-server and xrdp services, which listen
on ports 22 (password login enabled) and 3389.

### Day-to-day use

* `dotdrop install` runs the installer for each role, then deploys the dotfiles.
  A tool already on `PATH` is never reinstalled or replaced, so a rerun with
  nothing missing installs nothing and asks for no password.
* `DOTFILES_SKIP_ROLES=1 dotdrop install` redeploys the dotfiles without running
  the installers.
* `setup/install.sh --role terminal --dry-run` shows what a role would install.
* `setup/install.sh --upgrade` updates the Rust toolchain (`rustup update`), the
  cargo, pixi and uv tools, and atuin (`atuin update`, only for an atuin that its
  own installer installed).

### Migrating an existing host

The old `debian` and `debian_cuda` profiles no longer exist. Set
`DOTDROP_PROFILE` in `~/.bash_profile` to one of the profiles above. Tools that
are already installed count as present and are left alone.

## Special Thanks

These configurations were largely taken from or based on the work of others, and I will do my best to give credit where credit is due. So, special thanks to:

* [dotdrop](https://github.com/deadc0de6/dotdrop)
* [direnv](https://direnv.net/)

bash:

* <https://unix.stackexchange.com/a/36874>
* <https://unix.stackexchange.com/a/541352>
* <https://serverfault.com/a/204320> and <http://psung.blogspot.com/2008/05/copying-directory-trees-with-rsync.html>
for `copydirstruct` rsync trick.
* <https://stackoverflow.com/a/13864829> and <https://devhints.io/bash#conditionals>
for making repeat guard variables in `.bashrc` and `.bash_profile[_public]`.

konsole:

* <https://superuser.com/a/1292459/764678> for instructions on setting up Ctrl+Backspace
in Konsole

conda:

* <https://gist.github.com/ocefpaf/863fc5df6ed8444378fbb1211ad8feb1>
* <https://www.anaconda.com/understanding-and-improving-condas-performance/>
* <https://docs.conda.io/projects/conda/en/latest/user-guide/tasks/manage-channels.html>

git:

* <https://github.com/alexkaratarakis/gitattributes>
* <https://www.davidlaing.com/2012/09/19/customise-your-gitattributes-to-become-a-git-ninja/>
* <https://github.com/github/gitignore>
* <https://gist.github.com/octocat/9257657>
* <https://dev.to/michi/handy-git-aliases-5ag3>
* <https://stackoverflow.com/a/18782415>
* <https://github.com/direnv/direnv/wiki/Git>

vim:

* <https://github.com/nickjj/dotfiles/blob/master/.vimrc>
* <https://github.com/plasticboy/vim-markdown#syntax-extensions>
* <http://ethanschoonover.com/solarized>
* <https://vim.fandom.com/wiki/All_folds_open_when_opening_a_file>

tmux:

* <https://github.com/tmux-plugins/tpm>
* <https://github.com/tmux-plugins/tmux-sensible>
* <https://github.com/tmux-plugins/tmux-prefix-highlight>
* <https://github.com/tmux-plugins/tmux-pain-control>
* <https://github.com/tmux-plugins/tmux-copycat>
* <https://github.com/tmux-plugins/tmux-yank>
* <https://github.com/tmux-plugins/vim-tmux-focus-events>
* <https://github.com/roxma/vim-tmux-clipboard>
* <https://www.hamvocke.com/blog/a-guide-to-customizing-your-tmux-conf/>
* <https://unix.stackexchange.com/a/320496>

direnv:

* <https://dreisbach.us/articles/a-favorite-development-tool-direnv/>
* <https://github.com/direnv/direnv/issues/73>
* <https://github.com/direnv/direnv/wiki/Python#anaconda>

python:

* <https://ljvmiranda921.github.io/notebook/2018/06/21/precommits-using-black-and-flake8/>
for `pyproject.toml` and `.flake8` config files.

jupyterserver:

* <https://github.com/jupyterlab/jupyterlab/issues/9461> for a breakdown of jupyterlab 3.0 compatible extensions
* <https://github.com/jupyter/docker-stacks> for wonderful jupyter server dockerfiles
* <https://gitlab.com/nvidia/container-images/cuda> for base images containing CUDA and CuDNN
* <https://github.com/krassowski/python-language-server> and <https://github.com/krassowski/jupyterlab-lsp> for the jupyter language server extension
