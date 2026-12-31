// monitor.h — part of kombitext.cpp (after engine.h, in its anonymous namespace): the readings for the "B47 Монитор" pages
// (src/b47mon.cpp) on the head unit's own screen. Read-only: UDS 22 (read data by identifier) to the DDE (0x12) and
// the gearbox (EGS 0x18), OBD 01 42 for the voltage.
//
// The identifiers and their scaling are those of NBTmonitor by HUCraft (https://github.com/hu-craft1/NBTmonitor, GPL-3.0,
// apps/dpf/dids.cfg, from BMW's data descriptions for the B47 DDE 8.32); the ones below answered on a G31 520d B47 (30.12.2026).
// Only the numbers are taken, no code. Integer arithmetic only (QNX's libc has no __aeabi_* division or float helpers).
//
// The page asks by a file, the readings go back by a file (both in KT_SHM, /dev/shmem):
//   b47mon.want   "<counter> <page>"  written by the page about twice a second while it is on screen (1 engine, 2 DPF, 3 turbo, 4 injection, 5 battery, 6 gearbox)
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
  kCool,     // 0.01, -100 °C (also the charge air 4843)
  kOilT,     // 0.005417, -100 °C
  kRpm,      // 0.09155413 = 3000/32767 rpm
  kOilLvl,   // 0.29296875 = 75/256 mm
  kOilP,     // 0.01 = tenths of a bar
  kFuelT,    // 0.01, -50 °C
  kBoost,    // 4841 absolute (0.15259 hPa) minus 4CF0 ambient (0.03051804 hPa): bar over the air
  kBoostT,   // 42C8 the target, absolute (0.09155413 hPa), minus the ambient: bar over the air
  kAbsHpa,   // 4841 absolute, hPa = mbar
  kAirHpa,   // 4CF0 ambient, 0.03051804 hPa
  kTurbo,    // 0.003814755 thousands of rpm
  kKgH,      // 0.1 kg/h
  kRail,     // 0.04577707 bar
  kTenthK,   // 0.1, -273.14 °C
  kGrams,    // 0.015259 g
  kExhT,     // 0.031281, -50 °C
  kDp,       // 0.045777, -1000 hPa = mbar
  kRegen,    // bit 0 = regeneration running
  kKm1000,   // 4 bytes, metres
  kCount,    // as is
  kKm10,     // tens of km
  kInjQ,     // 0.030517578, -1000: tenths of a mg per stroke
  kCorr,     // 0.30517578, -10000: hundredths of a mg
  kAvgL,     // 0.5 tenths of l/100km
  kSoc,      // 1 byte, -127 %
  kVoltObd,  // OBD 01 42: mV (the did field is the PID)
  kVoltDde,  // 4200: 0.00389105 tenths of a volt
  kBattT,    // 0.00923705, -50 °C
  kAmps,     // 1 byte, A
  kGearT,    // signed 16 bit, -48 °C
  kFill,     // five signed 16 bit, clutches A..E: mbar
  kRapid     // the same: ms
};
struct Reading {
  u32 page, model;
  u8 ecu;
  unsigned short did;
  Kind kind;
};
// the models: page p, cell i = 40 + 10 p + i (b47mon.cpp, plugin/make_b47mon.py)
const Reading kReadings[] = {
  // 1 Двигател
  { 1, 50, 0x12, 0x461B, kCool },  { 1, 51, 0x12, 0x428E, kOilT },  { 1, 52, 0x12, 0x427F, kRpm },
  { 1, 53, 0x12, 0x452B, kOilLvl }, { 1, 54, 0x12, 0x42BC, kOilP }, { 1, 55, 0x12, 0x4459, kFuelT },
  { 1, 56, 0x12, 0x4841, kBoost }, { 1, 57, 0x12, 0x4748, kRail },  { 1, 58, 0x12, 0x4846, kTenthK },
  // 2 DPF
  { 2, 60, 0x12, 0x44BE, kGrams }, { 2, 61, 0x12, 0x44BD, kGrams }, { 2, 62, 0x12, 0x5372, kRegen },
  { 2, 63, 0x12, 0x44EF, kExhT },  { 2, 64, 0x12, 0x44F8, kDp },    { 2, 65, 0x12, 0x44BF, kKm1000 },
  { 2, 66, 0x12, 0x44B8, kCount }, { 2, 67, 0x12, 0x4C78, kKm10 },  { 2, 68, 0x12, 0x44F2, kExhT },
  // 3 Турбо
  { 3, 70, 0x12, 0x4841, kBoost }, { 3, 71, 0x12, 0x42C8, kBoostT }, { 3, 72, 0x12, 0x4D67, kTurbo },
  { 3, 73, 0x12, 0x47DC, kKgH },   { 3, 74, 0x12, 0x4843, kCool },   { 3, 75, 0x12, 0x4846, kTenthK },
  { 3, 76, 0x12, 0x4841, kAbsHpa }, { 3, 77, 0x12, 0x4CF0, kAirHpa }, { 3, 78, 0x12, 0x427F, kRpm },
  // 4 Впръскване
  { 4, 80, 0x12, 0x4748, kRail },  { 4, 81, 0x12, 0x4715, kRail },  { 4, 82, 0x12, 0x45D4, kInjQ },
  { 4, 83, 0x12, 0x5591, kCorr },  { 4, 84, 0x12, 0x5592, kCorr },  { 4, 85, 0x12, 0x5593, kCorr },
  { 4, 86, 0x12, 0x5594, kCorr },  { 4, 87, 0x12, 0x4459, kFuelT }, { 4, 88, 0x12, 0x44D6, kAvgL },
  // 5 Акумулатор
  // (428C the battery's temperature and 4290 the alternator's current: refused by a G31 B47, 31.12.2026)
  { 5, 90, 0x12, 0x43C2, kSoc },   { 5, 91, 0x12, 0x0042, kVoltObd }, { 5, 92, 0x12, 0x4200, kVoltDde },
  { 5, 93, 0x12, 0x50A6, kTenthK },
  // 6 Скоростна кутия (EGS 0x18, ZF 8HP; NBTmonitor apps/dpf/README.md "Gearbox")
  { 6, 100, 0x18, 0xDA12, kGearT }, { 6, 101, 0x18, 0x413A, kFill }, { 6, 102, 0x18, 0x4140, kRapid },
};
const u32 kNumReadings = sizeof kReadings / sizeof kReadings[0];

// one round's answers, so that a did asked twice (4841, 4CF0, 427F) goes on the wire once
struct Answer {
  u8 ecu;
  unsigned short did;
  int n;
  u8 d[16];
};
Answer g_answers[24];
u32 g_numAnswers;

// the data bytes of 22 <did> (after 62 <did>), their count; -1 refused or no answer
int readDid(Hsfz &g, u8 ecu, unsigned short did, u8 *d, u32 cap) {
  for (u32 i = 0; i < g_numAnswers; i++)
    if (g_answers[i].ecu == ecu && g_answers[i].did == did) {
      int n = g_answers[i].n;
      if (n > (int)cap)
        n = (int)cap;
      if (n > 0)
        memcpy(d, g_answers[i].d, (u32)n);
      return n;
    }
  const u8 q[3] = { 0x22, (u8)(did >> 8), (u8)did }, p[3] = { 0x62, (u8)(did >> 8), (u8)did };
  u8 r[64];
  int neg = 0, n = g.request(ecu, q, 3, p, 3, r, sizeof r, &neg), k = -1;
  if (n >= 4) {
    k = n - 3;
    if (k > 16)
      k = 16;
  }
  if (g_numAnswers < sizeof g_answers / sizeof g_answers[0]) {
    Answer &a = g_answers[g_numAnswers++];
    a.ecu = ecu;
    a.did = did;
    a.n = k;
    if (k > 0)
      memcpy(a.d, r + 3, (u32)k);
  }
  if (k < 0)
    return -1;
  if (k > (int)cap)
    k = (int)cap;
  memcpy(d, r + 3, (u32)k);
  return k;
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
int s16of(const u8 *d) {
  int v = (int)u16of(d);
  return v >= 0x8000 ? v - 0x10000 : v;
}
// the ambient pressure in hPa (4CF0), 0 = no answer
int ambientHpa(Hsfz &g) {
  u8 a[4];
  if (readDid(g, 0x12, 0x4CF0, a, sizeof a) < 2)
    return 0;
  return (int)(u16of(a) * 30518u / 1000000u);
}
// "A 168  B 40  C -17  D 114  E 83" from five signed 16 bit figures
void putClutches(char *o, u32 cap, const u8 *d) {
  u32 k = 0;
  for (u32 i = 0; i < 5; i++) {
    char t[16];
    t[0] = (char)('A' + i);
    t[1] = ' ';
    putInt(t + 2, s16of(d + 2 * i));
    if (i)
      k = append(o, k, cap, "   ");
    k = append(o, k, cap, t);
  }
}

// one reading as the page's text; false = no answer (the page shows a dash)
bool readingText(Hsfz &g, const Reading &r, char *o, u32 cap) {
  u8 d[16];
  int n;
  if (r.kind == kVoltObd) {
    int neg = 0;
    n = g.obd((u8)r.did, d, sizeof d, &neg);
  } else {
    n = readDid(g, r.ecu, r.did, d, sizeof d);
  }
  if (n < 1)
    return false;
  char v[64];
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
    case kBoost:
    case kBoostT: {
      int air = ambientHpa(g);
      if (n < 2 || !air)
        return false;
      int abs = r.kind == kBoost ? (int)(raw * 15259u / 100000u) : (int)(raw * 9155u / 100000u);  // hPa
      putHundredths(v, (abs - air) / 10);  // hundredths of a bar = tens of hPa
      unit = " bar";
      break;
    }
    case kAbsHpa:
      putInt(v, (int)(raw * 15259u / 100000u));
      unit = " mbar";
      break;
    case kAirHpa:
      putInt(v, (int)(raw * 30518u / 1000000u));
      unit = " mbar";
      break;
    case kTurbo:
      putTenths(v, (int)((raw * 3815u + 50000u) / 100000u));
      unit = " krpm";
      break;
    case kKgH:
      putTenths(v, (int)raw);
      unit = " kg/h";
      break;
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
    case kInjQ:  // raw * 0.030517578 - 1000 tenths of a mg, here in thousandths of those
      putTenths(v, ((int)(raw * 3052u / 100u) - 1000000 + 500) / 1000);
      unit = " mg";
      break;
    case kCorr: {  // hundredths of a mg, with its sign
      int h = (int)(raw * 30518u / 100000u) - 10000;
      u32 k = 0;
      if (h > 0)
        v[k++] = '+';
      putHundredths(v + k, h);
      unit = " mg";
      break;
    }
    case kAvgL:
      putTenths(v, (int)(raw / 2u));
      unit = " l/100km";
      break;
    case kSoc:
      if (d[0] < 127)
        return false;
      putInt(v, (int)d[0] - 127);
      unit = " %";
      break;
    case kVoltObd:
      if (n < 2)
        return false;
      putHundredths(v, (int)((raw + 5u) / 10u));  // mV
      unit = " V";
      break;
    case kVoltDde:
      putHundredths(v, (int)((raw * 389u + 5000u) / 10000u));  // hundredths of a volt
      unit = " V";
      break;
    case kBattT:
      putInt(v, (int)((raw * 924u + 50000u) / 100000u) - 50);
      unit = kDegC;
      break;
    case kAmps:
      putInt(v, (int)d[0]);
      unit = " A";
      break;
    case kGearT:
      if (n < 2)
        return false;
      putInt(v, s16of(d) - 48);
      unit = kDegC;
      break;
    case kFill:
    case kRapid:
      if (n < 10)
        return false;
      putClutches(v, sizeof v, d);
      unit = r.kind == kFill ? "  mbar" : "  ms";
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
  g_mon.page = *s >= '1' && *s <= '6' ? *s - '0' : 0;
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
  g_numAnswers = 0;  // fresh answers every round
  for (u32 i = 0; i < kNumReadings; i++) {
    const Reading &r = kReadings[i];
    if ((int)r.page != g_mon.page)
      continue;
    char v[80];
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
  k = append(text, k, sizeof text, g.viaMost ? "MOST" : "Gateway");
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
