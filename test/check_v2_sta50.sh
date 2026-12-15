#!/usr/bin/env bash
# Reuse extracted parasitics from check_v2_pnr.sh at the template's 20 ns period.
set -euo pipefail
build=$(realpath "${1:?Pass the V2 layout directory printed by check_v2_pnr.sh}")
pdk="${PDK_ROOT:-$HOME/tools/tinytapeout/pdk}"
state=runs/v2/55-openroad-stapostpnr/state_in.json
test -f "$build/$state"
docker run --rm --network none --user "$(id -u):$(id -g)" -e HOME=/tmp \
    -v "$build:/design" -v "$pdk:/pdk:ro" -w /design --entrypoint librelane \
    ghcr.io/librelane/librelane:3.1.0.dev3 --manual-pdk --pdk-root /pdk \
    --pdk ihp-sg13cmos5l --run-tag sta50 --condensed -j 4 \
    --only OpenROAD.STAPostPNR -i "/design/$state" -c CLOCK_PERIOD=20 /design/config.json
