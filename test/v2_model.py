"""Cycle model for the draft V2 ISA. Run with python3 test/v2_model.py."""
from pathlib import Path

IMAGE = Path(__file__).resolve().parents[1] / "programs" / "spi_sensor.hex"


def load_image():
    words = [int(s, 16) for line in IMAGE.read_text().splitlines()
             if (s := line.partition("//")[0].strip())]
    assert 0 < len(words) <= 32 and all(0 <= w <= 65535 for w in words)
    return words + [0] * (32 - len(words))


class Engine:
    """One tick per system rising edge. Host operations are abstract."""

    def __init__(self):
        self.reset()

    def reset(self):
        self.running = False
        self.meta = self.sync = 0
        self.valid = 0
        self.data = 0
        self.guard = None
        self.restart()

    def restart(self):
        self.pc = self.s = self.count = self.delay = 0
        self.pins = self.oe = 0
        self.done = self.equal = False

    def start(self, words, guard=None):
        assert not self.running and len(words) == 32
        self.mem, self.guard = list(words), guard
        self.restart()
        self.running = True

    def selected(self, pins):
        if self.guard is None:
            return True
        pin, level = self.guard
        return ((pins >> pin) & 1) == level

    def enables(self, raw):
        # Raw guard can suppress pad drive without waiting for a clock.
        return self.oe if (self.running and self.valid == 2 and
                           self.selected(raw) and self.selected(self.sync)) else 0

    def tick(self, raw):
        pins, ready = self.sync, self.valid == 2
        self.sync, self.meta = self.meta, raw
        self.valid = min(self.valid + 1, 2)
        self.done = False
        if not self.running or not ready or not self.selected(pins):
            self.restart()
            return

        word = self.mem[self.pc]
        op, arg = word >> 12, word & 0xFFF
        pin, bit = arg & 7, (arg >> 3) & 1
        mask = 1 << pin
        nxt = (self.pc + 1) & 31
        if op == 0 or op > 12 or (op in (6, 11) and not (arg & 255)) or (
                op == 7 and self.count == 0):
            self.running = False
            self.restart()
            return
        if op == 1:  # WAIT
            if ((pins >> pin) & 1) != bit:
                return
        elif op == 2:  # IN
            self.s = ((self.s << 1) & 255) | ((pins >> pin) & 1)
        elif op == 3:  # OUT
            self.pins = (self.pins & ~mask) | ((self.s >> 7) << pin)
            self.oe |= mask
            self.s = (self.s << 1) & 255
        elif op == 4:  # DRIVE
            self.pins = (self.pins & ~mask) | (bit << pin)
            self.oe = (self.oe & ~mask) | (((arg >> 4) & 1) << pin)
        elif op == 5:  # SET
            self.s = arg & 255
        elif op == 6:  # COUNT
            self.count = arg & 255
        elif op == 7:  # LOOP
            self.count -= 1
            if self.count:
                nxt = arg & 31
        elif op == 8:  # CMP
            self.equal = self.s == (arg & 255)
        elif op == 9:  # JNE
            if not self.equal:
                nxt = arg & 31
        elif op == 10:  # JMP
            nxt = arg & 31
        elif op == 11:  # DELAY
            self.delay = (self.delay or (arg & 255)) - 1
            if self.delay:
                return
        elif op == 12:  # REPORT
            self.data, self.done = self.s, True
        self.pc = nxt


class Controller:
    """External SPI stimulus, with time measured in ns and clk rising at 5 + 10k."""

    def __init__(self, image):
        self.cpu = Engine()
        self.time, self.edge, self.raw = 0, 5, 1
        self.reports = []
        self.image = image
        self.boot()

    def boot(self):
        self.cpu.reset()
        assert self.cpu.data == 0 and self.cpu.enables(self.raw) == 0
        self.wait(120)
        assert not self.cpu.running
        self.cpu.start(self.image, guard=(0, 0))
        self.wait(120)

    def wait(self, ns):
        self.time += ns
        while self.edge < self.time:
            self.cpu.tick(self.raw)
            if self.cpu.done:
                self.reports.append(self.cpu.data)
            self.edge += 10

    def select(self):
        self.reports.clear()
        self.raw = 0
        self.wait(120)
        assert self.cpu.enables(self.raw) == 8

    def deselect(self):
        self.raw = 1
        assert self.cpu.enables(self.raw) == 0
        self.wait(120)
        assert self.cpu.pc == 0 and self.cpu.oe == 0

    def bits(self, value, n=8, half=500):
        result = 0
        for i in range(7, 7 - n, -1):
            self.raw = ((value >> i) & 1) << 2
            self.wait(half)
            assert self.cpu.enables(self.raw) == 8
            sample = self.cpu.pins >> 3
            result = (result << 1) | sample
            self.raw |= 2
            self.wait(half)
            assert self.cpu.pins >> 3 == sample
            self.raw &= ~2
        return result

    def read(self, cmd, half=500, expected=0xA5):
        self.select()
        assert self.bits(cmd, half=half) == 0
        assert self.reports == [cmd]
        response = self.bits(0x96, half=half)
        assert response == (expected if cmd == 1 else 0), (cmd, half, response)
        assert self.bits(1, half=half) == self.bits(0, half=half) == 0
        self.deselect()
        assert self.reports == [cmd] and self.cpu.data == cmd


def main():
    words = load_image()
    bus = Controller(words)
    for half in (500, 507, 517):
        bus.wait(3)
        for cmd in range(256):
            bus.read(cmd, half)
    print("PASS  768 complete reads, including extra bytes and REPORT checks")
    for response in (False, True):
        for n in range(8):
            bus.select()
            if response:
                bus.bits(1)
            bus.bits(0xFF, n)
            bus.deselect()
            assert bus.reports == ([1] if response else [])
            bus.read(1)
    print("PASS  16 partial transfers aborted by CS, each followed by a valid read")
    for response in (False, True):
        bus.select()
        if response:
            bus.bits(1)
        bus.bits(0xFF, 3)
        bus.cpu.reset()
        assert bus.cpu.enables(bus.raw) == 0 and bus.cpu.data == 0
        bus.deselect()
        bus.boot()
        bus.read(1)
    print("PASS  reset mid-command and mid-response, reload and restart")
    # Change only the immediate in SET. No edits to the engine.
    alternate = words.copy()
    alternate[9] = 0x503C
    bus.cpu.reset()
    bus.cpu.start(alternate, guard=(0, 0))
    bus.wait(120)
    bus.read(1, expected=0x3C)
    print("PASS  replacement program returns 0x3C for command 0x01")

    # Independent timing check for a non-SPI program, guard disabled.
    cpu = Engine()
    cpu.start([0x4018, 0xB003, 0x4000, 0] + [0] * 28)
    pcs = []
    for _ in range(8):
        cpu.tick(0)
        pcs.append(cpu.pc)
    assert pcs == [0, 0, 1, 1, 1, 2, 3, 0] and not cpu.running
    assert cpu.enables(0) == 0
    print("PASS  unguarded DRIVE, DELAY 3, release and HALT")


if __name__ == "__main__":
    if not __debug__:
        raise SystemExit("Run with Python assertions enabled (omit -O).")
    main()
