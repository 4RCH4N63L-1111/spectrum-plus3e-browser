#!/usr/bin/env python3
"""Small two-pass Z80 assembler (the documented instruction set; db/dw/ds/org/equ)."""
import re, sys

R8 = {r: i for i, r in enumerate("b c d e h l (hl) a".split())}
CC = {c: i for i, c in enumerate("nz z nc c po pe p m".split())}
ALU = {o: i for i, o in enumerate("add adc sub sbc and xor or cp".split())}
ROT = {o: i for i, o in enumerate("rlc rrc rl rr sla sra sll srl".split())}
SIMPLE = {k: bytes.fromhex(v) for k, v in dict(
    nop="00", rlca="07", rrca="0f", rla="17", rra="1f", daa="27", cpl="2f", scf="37", ccf="3f", halt="76",
    exx="d9", di="f3", ei="fb", neg="ed44", retn="ed45", reti="ed4d", rrd="ed67", rld="ed6f", ldi="eda0",
    cpi="eda1", ini="eda2", outi="eda3", ldd="eda8", cpd="eda9", ldir="edb0", cpir="edb1", lddr="edb8",
    cpdr="edb9", ret="c9").items()}


class AsmError(Exception):
    pass


def split_args(s):
    out, cur, depth, q = [], "", 0, None
    for ch in s:
        if q:
            cur += ch
            if ch == q: q = None
        elif ch in "\"'": q = ch; cur += ch
        elif ch == "," and depth == 0: out.append(cur.strip()); cur = ""
        else:
            depth += (ch == "(") - (ch == ")"); cur += ch
    if cur.strip(): out.append(cur.strip())
    return out


def strip_comment(s):
    q = None
    for i, ch in enumerate(s):
        if q: q = None if ch == q else q
        elif ch in "\"'": q = ch
        elif ch == ";": return s[:i]
    return s


class Asm:
    def __init__(self): self.sym = {}; self.final = False

    def ev(self, e):
        e = re.sub(r"'(.)'|\"(.)\"", lambda m: str(ord(m.group(1) or m.group(2))), e)
        e = re.sub(r"\$([0-9a-fA-F]+)\b", r"0x\1", e).replace("$", str(self.pc))
        def name(m):
            n = m.group(0)
            if n in self.sym: return str(self.sym[n])
            if self.final: raise AsmError("undefined symbol " + n)
            return str(self.pc)
        e = re.sub(r"(?<![0-9A-Za-z_])[A-Za-z_]\w*", name, e).replace("/", "//")
        try: return int(eval(e, {"__builtins__": {}}))
        except AsmError: raise
        except Exception as x: raise AsmError("bad expression %r (%s)" % (e, x))

    def b(self, e):
        v = self.ev(e)
        if self.final and not -128 <= v <= 255: raise AsmError("byte out of range: %s = %d" % (e, v))
        return bytes([v & 255])

    def w(self, e):
        v = self.ev(e)
        if self.final and not -32768 <= v <= 65535: raise AsmError("word out of range: " + e)
        return bytes([v & 255, v >> 8 & 255])

    def rel(self, e):
        d = self.ev(e) - (self.pc + 2)
        if self.final and not -128 <= d <= 127: raise AsmError("relative jump out of range: %s (%d)" % (e, d))
        return bytes([d & 255])

    def ins(self, op, a):
        n = len(a)
        low = [x.lower().replace(" ", "") if re.match(r"^\(?\s*(hl|bc|de|sp|ix|iy|af'?|[abcdehlir]|ixh|ixl|iyh|iyl|n?[zc]|p[oe]?|m)\s*([+-].*)?\)?$", x, re.I) else x for x in a]
        # index registers: assemble as HL with a prefix
        for pre, reg in ((0xDD, "ix"), (0xFD, "iy")):
            for k, x in enumerate(low):
                m = re.match(r"^\(%s([+-].*)?\)$" % reg, x)
                if m and op != "jp":
                    l2 = list(low); l2[k] = "(hl)"
                    code = self.ins(op, l2); d = self.b(a[k].strip()[1:-1].strip()[2:] or "0")
                    if code[0] == 0xCB: return bytes([pre, 0xCB]) + d + code[1:]
                    return bytes([pre, code[0]]) + d + code[1:]
            if any(x in (reg, "(%s)" % reg, reg + "h", reg + "l") for x in low):
                l2 = [x.replace(reg + "h", "h").replace(reg + "l", "l").replace(reg, "hl") for x in low]
                return bytes([pre]) + self.ins(op, l2)
        rp = {"bc": 0, "de": 1, "hl": 2, "sp": 3}; rpa = {"bc": 0, "de": 1, "hl": 2, "af": 3}
        mem = lambda x: x.startswith("(") and x.endswith(")")
        if n == 0 and op in SIMPLE: return SIMPLE[op]
        if op == "ret": return bytes([0xC0 | CC[low[0]] << 3])
        if op in ("push", "pop"): return bytes([(0xC5 if op == "push" else 0xC1) | rpa[low[0]] << 4])
        if op == "rst": return bytes([0xC7 | self.ev(a[0])])
        if op == "im": return bytes([0xED, {0: 0x46, 1: 0x56, 2: 0x5E}[self.ev(a[0])]])
        if op in ("jp", "call"):
            if op == "jp" and low[0] == "(hl)": return b"\xe9"
            if n == 2: return bytes([(0xC2 if op == "jp" else 0xC4) | CC[low[0]] << 3]) + self.w(a[1])
            return (b"\xc3" if op == "jp" else b"\xcd") + self.w(a[0])
        if op == "jr":
            if n == 2:
                if CC[low[0]] > 3: raise AsmError("bad jr condition")
                return bytes([0x20 | CC[low[0]] << 3]) + self.rel(a[1])
            return b"\x18" + self.rel(a[0])
        if op == "djnz": return b"\x10" + self.rel(a[0])
        if op == "ex":
            return {("de", "hl"): b"\xeb", ("af", "af'"): b"\x08", ("(sp)", "hl"): b"\xe3"}[tuple(low)]
        if op in ("inc", "dec"):
            if low[0] in rp: return bytes([(3 if op == "inc" else 11) | rp[low[0]] << 4])
            return bytes([(4 if op == "inc" else 5) | R8[low[0]] << 3])
        if op in ROT: return bytes([0xCB, ROT[op] << 3 | R8[low[0]]])
        if op in ("bit", "res", "set"):
            return bytes([0xCB, {"bit": 0x40, "res": 0x80, "set": 0xC0}[op] | self.ev(a[0]) << 3 | R8[low[1]]])
        if op in ("add", "adc", "sbc") and low[0] == "hl":
            r = rp[low[1]] << 4
            return bytes([9 | r]) if op == "add" else bytes([0xED, (0x4A if op == "adc" else 0x42) | r])
        if op in ALU:
            if n == 2 and low[0] == "a": low, a = low[1:], a[1:]
            elif n == 2: raise AsmError("bad operands")
            if low[0] in R8: return bytes([0x80 | ALU[op] << 3 | R8[low[0]]])
            return bytes([0xC6 | ALU[op] << 3]) + self.b(a[0])
        if op == "in":
            if low[1] == "(c)": return bytes([0xED, 0x40 | R8[low[0]] << 3])
            return b"\xdb" + self.b(a[1][1:-1])
        if op == "out":
            if low[0] == "(c)": return bytes([0xED, 0x41 | R8[low[1]] << 3])
            return b"\xd3" + self.b(a[0][1:-1])
        if op == "ld":
            d, s = low
            if d in R8 and s in R8 and not (d == s == "(hl)"): return bytes([0x40 | R8[d] << 3 | R8[s]])
            sp = {("a", "i"): b"\xed\x57", ("a", "r"): b"\xed\x5f", ("i", "a"): b"\xed\x47", ("r", "a"): b"\xed\x4f",
                  ("a", "(bc)"): b"\x0a", ("a", "(de)"): b"\x1a", ("(bc)", "a"): b"\x02", ("(de)", "a"): b"\x12",
                  ("sp", "hl"): b"\xf9"}
            if (d, s) in sp: return sp[d, s]
            if mem(a[1]) and d == "a": return b"\x3a" + self.w(a[1][1:-1])
            if mem(a[0]) and s == "a": return b"\x32" + self.w(a[0][1:-1])
            if mem(a[1]) and d in rp:
                return (b"\x2a" if d == "hl" else bytes([0xED, 0x4B | rp[d] << 4])) + self.w(a[1][1:-1])
            if mem(a[0]) and s in rp:
                return (b"\x22" if s == "hl" else bytes([0xED, 0x43 | rp[s] << 4])) + self.w(a[0][1:-1])
            if d in rp: return bytes([1 | rp[d] << 4]) + self.w(a[1])
            if d in R8 and not mem(a[1]): return bytes([6 | R8[d] << 3]) + self.b(a[1])
        raise AsmError("cannot assemble: %s %s" % (op, ", ".join(a)))

    def run(self, text, name="src"):
        for self.final in (False, True):
            self.pc = 0; self.org = None; out = bytearray()
            for ln, raw in enumerate(text.split("\n"), 1):
                try:
                    s = strip_comment(raw).strip()
                    m = re.match(r"^(\w+)\s+equ\s+(.+)$", s, re.I)
                    if m: self.sym[m.group(1)] = self.ev(m.group(2)); continue
                    m = re.match(r"^(\w+):\s*(.*)$", s)
                    if m:
                        if not self.final and m.group(1) in self.sym: raise AsmError("duplicate label " + m.group(1))
                        if self.final and self.sym[m.group(1)] != self.pc: raise AsmError("phase error")
                        self.sym[m.group(1)] = self.pc; s = m.group(2)
                    if not s: continue
                    op, _, rest = s.partition(" "); op = op.lower(); a = split_args(rest)
                    if op == "org":
                        self.pc = self.ev(a[0]); self.org = self.pc if self.org is None else self.org; continue
                    if op == "db":
                        code = b"".join(x[1:-1].encode("latin1") if x[0] == '"' and len(x) != 3 else self.b(x) for x in a)
                    elif op == "dw": code = b"".join(self.w(x) for x in a)
                    elif op == "ds": code = bytes([self.ev(a[1]) if len(a) > 1 else 0]) * self.ev(a[0])
                    else: code = self.ins(op, a)
                    out += code; self.pc += len(code)
                except (AsmError, KeyError, IndexError, ValueError) as e:
                    raise SystemExit("%s:%d: %s\n    %s" % (name, ln, e, raw))
        return bytes(out)


def assemble(path):
    a = Asm(); code = a.run(open(path).read(), path)
    return code, a.sym
