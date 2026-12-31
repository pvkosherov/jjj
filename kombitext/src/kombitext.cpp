// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Required Notice: Copyright (c) 2026 nanaisu - NBT-AAD (https://github.com/Sq00ky/Supra-iDrive6-Android-Auto)
//
// kombitext — свой текст в километража (KOMBI) на BMW G-серия с NBT Evo (iDrive 6).
//
// Километражът по Ethernet има услуга за указания на навигацията (BMW.IC.Guidance, SOME/IP 0xB006, 160.48.199.96:30502).
// Програмата „рисува“ маршрут с една маневра, но в полето за улица слага наш текст, а в полето за разстояние — наше число.
// Самата връзка с километража е kombi.h от st1ng/nbtevo-carplay-advanced (порт на проверения в кола код на NBT-AAD); тук е
// само логиката кога какво се праща.
//
// Работи като LD_PRELOAD на /bin/cat на hu-omap (конструкторът върши работата и излиза), както libcpprobe.so:
//   KT_MODE=show  KT_TEXT="Здравей"  [KT_DIST=92] [KT_UNIT=3] [KT_DIR=1] [KT_SECONDS=20]   LD_PRELOAD=libkombitext.so /bin/cat
//   KT_MODE=show  KT_FILE=/dev/shmem/kombitext.txt [KT_SECONDS=0]                         LD_PRELOAD=libkombitext.so /bin/cat
//       файлът: 1-ви ред текст, 2-ри ред разстояние (по желание), 3-ти ред стрелка (по желание); чете се всяка секунда,
//       промяна = обновяване; файлът изтрит или с текст "off" = край. KT_SECONDS=0: докато файлът е там.
//   KT_MODE=clear     махане на показаното (фабричната отмяна на маршрута)
//   KT_MODE=probe     само проверка дали километражът отговаря (нищо не се праща)
//   KT_ADDR=a.b.c.d:port   друг адрес (тестове); KT_FORCE=1   и когато CarPlay в момента показва маршрут
// В края на show винаги се праща отмяна, за да не остане стрелка.
// Единици (KT_UNIT): 0 km, 1 mi, 3 m, 4 yd, 5 ft. Стрелки (KT_DIR): 1 направо, 6 ляво, 7 дясно, 10 финал, ... (kombi.h).
#ifdef KOMBI_HOST
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>
#include <time.h>
const int kOpenWrite = O_WRONLY | O_CREAT | O_TRUNC;
#else
extern "C" {
char *getenv(const char *);
int open(const char *, int, ...);
long read(int, void *, unsigned long);
long write(int, const void *, unsigned long);
void _exit(int);
int rename(const char *, const char *);
long time(long *);
}
const int kOpenWrite = 1 | 0x100 | 0x200;  // QNX: O_WRONLY | O_CREAT | O_TRUNC
#endif
#include "kombi.h"

#ifndef KOMBI_HOST
extern "C" {  // clang's EABI helpers; QNX's libc.so.3 does not export them
__attribute__((visibility("hidden"))) void __aeabi_memcpy8(void *d, const void *s, __SIZE_TYPE__ n) { memcpy(d, s, n); }
__attribute__((visibility("hidden"))) void __aeabi_memcpy4(void *d, const void *s, __SIZE_TYPE__ n) { memcpy(d, s, n); }
__attribute__((visibility("hidden"))) void __aeabi_memcpy(void *d, const void *s, __SIZE_TYPE__ n) { memcpy(d, s, n); }
__attribute__((visibility("hidden"))) void __aeabi_memclr8(void *p, __SIZE_TYPE__ n) { memset(p, 0, n); }
__attribute__((visibility("hidden"))) void __aeabi_memclr4(void *p, __SIZE_TYPE__ n) { memset(p, 0, n); }
__attribute__((visibility("hidden"))) void __aeabi_memclr(void *p, __SIZE_TYPE__ n) { memset(p, 0, n); }
}
#endif

namespace {
typedef unsigned u32;

void out(const char *s) {
  unsigned long n = 0;
  while (s[n])
    n++;
  write(1, s, n);
}
void logLine(const char *s) {
  out(s);
  out("\n");
}

int toInt(const char *s, int def) {
  if (!s || !*s)
    return def;
  int v = 0, sign = 1;
  if (*s == '-') {
    sign = -1;
    s++;
  }
  for (; *s >= '0' && *s <= '9'; s++)
    v = v * 10 + (*s - '0');
  return v * sign;
}
bool eq(const char *a, const char *b) {
  while (*a && *a == *b) {
    a++;
    b++;
  }
  return *a == *b;
}
void cpy(char *d, u32 cap, const char *s, u32 n) {
  u32 i = 0;
  while (i < n && s[i] && s[i] != '\n' && s[i] != '\r' && i + 1 < cap) {
    d[i] = s[i];
    i++;
  }
  d[i] = 0;
}
u32 len(const char *s) {
  u32 n = 0;
  while (s[n])
    n++;
  return n;
}

struct Msg {
  char text[96], dist[16];
  int dir, unit;
};

// defaults from the environment; a file overrides the lines it has
void fromEnv(Msg &m) {
  const char *t = getenv("KT_TEXT"), *d = getenv("KT_DIST");
  cpy(m.text, sizeof m.text, t ? t : "", 0xffff);
  cpy(m.dist, sizeof m.dist, d && *d ? d : "0", 0xffff);
  m.dir = toInt(getenv("KT_DIR"), kombi::kStraight);
  m.unit = toInt(getenv("KT_UNIT"), 3);
}

// 0 = no file (or "off"), 1 = read
int fromFile(const char *path, Msg &m) {
  char b[256];
  int fd = open(path, 0);
  if (fd < 0)
    return 0;
  long n = read(fd, b, sizeof b - 1);
  close(fd);
  if (n < 0)
    return 0;
  b[n] = 0;
  const char *line[3] = { b, 0, 0 };
  u32 k = 1;
  for (long i = 0; i < n && k < 3; i++)
    if (b[i] == '\n')
      line[k++] = b + i + 1;
  char first[96];
  cpy(first, sizeof first, line[0], 0xffff);
  if (eq(first, "off"))
    return 0;
  cpy(m.text, sizeof m.text, line[0], 0xffff);
  if (line[1] && *line[1] && *line[1] != '\n' && *line[1] != '\r')
    cpy(m.dist, sizeof m.dist, line[1], 0xffff);
  if (line[2] && *line[2] >= '0' && *line[2] <= '9')
    m.dir = toInt(line[2], m.dir);
  return 1;
}

bool exists(const char *p) {
  int fd = open(p, 0);
  if (fd < 0)
    return false;
  close(fd);
  return true;
}

void target(kombi::Client &c) {
  c.init();
  const char *a = getenv("KT_ADDR");
  unsigned char ip[4];
  unsigned short port;
  if (a && kombi::parseAddr(a, ip, port))
    c.init(ip, port, 3000);
}

void toMan(const Msg &m, kombi::Man &k) {
  memset(&k, 0, sizeof k);
  k.dir = m.dir;
  k.unit = m.unit;
  cpy(k.road, sizeof k.road, m.text[0] ? m.text : " ", 0xffff);
  cpy(k.dist, sizeof k.dist, m.dist, 0xffff);
}

// ---- стрелките ------------------------------------------------------------------------------------------------------------------
// Шаблонът на маршрута (kombitemplate.h) носи 5 маневри: 0 е нашата (KT_DIR), 1..4 са от записа (стрелки "надясно"/"обратно"),
// а маневрите имат и ред с ленти (модели 0x10). KT_DIR_NEXT=N: стрелката на маневри 1..4; KT_NOLANES=1: без лентите.
// Без тях всичко отива както в CarPlay Advanced (Output::showManeuver).
// KT_NUM: полето с числото под текста ("34 m"): empty = празен текст, space = интервал; без него = стойността.
int g_dirNext = -1;
bool g_noLanes = false;
int g_num = 0;  // 0 стойността, 1 празно, 2 интервал
void arrowsFromEnv() {
  g_dirNext = toInt(getenv("KT_DIR_NEXT"), -1);
  const char *s = getenv("KT_NOLANES");
  g_noLanes = s && s[0] == '1';
  s = getenv("KT_NUM");
  g_num = s && eq(s, "empty") ? 1 : s && eq(s, "space") ? 2 : 0;
}
// копие на графа със сменени стрелки / без ленти
bool filterGraph(const kombi::Batch &in, kombi::Batch &out) {
  out.clear();
  static kombi::u8 t[kombi::kBody];
  for (u32 i = 0; i < in.n; i++) {
    kombi::u16 m = in.method[i];
    u32 n = in.len[i];
    if (n > sizeof t)
      return false;
    memcpy(t, in.body(i), n);
    if (g_noLanes && m == 0x0010)
      continue;
    if (m == 0x000A && kombi::modelType(t, n) == 15 && n > 33 && t[21] == 15) {
      if (g_dirNext >= 0 && kombi::modelIndex(t, n) != 0)
        t[33] = (kombi::u8)g_dirNext;
      if (g_noLanes && n >= 62 && kombi::getU32(t + 54) && !kombi::withLaneRefs(t, n, 0, 0))
        return false;
    }
    if (g_num && m == 0x000A && kombi::modelType(t, n) == 29 && kombi::modelIndex(t, n) == 0 && n > 22 && t[21] == 29) {
      kombi::u32 end = 0;
      if (!kombi::patchText(t, n, g_num == 1 ? "" : " ", 8, &end))
        return false;
    }
    if (!out.add(m, t, n))
      return false;
  }
  return !out.bad;
}
// Output::showManeuver (kombi.h), с филтъра преди изпращане
bool showMan(kombi::Output &o, const kombi::Man &m, u32 now) {
  if (g_dirNext < 0 && !g_noLanes && !g_num)
    return o.showManeuver(m, now);
  static kombi::Batch f;
  bool done = false;
  if (o.shown && o.inplaceOk && o.g.maneuver(m.dir, m.road, m.dist, m.unit, 0, o.all, o.b) && filterGraph(o.b, f)) {
    int r = o.send("in-place maneuver", f);
    if (r == kombi::Client::kOk)
      done = true;
    else if (r == kombi::Client::kRejected)
      o.inplaceOk = false;
    else {
      o.linkLost(now);
      return false;
    }
  }
  if (!done) {
    if (!o.g.start(m.dir, m.road, m.dist, m.unit, 0, o.b) || !filterGraph(o.b, f)) {
      o.failed = true;
      return false;
    }
    int r = o.send("route graph", f);
    if (r == kombi::Client::kRejected) {
      o.failed = true;
      return false;
    }
    if (r != kombi::Client::kOk) {
      o.linkLost(now);
      return false;
    }
  }
  o.shown = true;
  o.tGraph = now;
  o.posValid = false;
  o.lastDir = m.dir;
  o.lastUnit = m.unit;
  return true;
}

#include "engine.h"
#include "monitor.h"

int run() {
  kombi::g_log = logLine;
  const char *mode = getenv("KT_MODE");
  if (!mode || !*mode)
    mode = "show";

  static kombi::Output o;
  o.init();
  arrowsFromEnv();
  target(o.c);

  if (eq(mode, "probe")) {
    bool ok = o.c.probe(1500);
    out(ok ? "kombi=1\n" : "kombi=0 ");
    if (!ok) {
      out(o.c.detail);
      out("\n");
    }
    return ok ? 0 : 1;
  }
  if (eq(mode, "clear")) {
    bool ok = o.c.cancel(o.g);
    out(ok ? "kombitext: изчистено\n" : "kombitext: изчистването НЕ успя: ");
    if (!ok) {
      out(o.c.detail);
      out("\n");
    }
    return ok ? 0 : 1;
  }
  if (eq(mode, "obd"))
    return runObd();
  if (eq(mode, "most"))
    return runMost();
  const char *marker = getenv("KT_MARKER");  // тестове
  marker = marker && *marker ? marker : RG_KOMBI_MARKER;
  if (eq(mode, "engine"))
    return runEngine(o, marker);
  if (eq(mode, "monitor"))
    return runMonitor();
  if (eq(mode, "scan"))
    return runScan();
  if (!eq(mode, "show")) {
    out("kombitext: непознат KT_MODE (show, engine, obd, clear, probe)\n");
    return 2;
  }
  if (exists(marker) && !eq(getenv("KT_FORCE") ? getenv("KT_FORCE") : "", "1")) {
    out("kombitext: CarPlay в момента показва маршрут в километража; спри маршрута (или KT_FORCE=1)\n");
    return 3;
  }

  const char *file = getenv("KT_FILE");
  if (file && !*file)
    file = 0;
  int seconds = toInt(getenv("KT_SECONDS"), file ? 0 : 20);
  int pollMs = toInt(getenv("KT_POLL_MS"), 1000);
  if (pollMs < 200)
    pollMs = 200;

  Msg cur, next;
  fromEnv(cur);
  if (file && !fromFile(file, cur)) {
    out("kombitext: няма файл ");
    out(file);
    out("\n");
    return 4;
  }
  if (!cur.text[0]) {
    out("kombitext: няма текст (KT_TEXT или KT_FILE)\n");
    return 4;
  }

  static kombi::Man km;
  toMan(cur, km);
  u32 now = 1000;
  if (!showMan(o, km, now)) {
    out("kombitext: километражът не прие текста: ");
    out(o.c.detail);
    out("\n");
    return 5;
  }
  out("kombitext: показано: ");
  out(cur.text);
  out("\n");

  int rc = 0;
  for (u32 waited = 0; seconds <= 0 || waited < (u32)seconds * 1000; waited += (u32)pollMs) {
    usleep((unsigned)pollMs * 1000);
    now += (u32)pollMs;
    if (!file)
      continue;
    next = cur;
    fromEnv(next);
    if (!fromFile(file, next))
      break;  // файлът е изтрит или "off"
    if (!next.text[0])
      continue;  // файлът се записва в момента (празен): следващия път
    if (next.dir != cur.dir || !eq(next.text, cur.text)) {
      toMan(next, km);
      if (!showMan(o, km, now)) {
        out("kombitext: обновяването НЕ успя: ");
        out(o.c.detail);
        out("\n");
        rc = 5;
        break;
      }
      out("kombitext: показано: ");
      out(next.text);
      out("\n");
    } else if (!eq(next.dist, cur.dist) || next.unit != cur.unit) {
      if (!o.g.distance(next.dist, next.unit, o.b) || o.send("distance", o.b) != kombi::Client::kOk) {
        rc = 5;
        break;
      }
    }
    cur = next;
  }
  o.shown = true;  // clear() sends the cancel only for something shown
  o.clear();
  out(o.clearFailed ? "kombitext: изчистването НЕ успя (пусни: kombitext.sh clear)\n" : "kombitext: край, изчистено\n");
  return rc;
}

#ifdef KOMBI_HOST
}  // namespace
int main() { return run(); }
#else
// Only when kombitext.sh started it (KT_MODE is always set there): loaded into any other process by mistake (as an HMI plugin,
// say), it must do nothing rather than end that process.
__attribute__((constructor)) void kombitextMain() {
  if (getenv("KT_MODE"))
    _exit(run());
}
}  // namespace
#endif
