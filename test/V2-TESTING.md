# V2 verification

Run from the project root in Ubuntu. Python 3.8+ and Icarus Verilog are
sufficient for the main regression. No Python packages are needed.

```bash
bash test/run_v2.sh --50mhz
bash test/run_v2.sh
bash test/run_v2.sh +demo
gtkwave test/sim_build/v2/v2.vcd test/v2.gtkw
```

Each full run (50 MHz with --50mhz, 100 MHz by default) assembles two programs and checks the original SPI listing.
It loads each image through the actual host pins. The demo runs only a
single read and starts dumping after loading, so zoom to the end of the
trace (104 to 121 microseconds). For the first reply bit, zoom further
to 112 to 113.2 microseconds. If the waveform opens at time zero, use
Zoom Full and drag over the last part of the trace.

| Demo time | What to find |
|---|---|
| 104.463 us | CS low, program starts after synchronization |
| 112.083 us | Command bit 0 sampled on the eighth SPI rise |
| 112.135 us | REPORT outputs 01, strobe high for 10 ns |
| 112.583 us | SCLK falls |
| 112.615 us | MISO becomes 1, PC is now 15, S has shifted to 4A |
| 113.083 through 120.083 us | Eight rising edges read 10100101 |
| 120.683 us | CS high, MISO released |

The default demo timing assumes a 10 ns system clock and a 1 us SPI clock. The observed
468 ns from the first MISO update to its sample is an RTL simulation interval.
Physical IO delays and metastability are outside this simulation.

## What the tests exercise

- 768 complete reads cover every command at 500, 507 and 517 ns half-periods.
- 16 interrupted transfers, one high-phase abort, one idle-clock case and
  two resets each get a fresh recovery read. Reset requires reloading.
- Two reads follow a firmware change from A5 to 3C at address 9, yielding
  **790 complete reads**. The image changes without a hardware reset.
- Separate tests cover invalid frame lengths, HALT, restart, STOP, disabling
  the chip, a high-active guard during DELAY and invalid operations.
- An independent pulse program drives P6 high for four clocks and releases
  it. This program has no guard and does not depend on SPI.

The original V1 regression still runs with `bash test/run_spi.sh`. The V2
testbench uses the same bus contract with explicit reloads and clean aborts.
The standalone Python model is available via `python3 test/v2_model.py`.

## Build a program

```bash
python3 tools/v2_asm.py programs/spi_sensor.asm test/sim_build/v2
```

The assembler accepts labels, semicolon comments, decimal or 0x-prefixed
values and P0 through P7. DRIVE P3, Z releases the output. A .guard directive
selects the pin and active level. Omitting it disables the guard. The padded
.hex file contains 32 words. The .bits file is one line of 517 ASCII binary
digits. Send those bits left to right, excluding the newline. The regression
also compares the assembled SPI code with the original hand-encoded listing.
For your own experiments use a different program basename to keep this
reference check meaningful.

## Host and pin connections

The V2 top is **tt_um_sartajo_emulator** in src/tt_um_sartajo_emulator.v.
It instantiates src/io_engine.v. In the local Tiny Tapeout checkout,
the template info.yaml and default make target still select the example adder. Use the dedicated scripts here.

| Input | Meaning |
|---|---|
| ui_in[0] | Serial data, MSB first |
| ui_in[1] | Write strobe, rising edge |
| ui_in[2] | LOAD high for the entire frame |
| ui_in[3] | START on a new rising edge after LOAD returns low |
| ui_in[4] | STOP, active high, keeps the program valid |
| ui_in[7:5] | Unused, drive zero |

With ena high and rst_n released, wait for reset synchronization, then
raise LOAD. Start with strobe low. Send five guard bits then 32 words of
16 bits. The testbench holds data stable for ten system clocks before each
rising strobe and ten more before lowering it. Hold LOAD high another ten
clocks after the final falling strobe, lower LOAD, wait ten clocks and pulse
START. During loading the output pins are released. A load of any length
other than 517 bits invalidates the image. A valid length does not detect
bit errors. STOP and LOAD are synchronized. Reset or loss of ena invalidates
the image. An inactive guard restarts the program at PC 0 while preserving
the report byte. Keep the guard pin configured as an input.

For the sensor, uio[0] through uio[3] are CS, SCLK, MOSI and MISO.
uo_out holds the last REPORT byte. The strobe is internal. The pulse
firmware uses uio[6]. See [the ISA](../docs/V2-ARCHITECTURE.md) for details.

## Optional local physical checks

These scripts require the existing WSL setup with Docker, the pinned
LibreLane image and local IHP CMOS5L PDK. Set PDK_ROOT if it is outside
the setup directory. The layout trial also needs two files from the Tiny Tapeout setup.
Supply them at the paths below before running the layout script.

- `src/config.json` from [the IHP template](https://github.com/TinyTapeout/ttihp-verilog-template/blob/231f26a58b8d2efbab25bef24b29c94362a431a3/src/config.json)
- `tt/tech/ihp-sg13cmos5l/def/tt_block_6x4_pgvdd.def` from [the support tools](https://github.com/TinyTapeout/tt-support-tools/blob/d66cf179e7bc4d296362ab7e2e3b344dc3c4f665/tech/ihp-sg13cmos5l/def/tt_block_6x4_pgvdd.def)

```bash
bash test/check_v2_synth.sh
bash test/check_v2_pnr.sh
# Substitute the directory printed by the previous command.
bash test/check_v2_sta50.sh test/sim_build/v2-pnr-XXXXXX
```

The first command runs Verilator lint, Yosys mapping and a pin-only
post-synthesis functional read. It uses zero-delay cell logic generated
from the typical 1.20 V Liberty file because Icarus cannot drive the
delayed flip-flop inputs in the PDK timing models. It does not check SDF
delays or replace timing analysis.

The placement and routing command creates a unique test/sim_build/v2-pnr-* directory,
copies the V2 sources and template there, and runs through post-route
static timing analysis with LibreLane's generic fallback timing constraints and
a 10 ns clock. The output is separate from runs/wokwi. It stops before
GDS generation, full layout signoff and Tiny Tapeout precheck.

The final command reuses that placement, routing and extracted parasitics
under a 20 ns constraint. Check runs/sta50/final/metrics.json for the
timing results. A successful process exit alone does not certify timing.

## Local trial, December 15, 2026

The 6x4 trial finished with zero detailed-routing DRC errors and zero
reported antenna violations. The tool skipped some unsupported LEF58
enclosure rules. Separate layout signoff is still needed.

| System clock | Worst setup slack | Worst hold slack | Setup / hold violations |
|---|---:|---:|---:|
| 50 MHz | +9.072 ns | +0.098 ns | 0 / 0 |
| 100 MHz | -0.928 ns | +0.098 ns | 12 / 0 |

The 100 MHz setup failures were at the slow 1.08 V, 125 C corner. The
worst path starts at PC bit 1 and ends at the report register for uo_out[3].
Use **50 MHz** as the current implementation target. Both RTL regressions
passed with 790 reads each. Only 50 MHz passed the three-corner post-route
timing check. The generic timing constraints still need a design-specific
review for asynchronous inputs, output enables and resets.
