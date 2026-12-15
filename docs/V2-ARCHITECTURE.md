# V2 | A programmable I/O engine

**Design draft, revision 0.1** · December 14, 2026

The first goal is to run the V1 pretend sensor as a program. Replace the program
and the same circuit should produce a different response. The engine knows
about pins, bits, clocks and branches. Only the program knows the command,
response, bit order and number of bits.

Start with [the 20-word program](../programs/spi_sensor.hex). Run the
[Python model](../test/v2_model.py) from the repository root with
`python3 test/v2_model.py`. This is an executable specification. The [V2 verification guide](../test/V2-TESTING.md)
covers the RTL, assembler, serial loader and physical trial.

## What replaces the V1 state machine?

In V1, RECEIVE, RESPOND and WAIT_CS decide which logic runs. In V2 a 5-bit
program counter (PC) chooses one of 32 words. A decoder turns that word into
register updates on each rising system clock edge. The next address usually
equals PC + 1. WAIT can hold it still and a branch can replace it.

```text
                 +-------------------+
host writes ---> | 32 x 16-bit store | <-------------- PC
while stopped    +---------+---------+                  ^
                           | word                       |
                           v                            |
P[7:0] -> 2 FFs -> synchronized inputs -> decode -> next PC
                           |                |   ^
                           v                v   |
                      shift S <-----> counter, equal flag, delay
                        |  |
                        |  +--> report latch, one-cycle strobe
                        v
                 output data + enable -> guard / reset mask -> P[7:0]
```

There is one system clock. SCLK is an input signal. Assume a combinational
instruction read and one instruction per rising edge unless it stalls. The
first implementation can use a small register array with 512 storage bits.
Measure its area and the PC-to-decode timing path before deciding whether to
change the memory. A synchronous memory would change this timing model.

| State | Width | Purpose |
|---|---:|---|
| PC | 5 | Address 0 through 31, wrapping at 31 |
| S | 8 | Shared shift register and immediate data |
| count | 8 | Remaining loop iterations |
| equal | 1 | Result of the last CMP |
| delay | 8 | Remaining DELAY cycles, zero when idle |
| pins, oe | 8 each | Registered pin values and drive enables |
| data, done | 8 + 1 | Last REPORT value and one-clock pulse |
| running | 1 | Set by START, cleared by reset, STOP or HALT |
| guard | 5 | Enable, required level and three-bit pin number |
| meta, sync | 8 each | Two input sampling stages, plus a two-cycle validity check |

REPORT lets the V1 testbench observe the command through rx_data and rx_done.
After REPORT the program can reuse S to transmit the reply. No receive FIFO
is assumed. Keep done internal for simulation initially.

## Instruction set

Every word is 16 bits. Bits 15..12 select the opcode. Only the indicated
operand bits matter. Encode unused bits as zero. All operations use the old
register values and commit together on a rising clock edge. Unless specified,
advance the PC, clear done and retain the other registers. A completed WAIT
uses one cycle and a taken branch has no extra cycle or delay slot.

| Hex op | Assembly | Operand bits | Effect |
|---|---|---|---|
| 0 | HALT | none | Stop, release all pins and clear working state |
| 1 | WAIT p,b | 2..0 pin, 3 level | Hold PC until sync[p] equals b |
| 2 | IN p | 2..0 pin | Shift S left and insert sync[p] at bit 0 |
| 3 | OUT p | 2..0 pin | Drive old S[7] on p, enable p, shift S left with zero fill |
| 4 | DRIVE p,b | 2..0 pin, 3 value, 4 enable | Write value and enable for p. Enable 0 releases p |
| 5 | SET k | 7..0 | S gets k |
| 6 | COUNT n | 7..0 | Load count with 1 through 255 |
| 7 | LOOP a | 4..0 | Decrement count, branch to a if the new count is nonzero |
| 8 | CMP k | 7..0 | Set equal if S equals k, otherwise clear equal |
| 9 | JNE a | 4..0 | Jump to a when equal is clear |
| A | JMP a | 4..0 | Jump to a unconditionally |
| B | DELAY n | 7..0 | Occupy exactly n clocks including issue, 1 through 255 |
| C | REPORT | none | Copy S into data and assert done for this cycle |

D through F, COUNT 0, DELAY 0 and LOOP with an empty counter behave as HALT.
DELAY loads n minus one on its first cycle and counts down on subsequent
cycles. Advance when the resulting value is zero. DRIVE uses enable 1 in the
example program. Encode a release as 0x4000 OR the pin number.
For example, 0x1009 means WAIT for pin 1 high. The 1 in the high nibble
selects WAIT, bit 3 requests high, and bits 2..0 select pin 1.

## SPI sensor program

Configure the guard for P0 low. Connect P0 to active-low CS, P1 to SCLK,
P2 to MOSI and P3 to MISO. Leave all other pins released. The corresponding
Tiny Tapeout signals are uio_in, uio_out and uio_oe.

| PC (decimal) | Program behavior |
|---|---|
| 0–1 | Drive MISO low and set the counter to eight |
| 2–5 | Wait for low then high, shift in MOSI and loop |
| 6–12 | Report the command, compare with 0x01, load 0xA5 or zero and count eight |
| 13–16 | Wait for low, shift out a bit, wait for high and loop |
| 17–19 | Wait for the last falling edge, drive zero and park until deselection |

**Why two waits?** A high SCLK level lasts about 50 system clocks. Repeating
WAIT for high alone would read the same bit repeatedly. Waiting for low first
forces the loop to observe a new high phase. This also avoids requiring a
one-cycle edge event to arrive during a particular instruction. Pulses shorter
than the time needed to reach and execute a WAIT can still be missed.

**Why a guard?** A controller can stop SCLK halfway through a byte. A program
stalled waiting for the next edge cannot run a CS check. The optional guard
can interrupt any instruction, including WAIT or DELAY. Disable it for an
independent waveform generator such as a UART transmitter.

## Execution priority and safe pins

1. Reset or STOP halts execution, clears working state and releases all pins.
   Reset also clears the report latch and invalidates the loaded image. Plan
   for asynchronous assertion and synchronized reset release in the wrapper.
2. START while stopped begins at PC 0 with cleared working state and a
   complete program. Ignore START when already running. Suppress execution
   until two input samples have filled the synchronizers.
3. While running, an inactive synchronized guard holds PC, S, count, delay,
   equal, pins, oe and done at zero. Keep the last report and the program.
   When the guard becomes active, execute word 0 on the next eligible edge.
4. Otherwise execute the selected instruction. HALT clears working state
   and running, retaining data. START can run the image again.

At the pad, allow a registered enable only while running, out of reset,
input samples valid, and both raw and synchronized guard conditions satisfied
(or guard disabled). Raw deselection immediately suppresses drive. Only the
synchronized guard controls sequential execution. Keep the guard pin an input
in firmware. For V1 tests allow 120 ns both before first traffic and between
selections at a 10 ns clock. Short CS gaps may fail to restart the program.

## Timing worked example

Using the Python model, a 10 ns system period, 500 ns SPI half-period and
a 2 ns interval from the eighth SCLK rise to the next system edge gives
the following trace for command 0x01. Times are relative to that SCLK rise.

| Time (ns) | Event |
|---:|---|
| 0 | Controller clocks the final command bit |
| 22 | PC 3 observes synchronized SCLK high |
| 32 | PC 4 shifts in the final MOSI bit |
| 52 | PC 6 reports 0x01 |
| 102 | PC 12 finishes, ready to wait for SCLK low |
| 500 | External SCLK falls |
| 522 | PC 13 observes low |
| 532 | PC 14 drives response bit 7, a one |
| 1000 | Controller samples that one |

The example leaves 468 ns between the model output update and the next
sample. This excludes pad delay, setup time, clock uncertainty and physical
routing. The 100 MHz system clock is a simulation assumption. Confirm it with
synthesis and timing analysis. Unlike V1, this program samples MOSI one
system cycle after WAIT succeeds, so it needs adequate input hold time.
REPORT also comes later than V1. Compare the bytes and the reporting window,
not exact internal cycle numbers.

## Serial loader

Reserve ui_in[0] for serial data, [1] for write strobe, [2] for LOAD and
[3] for START. The loader runs on clk. Use ui_in[4] for active-high STOP. Synchronize controls
and data. Hold data stable around each strobe. A simple first host can keep
each level stable for ten system cycles. LOAD rising stops the core, releases
the pins, invalidates the image and resets the bit index. While LOAD is high,
each synchronized strobe rise accepts one bit. Send five guard bits (enable,
level, pin 2 down to 0), then 32 words in ascending address order, MSB first.
Pad unused words with HALT. On LOAD falling accept exactly 517 bits, reject
short or overlong frames and remain stopped. Start only on a subsequent
START rise with a valid image. The loader must never write during execution.
Use uo_out[7:0] for the report byte. The model abstracts loading as start()
with a complete image and guard. The RTL testbench shifts the assembled frame through the host pins.

## First RTL exercise (optional walkthrough)

Build just the PC and instruction control. Feed a 16-bit instruction directly
from a testbench ROM indexed by PC. Use already synchronized test pins.
Try this three-word loop with the guard disabled.

| Address | Word | Expected behavior |
|---:|---|---|
| 0 | 1001 | Hold here while P1 is high |
| 1 | 1009 | Hold here while P1 is low |
| 2 | A000 | Jump back to address 0 |

With P1 initially low, PC should move to 1 and stay there for as many clocks
as P1 stays low. Raise P1 and watch PC go to 2, then 0, then hold at 0 until
P1 falls. Test a stalled WAIT with the guard enabled and inactive, too.

Then add the shift path, counter, compare and REPORT. Test the example
program, add the actual loader and assembler, then adapt the V1 controller
tests. After a hardware reset the V2 testbench must reload and START before
resuming traffic. The existing V1 abort loop also adds a rising edge just
1 ns before deselection. Treat that as a separate boundary stress test,
since after seven bits this is an eighth edge with ambiguous timing.
Test clean aborts without the extra edge as well. Run early synthesis and
place-and-route once the integrated engine works.
