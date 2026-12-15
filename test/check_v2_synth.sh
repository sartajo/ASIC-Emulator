#!/usr/bin/env bash
# Optional quick mapping check. Uses the local competition image and PDK.
set -euo pipefail
cd "$(dirname "$0")/.."
build=test/sim_build/v2
mkdir -p "$build"
image=ghcr.io/librelane/librelane:3.1.0.dev3
cells="${PDK_ROOT:-$HOME/tools/tinytapeout/pdk}/ihp-sg13cmos5l/libs.ref/sg13cmos5l_stdcell"
lib=/cells/lib/sg13cmos5l_stdcell_typ_1p20V_25C.lib
top=tt_um_sartajo_emulator
docker_opts=(--rm --network none --user "$(id -u):$(id -g)" -v "$PWD/src:/rtl:ro")
docker run "${docker_opts[@]}" --entrypoint verilator "$image" \
    --lint-only -Wall --top-module "$top" /rtl/io_engine.v "/rtl/$top.v"
docker run "${docker_opts[@]}" -v "$cells:/cells:ro" -v "$PWD/$build:/out" \
    --entrypoint yosys "$image" -p "
    read_verilog /rtl/io_engine.v /rtl/$top.v
    synth -flatten -top $top -noabc
    check -assert
    dfflibmap -liberty $lib
    abc -liberty $lib
    clean
    stat -liberty $lib
    write_verilog -noattr -noexpr -nohex /out/mapped.v
    design -reset
    read_liberty -ignore_miss_func -ignore_miss_dir -ignore_miss_data_latch $lib
    write_verilog -noattr /out/cells_func.v
    " > "$build/synthesis.log"
grep -E 'Chip area|Number of cells| cells$|Warning:' "$build/synthesis.log" | tail -15
python3 tools/v2_asm.py programs/spi_sensor.asm "$build"
# Icarus cannot drive the PDK timing model's delayed_CLK. Use functional
# models generated from the same Liberty file, with no annotated delays.
iverilog -g2012 -s tb_v2_mapped -o "$build/mapped_sim" \
    "$build/cells_func.v" \
    "$build/mapped.v" test/tb_v2_mapped.v
cd "$build"
vvp ./mapped_sim
