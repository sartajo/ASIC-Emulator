#!/usr/bin/env bash
# Isolated local trial using the installed 6x4 template. Preserve runs/wokwi.
set -euo pipefail
cd "$(dirname "$0")/.."
pdk="${PDK_ROOT:-$HOME/tools/tinytapeout/pdk}"
mkdir -p test/sim_build
build=$(mktemp -d "$PWD/test/sim_build/v2-pnr-XXXXXX")
echo "V2 layout directory: $build"
cp src/io_engine.v src/tt_um_sartajo_emulator.v "$build/"
cp tt/tech/ihp-sg13cmos5l/def/tt_block_6x4_pgvdd.def "$build/"
python3 - "$build" <<'PY'
import json, sys
from pathlib import Path
config = json.loads(Path("src/config.json").read_text())
config.pop("//", None)
config.update(DESIGN_NAME="tt_um_sartajo_emulator",
              VERILOG_FILES=["dir::io_engine.v","dir::tt_um_sartajo_emulator.v"],
              CLOCK_PERIOD=10, DIE_AREA="0 0 1289.28 710.64",
              FP_DEF_TEMPLATE="dir::tt_block_6x4_pgvdd.def",
              VDD_PIN="VPWR", GND_PIN="VGND", RT_MAX_LAYER="Metal4")
(Path(sys.argv[1])/"config.json").write_text(json.dumps(config, indent=2))
PY
docker run --rm --network none --user "$(id -u):$(id -g)" -e HOME=/tmp \
    -v "$build:/design" -v "$pdk:/pdk:ro" -w /design --entrypoint librelane \
    ghcr.io/librelane/librelane:3.1.0.dev3 --manual-pdk --pdk-root /pdk \
    --pdk ihp-sg13cmos5l --run-tag v2 --condensed -j 4 \
    --to OpenROAD.STAPostPNR /design/config.json 2>&1 | tee "$build/build.log"
