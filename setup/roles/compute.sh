# shellcheck shell=bash
# Role: compute. No root. Sourced by setup/install.sh.
# mrtrix3 comes from its own channel; its dependencies come from conda-forge.
pixi_tool mrtrix3 --channel mrtrix3 --channel conda-forge --bin mrconvert
pixi_tool ants    --bin antsRegistration
