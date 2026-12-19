#!/usr/bin/env python3
"""Assemble the browser and make dist/p3e-browser.dsk."""
import os, sys
here = os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0, os.path.join(here, "tools"))
import plus3, z80asm

LOADER = [
    (10, "REM +3e BROWSER"),
    (20, "BORDER 0: PAPER 0: INK 7: CLEAR 32767: LOAD \"BROWSER.BIN\" CODE 32768"),
    (30, "LET r= USR 32768: CLEAR 65367"),
    (40, "LET r= PEEK 32771: IF r=0 THEN BORDER 7: PAPER 7: INK 0: CLS : STOP"),
    (50, "LET f$=\"\": FOR i=32773 TO 32772+ PEEK 32772: LET f$=f$+ CHR$ PEEK i: NEXT i"),
    (70, "IF r=1 THEN LOAD f$"),
    (80, "IF r=2 THEN SPECTRUM f$"),
    (90, "IF r=3 THEN RANDOMIZE USR 32793"),
]


def browser_files():
    code, sym = z80asm.assemble(os.path.join(here, "src", "browser.asm"))
    assert sym["varend"] <= sym["CFG"], "code has grown into the settings buffer"
    assert sym["CFG"] + 512 <= sym["DRIVES"] and sym["DRIVES"] + sym["MAXDRV"] * sym["D_SIZE"] <= sym["LIST"], "buffers overlap"
    assert sym["LIST"] + (sym["MAXENT"] + 1) * sym["E_SIZE"] + 400 <= sym["MYSP"], "too little room for the stack"
    assert sym["runplain"] and 0x8000 + code.index(b"\xc3" + sym["runplain"].to_bytes(2, "little")) == 32793
    return [("DISK", plus3.program(LOADER, 10)),
            ("BROWSER.BIN", plus3.header(code[:sym["codeend"] - 0x8000], 3, 0x8000))], sym


if __name__ == "__main__":
    files, sym = browser_files(); os.makedirs(os.path.join(here, "dist"), exist_ok=True)
    open(os.path.join(here, "dist", "p3e-browser.dsk"), "wb").write(plus3.dsk(files))
    print("dist/p3e-browser.dsk: code %d bytes, variables end at %04X" % (sym["codeend"] - 0x8000, sym["varend"]))
