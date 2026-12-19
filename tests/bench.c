/* +3 test bench: Z80 + 128K paging + uPD765 with a .DSK in drive A, driven by commands on stdin.
   With --ide DIR the documented IDEDOS calls, and +3DOS file calls on mounted partitions, are answered by a model
   (DIR/parts.txt: "unit number type name" per line; files in DIR/<unit>.<number>/).  It stands in for the +3e ROM. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <ctype.h>
#include <dirent.h>
#include <sys/stat.h>
#include "z80.h"

static uint8_t rom[4][16384], ram[8][16384], p7, p1, border, keys[8];
static Z80 z; static uint64_t frame_t;
static uint8_t *dsk; static long dsklen; static const char *dskpath;

static uint8_t *at(uint16_t a)
{
    static const uint8_t sp[4][4] = {{0,1,2,3},{4,5,6,7},{4,5,6,3},{4,7,6,3}};
    if (p1 & 1) return &ram[sp[p1 >> 1 & 3][a >> 14]][a & 0x3fff];
    switch (a >> 14) {
    case 0: return &rom[(p7 >> 4 & 1) | (p1 >> 1 & 2)][a];
    case 1: return &ram[5][a & 0x3fff];
    case 2: return &ram[2][a & 0x3fff];
    default: return &ram[p7 & 7][a & 0x3fff];
    }
}
static int romsel(void) { return (p1 & 1) ? -1 : ((p7 >> 4 & 1) | (p1 >> 1 & 2)); }
static uint8_t rd(void *c, uint16_t a) { (void)c; return *at(a); }
static void wr(void *c, uint16_t a, uint8_t v) { (void)c; if (a >= 0x4000 || (p1 & 1)) *at(a) = v; }

/* ---- uPD765 ---- */
static uint8_t cmd[9], res[7], cyl, st0; static int nc, need, nr, ri, intr;
static uint8_t *xfer; static int xn, xw;
static uint8_t *track(int t) { return (dsk && t < dsk[0x30]) ? dsk + 256 + t * (dsk[0x32] | dsk[0x33] << 8) : 0; }
static uint8_t *sector(int t, int r)
{
    uint8_t *k = track(t); if (!k) return 0;
    for (int i = 0; i < k[0x15]; i++) if (k[0x18 + i * 8 + 2] == r) return k + 256 + i * 512;
    return 0;
}
static void result(uint8_t a, uint8_t b) { res[0] = a; res[1] = b; res[2] = 0; res[3] = cmd[2]; res[4] = cmd[3]; res[5] = cmd[4]; res[6] = cmd[5]; nr = 7; ri = 0; xfer = 0; }
static void next_sector(void)
{
    xfer = sector(cyl, cmd[4]); xn = 0;
    if (!xfer) result(0x40, 0x04);
}
static void fdc_out(uint8_t v)
{
    static const uint8_t len[32] = {[2]=9,[3]=3,[4]=2,[5]=9,[6]=9,[7]=2,[8]=1,[9]=9,[10]=2,[12]=9,[13]=6,[15]=3,[17]=9,[25]=9,[29]=9};
    if (xfer && xw) {
        xfer[xn++] = v;
        if (xn == 512) { if (cmd[4] == cmd[6]) result(0x40, 0x80); else { cmd[4]++; next_sector(); } }
        return;
    }
    if (xfer || nr) return;
    if (!nc) need = len[v & 31] ? len[v & 31] : 1;
    cmd[nc++] = v; if (nc < need) return;
    nc = 0; ri = 0;
    int ready = dsk && (cmd[1] & 3) == 0 && (p1 & 8);
    switch (cmd[0] & 31) {
    case 3: break;
    case 4: res[0] = (cmd[1] & 7) | ((cmd[1] & 3) ? 0 : (ready ? 0x20 : 0) | (cyl == 0 ? 0x10 : 0)); nr = 1; break;
    case 7: if (!(cmd[1] & 3)) cyl = 0; st0 = (ready ? 0x20 : 0x48) | (cmd[1] & 3); intr = 1; break;
    case 15: if (!(cmd[1] & 3)) cyl = cmd[2]; st0 = (ready ? 0x20 : 0x48) | (cmd[1] & 3); intr = 1; break;
    case 8: if (intr) { res[0] = st0; res[1] = cyl; nr = 2; intr = 0; } else { res[0] = 0x80; nr = 1; } break;
    case 10: { uint8_t *k = track(cyl); if (!ready || !k) { result(0x48, 0); break; }
        static int rot; rot = (rot + 1) % k[0x15]; memcpy(res + 3, k + 0x18 + rot * 8, 4); res[0] = res[1] = res[2] = 0; nr = 7; break; }
    case 5: case 6: if (!ready) { result(0x48, 0); break; } xw = (cmd[0] & 31) == 5; next_sector(); break;
    default: if (need > 1) result(0x40, 0); else { res[0] = 0x80; nr = 1; }
    }
}
static uint8_t fdc_in(void)
{
    if (xfer && !xw) {
        uint8_t v = xfer[xn++];
        if (xn == 512) { if (cmd[4] == cmd[6]) result(0x40, 0x80); else { cmd[4]++; next_sector(); } }
        return v;
    }
    if (!nr) return 0xff;
    uint8_t v = res[ri++]; if (ri >= nr) nr = 0;
    return v;
}
/* ---- SDHC cards in SPI mode, on a ZXMMC (ports 1F select, 3F data) or DivMMC (E7, EB) ---- */
static struct sd { uint8_t *d; uint32_t secs; int idle, app, cmd8, n, st, rn, ri, multi, wn; uint8_t c[6], r[600], w[514]; uint32_t lba; } card[2], *sel;
static int divmmc; static long sdreads, sdwrites;
static void sd_r1(struct sd *s, int v) { s->r[0] = 0xff; s->r[1] = v | s->idle; s->rn = 2; s->ri = 0; }
static void sd_data(struct sd *s, const uint8_t *p, int n) { s->r[s->rn++] = 0xff; s->r[s->rn++] = 0xfe; memcpy(s->r + s->rn, p, n); s->rn += n; s->r[s->rn++] = 0; s->r[s->rn++] = 0; }
static void sd_cmd(struct sd *s)
{
    uint32_t a = (uint32_t)s->c[1] << 24 | s->c[2] << 16 | s->c[3] << 8 | s->c[4]; int k = s->c[0] & 63, app = s->app; s->app = 0; s->multi = 0;
    uint8_t x[16] = {0};
    if (app && k == 41) { if (s->cmd8 && (a >> 30 & 1)) s->idle = 0; sd_r1(s, 0); return; }
    if (s->idle && k != 0 && k != 8 && k != 55 && k != 58 && k != 59 && k != 1) { sd_r1(s, 4); return; }
    switch (k) {
    case 0: s->idle = 1; s->cmd8 = 0; sd_r1(s, 0); break;
    case 8: s->cmd8 = 1; sd_r1(s, 0); s->r[2] = s->r[3] = 0; s->r[4] = a >> 8 & 15; s->r[5] = a; s->rn = 6; break;
    case 55: s->app = 1; sd_r1(s, 0); break;
    case 58: sd_r1(s, 0); s->r[2] = s->idle ? 0 : 0xC0; s->r[3] = 0xff; s->r[4] = 0x80; s->r[5] = 0; s->rn = 6; break;
    case 9: { uint32_t cs = s->secs / 1024 - 1; x[0] = 0x40; x[1] = 0x0e; x[3] = 0x32; x[4] = 0x5b; x[5] = 0x59; x[7] = cs >> 16 & 63; x[8] = cs >> 8; x[9] = cs; x[10] = 0x7f; x[11] = 0x80; x[12] = 0x0a; x[13] = 0x40; x[15] = 1; sd_r1(s, 0); sd_data(s, x, 16); break; }
    case 10: memcpy(x + 1, "BNBENCH", 7); x[15] = 1; sd_r1(s, 0); sd_data(s, x, 16); break;
    case 12: case 13: case 16: case 59: sd_r1(s, 0); if (k == 13) s->r[s->rn++] = 0; break;
    case 17: case 18: if (a >= s->secs) { sd_r1(s, 0x40); break; } sd_r1(s, 0); sd_data(s, s->d + (size_t)a * 512, 512); s->lba = a; s->multi = k == 18; sdreads++; break;
    case 24: case 25: if (a >= s->secs) { sd_r1(s, 0x40); break; } sd_r1(s, 0); s->lba = a; s->st = k == 24 ? 1 : 2; break;
    default: sd_r1(s, 4);
    }
}
static void sd_out(uint8_t v)
{
    struct sd *s = sel; if (!s || !s->d) return;
    if (s->st >= 3) {                          /* inside a data block */
        s->w[s->wn++] = v;
        if (s->wn == 514) { if (s->lba < s->secs) memcpy(s->d + (size_t)s->lba++ * 512, s->w, 512); sdwrites++; s->st = s->st == 3 ? 0 : 2; s->r[0] = 5; s->r[1] = s->r[2] = 0; s->rn = 3; s->ri = 0; }
        return;
    }
    if (s->st && v == (s->st == 1 ? 0xfe : 0xfc)) { s->st += 2; s->wn = 0; return; }
    if (s->st == 2 && v == 0xfd) { s->st = 0; return; }
    if (!s->n && (v & 0xC0) != 0x40) return;
    s->c[s->n++] = v; if (s->n == 6) { s->n = 0; s->st = 0; sd_cmd(s); }
}
static uint8_t sd_in(void)
{
    struct sd *s = sel; if (!s || !s->d) return 0xff;
    if (s->ri >= s->rn && s->multi && ++s->lba < s->secs) { s->rn = s->ri = 0; sd_data(s, s->d + (size_t)s->lba * 512, 512); sdreads++; }
    return s->ri < s->rn ? s->r[s->ri++] : 0xff;
}
static void sd_load(int i, const char *path)
{
    FILE *fp = fopen(path, "rb"); if (!fp) exit(2); fseek(fp, 0, SEEK_END); long n = ftell(fp); rewind(fp);
    card[i].d = malloc(n); card[i].secs = n / 512; card[i].idle = 1; if (fread(card[i].d, 1, n, fp) != (size_t)n) exit(2); fclose(fp);
}

static uint8_t in(void *c, uint16_t p)
{
    (void)c;
    if ((p & 0xff) == (divmmc ? 0xEB : 0x3F)) return sd_in();
    if (!(p & 1)) { uint8_t v = 0x1f; for (int i = 0; i < 8; i++) if (!(p >> (8 + i) & 1)) v &= ~keys[i]; return v | 0xa0; }
    if ((p & 0xF002) == 0x2000) return xfer ? (xw ? 0xb0 : 0xf0) : nr ? 0xd0 : nc ? 0x90 : 0x80;
    if ((p & 0xF002) == 0x3000) return fdc_in();
    return 0xff;
}
static void out(void *c, uint16_t p, uint8_t v)
{
    (void)c;
    if ((p & 0xff) == (divmmc ? 0xE7 : 0x1F)) { sel = (v & 3) == 2 ? &card[0] : (v & 3) == 1 ? &card[1] : 0; if (sel) sel->n = 0; return; }
    if ((p & 0xff) == (divmmc ? 0xEB : 0x3F)) { sd_out(v); return; }
    if (!(p & 1)) border = v & 7;
    if ((p & 0xC002) == 0x4000) { if (!(p7 & 0x20)) p7 = v; }
    else if ((p & 0xF002) == 0x1000) { if (!(p7 & 0x20)) p1 = v; }
    else if ((p & 0xF002) == 0x3000) fdc_out(v);
}

/* ---- IDEDOS model ---- */
static struct { int unit, num, type; char name[17]; } part[600]; static int nparts, maxnum[2] = {-1, -1}, maxmap = 2;
static struct { int unit, num; } map[16]; static const char *ide; static int calls[4]; /* maps, unmaps, refused, permanent */
static struct { int open, pos, len, hdr, wr; uint8_t *d; char path[700]; } f[16];
static void ide_load(void)
{
    char p[600], l[200]; snprintf(p, sizeof p, "%s/parts.txt", ide); FILE *fp = fopen(p, "r"); if (!fp) exit(2);
    for (int i = 0; i < 16; i++) map[i].unit = -1;
    map[0].unit = 2; map[1].unit = 3; map[12].unit = 4;
    while (fgets(l, sizeof l, fp)) {
        int u, n, t, o, L = -1; char m;
        if (sscanf(l, "limit %d", &maxmap) == 1) continue;
        if (sscanf(l, "map %c %d %d", &m, &u, &n) == 3) { L = m - 'A'; map[L].unit = u; map[L].num = n; continue; }
        if (sscanf(l, "%d %d %d %n", &u, &n, &t, &o) < 3) continue;
        l[strcspn(l, "\r\n")] = 0;
        part[nparts].unit = u; part[nparts].num = n; part[nparts].type = t; snprintf(part[nparts].name, 17, "%-16.16s", l + o);
        if (n > maxnum[u]) maxnum[u] = n;
        nparts++;
    }
    fclose(fp);
}
static void ok(void) { z.f = (z.f | 1) & ~0x40; }
static void fail(int e) { z.f &= ~1; z.a = e; }
static int nmapped(void) { int n = 0; for (int i = 0; i < 16; i++) n += map[i].unit == 0 || map[i].unit == 1; return n; }
static int findpart(int u, int n) { for (int i = 0; i < nparts; i++) if (part[i].unit == u && part[i].num == n) return i; return -1; }
static int defdrv = -1;                  /* default drive, when it is a partition */
static int fname(uint16_t a, char *out)   /* returns the drive, or -1 if it is not a mounted partition */
{
    int n = 0; while (n < 30 && rd(0, a) != 0xff) out[n++] = toupper(rd(0, a++) & 127);
    out[n] = 0;
    if (n < 2 || out[1] != ':') return defdrv;
    int d = out[0] - 'A'; memmove(out, out + 2, n - 1);
    return d >= 0 && d < 16 && (map[d].unit == 0 || map[d].unit == 1) ? d : d >= 0 && d < 16 && map[d].unit < 0 ? -2 : -1;
}
static int cmpn(const void *a, const void *b) { return memcmp(a, b, 11); }
static int ide_call(uint16_t pc)      /* 1 = handled */
{
    uint16_t HL = z.h << 8 | z.l, BC = z.b << 8 | z.c, DE = z.d << 8 | z.e; int L = z.l - 'A'; char n[40];
    switch (pc) {
    case 0x103: z.d = 1; z.e = 3; z.f |= 0x80; return 1;
    case 0xA9: if (z.a < 2 && maxnum[z.a] >= 0) { ok(); z.ixh = 0xdb; } else fail(22); return 1;
    case 0xC4: { if (z.a > 1 || BC > maxnum[z.a]) { fail(56); return 1; }
        int i = findpart(z.a, BC); for (int k = 0; k < 64; k++) wr(0, HL + k, 0);
        if (i >= 0) { for (int k = 0; k < 16; k++) wr(0, HL + k, part[i].name[k]); wr(0, HL + 16, part[i].type); }
        ok(); z.h = z.l = z.d = z.e = 0xee; return 1; }
    case 0xF1: if (*at(0x5B66) & 0x40) calls[3]++;
        if (L < 0 || L > 15 || map[L].unit >= 0) { fail(62); return 1; }
        for (int i = 0; i < 16; i++) if (map[i].unit == z.a && map[i].num == BC) { fail(59); return 1; }
        { int i = findpart(z.a, BC); if (i < 0 || part[i].type != 3) { fail(56); return 1; } }
        if (nmapped() >= maxmap) { calls[2]++; fail(63); return 1; }
        map[L].unit = z.a; map[L].num = BC; calls[0]++; ok(); z.b = z.c = z.h = z.l = z.d = z.e = 0xee; return 1;
    case 0xF4: if (*at(0x5B66) & 0x40) calls[3]++;
        if (L < 0 || L > 15 || map[L].unit < 0) { fail(22); return 1; }
        for (int i = 0; i < 16; i++) if (f[i].open == L + 1) { fail(36); return 1; }
        map[L].unit = -1; calls[1]++; ok(); z.b = z.c = z.h = z.l = z.d = z.e = 0xee; return 1;
    case 0xF7: if (L < 0 || L > 15) { fail(22); return 1; }
        ok(); if (map[L].unit < 0) { z.f |= 0x40; return 1; }
        z.a = map[L].unit; z.b = map[L].num >> 8; z.c = map[L].num; return 1;
    case 0x12D: if (z.a == 0xff && defdrv >= 0) { z.a = 'A' + defdrv; ok(); return 1; }
        if (z.a != 0xff) defdrv = -1;
        if (z.a == 0xff || z.a < 'A' || z.a > 'P') return 0;
        if (map[z.a - 'A'].unit == 0 || map[z.a - 'A'].unit == 1) { defdrv = z.a - 'A'; ok(); return 1; }
        if (map[z.a - 'A'].unit < 0) { fail(22); return 1; } return 0;
    case 0x106: { int d = fname(HL, n); if (d == -1) return 0; if (d == -2) { fail(22); return 1; }
        int i = z.b & 15; if (!n[0] || strpbrk(n, "*?")) { fail(20); return 1; } if (f[i].open) { fail(30); return 1; }
        snprintf(f[i].path, sizeof f[i].path, "%s/%d.%d/%s", ide, map[d].unit, map[d].num, n);
        struct stat sb; int ex = !stat(f[i].path, &sb); f[i].d = calloc(1, 1 << 20); f[i].wr = z.c & 2; f[i].len = f[i].pos = f[i].hdr = 0;
        if (!ex && !z.d) { fail(23); return 1; }
        if (ex && z.e <= 2) { FILE *fp = fopen(f[i].path, "rb"); f[i].len = fread(f[i].d, 1, 1 << 20, fp); fclose(fp);
            if (z.e == 1 && f[i].len >= 128 && !memcmp(f[i].d, "PLUS3DOS\x1a", 9)) { f[i].hdr = 1; f[i].pos = 128; } }
        f[i].open = d + 1; ok(); return 1; }
    case 0x10F: { int i = z.b & 15; if (!f[i].open) return 0; uint16_t a = 0xDAF0;
        for (int k = 0; k < 8; k++) ram[7][(a + k) & 0x3fff] = f[i].hdr ? f[i].d[15 + k] : 0;
        z.ixh = a >> 8; z.ixl = a & 255; ok(); if (!f[i].hdr) z.f |= 0x40; return 1; }
    case 0x112: case 0x115: { int i = z.b & 15; if (!f[i].open) return 0; int len = DE ? DE : 65536; uint8_t save = p7; p7 = (p7 & ~7) | (z.c & 7);
        for (; len; len--, HL++) {
            if (pc == 0x115) { f[i].d[f[i].pos++] = rd(0, HL); if (f[i].pos > f[i].len) f[i].len = f[i].pos; continue; }
            if (f[i].pos >= f[i].len) break;
            wr(0, HL, f[i].d[f[i].pos++]); }
        p7 = save; if (len) { fail(25); z.d = len >> 8; z.e = len; } else ok(); return 1; }
    case 0x109: case 0x10C: { int i = z.b & 15; if (!f[i].open) return 0;
        if (f[i].wr && pc == 0x109) { FILE *fp = fopen(f[i].path, "wb"); fwrite(f[i].d, 1, f[i].len, fp); fclose(fp); }
        free(f[i].d); f[i].open = 0; ok(); return 1; }
    case 0x11E: { int d = fname(HL, n); if (d == -1) return 0; if (d == -2) { fail(22); return 1; }
        static uint8_t e[600][13]; int c = 0; char p[700]; snprintf(p, sizeof p, "%s/%d.%d", ide, map[d].unit, map[d].num);
        DIR *dr = opendir(p); struct dirent *de; if (!dr) { fail(6); return 1; }
        while ((de = readdir(dr)) && c < 600) { if (de->d_name[0] == '.') continue; char b[12], *dot = strchr(de->d_name, '.'); int nl = dot ? (int)(dot - de->d_name) : (int)strlen(de->d_name);
            snprintf(b, 12, "%-8.*s%-3.3s", nl, de->d_name, dot ? dot + 1 : ""); memcpy(e[c], b, 11);
            char q[1000]; struct stat sb; snprintf(q, sizeof q, "%s/%s", p, de->d_name); stat(q, &sb); int k = (sb.st_size + 1023) / 1024; e[c][11] = k; e[c][12] = k >> 8; c++; }
        closedir(dr); qsort(e, c, 13, cmpn); uint8_t pre[11]; for (int k = 0; k < 11; k++) pre[k] = rd(0, DE + k);
        int done = 1; for (int k = 0; k < c && done < z.b; k++) if (memcmp(e[k], pre, 11) > 0) { for (int j = 0; j < 13; j++) wr(0, DE + done * 13 + j, e[k][j]); done++; }
        ok(); z.b = done; return 1; }
    }
    return 0;
}

static int ide_call_t(uint16_t pc)      /* BENCH_TRACE=1 lists the calls */
{
    static int tr = -1; if (tr < 0) tr = getenv("BENCH_TRACE") != 0;
    int a = z.a, b = z.b, c = z.c, hl = z.h << 8 | z.l, de = z.d << 8 | z.e, h;
    char nm[40] = ""; if (tr && pc == 0x106) fname(hl, nm);
    h = ide_call(pc);
    if (tr && pc == 0x106) fprintf(stderr, "open [%s] DE=%04x\n", nm, de);
    if (tr && pc >= 0xA0 && (pc - 0xA0) % 3 == 0) fprintf(stderr, "%04X a=%02x b=%02x c=%02x hl=%04x from %04x -> %s a=%02x f=%02x\n", pc, a, b, c, hl, rd(0, z.sp) | rd(0, z.sp + 1) << 8, h ? "model" : "rom", z.a, z.f);
    return h;
}

static void frames(long n)
{
    for (uint64_t end = frame_t + n * 70908ull; frame_t < end;) {
        if (z.t >= frame_t + 70908) { frame_t += 70908; z.ei_pending = 0; z80_interrupt(&z); }
        if (ide && z.pc < 0x200 && romsel() == 2 && ide_call_t(z.pc)) { z.pc = rd(0, z.sp) | rd(0, z.sp + 1) << 8; z.sp += 2; z.t += 1000; continue; }
        z80_step(&z);
    }
}
static void shot(const char *path)
{
    static const uint8_t lv[2] = {0xD7, 0xFF}; FILE *fp = fopen(path, "wb"); fprintf(fp, "P6 320 240 255\n"); uint8_t *s = ram[p7 & 8 ? 7 : 5];
    for (int y = -24; y < 216; y++) for (int x = -32; x < 288; x++) {
        int c = border, br = 0;
        if (y >= 0 && y < 192 && x >= 0 && x < 256) { uint8_t b = s[(y & 0xC0) << 5 | (y & 7) << 8 | (y & 0x38) << 2 | x >> 3], a = s[0x1800 + (y >> 3) * 32 + (x >> 3)];
            c = (b >> (7 - (x & 7)) & 1) ? a & 7 : a >> 3 & 7; br = a >> 6 & 1; }
        fputc(c & 2 ? lv[br] : 0, fp); fputc(c & 4 ? lv[br] : 0, fp); fputc(c & 1 ? lv[br] : 0, fp);
    }
    fclose(fp);
}
int main(int argc, char **argv)
{
    char p[600], l[700], a[600]; int x, y;
    for (int i = 2; i + 1 < argc; i += 2) if (!strcmp(argv[i], "--ide")) ide = argv[i + 1]; else if (!strcmp(argv[i], "--sd0")) sd_load(0, argv[i + 1]); else if (!strcmp(argv[i], "--sd1")) sd_load(1, argv[i + 1]); else if (!strcmp(argv[i], "--divmmc")) divmmc = atoi(argv[i + 1]); else if (!strcmp(argv[i], "--dsk")) {
        FILE *fp = fopen(dskpath = argv[i + 1], "rb"); if (!fp) return 2; dsk = malloc(1 << 20); dsklen = fread(dsk, 1, 1 << 20, fp); fclose(fp); }
    for (int i = 0; i < 4; i++) { snprintf(p, sizeof p, "%s%d.rom", argv[1], i); FILE *fp = fopen(p, "rb"); if (!fp || fread(rom[i], 1, 16384, fp) != 16384) { fprintf(stderr, "no ROM %s\n", p); return 2; } fclose(fp); }
    if (ide) ide_load();
    z.rd = rd; z.wr = wr; z.in = in; z.out = out; z80_reset(&z);
    while (fgets(l, sizeof l, stdin)) {
        if (sscanf(l, "frames %d", &x) == 1) frames(x);
        else if (sscanf(l, "down %d %d", &x, &y) == 2) { keys[x] |= 1 << y; continue; }
        else if (!strncmp(l, "up", 2)) { memset(keys, 0, 8); continue; }
        else if (sscanf(l, "shot %599[^\n]", a) == 1) shot(a);
        else if (sscanf(l, "mem %d %d", &x, &y) == 2) { while (y--) printf("%02x", x >= 0x4000 && x < 0xC000 ? *at(x) : ram[0][x & 0x3fff]), x++; }
        else if (!strncmp(l, "state", 5)) printf("%04x %d %02x %d %d %d %d", z.pc, romsel(), p1, calls[0], calls[1], calls[2], calls[3]);
        else if (sscanf(l, "savesd %d %599[^\n]", &x, a) == 2) { FILE *fp = fopen(a, "wb"); fwrite(card[x].d, 512, card[x].secs, fp); fclose(fp); }
        else if (!strncmp(l, "sdstat", 6)) printf("%ld %ld", sdreads, sdwrites);
        else if (sscanf(l, "save %599[^\n]", a) == 1) { FILE *fp = fopen(a, "wb"); fwrite(dsk, 1, dsklen, fp); fclose(fp); }
        puts(""); fflush(stdout);
    }
    return 0;
}
