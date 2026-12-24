#!/usr/bin/env python3
"""test-pi-eeprom.py — pi-eeprom.py's read, verify and write against a simulated 24-series EEPROM (make pitest).

No Pi, no clip, no box: a stand-in for smbus2 plays the chip, as a 24-series part behaves. A write's address
wraps within the chip's page, a write-protected chip ignores writes, and a contended bus gives reads that vary.
pi-eeprom.py runs as it is, with its own device block. It runs a second time with a variant of that block whose
image is shorter than the chip, as a box that keeps settings past its image has. Prints PASS or FAIL; exit 0 or 1.
"""
import importlib.util, io, os, random, re, sys, tempfile, types
from contextlib import redirect_stdout

HERE = os.path.dirname(os.path.abspath(__file__))
SCRIPT = sys.argv[1] if len(sys.argv) > 1 else os.path.join(HERE, "pi-eeprom.py")   # another copy, to test that one


class Chip:
    """A 24-series EEPROM: `size` bytes, `page`-byte write pages, at `addr`."""
    def __init__(self, size, page, addr, fill=0xFF):
        self.mem, self.page, self.addr = bytearray([fill] * size), page, addr
        self.protected = self.noisy = False
        self.writes = 0

    def write(self, data):
        off, body = (data[0] << 8) | data[1], data[2:]
        self.writes += 1
        if self.protected:
            return
        base = off - off % self.page
        for k, b in enumerate(body):   # the address wraps within the page, as the chip's does
            self.mem[(base + (off + k) % self.page) % len(self.mem)] = b

    def read(self, off, n):
        out = bytes(self.mem[(off + k) % len(self.mem)] for k in range(n))
        if self.noisy:
            out = bytes([out[0] ^ random.randrange(1, 256)]) + out[1:]
        return out


def smbus_for(chip):
    """A stand-in smbus2 module whose bus holds `chip`."""
    m = types.ModuleType("smbus2")

    class Msg:
        def __init__(self, addr, kind, data=None, n=0):
            self.addr, self.kind, self.data, self.n, self.got = addr, kind, data, n, b""
        def __iter__(self):
            return iter(self.got)

    class msgs:
        @staticmethod
        def write(addr, data): return Msg(addr, "w", data=list(data))
        @staticmethod
        def read(addr, n): return Msg(addr, "r", n=n)

    class SMBus:
        def __init__(self, n): pass
        def __enter__(self): return self
        def __exit__(self, *a): return False
        def i2c_rdwr(self, *ms):
            if any(x.addr != chip.addr for x in ms):
                raise OSError(121, "Remote I/O error")
            if len(ms) == 1:
                chip.write(ms[0].data)
            else:
                w, r = ms
                r.got = chip.read((w.data[0] << 8) | w.data[1], r.n)

    m.SMBus, m.i2c_msg = SMBus, msgs
    return m


def load(source, chip, name):
    """pi-eeprom.py's code (`source`) as a module, its smbus2 the stand-in for `chip`."""
    sys.modules["smbus2"] = smbus_for(chip)
    path = os.path.join(WORK, name + ".py")
    with open(path, "w") as f:
        f.write(source)
    spec = importlib.util.spec_from_file_location(name, path)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def run(mod, *args):
    """Run the script with `args`; (exit code, what it printed). A sys.exit with a message is 1, as Python's is; an
    exception the script doesn't catch is 1 too, with its name and message printed."""
    sys.argv = ["pi-eeprom.py", *args]
    out = io.StringIO()
    code = 0
    with redirect_stdout(out):
        try:
            mod.main()
        except SystemExit as e:
            code = e.code if isinstance(e.code, int) else (0 if e.code is None else 1)
            if isinstance(e.code, str):
                print(e.code)
        except Exception as e:
            code = 1
            print(f"the script raised {type(e).__name__}: {e}")
    return code, out.getvalue()


FAILS = []
def check(ok, what, detail=""):
    if not ok:
        FAILS.append(what)
        print(f"FAIL  {what}" + (f": {detail.strip()[-300:]}" if detail else ""))


def cases(source, label):
    """Every case, on the script `source` (its device block read from it)."""
    probe = load(source, Chip(16, 16, 0x51), label + "_probe")
    size, image_len, page, addr = probe.SIZE, probe.IMAGE_LEN, probe.PAGE, probe.ADDR
    image = bytes([0xC2]) + bytes(random.randrange(256) for _ in range(image_len - 1))
    img = os.path.join(WORK, f"{label}.bin")
    with open(img, "wb") as f:
        f.write(image)
    kept = bytes(random.randrange(256) for _ in range(size - image_len))   # what the box keeps past the image

    def fresh(chip_page=page):
        c = Chip(size, chip_page, addr)
        c.mem[image_len:] = kept
        return c

    # A write: the image on the chip, the rest of the chip as it was, a backup of the whole chip beside the image.
    c = fresh()
    mod = load(source, c, label + "_w")
    before = set(os.listdir(WORK))
    code, out = run(mod, "write", img, "--yes")
    check(code == 0 and "VERIFY OK" in out, f"{label}: write", out)
    check(bytes(c.mem[:image_len]) == image, f"{label}: the image is on the chip")
    check(bytes(c.mem[image_len:]) == kept, f"{label}: the bytes past the image are left alone")
    backups = [n for n in set(os.listdir(WORK)) - before if n.startswith("eeprom-backup-")]
    check(len(backups) == 1 and os.path.getsize(os.path.join(WORK, backups[0])) == size,
          f"{label}: one backup of the whole chip", " ".join(backups))

    # verify: OK on the written chip; one byte changed in the image's range FAILs.
    code, out = run(mod, "verify", img)
    check(code == 0 and "VERIFY OK" in out, f"{label}: verify after a write", out)
    c.mem[image_len // 2] ^= 0xFF
    code, out = run(mod, "verify", img)
    check(code == 1 and "VERIFY FAILED" in out, f"{label}: verify finds a changed byte", out)

    # read: the whole chip.
    dump = os.path.join(WORK, f"{label}-dump.bin")
    code, out = run(mod, "read", dump)
    check(code == 0 and open(dump, "rb").read() == bytes(c.mem), f"{label}: read gives the whole chip", out)

    # A write-protected chip: refused after the first page, one write sent, the chip as it was.
    c = fresh(); c.protected = True
    was = bytes(c.mem)
    code, out = run(load(source, c, label + "_p"), "write", img, "--yes", "--no-backup")
    check(code == 1 and "first page did not verify" in out and c.writes == 1 and bytes(c.mem) == was,
          f"{label}: a write-protected chip stops after the first page", out)

    # A contended bus: refused before any write.
    c = fresh(); c.noisy = True
    code, out = run(load(source, c, label + "_n"), "write", img, "--yes", "--no-backup")
    check(code == 1 and "refusing to write" in out and c.writes == 0, f"{label}: a contended bus is refused", out)

    # An image of the wrong length: refused before any write.
    c = fresh()
    short = os.path.join(WORK, f"{label}-short.bin")
    with open(short, "wb") as f:
        f.write(image[:-1])
    code, out = run(load(source, c, label + "_s"), "write", short, "--yes", "--no-backup")
    check(code == 1 and c.writes == 0, f"{label}: an image of the wrong length is refused", out)

    # A chip whose page is larger than PAGE takes the image as well; one whose page is smaller wraps the first
    # page, and the check after it stops the write there.
    c = fresh(page * 2)
    code, out = run(load(source, c, label + "_l"), "write", img, "--yes", "--no-backup")
    check(code == 0 and bytes(c.mem[:image_len]) == image, f"{label}: a chip with larger pages", out)
    if page >= 2:
        c = fresh(page // 2)
        code, out = run(load(source, c, label + "_m"), "write", img, "--yes", "--no-backup")
        check(code == 1 and "first page did not verify" in out and c.writes == 1,
              f"{label}: a chip with smaller pages stops after the first page", out)

    # No chip at the address: refused.
    c = fresh(); c.addr = addr + 1
    code, out = run(load(source, c, label + "_a"), "write", img, "--yes", "--no-backup")
    check(code == 1 and c.writes == 0, f"{label}: no chip at the address is refused", out)
    return size, image_len, page


def main():
    global WORK
    random.seed(2412)
    source = open(SCRIPT).read()
    block = re.search(r"^# =====.*?\n(.*?)^# =====", source, re.S | re.M)
    if not block:
        print("test-pi-eeprom: FAIL (no device block in pi-eeprom.py)")
        return 1
    with tempfile.TemporaryDirectory() as WORK:
        # The script as it is.
        size, image_len, page = cases(source, "own")
        # A variant: the image a quarter of the chip shorter, rounded to a page, as a box with settings past it.
        part = (size - size // 4) // page * page
        variant = re.sub(r"^IMAGE_LEN=.*$", f"IMAGE_LEN={part}", source, count=1, flags=re.M)
        if variant == source:
            print("test-pi-eeprom: FAIL (no IMAGE_LEN= in the device block)")
            return 1
        cases(variant, "partial")
    if FAILS:
        print(f"test-pi-eeprom: FAIL ({len(FAILS)} cases)")
        return 1
    print(f"test-pi-eeprom: PASS (write, verify, read and five refusals, on a {size}-byte chip with {page}-byte "
          f"pages: the image whole ({image_len} bytes) and a shorter one ({part}), the bytes past it kept)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
