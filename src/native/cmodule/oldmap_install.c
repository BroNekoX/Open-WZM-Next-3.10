
/* oldmap.c - on-device install of the maps converted from 2.11.3 (Android, Frida CModule; wzm_android.js "[oldmap]
 * install"). Written by Claude 2026-12-09.
 * The PC tools turn each map into a "recipe" (tools/android/oldmap_recipe.py): where every byte of the converted 3.10
 * files comes from (COPY from a source the phone downloads itself: 2.11.3 zone files and stream chunks from the game's
 * CDNs, 3.10 files) plus our own bytes (LIT / FILL: relocated pointers, inserted fields, headers). No game data is in a
 * recipe. This file runs the work on its own thread, from a plan written by wzm_android.js (one step per line):
 *   G <url> <path> <size> <sha1|->      download (kept when the file is there with that size / SHA-1)
 *   H <url> <path> <off> <len> <whole> <sha1>   byte range of a shard (HTTP Range; if the server sends the whole
 *                                        shard instead, it is checked by SHA-1 and the range cut out)
 *   L <path> <size> <sha1|->            check a file that is already there (else error)
 *   K <out> <n> { <np> { <path> <off> <len> } } ...   n raw chunks, each = the listed pieces; decoded (KAPI 1df0 chunk,
 *                                        Oodle) or stored as is; appended to <out>
 *   R <out> <np> { <path> <off> <len> }  pieces copied to <out> as they are
 *   F <in> <out>                         fastfile (IWffn100) -> zone stream
 *   A <ops> <out> <size> <xxh64> <n> <src>...   recipe ops -> out, checked
 *   M <from> <to>                        rename          X <path>    delete
 * A run of 8 or more G / H lines is downloaded by 4 threads (own curl handle each); ST[1] then counts the finished ones.
 * Status (ST, read by JS): 0 state (1 running, 2 done, 3 failed), 1 step, 2 steps, 3 bytes, 4 total bytes of the step, 5 stop;
 * ERR = the failure text. */
typedef unsigned char B; typedef unsigned int U; typedef unsigned long long Q; typedef long long S64; typedef unsigned long UP;
extern volatile S64 ST[8];
extern char ERR[256];
/* CModule globals are read-only: all mutable state lives in this JS cell (>= 256 bytes, zeroed) */
typedef struct { char *plan; void *ch; int dl_fd; int pad; char *tokp; unsigned char *odmem; unsigned char thr[64]; } State;
extern State OMS;
extern int f_open(const char *, int, int);
extern int f_close(int);
extern long f_read(int, void *, UP);
extern long f_write(int, const void *, UP);
extern long f_pread(int, void *, UP, long);
extern long f_lseek(int, long, int);
extern int f_rename(const char *, const char *);
extern int f_unlink(const char *);
extern void *f_malloc(UP);
extern void f_free(void *);
extern int f_pthread_create(void *, void *, void *(*)(void *), void *);
extern int f_pthread_join(UP, void **);
extern void *c_init(void);
extern int c_setopt(void *, int, void *);
extern int c_perform(void *);
extern long oodle(const void *, long, void *, long, int, int, int, void *, long, void *, void *, void *, long, int);
#define O_RDONLY 0
#define O_WRONLY 1
#define O_CREAT 0x40
#define O_TRUNC 0x200
#define O_APPEND 0x400
static void sfail(const char *a, const char *b) { int i = 0; while (a && *a && i < 120) ERR[i++] = *a++; if (b) { ERR[i++] = ':'; ERR[i++] = ' '; while (*b && i < 250) ERR[i++] = *b++; } ERR[i] = 0; }
static int slen(const char *s) { int n = 0; while (s[n]) n++; return n; }
static S64 num_(const char *s) { S64 v = 0; if (!s) return -1; while (*s >= '0' && *s <= '9') v = v * 10 + (*s++ - '0'); return v; }
static void mcpy(void *d, const void *s, UP n) { B *a = d; const B *b = s; while (n--) *a++ = *b++; }
static int meq(const void *x, const void *y, UP n) { const B *a = x, *b = y; while (n--) if (*a++ != *b++) return 0; return 1; }
/* ---- SHA-1 */
typedef struct { U h[5]; Q n; B b[64]; U k; } Sha;
static U rol(U v, int s) { return (v << s) | (v >> (32 - s)); }
static void sha_blk(Sha *c, const B *p) {
  U w[80], a, b, cc, d, e, t; int i;
  for (i = 0; i < 16; i++) w[i] = ((U)p[4 * i] << 24) | ((U)p[4 * i + 1] << 16) | ((U)p[4 * i + 2] << 8) | p[4 * i + 3];
  for (i = 16; i < 80; i++) w[i] = rol(w[i - 3] ^ w[i - 8] ^ w[i - 14] ^ w[i - 16], 1);
  a = c->h[0]; b = c->h[1]; cc = c->h[2]; d = c->h[3]; e = c->h[4];
  for (i = 0; i < 80; i++) {
    U f, k;
    if (i < 20) { f = (b & cc) | (~b & d); k = 0x5a827999; } else if (i < 40) { f = b ^ cc ^ d; k = 0x6ed9eba1; }
    else if (i < 60) { f = (b & cc) | (b & d) | (cc & d); k = 0x8f1bbcdc; } else { f = b ^ cc ^ d; k = 0xca62c1d6; }
    t = rol(a, 5) + f + e + k + w[i]; e = d; d = cc; cc = rol(b, 30); b = a; a = t;
  }
  c->h[0] += a; c->h[1] += b; c->h[2] += cc; c->h[3] += d; c->h[4] += e;
}
static void sha_init(Sha *c) { c->h[0] = 0x67452301; c->h[1] = 0xefcdab89; c->h[2] = 0x98badcfe; c->h[3] = 0x10325476; c->h[4] = 0xc3d2e1f0; c->n = 0; c->k = 0; }
static void sha_add(Sha *c, const B *p, UP n) { c->n += n; while (n) { c->b[c->k++] = *p++; n--; if (c->k == 64) { sha_blk(c, c->b); c->k = 0; } } }
static void sha_hex(Sha *c, char *out) {
  Q bits = c->n * 8; B z = 0x80; sha_add(c, &z, 1); z = 0; while (c->k != 56) sha_add(c, &z, 1);
  B l[8]; int i; for (i = 0; i < 8; i++) l[i] = (B)(bits >> (56 - 8 * i)); sha_add(c, l, 8);
  const char *hx = "0123456789abcdef"; for (i = 0; i < 20; i++) { B v = (B)(c->h[i / 4] >> (24 - 8 * (i % 4))); out[2 * i] = hx[v >> 4]; out[2 * i + 1] = hx[v & 15]; } out[40] = 0;
}
/* ---- XXH64 (streaming) */
#define P1 0x9E3779B185EBCA87ULL
#define P2 0xC2B2AE3D27D4EB4FULL
#define P3 0x165667B19E3779F9ULL
#define P4 0x85EBCA77C2B2AE63ULL
#define P5 0x27D4EB2F165667C5ULL
typedef struct { Q v[4]; Q n; B b[32]; U k; } Xx;
static Q r64(Q v, int s) { return (v << s) | (v >> (64 - s)); }
static Q rd64(const B *p) { Q v = 0; int i; for (i = 7; i >= 0; i--) v = (v << 8) | p[i]; return v; }
static U rd32(const B *p) { return (U)p[0] | ((U)p[1] << 8) | ((U)p[2] << 16) | ((U)p[3] << 24); }
static Q xround(Q a, Q in) { a += in * P2; a = r64(a, 31); return a * P1; }
static void xx_init(Xx *x) { x->v[0] = P1 + P2; x->v[1] = P2; x->v[2] = 0; x->v[3] = 0 - P1; x->n = 0; x->k = 0; }
static void xx_add(Xx *x, const B *p, UP n) {
  x->n += n;
  while (n) {
    if (x->k == 0 && n >= 32) { x->v[0] = xround(x->v[0], rd64(p)); x->v[1] = xround(x->v[1], rd64(p + 8)); x->v[2] = xround(x->v[2], rd64(p + 16)); x->v[3] = xround(x->v[3], rd64(p + 24)); p += 32; n -= 32; continue; }
    x->b[x->k++] = *p++; n--;
    if (x->k == 32) { x->v[0] = xround(x->v[0], rd64(x->b)); x->v[1] = xround(x->v[1], rd64(x->b + 8)); x->v[2] = xround(x->v[2], rd64(x->b + 16)); x->v[3] = xround(x->v[3], rd64(x->b + 24)); x->k = 0; }
  }
}
static Q xmerge(Q h, Q v) { v = xround(0, v); h ^= v; return h * P1 + P4; }
static Q xx_end(Xx *x) {
  Q h; U i = 0;
  if (x->n >= 32) { h = r64(x->v[0], 1) + r64(x->v[1], 7) + r64(x->v[2], 12) + r64(x->v[3], 18); h = xmerge(h, x->v[0]); h = xmerge(h, x->v[1]); h = xmerge(h, x->v[2]); h = xmerge(h, x->v[3]); }
  else h = x->v[2] + P5;
  h += x->n;
  for (; i + 8 <= x->k; i += 8) { h ^= xround(0, rd64(x->b + i)); h = r64(h, 27) * P1 + P4; }
  if (i + 4 <= x->k) { h ^= (Q)rd32(x->b + i) * P1; h = r64(h, 23) * P2 + P3; i += 4; }
  for (; i < x->k; i++) { h ^= x->b[i] * P5; h = r64(h, 11) * P1; }
  h ^= h >> 33; h *= P2; h ^= h >> 29; h *= P3; h ^= h >> 32; return h;
}
/* ---- buffered output */
typedef struct { int fd; B *buf; U n; Xx x; S64 tot; int bad; } Out;
static int out_open(Out *o, const char *p, int app) { o->fd = f_open(p, O_WRONLY | O_CREAT | (app ? O_APPEND : O_TRUNC), 0660); o->buf = f_malloc(1 << 20); o->n = 0; o->tot = 0; o->bad = 0; xx_init(&o->x); return o->fd >= 0 && o->buf; }
static void out_flush(Out *o) { UP d = 0; while (d < o->n) { long w = f_write(o->fd, o->buf + d, o->n - d); if (w <= 0) { o->bad = 1; break; } d += (UP)w; } o->n = 0; }
static void out_put(Out *o, const B *p, UP n) { xx_add(&o->x, p, n); o->tot += (S64)n; ST[3] += (S64)n; while (n) { UP k = (1 << 20) - o->n; if (k > n) k = n; mcpy(o->buf + o->n, p, k); o->n += (U)k; p += k; n -= k; if (o->n == (1 << 20)) out_flush(o); } }
static int out_close(Out *o) { out_flush(o); f_close(o->fd); f_free(o->buf); return !o->bad; }
static S64 fsize(const char *p) { int fd = f_open(p, O_RDONLY, 0); if (fd < 0) return -1; long n = f_lseek(fd, 0, 2); f_close(fd); return n; }
static int fsha(const char *p, char *hex) { int fd = f_open(p, O_RDONLY, 0); if (fd < 0) return 0; B *b = f_malloc(1 << 20); Sha c; sha_init(&c); long r; while ((r = f_read(fd, b, 1 << 20)) > 0) sha_add(&c, b, (UP)r); f_close(fd); f_free(b); sha_hex(&c, hex); return 1; }
/* ---- download (libgame's libcurl, one handle for every request: kept-alive connections) */
static UP dl_write(void *p, UP sz, UP n, void *u) { UP len = sz * n, d = 0; int fd = *(int *)u; while (d < len) { long w = f_write(fd, (B *)p + d, len - d); if (w <= 0) return 0; d += (UP)w; } ST[3] += (S64)len; return len; }
static void u2s(char *o, S64 v) { char t[24]; int n = 0; if (!v) t[n++] = '0'; while (v) { t[n++] = (char)('0' + v % 10); v /= 10; } while (n) *o++ = t[--n]; *o = 0; }
static int cut(const char *from, const char *to, S64 off, S64 len) {
  int fd = f_open(from, O_RDONLY, 0); if (fd < 0) return 0; Out o; if (!out_open(&o, to, 0)) { f_close(fd); return 0; }
  B *b = f_malloc(1 << 20); S64 d = 0; int ok = b != 0;
  while (ok && d < len) { S64 k = len - d; if (k > (1 << 20)) k = 1 << 20; long r = f_pread(fd, b, (UP)k, (long)(off + d)); if (r != (long)k) ok = 0; else { out_put(&o, b, (UP)k); d += k; } }
  f_free(b); f_close(fd); return out_close(&o) && ok;
}
static int step_range(void **chp, int *fdp, const char *url, const char *path, S64 off, S64 len, S64 whole, const char *sha) {
  char hex[41], rng[64], tmp[512];
  if (fsize(path) == len && (sha[0] == '-' || (fsha(path, hex) && meq(hex, sha, 40)))) { ST[3] += len; return 1; }
  int n = slen(path); if (n > 500) { sfail("path too long", path); return 0; } mcpy(tmp, path, (UP)n); mcpy(tmp + n, ".part", 6);
  u2s(rng, off); n = slen(rng); rng[n++] = '-'; u2s(rng + n, off + len - 1);
  int tries;
  for (tries = 0; tries < 3; tries++) {
    S64 st0 = ST[3];
    *fdp = f_open(tmp, O_WRONLY | O_CREAT | O_TRUNC, 0660); if (*fdp < 0) { sfail("cannot write", tmp); return 0; }
    if (!*chp) *chp = c_init();
    if (!*chp) { f_close(*fdp); sfail("curl init failed", 0); return 0; }
    c_setopt(*chp, 10002, (void *)url); c_setopt(*chp, 20011, (void *)dl_write); c_setopt(*chp, 10001, (void *)fdp);
    c_setopt(*chp, 52, (void *)1L); c_setopt(*chp, 45, (void *)1L); c_setopt(*chp, 99, (void *)1L); c_setopt(*chp, 78, (void *)20L); c_setopt(*chp, 13, (void *)600L);
    /* 60 s 内平均低于 1 B/s 就当连接死了：老外只有 600 s 总超时，镜像卡住要等 600 s x 3 次才发现 */
    c_setopt(*chp, 19, (void *)1L); c_setopt(*chp, 20, (void *)60L);
    c_setopt(*chp, 10018, (void *)"Dalvik/2.1.0"); c_setopt(*chp, 10007, rng);
    int rc = c_perform(*chp); f_close(*fdp); c_setopt(*chp, 10007, 0);
    S64 got = fsize(tmp);
    if (rc == 0 && got == len) { f_unlink(path); f_rename(tmp, path); return 1; }
    if (rc == 0 && got == whole && fsha(tmp, hex) && meq(hex, sha, 40)) { int ok = cut(tmp, path, off, len); f_unlink(tmp); if (ok) return 1; }
    ST[3] = st0;
    if (rc == 22) break;
  }
  f_unlink(tmp); sfail("download failed", url); return 0;
}
static int step_get(void **chp, int *fdp, const char *url, const char *path, S64 size, const char *sha) {
  char hex[41];
  if (fsize(path) == size && (sha[0] == '-' || (fsha(path, hex) && meq(hex, sha, 40)))) { ST[3] += size; return 1; }
  char tmp[512]; int n = slen(path); if (n > 500) { sfail("path too long", path); return 0; } mcpy(tmp, path, (UP)n); mcpy(tmp + n, ".part", 6);
  int tries;
  for (tries = 0; tries < 3; tries++) {
    S64 st0 = ST[3];
    *fdp = f_open(tmp, O_WRONLY | O_CREAT | O_TRUNC, 0660); if (*fdp < 0) { sfail("cannot write", tmp); return 0; }
    if (!*chp) *chp = c_init();
    if (!*chp) { f_close(*fdp); sfail("curl init failed", 0); return 0; }
    c_setopt(*chp, 10002, (void *)url); c_setopt(*chp, 20011, (void *)dl_write); c_setopt(*chp, 10001, (void *)fdp);
    c_setopt(*chp, 52, (void *)1L); c_setopt(*chp, 45, (void *)1L); c_setopt(*chp, 99, (void *)1L); c_setopt(*chp, 78, (void *)20L); c_setopt(*chp, 13, (void *)600L);
    /* 60 s 内平均低于 1 B/s 就当连接死了：老外只有 600 s 总超时，镜像卡住要等 600 s x 3 次才发现 */
    c_setopt(*chp, 19, (void *)1L); c_setopt(*chp, 20, (void *)60L);
    c_setopt(*chp, 10018, (void *)"Dalvik/2.1.0"); c_setopt(*chp, 10007, 0);
    int rc = c_perform(*chp); f_close(*fdp);
    if (rc == 0 && fsize(tmp) == size && (sha[0] == '-' || (fsha(tmp, hex) && meq(hex, sha, 40)))) { f_unlink(path); f_rename(tmp, path); return 1; }
    ST[3] = st0;
    if (rc == 22) break;   /* HTTP error (404): another host / no retry */
  }
  f_unlink(tmp); sfail("download failed", url); return 0;
}
static int step_check(const char *path, S64 size, const char *sha) { char hex[41]; if (fsize(path) == size && (sha[0] == '-' || (fsha(path, hex) && meq(hex, sha, 40)))) return 1; sfail("missing or changed", path); return 0; }
/* ---- pieces */
static int read_piece(const char *path, S64 off, S64 len, B *dst) { int fd = f_open(path, O_RDONLY, 0); if (fd < 0) { sfail("cannot read", path); return 0; } S64 d = 0; while (d < len) { long r = f_pread(fd, dst + d, (UP)(len - d), (long)(off + d)); if (r <= 0) break; d += r; } f_close(fd); if (d != len) { sfail("short read", path); return 0; } return 1; }
static int oz(const B *src, long clen, B *dst, long dlen) {
  if (clen == dlen + 2 && (src[0] & 0x40)) { mcpy(dst, src + 2, (UP)dlen); return 1; }
  if (clen == dlen) { mcpy(dst, src, (UP)dlen); return 1; }
  if (!OMS.odmem) OMS.odmem = f_malloc(0x6d0d8 + 64);
  if (!OMS.odmem) return 0;
  return oodle(src, clen, dst, dlen, 1, 0, 0, 0, 0, 0, 0, OMS.odmem, 0x6d0d8, 3) == dlen;
}
/* 全量 54,595 条共享 xsub 索引的 max(dec)=32,147,600（另 6 份 xpak 最大 1,346,080）；
   64 MiB 给真实块留约 2x 余量，只挡离谱的 u32，不是逐图精确上限。 */
#define CHUNK_DEC_MAX 0x4000000u
static int chunk_out(Out *o, B *c, S64 n) {
  if (n < 0x17 || c[0] != 0x1d || c[1] != 0xf0) { out_put(o, c, (UP)n); return 1; }
  /* 4.0.0 chunks chain parts through +0x0e; each part has its own relative block offsets. */
  S64 p0 = 0;
  for (;;) {
    if (p0 + 0x17 > n) { sfail("bad chunk header", 0); return 0; }
    int nb = c[p0 + 0x16], i; B *p = c + p0 + 0x17;
    if ((S64)nb * 21 > n - p0 - 0x17) { sfail("bad chunk header", 0); return 0; }
    for (i = 0; i < nb; i++, p += 21) {
      U comp = rd32(p + 1), dec = rd32(p + 5), off = rd32(p + 9);
      if (comp == 0 || (S64)off < 0x17 || p0 + (S64)off > n || (S64)comp > n - p0 - (S64)off) { sfail("bad chunk", 0); return 0; }
      if (dec > CHUNK_DEC_MAX) { sfail("bad chunk dec", 0); return 0; }
      B *d = f_malloc((UP)dec + 64); if (!d) { sfail("no memory", 0); return 0; }
      if (!oz(c + p0 + off, (long)comp, d, (long)dec)) { f_free(d); sfail("oodle failed in a chunk", 0); return 0; }
      out_put(o, d, dec); f_free(d);
    }
    S64 nx = rd32(c + p0 + 0x0e);
    if (nx <= p0 || nx + 0x17 > n || c[nx] != 0x1d || c[nx + 1] != 0xf0) break;
    p0 = nx;
  }
  return 1;
}
static int step_ff(const char *in, const char *outp) {
  int fd = f_open(in, O_RDONLY, 0); if (fd < 0) { sfail("cannot read", in); return 0; }
  B h[0x400]; long hn = f_pread(fd, h, sizeof h, 0);
  if (hn < 0xe0 + 12 || !meq(h, "IWffn100", 8)) { f_close(fd); sfail("not a fastfile", in); return 0; }
  /* 2.11.3/3.10 put the IWC group at 0xe0; 4.0.0 fastfiles prepend a TAFF block. */
  S64 g = 0xe0; while (g + 4 <= hn && !meq(h + g, "\x02IWC", 4)) g += 4;
  if (g + 12 > hn) { f_close(fd); sfail("not a fastfile", in); return 0; }
  Q total = rd64(h + 0x38); S64 pos = g + 12; Out o; if (!out_open(&o, outp, 0)) { f_close(fd); sfail("cannot write", outp); return 0; }
  B *cb = f_malloc(0x20000), *db = f_malloc(0x10000 + 64); int ok = cb && db;
  ST[4] = (S64)total;
  while (ok && (Q)o.tot < total) {
    B bh[12]; if (f_pread(fd, bh, 12, (long)pos) != 12) { ok = 0; sfail("fastfile truncated", in); break; }
    U cs = rd32(bh), us = rd32(bh + 4); pos += 12;
    if (cs > 0x20000 || us > 0x10000 || !us) { ok = 0; sfail("bad fastfile block", in); break; }
    if (f_pread(fd, cb, cs, (long)pos) != (long)cs) { ok = 0; sfail("fastfile truncated", in); break; }
    if (!oz(cb, cs, db, us)) { ok = 0; sfail("oodle failed", in); break; }
    out_put(&o, db, us); pos += (cs + 3) & ~3U;
  }
  f_close(fd); f_free(cb); f_free(db);
  if (!out_close(&o)) { if (ok) sfail("write failed", outp); ok = 0; }
  return ok;
}
/* ---- recipe ops */
static int vget(int fd, B *buf, U *bp, U *bn, Q *v) {
  Q r = 0; int sh = 0;
  for (;;) { if (*bp == *bn) { long k = f_read(fd, buf, 65536); if (k <= 0) return 0; *bn = (U)k; *bp = 0; } B c = buf[(*bp)++]; r |= (Q)(c & 0x7f) << sh; sh += 7; if (!(c & 0x80)) break; if (sh > 63) return 0; }
  *v = r; return 1;
}
static int step_apply(const char *ops, const char *outp, S64 size, const char *xhex, int ns, char **srcs) {
  int sfd[64]; S64 soff[65]; int i; soff[0] = 0;
  if (ns < 0 || ns > 64) { sfail("too many sources", 0); return 0; }
  for (i = 0; i < ns; i++) { sfd[i] = f_open(srcs[i], O_RDONLY, 0); if (sfd[i] < 0) { sfail("cannot read", srcs[i]); while (i--) f_close(sfd[i]); return 0; } soff[i + 1] = soff[i] + f_lseek(sfd[i], 0, 2); }
  int ofd = f_open(ops, O_RDONLY, 0); Out o = {0}; int opened = 0; int ok = 1;
  if (ofd < 0) { sfail("cannot open ops", outp); ok = 0; }
  else if (!out_open(&o, outp, 0)) { sfail("cannot open output", outp); ok = 0; out_close(&o); }
  else opened = 1;
  B *ib = f_malloc(65536), *tb = f_malloc(1 << 20); U bp = 0, bn = 0; Q prev = 0; ST[4] = size;
  if (!ib || !tb) { ok = 0; sfail("no memory", 0); }
  while (ok) {
    if (bp == bn) { long k = f_read(ofd, ib, 65536); if (k <= 0) break; bn = (U)k; bp = 0; }
    B t = ib[bp++]; Q a, n;
    if (t == 0) { if (!vget(ofd, ib, &bp, &bn, &n)) { ok = 0; break; }
      while (n) { if (bp == bn) { long k = f_read(ofd, ib, 65536); if (k <= 0) { ok = 0; break; } bn = (U)k; bp = 0; } U k = bn - bp; if (k > n) k = (U)n; out_put(&o, ib + bp, k); bp += k; n -= k; } }
    else if (t == 1) { if (!vget(ofd, ib, &bp, &bn, &a) || !vget(ofd, ib, &bp, &bn, &n)) { ok = 0; break; }
      S64 d = (S64)(a >> 1) ^ -(S64)(a & 1); Q sp = prev + (Q)d; prev = sp + n;
      int s = 0; while (s < ns - 1 && (Q)soff[s + 1] <= sp) s++;
      if (sp + n > (Q)soff[s + 1]) { ok = 0; sfail("copy outside its source", 0); break; }
      while (n) { U k = n > (1 << 20) ? (1 << 20) : (U)n; long r = f_pread(sfd[s], tb, k, (long)(sp - (Q)soff[s])); if (r != (long)k) { ok = 0; sfail("source read failed", srcs[s]); break; } out_put(&o, tb, k); sp += k; n -= k; } }
    else if (t == 2) { if (!vget(ofd, ib, &bp, &bn, &n)) { ok = 0; break; } if (bp == bn) { long k = f_read(ofd, ib, 65536); if (k <= 0) { ok = 0; break; } bn = (U)k; bp = 0; } B v = ib[bp++];
      U j; for (j = 0; j < (1 << 16); j++) tb[j] = v; while (n) { U k = n > (1 << 16) ? (1 << 16) : (U)n; out_put(&o, tb, k); n -= k; } }
    else { ok = 0; sfail("bad recipe op", ops); }
  }
  if (ok == 0 && !ERR[0]) sfail("recipe ops truncated", ops);
  if (ofd >= 0) f_close(ofd);
  for (i = 0; i < ns; i++) f_close(sfd[i]);
  f_free(ib); f_free(tb);
  Q h = 0; S64 tot = 0;
  if (opened) { h = xx_end(&o.x); tot = o.tot; if (!out_close(&o)) { if (ok) sfail("write failed", outp); ok = 0; } }
  if (ok && tot != size) { ok = 0; sfail("wrong size", outp); }
  if (ok) { char hx[17]; const char *H = "0123456789abcdef"; for (i = 0; i < 16; i++) hx[i] = H[(h >> (60 - 4 * i)) & 15]; hx[16] = 0; if (!meq(hx, xhex, 16)) { ok = 0; sfail("checksum mismatch", outp); } }
  return ok;
}
/* ---- plan */
#define tokp OMS.tokp
static char *tokn(char **pp) { char *t = *pp; while (*t == ' ' || *t == '\r') t++; if (!*t) { *pp = t; return 0; } char *st = t; while (*t && *t != ' ' && *t != '\r') t++; if (*t) *t++ = 0; *pp = t; return st; }
static char *tok(void) { while (*tokp == ' ' || *tokp == '\r') tokp++; if (!*tokp) return 0; char *s = tokp; while (*tokp && *tokp != ' ' && *tokp != '\r') tokp++; if (*tokp) *tokp++ = 0; return s; }
typedef struct { char **lines; int n, t, nt, fail; void *ch; int fd; UP thr; } DJ;
static int dl_line(DJ *j, char *l) {
  char *p = l, *op = tokn(&p);
  if (!op) return 1;
  if (op[0] == 'G') { char *u = tokn(&p), *pa = tokn(&p), *sz = tokn(&p), *sh = tokn(&p); if (!u || !pa || !sz || !sh) { sfail("bad plan line", op); return 0; } return step_get(&j->ch, &j->fd, u, pa, num_(sz), sh); }
  char *u = tokn(&p), *pa = tokn(&p), *of = tokn(&p), *ln = tokn(&p), *wh = tokn(&p), *sh = tokn(&p);
  if (!u || !pa || !of || !ln || !wh || !sh) { sfail("bad plan line", op); return 0; }
  return step_range(&j->ch, &j->fd, u, pa, num_(of), num_(ln), num_(wh), sh);
}
static void *dl_thread(void *a) {
  DJ *j = a; int i;
  for (i = j->t; i < j->n; i += j->nt) { if (ST[5]) break; if (!dl_line(j, j->lines[i])) { j->fail = 1; ST[5] = 1; break; } ST[1]++; }
  return 0;
}
static S64 num(const char *s) { S64 v = 0; if (!s) return -1; while (*s >= '0' && *s <= '9') v = v * 10 + (*s++ - '0'); return v; }
static void *work(void *arg) {
  char *p = OMS.plan; int line = 0; ST[1] = 0; ST[5] = 0;
  while (*p) {
    /* a run of downloads (G / H lines, at least 8): NT parallel transfers */
    if ((p[0] == 'G' || p[0] == 'H') && p[1] == ' ') {
      char *q = p; int n = 0; while ((q[0] == 'G' || q[0] == 'H') && q[1] == ' ') { n++; while (*q && *q != '\n') q++; if (!*q) break; q++; }
      if (n >= 8) {
        /* Classic recipes have ~1,900 tiny CDN objects: four connections serialise by round-trip latency.
         * Larger queues use eight keep-alive workers (still well below upstream's 12 for BO6 plans). */
        int nt = n >= 500 ? 8 : 4;
        char **ls = f_malloc(sizeof(char *) * (UP)n); DJ *jb = f_malloc(sizeof(DJ) * (UP)nt); int i, bad = 0;
        if (!ls || !jb) { f_free(ls); f_free(jb); sfail("no memory", 0); ST[0] = 3; return 0; }
        q = p; for (i = 0; i < n; i++) { ls[i] = q; while (*q && *q != '\n') q++; if (*q) *q++ = 0; }
        ST[3] = 0; ST[4] = 0;
        for (i = 0; i < nt; i++) { jb[i].lines = ls; jb[i].n = n; jb[i].t = i; jb[i].nt = nt; jb[i].fail = 0; jb[i].ch = 0; jb[i].fd = -1; jb[i].thr = 0; if (f_pthread_create(&jb[i].thr, 0, dl_thread, &jb[i]) != 0) { jb[i].thr = 0; dl_thread(&jb[i]); } }
        for (i = 0; i < nt; i++) { if (jb[i].thr) f_pthread_join(jb[i].thr, 0); if (jb[i].fail) bad = 1; }
        f_free(ls); f_free(jb); line += n; ST[1] = line;
        if (bad || ST[5]) { if (!ERR[0]) sfail("download failed", 0); ST[0] = 3; return 0; }
        p = q; continue;
      }
    }
    char *e = p; while (*e && *e != '\n') e++; int last = !*e; *e = 0; tokp = p;
    char *op = tok(); ST[1] = ++line; ST[3] = 0; ST[4] = 0; int ok = 1;
    if (!op) ok = 1;
    else if (op[0] == 'G') { char *u = tok(), *pa = tok(), *sz = tok(), *sh = tok(); ST[4] = num(sz); ok = u && pa && sh && step_get(&OMS.ch, &OMS.dl_fd, u, pa, num(sz), sh); if (!u || !sh) sfail("bad plan line", op); }
    else if (op[0] == 'H') { char *u = tok(), *pa = tok(), *of = tok(), *ln = tok(), *wh = tok(), *sh = tok(); ST[4] = num(ln); ok = u && pa && sh && step_range(&OMS.ch, &OMS.dl_fd, u, pa, num(of), num(ln), num(wh), sh); if (!sh) sfail("bad plan line", op); }
    else if (op[0] == 'L') { char *pa = tok(), *sz = tok(), *sh = tok(); ok = pa && sh && step_check(pa, num(sz), sh); }
    else if (op[0] == 'R') {   /* any number of pieces, streamed */
      char *out = tok(); S64 n = num(tok()), j; Out o = {0}; int opened = 0; B *b = f_malloc(1 << 20);
      ok = out && b && n >= 0;
      if (ok) { opened = out_open(&o, out, 0); if (!opened) out_close(&o); ok = opened; }
      if (!ok) sfail("cannot write", out);
      for (j = 0; ok && j < n; j++) { char *pp = tok(); S64 po = num(tok()), pl = num(tok()), d = 0;
        if (!pp || po < 0 || pl < 0) { ok = 0; sfail("bad plan line", op); break; }
        while (ok && d < pl) { S64 k = pl - d; if (k > (1 << 20)) k = 1 << 20; ok = read_piece(pp, po + d, k, b); if (ok) out_put(&o, b, (UP)k); d += k; } }
      if (b) f_free(b);
      if (opened && !out_close(&o) && ok) { ok = 0; sfail("write failed", out); }
    }
    else if (op[0] == 'K') {   /* n chunks of <= 64 pieces each, each decoded */
      char *out = tok(); S64 n = num(tok()), i, j; Out o = {0}; int opened = 0;
      ok = out && n >= 0;
      if (ok) { opened = out_open(&o, out, 0); if (!opened) out_close(&o); ok = opened; }
      if (!ok) sfail("cannot write", out);
      for (i = 0; ok && i < n; i++) {
        S64 np = num(tok()), tot = 0; char *pp[64]; S64 po[64], pl[64];
        if (np < 1 || np > 64) { ok = 0; sfail("bad plan line", op); break; }
        for (j = 0; j < np; j++) { pp[j] = tok(); po[j] = num(tok()); pl[j] = num(tok()); if (!pp[j] || po[j] < 0 || pl[j] < 0) { ok = 0; sfail("bad plan line", op); } tot += pl[j]; }
        if (!ok) break;
        B *c = f_malloc((UP)tot + 64); if (!c) { ok = 0; sfail("no memory", 0); break; }
        S64 at = 0; for (j = 0; ok && j < np; j++) { ok = read_piece(pp[j], po[j], pl[j], c + at); at += pl[j]; }
        if (ok) ok = chunk_out(&o, c, tot);
        f_free(c);
      }
      if (opened && !out_close(&o) && ok) { ok = 0; sfail("write failed", out); }
    }
    else if (op[0] == 'F') { char *a = tok(), *b = tok(); ok = a && b && step_ff(a, b); }
    else if (op[0] == 'A') { char *ops = tok(), *out = tok(), *sz = tok(), *xh = tok(); S64 n = num(tok()), i; char *srcs[64];
      if (!ops || !out || !xh || n < 0 || n > 64) { ok = 0; sfail("bad plan line", op); }
      for (i = 0; ok && i < n; i++) { srcs[i] = tok(); if (!srcs[i]) { ok = 0; sfail("bad plan line", op); } }
      if (ok) ok = step_apply(ops, out, num(sz), xh, (int)n, srcs); }
    else if (op[0] == 'M') { char *a = tok(), *b = tok(); f_unlink(b); ok = a && b && f_rename(a, b) == 0; if (!ok) sfail("rename failed", a); }
    else if (op[0] == 'X') { char *a = tok(); if (a) f_unlink(a); }
    else { ok = 0; sfail("unknown plan step", op); }
    if (!ok) { ST[0] = 3; return 0; }
    if (last) break; p = e + 1;
  }
  ST[0] = 2; return 0;
}
int om_start(char *plan) { if (ST[0] == 1) return -1; OMS.plan = plan; ERR[0] = 0; ST[0] = 1; ST[1] = 0; ST[2] = 0; ST[3] = 0; ST[4] = 0; if (f_pthread_create(OMS.thr, 0, work, 0) != 0) { ST[0] = 3; sfail("no thread", 0); return -2; } return 0; }
/* for the PC-side test (oldmap_recipe.py --selftest): xxh64 of a buffer */
Q om_xxh64(const B *p, UP n) { Xx x; xx_init(&x); xx_add(&x, p, n); return xx_end(&x); }
