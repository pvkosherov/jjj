// monitor.h — part of kombitext.cpp (after engine.h, in its anonymous namespace): the readings for the "B47 Монитор" pages
// (src/b47mon.cpp) on the head unit's own screen. Read-only: UDS 22 (read data by identifier) to the DDE (0x12).
//
// The identifiers and their scaling are those of NBTmonitor by HUCraft (https://github.com/hu-craft1/NBTmonitor, GPL-3.0,
// apps/dpf/dids.cfg, from BMW's data descriptions for the B47 DDE 8.32); the ones below answered on a G31 520d B47 (30.12.2026).
// Only the numbers are taken, no code. Integer arithmetic only (QNX's libc has no __aeabi_* division or float helpers).
//
// The page asks by a file, the readings go back by a file (both in KT_SHM, /dev/shmem):
//   b47mon.want   "<counter> <page>"  written by the page about twice a second while it is on screen (page 1 engine, 2 DPF)
//   b47mon.txt    "<model>=<text>" lines, the page's Richtext models (49 = the status line); rewritten in place in one write (rename() does not work in /dev/shmem)
// A counter that stops for kStaleMs (or no file) = nobody looks: the readings stop.
//
//   KT_MODE=monitor   alone (the engine/KOMBI part off): until nobody looks or the engine run flag (KT_RUN) appears
//   KT_MODE=engine    serves the pages as well, between its KOMBI readings (one process on the MOST tunnel)

const u32 kStaleMs = 8000;
// the HMI reads a Richtext model's char string as Latin-1 (UTF-8 Cyrillic came out as "Ð..." in the car): only ASCII and
// Latin-1 here; the Bulgarian captions come from the text file (KombiMenu_ALL_Texts.zip)
const char kDegC[] = " \xb0" "C";

// wall-clock milliseconds (whole seconds: QNX libc's time()); the readings take real time, a loop counter would drift
u32 clockMs() {
  const char *t = getenv("KT_TEST_CLOCK");  // tests: a file with the seconds
  if (t && *t) {
    char b[16];
    int fd = open(t, 0);
    long n = fd >= 0 ? read(fd, b, sizeof b - 1) : 0;
    if (fd >= 0)
      close(fd);
    b[n > 0 ? n : 0] = 0;
    return (u32)toInt(b, 0) * 1000u;
  }
  return (u32)time(0) * 1000u;
}

enum Kind {
  kCool,     // 0.01, -100 °C
  kOilT,     // 0.005417, -100 °C
  kRpm,      // 0.09155413 = 3000/32767 rpm
  kOilLvl,   // 0.29296875 = 75/256 mm
  kOilP,     // 0.01 = tenths of a bar
  kFuelT,    // 0.01, -50 °C
  kBoost,    // 4841 absolute (0.15259 hPa) minus 4CF0 ambient (0.03051804 hPa): bar over the air
  kRail,     // 0.04577707 bar
  kTenthK,   // 0.1, -273.14 °C
  kGrams,    // 0.015259 g
  kExhT,     // 0.031281, -50 °C
  kDp,       // 0.045777, -1000 hPa = mbar
  kRegen,    // bit 0 = regeneration running
  kKm1000,   // 4 bytes, metres
  kCount,    // as is
  kKm10      // tens of km
};
struct Reading {
  u32 page, model;
  unsigned short did;
  Kind kind;
};
const Reading kReadings[] = {
  // the engine page (b47mon.cpp / B47Mon.xml: models 50..58)
  { 1, 50, 0x461B, kCool },  { 1, 51, 0x428E, kOilT },  { 1, 52, 0x427F, kRpm },
  { 1, 53, 0x452B, kOilLvl }, { 1, 54, 0x42BC, kOilP }, { 1, 55, 0x4459, kFuelT },
  { 1, 56, 0x4841, kBoost }, { 1, 57, 0x4748, kRail },  { 1, 58, 0x4846, kTenthK },
  // the DPF page (models 60..68)
  { 2, 60, 0x44BE, kGrams }, { 2, 61, 0x44BD, kGrams }, { 2, 62, 0x5372, kRegen },
  { 2, 63, 0x44EF, kExhT },  { 2, 64, 0x44F8, kDp },    { 2, 65, 0x44BF, kKm1000 },
  { 2, 66, 0x44B8, kCount }, { 2, 67, 0x4C78, kKm10 },  { 2, 68, 0x44F2, kExhT },
};
const u32 kNumReadings = sizeof kReadings / sizeof kReadings[0];

// the data bytes of 22 <did> (after 62 <did>), their count; -1 refused or no answer
int readDid(Hsfz &g, unsigned short did, u8 *d, u32 cap) {
  const u8 q[3] = { 0x22, (u8)(did >> 8), (u8)did }, p[3] = { 0x62, (u8)(did >> 8), (u8)did };
  u8 r[64];
  int neg = 0, n = g.request(0x12, q, 3, p, 3, r, sizeof r, &neg);
  if (n < 4)
    return -1;
  u32 k = (u32)n - 3;
  if (k > cap)
    k = cap;
  memcpy(d, r + 3, k);
  return (int)k;
}

// "12,3" from tenths; "-0,4"
u32 putTenths(char *o, int t) {
  u32 k = 0;
  if (t < 0) {
    o[k++] = '-';
    t = -t;
  }
  k += putInt(o + k, t / 10);
  o[k++] = ',';
  o[k++] = (char)('0' + t % 10);
  o[k] = 0;
  return k;
}
// "0,03" from hundredths
u32 putHundredths(char *o, int h) {
  u32 k = 0;
  if (h < 0) {
    o[k++] = '-';
    h = -h;
  }
  k += putInt(o + k, h / 100);
  o[k++] = ',';
  o[k++] = (char)('0' + h / 10 % 10);
  o[k++] = (char)('0' + h % 10);
  o[k] = 0;
  return k;
}
u32 u16of(const u8 *d) {
  return (u32)d[0] << 8 | d[1];
}

// one reading as the page's text; false = no answer (the page shows a dash)
bool readingText(Hsfz &g, const Reading &r, char *o, u32 cap) {
  u8 d[8];
  int n = readDid(g, r.did, d, sizeof d);
  if (n < 1)
    return false;
  char v[24];
  u32 raw = n >= 2 ? u16of(d) : d[0];
  const char *unit = "";
  switch (r.kind) {
    case kCool:
      putInt(v, (int)((raw + 50) / 100) - 100);
      unit = kDegC;
      break;
    case kOilT:
      putInt(v, (int)((raw * 5417u + 500000u) / 1000000u) - 100);
      unit = kDegC;
      break;
    case kRpm:
      putInt(v, (int)((raw * 3000u / 32767u + 5u) / 10u * 10u));
      unit = " rpm";
      break;
    case kOilLvl:
      putInt(v, (int)((raw * 75u + 128u) / 256u));
      unit = " mm";
      break;
    case kOilP:
      if (raw > 12000)
        return false;
      putTenths(v, (int)((raw + 50) / 100));
      unit = " bar";
      break;
    case kFuelT:
      putInt(v, (int)((raw + 50) / 100) - 50);
      unit = kDegC;
      break;
    case kBoost: {
      u8 a[4];
      if (n < 2 || readDid(g, 0x4CF0, a, sizeof a) < 2)
        return false;
      int boost = (int)(raw * 15259u / 100000u), air = (int)(u16of(a) * 30518u / 1000000u);  // hPa
      putHundredths(v, (boost - air) / 10);  // hundredths of a bar = tens of hPa
      unit = " bar";
      break;
    }
    case kRail:
      putInt(v, (int)((raw * 45777u + 500000u) / 1000000u));
      unit = " bar";
      break;
    case kTenthK:
      putInt(v, ((int)raw - 2731) / 10);
      unit = kDegC;
      break;
    case kGrams:
      putTenths(v, (int)((raw * 15259u + 50000u) / 100000u));
      unit = " g";
      break;
    case kExhT:
      putInt(v, (int)((raw * 31281u + 500000u) / 1000000u) - 50);
      unit = kDegC;
      break;
    case kDp:
      putInt(v, (int)((raw * 45777u + 500000u) / 1000000u) - 1000);
      unit = " mbar";
      break;
    case kRegen:
      cpy(v, sizeof v, d[0] & 1 ? "ON" : "OFF", 0xffff);
      break;
    case kKm1000:
      if (n < 4)
        return false;
      putInt(v, (int)((((u32)d[0] << 24 | (u32)d[1] << 16 | (u32)d[2] << 8 | d[3]) + 500u) / 1000u));
      unit = " km";
      break;
    case kCount:
      putInt(v, (int)raw);
      break;
    case kKm10:
      putInt(v, (int)(raw * 10u));
      unit = " km";
      break;
  }
  u32 k = append(o, 0, cap, v);
  append(o, k, cap, unit);
  return true;
}

struct Monitor {
  u32 lastCounter, seenAt, readAt;
  bool known, active;
  int page;
};
Monitor g_mon = { 0, 0, 0, false, false, 0 };

const char *shmDir() {
  const char *s = getenv("KT_SHM");
  return s && *s ? s : "/dev/shmem";
}
void shmPath(char *o, u32 cap, const char *name) {
  u32 k = append(o, 0, cap, shmDir());
  k = append(o, k, cap, "/");
  append(o, k, cap, name);
}

// is someone looking (the counter moved in the last kStaleMs)? also takes the page
bool monitorWanted(u32 now) {
  char p[128], b[32];
  shmPath(p, sizeof p, "b47mon.want");
  int fd = open(p, 0);
  if (fd < 0) {
    g_mon.known = false;
    return false;
  }
  long n = read(fd, b, sizeof b - 1);
  close(fd);
  b[n > 0 ? n : 0] = 0;
  const char *s = b;
  u32 counter = 0;
  while (*s >= '0' && *s <= '9')
    counter = counter * 10 + (u32)(*s++ - '0');
  while (*s == ' ')
    s++;
  g_mon.page = *s >= '1' && *s <= '2' ? *s - '0' : 0;
  if (!g_mon.known || counter != g_mon.lastCounter) {
    g_mon.known = true;
    g_mon.lastCounter = counter;
    g_mon.seenAt = now;
  }
  return g_mon.page && now - g_mon.seenAt < kStaleMs;
}

// one round of the visible page's readings into b47mon.txt (at most once a second); false = nobody looks
bool monitorTick(Hsfz &g, u32 now) {
  if (!monitorWanted(now)) {
    g_mon.active = false;
    return false;
  }
  if (g_mon.active && now - g_mon.readAt < 1000)
    return true;
  g_mon.active = true;
  g_mon.readAt = now;
  static char text[2048];
  u32 k = 0, got = 0, asked = 0;
  for (u32 i = 0; i < kNumReadings; i++) {
    const Reading &r = kReadings[i];
    if ((int)r.page != g_mon.page)
      continue;
    char v[48];
    asked++;
    if (readingText(g, r, v, sizeof v))
      got++;
    else
      cpy(v, sizeof v, "-", 0xffff);
    char id[12];
    putInt(id, (int)r.model);
    k = append(text, k, sizeof text, id);
    k = append(text, k, sizeof text, "=");
    k = append(text, k, sizeof text, v);
    k = append(text, k, sizeof text, "\n");
  }
  k = append(text, k, sizeof text, "49=");
  k = append(text, k, sizeof text, got ? "Live \xb7 " : "No answer \xb7 ");
  k = append(text, k, sizeof text, g.viaMost ? "MOST" : "ENET");
  k = append(text, k, sizeof text, "\n");
  char fin[128];
  shmPath(fin, sizeof fin, "b47mon.txt");
  int fd = open(fin, kOpenWrite, 0644);  // in place, one write: rename() does not work in /dev/shmem (QNX shared memory)
  if (fd >= 0) {
    write(fd, text, k);
    close(fd);
  }
  (void)asked;
  return true;
}

// KT_MODE=monitor: the page's readings without the KOMBI part, until nobody looks or the engine takes over (KT_RUN)
int runMonitor() {
  static Hsfz g;
  const char *run = getenv("KT_RUN");
  monitorWanted(clockMs());
  if (!findGateway(g)) {
    out("kombitext: monitor: няма връзка с двигателя (шлюз и MOST)\n");
    char fin[128];
    shmPath(fin, sizeof fin, "b47mon.txt");
    int fd = open(fin, kOpenWrite, 0644);
    if (fd >= 0) {
      const char *t = "49=No connection to the engine\n";
      write(fd, t, len(t));  // the page shows why
      close(fd);
    }
    return 6;
  }
  out("kombitext: monitor през ");
  out(g.where);
  out("\n");
  int rc = 0;
  for (;;) {
    if (run && *run && exists(run)) {
      out("kombitext: monitor: engine поема страниците\n");
      break;
    }
    if (!monitorTick(g, clockMs())) {
      out("kombitext: monitor: никой не гледа: край\n");
      break;
    }
    if (!g.viaMost && g.connFails >= 3) {
      out("kombitext: monitor: шлюзът изчезна\n");
      rc = 8;
      break;
    }
    usleep(250 * 1000);
  }
  g.drop();
  most::close();
  return rc;
}
