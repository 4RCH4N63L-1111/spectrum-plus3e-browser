#!/usr/bin/env python3
"""End-to-end tests.  [+3e ROM ...] tests run the genuine +3e v1.43 ROMs against emulated SD cards (mmc = ZXMMC, dvm =
DivMMC) and IDE hard disks (div = divIDE, sm8 = simple 8-bit
interface, zxc = ZXCF with one card or ZXCF+ with two, zxa = ZXATASP); [model] tests run the +3 v4.1 ROMs with a model of the IDEDOS calls, for awkward cases; the rest are plain +3."""
import os, shutil, sys, tempfile, threading, traceback
from concurrent.futures import ThreadPoolExecutor
HERE = os.path.dirname(os.path.abspath(__file__)); ROOT = os.path.dirname(HERE)
sys.path[:0] = [HERE, ROOT, os.path.join(ROOT, "tools")]
import build, plus3
from bench import Bench
SHOTS = os.path.join(ROOT, "screenshots"); os.makedirs(SHOTS, exist_ok=True)
FILES, SYM = build.browser_files()

def prog(msg, auto=10, extra=(), pad=0):
    body = plus3.basic([(10, 'BORDER 2: PAPER 7: INK 0: CLS : PRINT "%s"' % msg), *extra])
    if pad: body += plus3.basic_line(9000, "REM " + "x" * pad)
    return plus3.header(body, 0, 0x8000 if auto is None else auto, len(body))
CODE = plus3.header(bytes(range(256)), 3, 40000)
GAMES = [("HELLO.BAS", prog("HELLO RUNS")), ("NOAUTO.BAS", prog("NOAUTO RUNS", None)), ("SCREEN.BIN", CODE),
         ("README.TXT", b"just text\r\n" * 20), ("TRAP.Z80", bytes(5000)),
         ("ARRAY.DAT", plus3.header(bytes(50), 1)),
         ("TWOPART", prog("PART ONE", 10, [(20, 'LOAD "PART2.BIN" CODE 40000: IF PEEK 40005=5 THEN PRINT "PART TWO OK"')])), ("PART2.BIN", CODE)]

def mkdsk(d, extra=()):
    p = os.path.join(d, "t.dsk"); open(p, "wb").write(plus3.dsk(FILES + list(extra))); return p
def mkide(d, parts, extra=""):
    """parts: (unit, number, type, name, files)"""
    i = os.path.join(d, "ide"); os.makedirs(i)
    with open(i + "/parts.txt", "w") as f:
        f.write(extra)
        for u, n, t, name, fs in parts:
            f.write("%d %d %d %s\n" % (u, n, t, name)); os.makedirs("%s/%d.%d" % (i, u, n), exist_ok=True)
            for fn, data in fs: open("%s/%d.%d/%s" % (i, u, n, fn), "wb").write(data)
    return i
def card(d, extra=""):
    one = lambda n: [("%s.BAS" % n, prog(n + " RUNS"))]
    return mkide(d, [(0, 0, 1, "PLUSIDEDOS", []), (0, 1, 3, "Games", GAMES), (0, 2, 2, "swap1", []), (0, 3, 3, "Arcade", one("ARC")),
                     (0, 5, 3, "Adventures", one("ADV")), (0, 6, 255, "", []), (1, 0, 1, "PLUSIDEDOS", []), (1, 1, 3, "Second card", one("SEC"))], extra)
def boot(dsk, ide=None):
    b = Bench(dsk, ide); assert b.wait("Loader"), "no menu"; b.frames(20); b.key("~"); ready(b, 8000); return b
BUSY = ("Reading", "Checking", "Looking", "Saving", "Loading")
def ready(b, limit=4000):
    old = None                       # two identical idle screens: one alone can be caught half drawn
    for _ in range(0, limit, 6):
        b.frames(6); t = b.text()
        if "X exit" in t[23] and not any(w in t[21] for w in BUSY) and t == old: return
        old = t
    raise AssertionError("browser not ready:\n" + "\n".join(b.text()))
def names(b): return [r[1:13].strip() for r in b.text()[4:20] if r.strip()]
def drive(b): return b.text()[2].rstrip()
def selected(b):
    for _ in range(30):              # the bar is off for a moment while a list is redrawn
        s = next((i for i in range(16) if b.attr(4 + i) == 0x68), None)
        if s is not None: return s
        b.frames(1)
def pick(b, name):
    for _ in range(40):
        s = selected(b)
        if b.text()[4 + s][1:13].replace(" ", "") == name: return
        b.key("A")
    raise AssertionError("cannot select " + name)
def small(b): return [r.rstrip() for r in b.small(SYM["font6"])]
def small_sel(b): a = b.mem(0x5800, 768); r = [k for k in range(32) if a[(4 + k % 16) * 32 + k // 16 * 16:][:16] == b"\x68" * 16]; eq((len(r), a[128:640].count(0x68)), (1, 16)); return r[0]
def eq(a, b): assert a == b, "got %r, wanted %r" % (a, b)
LISTED = ["HELLO   .BAS", "NOAUTO  .BAS", "TRAP    .Z80", "TWOPART"]

def t_floppy_lists_only_programs(d):
    b = boot(mkdsk(d, GAMES)); eq(names(b), ["DISK"] + LISTED); b.png(SHOTS + "/floppy.png")
def t_floppy_launch(d):
    b = boot(mkdsk(d, GAMES)); pick(b, "HELLO.BAS"); b.key(" "); assert b.wait("HELLO RUNS"), b.text()
    eq(b.word(0x5CB2), 65367)
def t_floppy_two_part(d):
    b = boot(mkdsk(d, GAMES)); pick(b, "TWOPART"); b.key("~"); assert b.wait("PART TWO OK"), b.text()
def t_floppy_no_autostart(d):
    b = boot(mkdsk(d, GAMES)); pick(b, "NOAUTO.BAS"); b.key(" "); assert b.wait("NOAUTO RUNS"), b.text()
    b.frames(50); assert any("0 OK" in r for r in b.text()), b.text()
def t_floppy_no_autostart_38k(d):
    big = prog("BIG RUNS", None, pad=38000); b = boot(mkdsk(d, [("BIG.BAS", big)])); pick(b, "BIG.BAS"); b.key(" ")
    assert b.wait("BIG RUNS", 6000), b.text(); b.frames(50); assert any("0 OK" in r for r in b.text())
    n = len(big) - 128; eq(b.mem(b.word(0x5C53), n), big[128:])
def t_floppy_38k_autostart(d):
    b = boot(mkdsk(d, [("BIG.BAS", prog("BIG RUNS", 10, pad=38000))])); pick(b, "BIG.BAS"); b.key(" "); assert b.wait("BIG RUNS", 6000), b.text()
def t_plain_plus3_refuses_z80(d):
    b = boot(mkdsk(d, GAMES)); pick(b, "TRAP.Z80"); b.key(" "); b.frames(10); assert "+3e ROMs" in b.text()[21], b.text()[21]
def t_ram_disk_and_missing_b(d):
    b = boot(mkdsk(d)); b.key("P"); ready(b)
    assert "RAM disk" in drive(b), drive(b); assert "No programs" in b.text()[21], b.text()[21]
def t_exit_to_basic(d):
    b = boot(mkdsk(d)); b.key("X"); assert b.wait("STOP statement"), b.text(); eq(b.word(0x5CB2), 65367)
    b.key("~"); b.frames(60); b.key("^"); b.frames(100)
def t_model_mounts_and_swaps(d):
    b = boot(mkdsk(d), card(d)); eq(drive(b), " C: Games               1 of  6"); eq(names(b), LISTED)
    s = b.state(); eq((s["maps"], s["unmaps"]), (2, 0))
    seen = [drive(b)[4:20].strip()]; lists = [names(b)]
    for _ in range(5): b.key("P"); ready(b); seen.append(drive(b)[4:20].strip()); lists.append(names(b))
    eq(seen, ["Games", "Arcade", "Adventures", "Second card", "Floppy disk", "RAM disk"])
    eq(lists[1:5], [["ARC     .BAS"], ["ADV     .BAS"], ["SEC     .BAS"], ["DISK"]])
    b.key("P"); ready(b); eq(drive(b), " C: Games               1 of  6"); eq(names(b), LISTED)
    b.key("O"); ready(b); assert "RAM disk" in drive(b)
    eq(b.state()["permanent"], 0); assert b.state()["unmaps"] >= 2
def t_model_keeps_users_mapping(d):
    b = boot(mkdsk(d), card(d, "map K 0 5\n")); t = b.text(); b.key("D"); b.frames(10); r = b.text()
    assert any("K: Adventures" in x and "shown" in x for x in r), r
def t_model_launch(d):
    b = boot(mkdsk(d), card(d)); b.key("P"); ready(b); b.key(" "); assert b.wait("ARC RUNS"), b.text(); b.png(SHOTS + "/launched.png")
def t_model_launch_swapped_in(d):
    b = boot(mkdsk(d), card(d)); [(b.key("P"), ready(b)) for _ in range(3)]; b.key(" "); assert b.wait("SEC RUNS"), b.text()
def t_model_default_drive_follows(d):
    b = boot(mkdsk(d), card(d)); pick(b, "TWOPART"); b.key(" "); assert b.wait("PART TWO OK"), b.text(); eq(b.mem(0x5B79, 1), b"C")
def t_model_no_autostart(d):
    b = boot(mkdsk(d), card(d)); pick(b, "NOAUTO.BAS"); b.key(" "); assert b.wait("NOAUTO RUNS"), b.text()
def t_model_z80_reaches_SPECTRUM(d):
    """the +3 ROM has no SPECTRUM f$, so check that line 80 is reached with the right name"""
    b = boot(mkdsk(d), card(d)); pick(b, "TRAP.Z80"); b.key(" "); b.frames(400)
    eq((b.mem(32771, 1)[0], b.mem(32773, b.mem(32772, 1)[0])), (2, b"C:TRAP.Z80")); eq(b.word(0x5C45), 80)
def t_model_z80_on_floppy_message(d):
    b = boot(mkdsk(d, GAMES), card(d)); b.key("O"); ready(b); b.key("O"); ready(b); pick(b, "TRAP.Z80"); b.key(" "); b.frames(10)
    assert "to the SD card" in b.text()[21], b.text()[21]
def t_model_hide_and_remember(d):
    dsk = mkdsk(d); ide = card(d); b = boot(dsk, ide); b.key("D"); b.frames(10); b.key("H"); b.key("A"); b.key("A"); b.key(" ")
    r = b.text(); assert "hidden" in r[4] and "hidden" in r[6] and "hidden" not in r[5], r
    b.key("D"); ready(b); assert "Arcade" in drive(b), drive(b); b.key("P"); ready(b); assert "Second card" in drive(b), drive(b)
    b.cmd("save " + dsk); b.close(); b = boot(dsk, ide); assert "Arcade" in drive(b), drive(b)
    b.key("D"); b.frames(10); b.key("H"); b.key("D"); ready(b); assert "Games" in drive(b) or "Arcade" in drive(b)
    b.key("O"); ready(b); assert "Games" in drive(b), drive(b)
def t_model_hide_everything(d):
    b = boot(mkdsk(d), card(d)); b.key("D"); b.frames(10)
    for _ in range(6): b.key("H"); b.key("A")
    b.key("D"); ready(b); assert "All drives are hidden" in b.text()[21], b.text(); b.key(" "); b.key("P"); b.key("A"); ready(b)
    b.key("D"); b.frames(10); b.key("H"); b.key("D"); ready(b); assert "Games" in drive(b), drive(b)
def t_model_joysticks(d):
    for up, down, left, right, fire in ("43125", "98670"):
        sub = os.path.join(d, fire); os.makedirs(sub); b = boot(mkdsk(sub), card(sub)); eq(selected(b), 0); b.key(down); b.key(down); eq(selected(b), 2)
        b.key(up); eq(selected(b), 1); b.key(up); b.key(right); ready(b); assert "Arcade" in drive(b); b.key(left); ready(b); assert "Games" in drive(b)
        b.key(fire); assert b.wait("HELLO RUNS"), b.text(); b.close()
def t_model_cursor_keys(d):
    b = boot(mkdsk(d), card(d)); b.key("^6"); eq(selected(b), 1); b.key("^7"); eq(selected(b), 0)
    b.key("^8"); ready(b); assert "Arcade" in drive(b); b.key("^5"); ready(b); assert "Games" in drive(b), drive(b)
def t_model_define_keys(d):
    dsk = mkdsk(d); ide = card(d); b = boot(dsk, ide); b.key("K"); b.frames(10)
    b.key("5", gap=15); assert "in use" in b.text()[21], b.text()[21]
    for k in "TGVJ": b.key(k, gap=15)
    b.key("T", gap=15); assert "in use" in b.text()[21]; b.png(SHOTS + "/keys.png"); b.key("$", gap=15); ready(b)
    def check(b):
        b.key("G"); eq(selected(b), 1); b.key("T"); eq(selected(b), 0); b.key("A"); eq(selected(b), 0); b.key("J"); ready(b); assert "Arcade" in drive(b); b.key("V"); ready(b); assert "Games" in drive(b)
    check(b); b.cmd("save " + dsk); b.close(); b = boot(dsk, ide); check(b); b.key("$"); assert b.wait("HELLO RUNS"), b.text()
def t_model_long_directory(d):
    fs = [("G%03d.BAS" % i, prog("GAME %03d" % i)) for i in range(200)] + [("X%03d.BIN" % i, CODE) for i in range(60)]
    b = boot(mkdsk(d), mkide(d, [(0, 1, 3, "Lots", fs)])); eq(b.word(SYM["count"]), 200); got = []
    for _ in range(199): got.append(b.text()[4 + selected(b)][1:5]); b.key("A", 8, 4)
    got.append(b.text()[4 + selected(b)][1:5]); eq(got, ["G%03d" % i for i in range(200)]); b.key("A"); eq(b.word(SYM["sel"]), 199)
    b.key("Q", 400); eq(b.word(SYM["sel"]) < 100, True); b.key(" ")
def t_model_full_directory(d):
    fs = [("F%03d" % i, prog("F")) for i in range(512)]
    b = boot(mkdsk(d), mkide(d, [(0, 1, 3, "Full", fs)])); eq(b.word(SYM["count"]), 512)
def t_sna_label_and_messages(d):
    fs = [("ASNA.BAS", prog("X")), ("GAME.SNA", bytes(5000)), ("GAME.SNB", bytes(500)), ("GAME.Z80", bytes(5000)), ("SNA", prog("Y"))]; b = boot(mkdsk(d, fs)); n = names(b)
    eq(n, ["ASNA    .BAS", "DISK", "GAME    .SNA", "GAME    .Z80", "SNA"]); eq([r[17:24].strip() for r in b.text()[4:9]], ["BASIC", "BASIC", "SNA", "Z80", "BASIC"])
    pick(b, "GAME.SNA"); b.key(" "); b.frames(10); assert "Snapshots need the +3e" in b.text()[21], b.text()[21]; b.close()
    b = boot(mkdsk(d, fs), card(d)); b.key("O"); ready(b); b.key("O"); ready(b); pick(b, "GAME.SNA"); b.key(" "); b.frames(10); assert "Copy snapshots" in b.text()[21], b.text()[21]
def t_model_small_font(d):
    """two columns; every file can be reached, and the bar is always on the right one"""
    sz = lambda i: 1 + i * 3 % 37; fs = [("F%03d%s" % (i, (".BAS", ".Z80", "")[i % 3]), prog("F%03d RUNS" % i, pad=sz(i) * 1000)) for i in range(100)] + [("ZBIG.BAS", bytes(300000)), ("ZHUGE.Z80", bytes(300000))]
    b = boot(mkdsk(d), mkide(d, [(0, 1, 3, "Lots", fs)])); n = b.word(SYM["count"]); eq(n, 101); [b.key("A") for _ in range(20)]; b.key("F"); ready(b)
    want = [" F%03d    %s%s  %3dK" % (i, " " if i % 3 == 2 else ".", ("BAS", "Z80", "   ")[i % 3], (len(fs[i][1]) + 1023) // 1024) for i in range(100)] + [" ZHUGE   .Z80  255K+"]
    eq(small(b), want[:32]); eq(small_sel(b), 20)
    for i in list(range(21, n)) + [n - 1] + list(range(n - 2, -1, -1)) + [0]:
        b.key("A" if b.word(SYM["sel"]) < i or i == n - 1 else "Q"); b.frames(25 if b.word(SYM["sel"]) % 16 in (0, 15) else 2); eq(b.word(SYM["sel"]), i); eq(small(b)[small_sel(b)], want[i])
    for _ in range(37): b.key("A")
    b.frames(30); b.key("F"); ready(b); eq(names(b)[selected(b)], "F037    .Z80"); b.key("F"); ready(b); eq(small(b)[small_sel(b)], want[37]); b.key("A"); b.key("A"); eq(small_sel(b) >= 16, True); b.key(" "); assert b.wait("F039 RUNS", 6000), b.text()
def t_model_small_font_is_remembered(d):
    dsk = mkdsk(d, GAMES); b = boot(dsk); eq(names(b), ["DISK"] + LISTED); b.key("F"); ready(b); w = [r[1:13].strip() for r in small(b) if r]; eq(w, ["DISK"] + LISTED); assert not b.text()[21].strip(), b.text()[21]
    b.cmd("save " + dsk); b.close(); b = boot(dsk); eq([r[1:13].strip() for r in small(b) if r], w); b.key("D"); b.frames(12); eq(rows(b)[0][1:], ("Floppy disk", "shown")); b.key("D"); ready(b); eq(small_sel(b), 0)
    b.key("K"); b.frames(10)
    for k in "WSOP ": b.key(k)
    ready(b); b.key("S"); eq(small_sel(b), 1); b.key("F"); ready(b); eq(names(b)[selected(b)], LISTED[0]); b.cmd("save " + dsk); b.close(); b = boot(dsk); eq(names(b), ["BROWSER", "DISK"][1:] + LISTED)
def t_model_small_font_every_character(d):
    """each character is drawn as designed wherever it lands, and no two look alike"""
    b = boot(mkdsk(d, GAMES)); g = b.mem(SYM["font6"], 384); eq(len({g[i * 6:i * 6 + 6] for i in range(64)}), 64); assert all(not x & 7 for x in g); b.close()
    cs = [c for c in "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789#$@^_{}~'`&+-"]; fs = [("".join(cs[(i + k) % len(cs)] for k in range(8)) + ".BAS", prog("X")) for i in range(len(cs))]
    b = boot(mkdsk(d), mkide(d, [(0, 1, 3, "Chars", fs)])); b.key("F"); ready(b); up = {ord(c): chr(ord(c) - 32) for c in "`{|}~"}
    eq([r[1:13] for r in small(b)], [n.translate(up) for n, _ in sorted(fs)][:32])
def t_model_small_font_empty_list(d):
    b = boot(mkdsk(d), mkide(d, [(0, 1, 3, "Empty", [])])); a = b.text()[21]; assert "No programs" in a, a; b.key("F"); ready(b); eq(b.text()[21], a); eq("".join(small(b)), "")
def t_model_twenty_partitions(d):
    b = boot(mkdsk(d), mkide(d, [(0, i + 1, 3, "Part %d" % i, [("P%d" % i, prog("P%d RUNS" % i))]) for i in range(20)], "limit 16\n"))
    for i in range(20): assert "Part %d " % i in drive(b) and names(b) == ["P%d" % i], (i, drive(b), names(b), b.text()[21]); b.key("P"); ready(b)
    assert "Floppy" in drive(b)

# ---- the genuine +3e v1.43 ROMs, with SD cards that those ROMs formatted and filled themselves ----
P3E = os.environ.get("PLUS3E_ROMS", os.path.join(ROOT, "roms"))
ALL = ("mmc", "dvm", "div", "sm8", "zxc", "zxa"); IFACES = [i for i in ALL if os.path.exists("%s/%sen3e0.rom" % (P3E, i))]
T = threading.local()                    # T.i is the interface this thread is testing
SETS = {}
class Cards:
    """the two ready-made cards or hard disks for the interface being tested"""
    def __getitem__(self, k): return SETS[T.i][k]
CARDS = Cards()
def bench3e(dsk, sds):
    b = Bench(dsk, roms="%s/%sen3e" % (P3E, T.i), sd=sds, divmmc=T.i == "dvm", hdif={"div": 1, "sm8": 2, "zxc": 3, "zxa": 4}.get(T.i, 0))
    if T.i != IFACES[0]: b.png = lambda *a: None      # one set of screenshots is enough
    assert b.wait("Loader"), b.text(); b.frames(20); return b

def snapcode(colour):
    """store the registers it starts with and the top of page memory at 9000, then count for ever"""
    src = """ org $8000
 ld ($9000),hl
 ld ($9002),de
 ld ($9004),bc
 ld ($9006),sp
 ld a,($C000)
 ld ($9008),a
 ld a,%d
 out ($FE),a
 ld hl,$5800
 ld de,$5801
 ld bc,767
 ld (hl),%d
 ldir
loop: ld hl,($900A)
 inc hl
 ld ($900A),hl
 jr loop
""" % (colour, colour * 8)
    import z80asm; return z80asm.Asm().run(src)
def squash(d):
    o = bytearray(); i = 0
    while i < len(d):
        n = 1
        while i + n < len(d) and n < 255 and d[i + n] == d[i]: n += 1
        if n >= 5 or (d[i] == 0xED and n >= 2): o += bytes([0xED, 0xED, n, d[i]]); i += n
        else:
            o.append(d[i]); i += 1
            if d[i - 1] == 0xED and i < len(d): o.append(d[i]); i += 1       # a byte after a lone ED is never packed
    return bytes(o)
def sna(colour, big):
    """the same machine state as z80() makes, as a 48K or 128K .SNA"""
    h = bytearray(27); h[0] = 0x3F; h[9:11] = b"\x78\x56"; h[11:13] = b"\xbc\x9a"; h[13:15] = b"\x34\x12"; h[15:17] = b"\x3a\x5c"; h[21:23] = b"\xff\x00"; h[25] = 1
    b2 = bytearray(snapcode(colour).ljust(16384, b"\0")); bank = lambda n: bytes([0xA0 + n]) + bytes(16383)
    if not big: h[23:25] = b"\xfe\xaf"; b2[0x2FFE:0x3000] = b"\x00\x80"; return bytes(h) + bytes(16384) + bytes(b2) + bytes([0x55]) + bytes(16383)      # PC is on the stack
    h[23:25] = b"\x00\xb0"; return bytes(h) + bytes(16384) + bytes(b2) + bank(3) + b"\x00\x80\x13\x00" + b"".join(bank(n) for n in (0, 1, 4, 6, 7))
def z80(colour, version):
    h = bytearray(30); h[0:2] = b"\x00\xff"; h[2:4] = b"\x34\x12"; h[4:6] = b"\x78\x56"; h[8:10] = b"\x00\xb0"; h[10] = 0x3F; h[12] = 0x20
    h[13:15] = b"\xbc\x9a"; h[23:25] = b"\x3a\x5c"; h[29] = 1
    b2 = snapcode(colour).ljust(16384, b"\0"); b5 = bytes(16384); top = bytes([0x55]) + bytes(16383)
    if version == 1: h[6:8] = b"\x00\x80"; return bytes(h) + squash(b5 + b2 + top) + b"\0\xed\xed\0"
    x = bytearray(54); x[0:2] = b"\x00\x80"; x[2] = 4; x[3] = 0x13; out = bytes(h) + b"\x36\0" + bytes(x)      # v3, 128K, page 3 at C000
    for pg in range(8):
        d = squash({2: b2, 5: b5}.get(pg, bytes([0xA0 + pg]) + bytes(16383))); out += len(d).to_bytes(2, "little") + bytes([pg + 3]) + d
    return out

def dos_run(d, dsk_files, lines, sds):
    """autorun a BASIC program on the +3e, answering Y to everything, and write the cards back"""
    p = os.path.join(d, "setup.dsk"); open(p, "wb").write(plus3.dsk([("DISK", plus3.program([(i * 10 + 10, l) for i, l in enumerate(lines + ["PRINT '\"ALL DONE\"", "GO TO %d" % (len(lines) * 10 + 20)])], 10))] + dsk_files))
    b = bench3e(p, sds); b.key("~")
    for _ in range(1500):
        b.frames(20); t = b.text()
        if any("(Y/N)" in r for r in t): b.key("Y")
        if any("ALL DONE" in r for r in t): break
        assert not any(", %d0:" % i in t[23] and "OK" not in t[23] for i in range(99)), t
    else: raise AssertionError(t)
    for i, c in enumerate(sds): b.savecard(i, c)
    b.close()
def make_cards(d):
    sds = [os.path.join(d, "sd0.img"), os.path.join(d, "sd1.img")]
    for c in sds: open(c, "wb").truncate(48 << 20)
    put = lambda part, fs: ['MOVE "C:" IN "%s"' % part] + ['COPY "A:%s" TO "C:%s"' % (n, n) for n, _ in fs] + ['MOVE "C:" OUT']
    games = [g for g in GAMES if g[0] != "TRAP.Z80"] + [("SNAP48.Z80", z80(4, 1)), ("SNAP128.Z80", z80(5, 3))]
    one = lambda n: [(n + ".BAS", prog(n + " RUNS"))]
    many = [("G%02d.BAS" % i, prog("GAME %02d" % i)) for i in range(50)]
    dos_run(d, games, ["FORMAT TO 0,31", 'NEW DATA "Games",16', 'NEW EXP "swap1",1', 'NEW DATA "Arcade",4', 'NEW DATA "Adventures",4', 'NEW DATA "Many",4'] + put("Games", games), sds)
    dos_run(d, one("ARC") + one("ADV") + one("SEC"), ["FORMAT TO 1,15", 'NEW DATA "1>Second card",8'] + put("Arcade", one("ARC")) + put("Adventures", one("ADV")) + put("1>Second card", one("SEC")), sds)
    dos_run(d, many, put("Many", many), sds)
    for f in [("SNAP48.SNA", sna(4, False))], [("SNAP128.SNA", sna(5, True))]: dos_run(d, f, put("Games", f), sds)      # too big to share a floppy
    SETS[T.i] = sds
RLIST = ["HELLO   .BAS", "NOAUTO  .BAS", "SNAP128 .SNA", "SNAP128 .Z80", "SNAP48  .SNA", "SNAP48  .Z80", "TWOPART"]
def boot3e(dsk, iface=None, sds=None): b = bench3e(dsk, list(CARDS) if sds is None else sds); b.key("~"); ready(b, 8000); return b
def both(f): return lambda d: f(d, T.i)
def walk(b, n):
    seen = []
    for _ in range(n): seen.append((drive(b)[4:20].strip(), names(b))); b.key("P"); ready(b)
    return seen

@both
def t_real3e_mounts_every_partition(d, i):
    b = boot3e(mkdsk(d), i); b.png(SHOTS + "/browser.png"); w = walk(b, 7)
    eq([x[0] for x in w], ["Games", "Arcade", "Adventures", "Many", "Second card", "Floppy disk", "RAM disk"])
    eq(w[0][1], RLIST); eq([w[k][1] for k in (1, 2, 4)], [["ARC     .BAS"], ["ADV     .BAS"], ["SEC     .BAS"]]); eq(len(w[3][1]), 16)
    eq((drive(b)[4:20].strip(), names(b)), ("Games", RLIST))
@both
def t_real3e_launch_each_partition(d, i):
    for k, want in enumerate(("HELLO RUNS", "ARC RUNS", "ADV RUNS", "GAME 00", "SEC RUNS")):
        b = boot3e(mkdsk(d), i); [(b.key("P"), ready(b)) for _ in range(k)]; b.key("0"); assert b.wait(want), (k, b.text()); b.close()
@both
def t_real3e_two_part_game(d, i):
    b = boot3e(mkdsk(d), i); pick(b, "TWOPART"); b.key(" "); assert b.wait("PART TWO OK"), b.text()
@both
def t_real3e_no_autostart(d, i):
    b = boot3e(mkdsk(d), i); pick(b, "NOAUTO.BAS"); b.key(" "); assert b.wait("NOAUTO RUNS"), b.text(); b.frames(50); assert any("0 OK" in r for r in b.text()), b.text()
def snap(d, i, name, top, shot=None):
    b = boot3e(mkdsk(d), i); pick(b, name); b.key(" ")
    for _ in range(200):
        b.frames(10)
        if b.word(0x900A) and b.mem(0x9000, 4) == b"\x78\x56\xbc\x9a": break
    else: raise AssertionError((b.state(), b.text()))
    eq(b.mem(0x9000, 9), b"\x78\x56\xbc\x9a\x34\x12\x00\xb0" + bytes([top])); n = b.word(0x900A); b.frames(5); assert b.word(0x900A) != n
@both
def t_real3e_z80_48k_runs(d, i): snap(d, i, "SNAP48.Z80", 0x55)
@both
def t_real3e_z80_128k_runs(d, i): snap(d, i, "SNAP128.Z80", 0xA3)
@both
def t_real3e_sna_48k_runs(d, i): snap(d, i, "SNAP48.SNA", 0x55)
@both
def t_real3e_sna_128k_runs(d, i): snap(d, i, "SNAP128.SNA", 0xA3)
def t_real3e_drives_started_from_sd(d):
    """nothing in the floppy drive: DISK and BROWSER.BIN copied to the card, as the README says"""
    sds = [os.path.join(d, "a.img")]; open(sds[0], "wb").truncate(32 << 20); fs = FILES[1:] + [("BROWSE", FILES[0][1]), ("HELLO.BAS", prog("HELLO RUNS"))]
    dos_run(d, fs, ["FORMAT TO 0,15", 'NEW DATA "Boot",8', 'MOVE "C:" IN "Boot" ASN'] + ['COPY "A:%s" TO "C:%s"' % (n, n if n != "BROWSE" else "DISK") for n, _ in fs] + ['LOAD "C:" ASN'], sds)
    b = bench3e(None, sds); b.key("~"); ready(b, 8000)
    eq((drive(b)[1:3], names(b)), ("C:", ["DISK", "HELLO   .BAS"])); b.key("D"); b.frames(10); b.key("A"); b.key("H"); b.key("D"); ready(b)
    b.savecard(0, sds[0]); b.close(); b = bench3e(None, sds); b.key("~"); ready(b, 8000)
    b.key("D"); b.frames(10); r = b.text(); assert "hidden" in r[5] and "hidden" not in r[4], r; b.key("D"); ready(b)
    pick(b, "HELLO.BAS"); b.key("5"); assert b.wait("HELLO RUNS"), b.text()
def t_real3e_no_card(d):
    b = boot3e(mkdsk(d), sds=[]); eq([x[0] for x in walk(b, 2)], ["Floppy disk", "RAM disk"])
def t_real3e_unformatted_card(d):
    p = os.path.join(d, "x.img"); open(p, "wb").truncate(16 << 20); b = boot3e(mkdsk(d), sds=[p]); eq(walk(b, 2)[0][0], "Floppy disk")
def t_real3e_hide_joystick_and_keys(d):
    b = boot3e(mkdsk(d)); b.key("D"); b.frames(10); b.png(SHOTS + "/drives.png"); b.key("0"); b.key("8"); b.key("8"); b.key("0"); b.key("D"); ready(b)
    assert "Arcade" in drive(b), drive(b); b.key("7"); ready(b); assert "Many" in drive(b), drive(b)
    for _ in range(20): b.key("3")
    eq(b.word(SYM["sel"]), 20); b.key("5"); assert b.wait("GAME 20"), b.text()

@both
def t_real3e_small_font(d, i):
    b = boot3e(mkdsk(d), i); b.key("F"); ready(b); eq([r[1:13].strip() for r in small(b) if r], RLIST); [(b.key("P"), ready(b)) for _ in range(3)]; b.frames(30); b.png(SHOTS + "/small.png")
    eq([r[1:8] for r in small(b)], ["G%02d    " % k for k in range(32)]); [b.key("A") for _ in range(33)]; b.frames(30); eq((small(b)[0][1:4], small(b)[small_sel(b)][1:4]), ("G16", "G33")); b.key(" "); assert b.wait("GAME 33"), b.text()

# ---- creating, deleting and formatting partitions ----
def settle(b, *want):
    """wait for the drives screen to show one of these in its message line"""
    for _ in range(600):
        b.frames(5); m = b.text()[21]
        if any(w in m for w in want): b.frames(3); return m
    raise AssertionError((want, b.text()))
def typ(b, s):
    for c in s: b.key(("^" + c) if c.isupper() else {" ": " ", "\n": "~"}.get(c, c.upper()), 5, 5)
def blank(d, maxp=15, mb=32, name="c.img", start=("FORMAT TO 0,%d",), more=()):
    c = os.path.join(d, name); open(c, "wb").truncate(mb << 20); dos_run(d, [], [start[0] % maxp] + list(more), [c]); return c
def image(b, d, n=0):
    p = os.path.join(d, "out.img"); b.savecard(n, p); return open(p, "rb").read()
def drives(b): b.key("D"); b.frames(12); return rows(b)
def rows(b): return [(r[1], r[4:20].strip(), r[21:].strip()) for r in b.text()[4:20] if r.strip()]
def goto(b, name):
    for _ in range(20):
        r = [x[1] for x in rows(b)]; k = r.index(name) - selected(b)
        if not k: return
        b.key("A" if k > 0 else "Q")
    raise AssertionError(name)
def create(b, name, size): b.key("N"); settle(b, "Name:"); typ(b, name + "\n"); settle(b, "Size"); typ(b, size + "\n"); return settle(b, "created", "room", "used", "error")

def t_real3e_create_matches_NEW_DATA(d):
    """sixteen partitions, 1MB to 16MB, made by the browser and by the ROM: the two cards must be identical"""
    rom = os.path.join(d, "rom"); os.makedirs(rom); want = blank(rom, 31, 160, more=['NEW DATA "Part %d",%d' % (n, n) for n in range(1, 17)])
    c = blank(d, 31, 160); b = boot3e(mkdsk(d), sds=[c]); drives(b)
    for n in range(1, 17): assert "created" in create(b, "Part %d" % n, str(n)), n
    a, w = image(b, d), open(want, "rb").read(); bad = [i for i in range(0, len(a), 512) if a[i:i + 512] != w[i:i + 512]]; eq(bad, [])
    assert a != open(c, "rb").read()
@both
def t_real3e_create_then_use(d, i):
    c = blank(d); b = boot3e(mkdsk(d), i, [c]); drives(b); assert "created" in create(b, "New Games", ""); eq(rows(b)[0], ("C", "New Games", "shown"))
    open(c, "wb").write(image(b, d)); b.close(); fs = [("HELLO.BAS", prog("HELLO RUNS"))]
    dos_run(d, fs, ['MOVE "C:" IN "New Games"', 'COPY "A:HELLO.BAS" TO "C:HELLO.BAS"'], [c])
    b = boot3e(mkdsk(d), i, [c]); eq(names(b), ["HELLO   .BAS"]); b.key(" "); assert b.wait("HELLO RUNS"), b.text()
def t_real3e_delete_matches_MOVE_BIN(d):
    c = blank(d, more=['NEW DATA "One",2', 'NEW DATA "Two",3', 'NEW DATA "Three",4']); rom = os.path.join(d, "r.img"); shutil.copy(c, rom); dos_run(d, [], ['MOVE "Two" BIN'], [rom])
    b = boot3e(mkdsk(d), sds=[c]); drives(b); goto(b, "Two"); b.key("E"); settle(b, "Y or N"); b.png(SHOTS + "/delete.png"); assert "DELETE Two" in b.text()[20]; b.key("Y"); settle(b, "deleted")
    eq([r[1] for r in rows(b)], ["One", "Three", "Floppy disk", "RAM disk"]); eq(image(b, d) == open(rom, "rb").read(), True)
    assert "created" in create(b, "Two", "3"); eq(sorted(r[1] for r in rows(b)[:3]), ["One", "Three", "Two"])
@both
def t_real3e_format_empties_only_that_one(d, i):
    b = boot3e(mkdsk(d), i); drives(b); goto(b, "Adventures"); b.key("F"); settle(b, "Y or N"); b.key("Y"); settle(b, "formatted"); goto(b, "Games"); b.key("F"); settle(b, "Y or N"); b.key("Y"); settle(b, "formatted")
    eq(rows(b)[0], ("C", "Games", "shown")); b.key("D"); ready(b); w = dict(walk(b, 7)); eq([len(w[k]) for k in ("Games", "Arcade", "Adventures", "Many", "Second card")], [0, 1, 0, 16, 1])
    old, new = open(CARDS[0], "rb").read(), image(b, d); ch = [k for k in range(0, len(old), 256) if old[k:k + 256] != new[k:k + 256]]      # sm8 sectors are 256-byte aligned
    assert 2 <= len(ch) <= 128 and all(new[k:k + 256] == b"\xe5" * 256 for k in ch), ch
    sds = [os.path.join(d, "a.img"), CARDS[1]]; open(sds[0], "wb").write(new); sds[1] = shutil.copy(CARDS[1], os.path.join(d, "b.img"))
    dos_run(d, [("AGAIN", prog("AGAIN RUNS"))], ['MOVE "C:" IN "Games"', 'COPY "A:AGAIN" TO "C:AGAIN"'], sds); b.close()
    b = boot3e(mkdsk(d), i, sds); eq(names(b), ["AGAIN"]); b.key(" "); assert b.wait("AGAIN RUNS"), b.text()
def t_real3e_only_Y_wipes(d):
    b = boot3e(mkdsk(d)); drives(b)
    for cmd in "EF":
        for no in ("N", "0", "5", "~", " ", "^ "): b.key(cmd); settle(b, "Y or N"); b.key(no); settle(b, "Nothing was changed")
    for keys in ("^1", "~"): b.key("N"); settle(b, "Which card"); b.key("1"); settle(b, "Name:"); b.key(keys); settle(b, "Nothing was changed")
    for what in ("Floppy disk", "RAM disk"): goto(b, what); b.key("E"); settle(b, "Only for SD"); b.key("F"); settle(b, "Only for SD")
    eq(image(b, d) == open(CARDS[0], "rb").read(), True); eq(image(b, d, 1) == open(CARDS[1], "rb").read(), True); eq(len(rows(b)), 7)
def t_real3e_create_errors(d):
    c = blank(d, 15, 16, more=['NEW DATA "Games",4']); b = boot3e(mkdsk(d), sds=[c]); drives(b)
    assert "already used" in create(b, "games", "2"), b.text()[21]; assert "room" in create(b, "Big", "16"), b.text()[21]
    b.key("N"); settle(b, "Name:"); typ(b, "Ab"); b.key("^0"); typ(b, "c\n"); settle(b, "Size"); typ(b, "17\n"); settle(b, "1 to 16"); typ(b, "0\n"); b.frames(10); typ(b, "3\n"); settle(b, "created")
    eq(rows(b)[1][1], "Ac")
def t_real3e_create_on_second_card(d):
    b = boot3e(mkdsk(d)); drives(b); b.key("N"); settle(b, "Which card"); b.key("2"); settle(b, "Name:"); typ(b, "Extra\n"); settle(b, "Size"); typ(b, "2\n"); settle(b, "created")
    eq([r[1] for r in rows(b)][4:6], ["Second card", "Extra"]); eq(image(b, d) == open(CARDS[0], "rb").read(), True)
def t_real3e_refuses_unformatted_or_missing_card(d):
    p = os.path.join(d, "x.img"); open(p, "wb").truncate(16 << 20); b = boot3e(mkdsk(d), sds=[p]); drives(b); b.key("N"); settle(b, "FORMAT TO"); eq(any(image(b, d)), False); b.close()
    b = boot3e(mkdsk(d), sds=[]); drives(b); b.key("N"); settle(b, "No card")
def t_plain_plus3_has_no_partitions(d):
    b = boot(mkdsk(d)); drives(b); b.key("N"); settle(b, "need the +3e"); b.key("E"); settle(b, "Only for SD")
def t_real3e_protects_its_own_partition(d):
    c = blank(d); dos_run(d, FILES[1:] + [("BROWSE", FILES[0][1])], ['NEW DATA "Boot",4', 'MOVE "C:" IN "Boot" ASN', 'COPY "A:BROWSER.BIN" TO "C:BROWSER.BIN"', 'COPY "A:BROWSE" TO "C:DISK"', 'LOAD "C:" ASN'], [c])
    b = bench3e(None, [c]); b.key("~"); ready(b, 8000); drives(b)
    for k in "EF": b.key(k); settle(b, "running from it")
    eq(image(b, d) == open(c, "rb").read(), True)
def t_real3e_deleted_name_is_not_hidden_later(d):
    c = blank(d, more=['NEW DATA "One",2', 'NEW DATA "Two",2']); b = boot3e(mkdsk(d), sds=[c]); drives(b); goto(b, "Two"); b.key("H"); eq(rows(b)[1][2], "hidden")
    b.key("E"); settle(b, "Y or N"); b.key("Y"); settle(b, "deleted"); eq(selected(b), 1); eq([r[1] for r in rows(b)], ["One", "Floppy disk", "RAM disk"]); create(b, "Two", "2"); eq(rows(b)[1][1:], ("Two", "shown"))
def t_model_old_settings_with_new_command_keys(d):
    """the first version allowed F, E and N as movement keys"""
    cfg = b"P3EB1" + bytes([12, 8, 26, 25, 35, 0]) + bytes(501); b = boot(mkdsk(d, [("BROWSER.CFG", cfg)]), card(d)); b.key("A"); eq(selected(b), 1); b.key("Q"); eq(selected(b), 0)

def rename(b, old, new): goto(b, old); b.key("R"); settle(b, "New name:"); typ(b, new + "\n"); return settle(b, "renamed", "used", "error", "Nothing")
@both
def t_real3e_rename_matches_MOVE_FOR(d, i):
    """one mounted partition and one that is not; their files must still be there and run"""
    sds = [shutil.copy(c, os.path.join(d, os.path.basename(c))) for c in CARDS]; b = boot3e(mkdsk(d), i, sds); drives(b)
    assert "renamed" in rename(b, "Arcade", "Shoot em ups 99"); b.png(SHOTS + "/renamed.png"); assert "renamed" in rename(b, "Adventures", "Text")
    eq([r[1] for r in rows(b)][:3], ["Games", "Shoot em ups 99", "Text"]); a = image(b, d)
    dos_run(d, [], ['MOVE "Arcade" FOR "Shoot em ups 99"', 'MOVE "Adventures" FOR "Text"'], sds); eq(a == open(sds[0], "rb").read(), True)
    b.key("D"); ready(b); w = dict(walk(b, 3)); eq((w["Shoot em ups 99"], w["Text"]), (["ARC     .BAS"], ["ADV     .BAS"])); b.key("O"); ready(b); b.key(" "); assert b.wait("ADV RUNS"), b.text()
def t_real3e_rename_refusals_and_capitals(d):
    b = boot3e(mkdsk(d)); drives(b); assert "already used" in rename(b, "Arcade", "gAMES"); assert "Nothing" in rename(b, "Arcade", "")
    b.key("R"); settle(b, "New name:"); typ(b, "Oops"); b.key("^ "); settle(b, "Nothing"); goto(b, "Floppy disk"); b.key("R"); settle(b, "Only for SD")
    eq(image(b, d) == open(CARDS[0], "rb").read(), True); assert "renamed" in rename(b, "Games", "gAMES"); eq(rows(b)[0][1], "gAMES")
    assert "renamed" in rename(b, "Second card", "Arcade"), "the same name is fine on another card"
def t_real3e_renamed_drive_stays_hidden(d):
    dsk = mkdsk(d); c = blank(d, more=['NEW DATA "One",2', 'NEW DATA "Two",2']); b = boot3e(dsk, sds=[c]); drives(b); goto(b, "Two"); b.key("H"); assert "renamed" in rename(b, "Two", "Three")
    open(c, "wb").write(image(b, d)); b.cmd("save " + dsk); b.close(); b = boot3e(dsk, sds=[c]); eq([(r[1], r[2]) for r in drives(b)][:2], [("One", "shown"), ("Three", "hidden")])
def t_real3e_rename_own_partition(d):
    c = blank(d); dos_run(d, FILES[1:] + [("BROWSE", FILES[0][1])], ['NEW DATA "Boot",4', 'MOVE "C:" IN "Boot" ASN', 'COPY "A:BROWSER.BIN" TO "C:BROWSER.BIN"', 'COPY "A:BROWSE" TO "C:DISK"', 'LOAD "C:" ASN'], [c])
    for _ in range(2):                  # it must still start from the card afterwards
        b = bench3e(None, [c]); b.key("~"); ready(b, 8000); n = drives(b)[0][1]
        assert "renamed" in rename(b, n, n + "x"); open(c, "wb").write(image(b, d)); b.close()
    eq(n, "Bootx")

def run(t, i=None):
    d = tempfile.mkdtemp(prefix="p3e-"); T.i = i
    try: t(d); return None
    except Exception: return traceback.format_exc(limit=-2)
    finally: shutil.rmtree(d, ignore_errors=True)
if __name__ == "__main__":
    only = [a[8:] for a in sys.argv[1:] if a.startswith("--iface=")]; pick_ = [a for a in sys.argv[1:] if not a.startswith("--")]
    found = [(n, f) for n, f in list(globals().items()) if n.startswith("t_") and (not pick_ or any(a in n for a in pick_))]
    use = [i for i in IFACES if not only or i in only]; real = [t for t in found if "real3e" in t[0]]
    for i in ALL:
        if real and i not in IFACES: print("SKIPPED the +3e %s tests: no %sen3e*.rom in %s" % (i, i, P3E))
    tests = [(n, f, None) for n, f in found if "real3e" not in n] + [(n, f, i) for i in use for n, f in real]
    cards = tempfile.mkdtemp(prefix="p3e-cards-")
    def prepare(i): T.i = i; os.makedirs(os.path.join(cards, i)); make_cards(os.path.join(cards, i))
    with ThreadPoolExecutor(max(1, min(6, (os.cpu_count() or 2) - 2))) as ex:
        if real: list(ex.map(prepare, use))
        res = list(ex.map(lambda t: run(t[1], t[2]), tests))
    for (n, _, i), r in zip(tests, res): print("%s  %s" % ("FAIL" if r else "ok  ", n[2:].replace("model_", "[model] ").replace("real3e_", "[+3e ROM %s] " % i).replace("_", " ")) + ("\n" + r if r else ""))
    shutil.rmtree(cards, ignore_errors=True); bad = sum(r is not None for r in res); print("%d passed, %d failed" % (len(res) - bad, bad)); sys.exit(bad > 0)
