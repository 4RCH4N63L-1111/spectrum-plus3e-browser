"""+3DOS file headers, +3 disk images and BASIC tokenising."""
import re, struct

TOK = {"CLEAR": 0xFD, "LOAD": 0xEF, "CODE": 0xAF, "USR": 0xC0, "PEEK": 0xBE, "LET": 0xF1, "IF": 0xFA, "THEN": 0xCB,
       "FOR": 0xEB, "TO": 0xCC, "NEXT": 0xF3, "CHR$": 0xC2, "SPECTRUM": 0xA3, "RANDOMIZE": 0xF9, "STOP": 0xE2,
       "BORDER": 0xE7, "PAPER": 0xDA, "INK": 0xD9, "CLS": 0xFB, "PRINT": 0xF5, "REM": 0xEA, "GO TO": 0xEC,
       "POKE": 0xF4, "BIN": 0xC4, "ERASE": 0xD2, "OUT": 0xDF, "FORMAT": 0xD0, "NEW": 0xE6, "DATA": 0xE4, "EXP": 0xB9, "COPY": 0xFF, "MOVE": 0xD1, "IN": 0xBF, "CAT": 0xCF, "TAB": 0xAD, "ASN": 0xB5, "SAVE": 0xF8, "PAUSE": 0xF2, "AT": 0xAC}


def basic_line(num, text):
    out = bytearray(); i = 0
    words = sorted(TOK, key=len, reverse=True)
    while i < len(text):
        if text[i] == '"':
            j = text.index('"', i + 1) + 1; out += text[i:j].encode("latin1"); i = j; continue
        for w in words:
            if text.startswith(w, i) and not (i and text[i - 1].isalpha()) and not text[i + len(w):i + len(w) + 1].isalpha():
                out.append(TOK[w]); i += len(w)
                if text[i:i + 1] == " ": i += 1
                break
        else:
            m = re.match(r"\d+", text[i:])
            if m and not (i and text[i - 1].isalpha()):
                n = int(m.group()); out += m.group().encode() + b"\x0e\0\0" + struct.pack("<H", n) + b"\0"; i += len(m.group())
            elif text[i] == " ": i += 1
            else: out.append(ord(text[i])); i += 1
    out.append(13)
    return struct.pack(">H", num) + struct.pack("<H", len(out)) + bytes(out)


def basic(lines): return b"".join(basic_line(n, t) for n, t in lines)


def header(data, kind, p1=0, p2=0):
    """kind 0 = program (p1 = autostart line or 0x8000, p2 = length without variables), 3 = code (p1 = address)"""
    h = bytearray(128); h[0:8] = b"PLUS3DOS"; h[8] = 0x1A; h[9] = 1; h[10] = 0
    h[11:15] = struct.pack("<I", len(data) + 128); h[15:22] = struct.pack("<BHHH", kind, len(data), p1, p2)
    h[127] = sum(h[:127]) & 255
    return bytes(h) + data


def program(lines, auto=None):
    b = basic(lines); return header(b, 0, 0x8000 if auto is None else auto, len(b))


def dsk(files, tracks=40):
    """Standard +3 format: 40 tracks, 9 x 512-byte sectors, 1 reserved track, 1K blocks, 64 directory entries."""
    data = bytearray(b"\xe5" * (tracks * 9 * 512))
    data[0:16] = bytes([0, 0, tracks, 9, 2, 1, 3, 2, 0x2A, 0x52]) + bytes(6)
    base = 9 * 512; block = 2; ent = 0; nblocks = (tracks - 1) * 9 // 2
    for name, body in files:
        n, _, e = name.upper().partition("."); nm = n.ljust(8).encode() + e.ljust(3).encode()
        assert len(nm) == 11, name
        recs = (len(body) + 127) // 128; pos = 0; ext = 0
        while True:
            r = min(recs - ext * 128, 128); nb = (r + 7) // 8
            if block + nb > nblocks or ent >= 64: raise ValueError("disk full")
            al = bytes(range(block, block + nb))
            data[base + ent * 32:base + ent * 32 + 32] = bytes([0]) + nm + bytes([ext, 0, 0, r]) + al.ljust(16, b"\0")
            chunk = body[pos:pos + r * 128]; a = base + block * 1024
            data[a:a + r * 128] = chunk.ljust(r * 128, b"\x1a")
            block += nb; ent += 1; ext += 1; pos += r * 128
            if ext * 128 >= recs: break
    img = bytearray(b"MV - CPCEMU Disk-File\r\nDisk-Info\r\n".ljust(34) + b"P3EBROWSER".ljust(14))
    img += bytes([tracks, 1]) + struct.pack("<H", 256 + 9 * 512); img = img.ljust(256, b"\0")
    for t in range(tracks):
        ti = bytearray(b"Track-Info\r\n".ljust(16, b"\0")) + bytes([t, 0, 0, 0, 2, 9, 0x2A, 0xE5])
        for s in range(9): ti += bytes([t, 0, s + 1, 2, 0, 0, 0, 0])
        img += ti.ljust(256, b"\0") + data[t * 4608:(t + 1) * 4608]
    return bytes(img)
