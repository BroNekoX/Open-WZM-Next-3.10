/* alldl.c - ALL GAME CONTENT on Android: a local copy of the game's streamed map detail (Frida CModule, wzm_android.js
 * "[alldl]"). Written by Claude 2026-12-14.
 * The phone's own installer keeps every shard its device needs, but the streamed texture / model detail
 * (cod-assets.cdn.callofduty.com/android/wzm_2/23/<xx>/<key>_<size>_<flag>, listed by the *_cdn.xpak files) is only
 * fetched while playing and kept in the game's own size-limited cache. This downloads every chunk the phone's lists
 * name into files/wzm_cdni/cod-assets.cdn.callofduty.com/android/wzm_2/23/<xx>/<name>, where the offline responder of
 * [cdnioff] serves them when the phone has no network.
 * Plan (written by wzm_android.js): one line per chunk, "<name> <size>"; a file already there with that size is kept.
 * N threads (own curl handle each, libgame's curl), file i goes to thread i % N.
 * Status cells (read by JS): ST 0 state (1 running, 2 done, 3 failed to start), 1 lines, 2 threads, 3 stop request;
 * TS per thread t: [4t] files downloaded, [4t+1] bytes downloaded, [4t+2] files failed, [4t+3] files already there. */
typedef unsigned char B; typedef long long S64; typedef unsigned long UP;
extern volatile S64 ST[8];
extern volatile S64 TS[256];
extern char ERR[256];
extern volatile int TIDS[64];   /* the download threads (Linux tid): their connects are not sent to the local server */
extern int f_gettid(void);
/* CModule globals are read-only: all mutable state lives in this JS cell (>= 1024 bytes, zeroed) */
typedef struct { char *plan; char *root; char *base; char **lines; S64 n; S64 nt; UP thr[64]; int targ[64]; UP master; } State;
extern State ADS;
extern int f_open(const char *, int, int);
extern int f_close(int);
extern long f_write(int, const void *, UP);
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
#define O_RDONLY 0
#define O_WRONLY 1
#define O_CREAT 0x40
#define O_TRUNC 0x200
typedef struct { int fd; int t; int bad; int pad; B *mem; S64 got; S64 cap; } Wd;
static int slen(const char *s) { int n = 0; while (s[n]) n++; return n; }
static char *scat(char *o, const char *s) { while (*s) *o++ = *s++; *o = 0; return o; }
static void sfail(const char *a) { int i = 0; while (a && *a && i < 250) ERR[i++] = *a++; ERR[i] = 0; }
static S64 fsize(const char *p) { int fd = f_open(p, O_RDONLY, 0); if (fd < 0) return -1; long n = f_lseek(fd, 0, 2); f_close(fd); return n; }
static UP wr(void *p, UP sz, UP n, void *u) {
  Wd *w = u; UP len = sz * n, d = 0;
  if (w->mem) {
    if (len > (UP)(w->cap - w->got)) { w->bad = 1; return 0; }
    while (d < len) { w->mem[w->got + (S64)d] = ((const B *)p)[d]; d++; }
    w->got += (S64)len;
  } else {
    while (d < len) { long k = f_write(w->fd, (B *)p + d, len - d); if (k <= 0) { w->bad = 1; return 0; } d += (UP)k; }
  }
  TS[4 * w->t + 1] += (S64)len; return len;
}
/* one chunk: 2 = downloaded, 1 = already there, 0 = failed */
static int get1(void **ch, int *init, int t, const char *name, S64 size) {
  char url[256], path[512], part[520], xx[4]; char *o;
  int nl = slen(name); if (nl < 20 || nl > 60) return 0;
  xx[0] = name[14]; xx[1] = name[15]; xx[2] = '/'; xx[3] = 0;   /* <key:016x>: the folder is the key's low byte */
  o = scat(path, ADS.root); o = scat(o, xx); scat(o, name);
  if (fsize(path) == size) return 1;
  o = scat(url, ADS.base); o = scat(o, xx); scat(o, name);
  o = scat(part, path); scat(o, ".part");
  int attempt;
  for (attempt = 0; attempt < 3; attempt++) {
    if (ST[3]) return 0;
    Wd w; w.fd = f_open(part, O_WRONLY | O_CREAT | O_TRUNC, 0660); w.t = t; w.bad = 0; w.mem = 0; w.got = 0; w.cap = 0;
    if (w.fd < 0) { sfail("cannot write the content folder"); return 0; }
    if (!*ch) { *ch = c_init(); *init = 0; }
    if (!*ch) { f_close(w.fd); sfail("curl init failed"); return 0; }
    /* the options that stay the same are set once per handle: every curl_easy_setopt call also passes the JS hook of
     * [cdnioff] (on 0x48df7a4), which made the many small files slow */
    if (!*init) {
      c_setopt(*ch, 20011, (void *)wr); c_setopt(*ch, 52, (void *)1L); c_setopt(*ch, 45, (void *)1L); c_setopt(*ch, 99, (void *)1L);
      c_setopt(*ch, 78, (void *)20L); c_setopt(*ch, 13, (void *)300L); c_setopt(*ch, 19, (void *)1024L); c_setopt(*ch, 20, (void *)30L);
      c_setopt(*ch, 10018, (void *)"Dalvik/2.1.0"); *init = 1;
    }
    c_setopt(*ch, 10002, (void *)url); c_setopt(*ch, 10001, (void *)&w);
    int rc = c_perform(*ch);
    f_close(w.fd);
    if (rc == 0 && !w.bad && fsize(part) == size && f_rename(part, path) == 0) return 2;
    f_unlink(part);
    if (rc == 22) break;          /* the CDN answered with an error (not there): no retry */
  }
  return 0;
}
static void *worker(void *a) {
  int t = *(int *)a, init = 0; void *ch = 0; S64 i;
  TIDS[t] = f_gettid();
  for (i = t; i < ADS.n; i += ADS.nt) {
    if (ST[3]) break;
    char *l = ADS.lines[i], *sp = l; while (*sp && *sp != ' ') sp++;
    if (!*sp) { TS[4 * t + 2]++; continue; }
    *sp = 0; S64 size = 0; char *q = sp + 1; while (*q >= '0' && *q <= '9') size = size * 10 + (*q++ - '0');
    int r = get1(&ch, &init, t, l, size);
    if (r == 2) TS[4 * t]++; else if (r == 1) TS[4 * t + 3]++; else TS[4 * t + 2]++;
    *sp = ' ';
  }
  TIDS[t] = 0;
  return 0;
}
static void *master(void *arg) {
  S64 i, n = 0; char *p = ADS.plan;
  for (char *s = p; *s; s++) if (*s == '\n') n++;
  ADS.lines = f_malloc((UP)(n + 1) * sizeof(char *));
  if (!ADS.lines) { sfail("out of memory"); ST[0] = 3; return 0; }
  n = 0; char *s = p;
  while (*s) { char *e = s; while (*e && *e != '\n') e++; if (e > s) ADS.lines[n++] = s; if (!*e) break; *e = 0; s = e + 1; }
  ADS.n = n; ST[1] = n;
  for (i = 0; i < ADS.nt; i++) { ADS.targ[i] = (int)i; ADS.thr[i] = 0; if (f_pthread_create(&ADS.thr[i], 0, worker, &ADS.targ[i]) != 0) ADS.thr[i] = 0; }
  int started = 0;
  for (i = 0; i < ADS.nt; i++) if (ADS.thr[i]) { started++; f_pthread_join(ADS.thr[i], 0); }
  if (!started) { sfail("no download thread"); ST[0] = 3; return 0; }
  f_free(ADS.lines); ADS.lines = 0;
  ST[0] = 2;
  return 0;
}
/* plan: "<name> <size>\n"...; root / base end with '/'; nt 1..64 threads */
int ad_start(char *plan, char *root, char *base, int nt) {
  if (ST[0] == 1) return -1;
  int i; for (i = 0; i < 256; i++) TS[i] = 0;
  ERR[0] = 0; ST[1] = 0; ST[3] = 0;
  ADS.plan = plan; ADS.root = root; ADS.base = base; ADS.nt = nt < 1 ? 1 : nt > 62 ? 62 : nt; ST[2] = ADS.nt;   /* TS slot 63: the server's fetches */
  ST[0] = 1;
  if (f_pthread_create(&ADS.master, 0, master, 0) != 0) { ST[0] = 3; sfail("no thread"); return -2; }
  return 0;
}

/* ---------------------------------------------------------------- local content server (2026-12-14)
 * The game's content streamer asks http://cod-assets.cdn.callofduty.com/android/wzm_2/23/... itself (plain HTTP, its own
 * socket code). wzm_android.js sends its connections here (offline: the name answers 127.0.0.1; online: connects to
 * the CDN's addresses on port 80). A chunk that is on the phone is answered from files/wzm_cdni/cod-assets.../; a chunk
 * that is not there is fetched from the CDN (https, so it does not come back here) when SV[7] (online) is set, kept in
 * that folder, then answered; else (or if the fetch fails) 404, as the CDN does for a chunk it does not have.
 * One thread per connection (keep-alive: the streamer sends many requests on one connection).
 * SV (read by JS): 0 port, 1 answered from the phone, 2 bytes from the phone, 3 fetched + kept, 4 bytes fetched,
 * 5 not found (404), 6 connections, 7 online (fetch missing chunks), 8 errors, 9 fetches that failed (network),
 * 10 acceptor gave up (same fd invariant / persistent error); the acceptor thread exits. */
extern volatile S64 SV[16];
extern int n_socket(int, int, int);
extern int n_bind(int, const void *, unsigned);
extern int n_listen(int, int);
extern int n_accept(int, void *, void *);
extern int n_getsockname(int, void *, unsigned *);
extern long n_recv(int, void *, UP, int);
extern long n_send(int, const void *, UP, int);
extern long f_read(int, void *, UP);
extern int f_mkdir(const char *, int);
extern int f_pthread_detach(UP);
extern int *f_errno(void);
extern int f_usleep(unsigned);
typedef struct { int fd; int pad; } Conn;
extern char SROOT[512];     /* files/wzm_cdni/cod-assets.cdn.callofduty.com (no '/' at the end) */
extern char SBASE[128];     /* https://cod-assets.cdn.callofduty.com */
static int sendall(int fd, const void *p, UP n) { UP d = 0; while (d < n) { long k = n_send(fd, (const B *)p + d, n - d, 0x4000 /* MSG_NOSIGNAL */); if (k <= 0) return 0; d += (UP)k; } return 1; }
static int u2a(char *o, S64 v) { char t[24]; int n = 0, k = 0; if (!v) t[n++] = '0'; while (v) { t[n++] = (char)('0' + v % 10); v /= 10; } while (n) o[k++] = t[--n]; o[k] = 0; return k; }
static void mcpy_(char *d, const char *s, int n) { while (n-- > 0) *d++ = *s++; }
static int hexv(char c) { return c >= '0' && c <= '9' ? c - '0' : c >= 'a' && c <= 'f' ? c - 'a' + 10 : -1; }
/* "/android/wzm_2/23/xx/<key16>_<size8>_<f>": the path is ours to serve (and its size) */
static S64 chunk_size(const char *up) {
  if (up[0] != '/' || up[1] != 'a') return -1;
  const char *a = "/android/wzm_"; int i; for (i = 0; a[i]; i++) if (up[i] != a[i]) return -1;
  for (i = 0; up[i]; i++) { char c = up[i]; if (!((c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '_' || c == '/' || c == '.')) return -1; if (c == '.' && up[i + 1] == '.') return -1; }
  int sl = 0; for (i = 0; up[i]; i++) if (up[i] == '/') sl = i;
  const char *nm = up + sl + 1; if (slen(nm) < 27 || nm[16] != '_' || nm[25] != '_') return -1;
  S64 v = 0; for (i = 17; i < 25; i++) { int h = hexv(nm[i]); if (h < 0) return -1; v = v * 16 + h; }
  return v;
}
/* [keepfree], otherwzm 202612280205 adc: do not let opportunistic detail cache
 * consume the writer's reserve. Missing SROOT is normal before the first download;
 * stat the already-existing files root instead of treating failure as permission.
 * Disk reservations prevent concurrent connections overshooting that reserve.
 * Unretained chunks are bounded per item and in total, then released after one response. */
#define CACHE_KEEP_FREE 1073741824LL
#define CACHE_CHUNK_MAX 33554432LL
#define CACHE_BUDGET 67108864LL
typedef struct { UP mu[8]; S64 used, peak, refused, fallbacks, disk; } Cache;
extern Cache CC;
extern char STORAGE[512];
extern int f_statvfs(const char *, void *);
extern int f_lock(void *);
extern int f_unlock(void *);
static S64 cache_avail(const char *p) {
  S64 v[32]; int i; for (i = 0; i < 32; i++) v[i] = 0;
  if (f_statvfs(p, v) != 0 || v[1] <= 0 || v[4] < 0) return -1;
  if (v[4] > 0x7fffffffffffffffLL / v[1]) return 0x7fffffffffffffffLL;
  return v[4] * v[1];
}
static int cache_keep(S64 size) {
  int ok = 0; S64 a = cache_avail(SROOT); if (a < 0) a = cache_avail(STORAGE);
  f_lock(CC.mu);
  if (a >= 0 && CC.disk >= 0 && a >= CACHE_KEEP_FREE && a - CACHE_KEEP_FREE >= CC.disk && a - CACHE_KEEP_FREE - CC.disk >= size) { CC.disk += size; ok = 1; }
  f_unlock(CC.mu); return ok;
}
static void cache_unkeep(S64 size) { f_lock(CC.mu); CC.disk -= size; f_unlock(CC.mu); }
static int cache_take(S64 size) {
  int ok = 0;
  if (size <= 0 || size > CACHE_CHUNK_MAX) return 0;
  f_lock(CC.mu); if (CC.used >= 0 && CC.used <= CACHE_BUDGET - size) { CC.used += size; if (CC.used > CC.peak) CC.peak = CC.used; ok = 1; } else CC.refused++; f_unlock(CC.mu);
  return ok;
}
static void cache_drop(S64 size) { f_lock(CC.mu); CC.used -= size; f_unlock(CC.mu); }
static void cache_hit(void) { f_lock(CC.mu); CC.fallbacks++; f_unlock(CC.mu); }
/* 1 = kept (path), 2 = bounded memory copy in *out (size bytes; caller frees it and
 * releases the cache_take(size) reservation with cache_drop(size)), 0 = no such chunk,
 * -1 = retry later. */
static int fetch1(void **ch, int *init, const char *up, const char *path, S64 size, B **out) {
  char url[400], part[600], tid[24]; char *o; int keep = cache_keep(size);
again:
  o = scat(url, SBASE); scat(o, up);
  u2a(tid, (S64)(UP)ch & 0xffffff); o = scat(part, path); o = scat(o, ".f"); scat(o, tid);
  { char d[600]; int sl = 0, i; scat(d, path); for (i = 0; d[i]; i++) if (d[i] == '/') sl = i; d[sl] = 0; f_mkdir(d, 0770); }
  Wd w; w.fd = -1; w.t = 63; w.bad = 0; w.mem = 0; w.got = 0; w.cap = 0;
  if (keep && (w.fd = f_open(part, O_WRONLY | O_CREAT | O_TRUNC, 0660)) < 0) { cache_unkeep(size); keep = 0; }
  if (!keep) {
    if (!cache_take(size)) return -1;
    w.cap = size; w.mem = (B *)f_malloc((UP)size);
    if (!w.mem) { cache_drop(size); return -1; }
  }
  if (!*ch) { *ch = c_init(); *init = 0; }
  if (!*ch) { if (keep) { f_close(w.fd); f_unlink(part); cache_unkeep(size); } else { cache_drop(size); f_free(w.mem); } return -1; }
  if (!*init) {
    c_setopt(*ch, 20011, (void *)wr); c_setopt(*ch, 52, (void *)1L); c_setopt(*ch, 45, (void *)1L); c_setopt(*ch, 99, (void *)1L);
    c_setopt(*ch, 78, (void *)10L); c_setopt(*ch, 13, (void *)60L); c_setopt(*ch, 10018, (void *)"Dalvik/2.1.0"); *init = 1;
  }
  c_setopt(*ch, 10002, (void *)url); c_setopt(*ch, 10001, (void *)&w);
  int rc = c_perform(*ch);
  if (!keep) {
    if (rc == 0 && !w.bad && w.got == size) { cache_hit(); SV[4] += size; *out = w.mem; return 2; }
    cache_drop(size); f_free(w.mem); return rc == 22 ? 0 : -1;
  }
  f_close(w.fd);
  if (rc == 0 && !w.bad && fsize(part) == size && f_rename(part, path) == 0) { cache_unkeep(size); SV[3]++; SV[4] += size; return 1; }
  f_unlink(part); cache_unkeep(size);
  if (w.bad) { keep = 0; goto again; }  /* write failed: retry into the bounded memory path */
  return rc == 22 ? 0 : -1;   /* 22: the CDN answered with an error (404 as well); else the network failed */
}
static int answer(int fd, int head, int code, S64 len, int keep) {
  char h[256]; char *o = h;
  o = scat(o, code == 200 ? "HTTP/1.1 200 OK\r\n" : code == 206 ? "HTTP/1.1 206 Partial Content\r\n" : "HTTP/1.1 404 Not Found\r\n");
  o = scat(o, "Content-Length: "); o += u2a(o, len); o = scat(o, "\r\nContent-Type: application/octet-stream\r\nConnection: ");
  o = scat(o, keep ? "keep-alive\r\n\r\n" : "close\r\n\r\n");
  return sendall(fd, h, (UP)(o - h));
}
static void *serve_conn(void *arg) {
  Conn *cn = arg; int fd = cn->fd; f_free(cn);
  char *buf = f_malloc(8192), *io = f_malloc(65536); int blen = 0; void *ch = 0; int init = 0;
  if (!buf || !io) { f_free(buf); f_free(io); f_close(fd); return 0; }
  SV[6]++;
  for (;;) {
    int end = -1, i;
    for (;;) {
      for (i = 0; i + 3 < blen; i++) if (buf[i] == '\r' && buf[i + 1] == '\n' && buf[i + 2] == '\r' && buf[i + 3] == '\n') { end = i + 4; break; }
      if (end >= 0 || blen >= 8191) break;
      long k = n_recv(fd, buf + blen, (UP)(8191 - blen), 0); if (k <= 0) break; blen += (int)k;
    }
    if (end < 0) break;
    char req[1024]; int rl = end < 1023 ? end : 1023; mcpy_(req, buf, rl); req[rl] = 0;
    for (i = end; i < blen; i++) buf[i - end] = buf[i]; blen -= end;
    int head = req[0] == 'H';
    char up[300]; int u = 0; char *p = req; while (*p && *p != ' ') p++; if (*p) p++;
    while (*p && *p != ' ' && *p != '?' && u < 299) up[u++] = *p++; up[u] = 0;
    int keep = 1; { char *q = req; for (; *q; q++) if ((q[0] == 'c' || q[0] == 'C') && q[1] == 'l' && q[2] == 'o' && q[3] == 's' && q[4] == 'e' && q > req && q[-1] == ' ') keep = 0; }
    S64 rs = -1, re = -1; { char *q = req; for (; *q; q++) if ((q[0] == 'r' || q[0] == 'R') && q[1] == 'a' && q[2] == 'n' && q[3] == 'g' && q[4] == 'e' && q[5] == ':') {
        q += 6; while (*q == ' ') q++; if (q[0] == 'b' && q[5] == '=') { q += 6; S64 a = 0, z = -1; int ha = 0; while (*q >= '0' && *q <= '9') { a = a * 10 + (*q++ - '0'); ha = 1; } if (*q == '-') { q++; if (*q >= '0' && *q <= '9') { z = 0; while (*q >= '0' && *q <= '9') z = z * 10 + (*q++ - '0'); } } if (ha) { rs = a; re = z; } } break; } }
    S64 size = chunk_size(up);
    char path[600]; path[0] = 0;
    if (size >= 0) { char *o = scat(path, SROOT); scat(o, up); }   /* SROOT is the host folder, up starts with /android/ */
    int code = 404; int ffd = -1; S64 n = 0; B *mem = 0;
    if (size >= 0) {
      /* a network failure while fetching: the connection is closed without an answer, as when the CDN is not
       * reachable (the streamer then tries again later); a CDN error: 404 */
      if (fsize(path) != size && SV[7] && fetch1(&ch, &init, up, path, size, &mem) < 0) { SV[9]++; break; }
      if (mem) n = size;
      else {
        ffd = f_open(path, O_RDONLY, 0);
        if (ffd >= 0) { n = f_lseek(ffd, 0, 2); if (n != size) { f_close(ffd); ffd = -1; } }
      }
    }
    if (!mem && ffd < 0) { SV[5]++; if (!answer(fd, head, 404, 0, keep)) break; if (!keep) break; continue; }
    S64 a = 0, z = n - 1; if (rs >= 0 && rs < n) { a = rs; if (re >= 0 && re < n) z = re; code = 206; } else code = 200;
    int ok = 1;
    if (code == 206) { char h[300]; char *o = h; o = scat(o, "HTTP/1.1 206 Partial Content\r\nContent-Length: "); o += u2a(o, z - a + 1);
      o = scat(o, "\r\nContent-Range: bytes "); o += u2a(o, a); o = scat(o, "-"); o += u2a(o, z); o = scat(o, "/"); o += u2a(o, n);
      o = scat(o, "\r\nContent-Type: application/octet-stream\r\nConnection: "); o = scat(o, keep ? "keep-alive\r\n\r\n" : "close\r\n\r\n"); ok = sendall(fd, h, (UP)(o - h)); }
    else ok = answer(fd, head, 200, n, keep);
    if (ok && !head) {
      S64 left = z - a + 1;
      if (mem) { if (left > 0 && !sendall(fd, mem + a, (UP)left)) ok = 0; }
      else { f_lseek(ffd, a, 0);
        while (left > 0) { long r = f_read(ffd, io, left > 65536 ? 65536 : (UP)left); if (r <= 0) { ok = 0; break; } if (!sendall(fd, io, (UP)r)) { ok = 0; break; } left -= r; } }
    }
    if (ffd >= 0) f_close(ffd);
    if (mem) { f_free(mem); cache_drop(size); }   /* fetch1 reserved size in CC for the memory copy */
    if (ok) { SV[1]++; SV[2] += z - a + 1; } else { SV[8]++; break; }
    if (!keep) break;
  }
  f_close(fd); f_free(buf); f_free(io);
  return 0;
}
static void *acceptor(void *arg) {
  int ls = (int)(S64)arg, fails = 0;
  for (;;) {
    int c = n_accept(ls, 0, 0);
    if (c < 0) {
      int e = *f_errno();
      SV[8]++;
      /* bionic errno values: EINTR=4, EBADF=9, EINVAL=22, ECONNABORTED=103. */
      if (e == 4 || e == 103) { f_usleep(1000); continue; }   /* transient: 1 ms, no spin */
      if (e == 9 || e == 22) { SV[10]++; return 0; }          /* listening fd is gone */
      if (++fails >= 64) { SV[10]++; return 0; }               /* persistent EMFILE etc: stop */
      f_usleep(10000); continue;
    }
    fails = 0;
    Conn *cn = f_malloc(sizeof(Conn)); if (!cn) { f_close(c); continue; }
    cn->fd = c; UP th = 0;
    if (f_pthread_create(&th, 0, serve_conn, cn) != 0) { f_close(c); f_free(cn); continue; }
    f_pthread_detach(th);
  }
  return 0;
}
/* 127.0.0.1:<any port>; returns the port (also SV[0]) or a negative error */
int ad_srv_start(void) {
  if (SV[0]) return (int)SV[0];
  int s = n_socket(2, 1, 0); if (s < 0) return -1;
  B sa[16]; int i; for (i = 0; i < 16; i++) sa[i] = 0; sa[0] = 2; sa[4] = 127; sa[7] = 1;
  if (n_bind(s, sa, 16) != 0 || n_listen(s, 64) != 0) { f_close(s); return -2; }
  unsigned l = 16; if (n_getsockname(s, sa, &l) != 0) { f_close(s); return -3; }
  int port = (sa[2] << 8) | sa[3];
  UP th = 0; if (f_pthread_create(&th, 0, acceptor, (void *)(S64)s) != 0) { f_close(s); return -4; }
  f_pthread_detach(th);
  SV[0] = port; return port;
}
