"""Python side of the bench: press keys, read the screen as text, take PNG screenshots."""
import os, subprocess
from PIL import Image
HERE = os.path.dirname(os.path.abspath(__file__))
ROMS = os.environ.get("PLUS3_ROMS", os.path.join(HERE, "..", "..", "zxdeprotect", "roms", "plus3-41-"))
FONT = {}
def _font():
    r = open(ROMS + "3.rom", "rb").read()
    for c in range(32, 128): FONT.setdefault(r[0x3D00 + (c - 32) * 8:0x3D08 + (c - 32) * 8], chr(c))
ROWS = ["^ZXCV", "ASDFG", "QWERT", "12345", "09876", "POIUY", "~LKJH", " $MNB"]

class Bench:
    def __init__(self, dsk=None, ide=None, roms=None, sd=(), divmmc=False):
        if not FONT: _font()
        a = [os.path.join(HERE, "bench"), roms or ROMS] + (["--dsk", dsk] if dsk else []) + (["--ide", ide] if ide else [])
        for i, p in enumerate(sd): a += ["--sd%d" % i, p]
        if divmmc: a += ["--divmmc", "1"]
        self.p = subprocess.Popen(a, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
    def cmd(self, s, reply=True):
        self.p.stdin.write(s + "\n"); self.p.stdin.flush()
        return self.p.stdout.readline().strip() if reply else None
    def frames(self, n): self.cmd("frames %d" % n)
    def mem(self, a, n): return bytes.fromhex(self.cmd("mem %d %d" % (a, n)))
    def word(self, a): return int.from_bytes(self.mem(a, 2), "little")
    def key(self, ks, hold=6, gap=6):
        """hold the keys in ks together ('^' caps, '$' symbol, '~' enter), then let go"""
        for k in ks:
            r = next(i for i, x in enumerate(ROWS) if k in x); self.cmd("down %d %d" % (r, ROWS[r].index(k)), False)
        self.frames(hold); self.cmd("up", False); self.frames(gap)
    def text(self):
        s = self.mem(0x4000, 6912); out = []
        for y in range(24):
            row = ""
            for x in range(32):
                g = bytes(s[(y & 24) << 8 | i << 8 | (y & 7) << 5 | x] for i in range(8))
                row += FONT.get(g) or FONT.get(bytes(b ^ 255 for b in g)) or "#"
            out.append(row)
        return out
    def attr(self, y, x=1): return self.mem(0x5800 + y * 32 + x, 1)[0]
    def wait(self, want, limit=3000, step=10):
        for _ in range(0, limit, step):
            if any(want in r for r in self.text()): return True
            self.frames(step)
        return False
    def png(self, path, scale=2):
        self.cmd("shot " + path + ".ppm"); im = Image.open(path + ".ppm"); im.load()
        im.resize((320 * scale, 240 * scale), Image.NEAREST).save(path); os.remove(path + ".ppm")
    def state(self):
        v = self.cmd("state").split(); return dict(pc=int(v[0], 16), rom=int(v[1]), maps=int(v[3]), unmaps=int(v[4]), refused=int(v[5]), permanent=int(v[6]))
    def close(self): self.p.stdin.close(); self.p.wait()
