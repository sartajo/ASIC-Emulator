#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
build=test/sim_build/v2
mkdir -p "$build"
for program in spi_sensor pulse; do
    python3 tools/v2_asm.py "programs/$program.asm" "$build"
done
# Compare all used words with the independently hand-encoded V2 draft.
python3 - "$build" <<'PY'
import sys
from pathlib import Path
reference = [int(s, 16) for l in Path("programs/spi_sensor.hex").read_text().splitlines()
             if (s := l.partition("//")[0].strip())]
actual = [int(s, 16) for s in (Path(sys.argv[1]) / "spi_sensor.hex").read_text().split()]
if actual != reference + [0] * (32 - len(reference)):
    raise SystemExit("Assembled sensor does not match the reference program")
print("PASS  assembled SPI program matches reference and HALT padding")
PY
half_ns=5
if [[ ${1:-} == --50mhz ]]; then
    half_ns=10
    shift
fi
echo "System clock $((500 / half_ns)) MHz"
iverilog -g2012 -Wall -s tb_v2 -Ptb_v2.CLK_HALF_NS="$half_ns" -o "$build/v2_sim" \
    src/io_engine.v src/tt_um_sartajo_emulator.v test/tb_v2.v
cd "$build"
vvp ./v2_sim "$@"
