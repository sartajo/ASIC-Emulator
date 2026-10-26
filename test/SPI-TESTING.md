# Standalone SPI V1 simulation

Run from the repository root in Ubuntu/WSL (Icarus Verilog required):

```bash
bash test/run_spi.sh
# Optional waveform:
bash test/run_spi.sh +waves
gtkwave test/sim_build/spi/spi.vcd
```

The runner works independently of the Tiny Tapeout example-adder Makefile.
The DUT is src/spi_peripheral.v (module spi_slave).

## Contract

Mode 0, MSB first, active-low CS. Hold CS low for a command byte and a
response byte. Command 0x01 returns 0xA5; other commands return zero.
MISO is zero during the command and any extra bytes. Only one command is
accepted per selection. rx_done pulses for one system clock after the
command; rx_data holds that command until reset or the next completed command.
miso_oe represents pin output enable; the testbench models the released pin.

The system clock period is 10 ns. SPI periods are 1000, 1014, and 1034 ns.
CS setup and intertransaction gaps are 120 ns. These are deliberately slow
learning-test timings, not characterized maximum interface speeds.
CS must remain high long enough for the synchronizer to recognize it.
Reset abort tests deselect/reselect before starting a fresh transaction.

## Coverage

- All 256 commands at three clock alignments/rates.
- Response bit order, command data, completion count and pulse width.
- MISO stability during SCLK high and output release on CS/reset.
- Extra bytes ignored until CS is released.
- Command aborts after 1..7 bits, including deselection with SCLK high.
- Response aborts after 0..7 bits and successful recovery.
- Reset during command and response and successful recovery.
- Clocks ignored while deselected.
- Fatal assertions and a timeout make failures return a nonzero exit status.

Expected result: 786 complete transactions plus abort/reset/idle checks.
This verifies RTL simulation only, not CDC metastability, physical timing,
or the Tiny Tapeout wrapper/layout. The wrapper integration is a later step.
