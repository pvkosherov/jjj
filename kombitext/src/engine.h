// engine.h — part of kombitext.cpp (inside its anonymous namespace): OBD readings from the car's diagnostic gateway over HSFZ,
// shown in the KOMBI. Read-only: only OBD service 01 (current data) requests go to the DME/DDE (address 0x12).
//
// HSFZ (as ID6 Apps' diag_link.c, MIT): TCP 6801, frame [len:4][ctrl:2][src][dst][UDS...], ctrl 0x0001 diagnostic message, tester
// 0xF4; ctrl 0x0002 = the gateway's acknowledgement (skipped), 0x0012 alive check (answered 0x0013), negative 7F xx 78 = pending.
// The gateway: KT_GW, else /var/opt/hmi/data/ID5/gateway-ip.txt (ID6 Apps' shared setting), else 169.254.21.3, else HSFZ
// discovery (UDP 6811 broadcast, the one reply tagged DIAGADR10).
//
//   KT_MODE=obd KT_PID=05                one request (01 05), raw reply printed: for finding what this DME answers
//   KT_MODE=engine KT_FILE=<run flag>    oil and coolant temperature in turn (KT_ROTATE_MS, default 4000) until the run flag is
//                                        deleted; a CarPlay route (its KOMBI marker) takes over and the readings come back after it
//   KT_ITEMS=oil,coolant                 which readings, in order: oil (01 5C), coolant (01 05), intake (01 0F), volt (01 42),
//                                        boost (01 0B - 01 33, kPa)

#ifdef KOMBI_HOST
#include <sys/socket.h>
#include <netinet/in.h>
#endif

typedef unsigned char u8;

// memcmp's "differ" without a new import from libc
bool differ(const void *a, const void *b, u32 n) {
  const u8 *x = (const u8 *)a, *y = (const u8 *)b;
  for (u32 i = 0; i < n; i++)
    if (x[i] != y[i])
      return true;
  return false;
}

// ---- numbers ------------------------------------------------------------------------------------------------------------------
u32 putInt(char *o, int v) {  // decimal; returns the length
  char t[12];
  u32 n = 0, k = 0;
  if (v < 0) {
    o[k++] = '-';
    v = -v;
  }
  do {
    t[n++] = (char)('0' + v % 10);
    v /= 10;
  } while (v && n < sizeof t);
  while (n)
    o[k++] = t[--n];
  o[k] = 0;
  return k;
}
u32 append(char *d, u32 k, u32 cap, const char *s) {
  while (*s && k + 1 < cap)
    d[k++] = *s++;
  d[k] = 0;
  return k;
}
bool parseIp(const char *s, u8 *ip, bool loopback = false) {
  u32 v[4] = { 0, 0, 0, 0 }, k = 0, digits = 0;
  for (; *s && *s != '\n' && *s != '\r' && *s != ' '; s++) {
    if (*s >= '0' && *s <= '9') {
      v[k] = v[k] * 10 + (u32)(*s - '0');
      digits++;
    } else if (*s == '.' && k < 3 && digits) {
      k++;
      digits = 0;
    } else
      return false;
  }
  if (k != 3 || !digits)
    return false;
  for (int i = 0; i < 4; i++) {
    if (v[i] > 255)
      return false;
    ip[i] = (u8)v[i];
  }
  return ip[0] && (ip[0] != 127 || loopback) && ip[0] < 224;
}
void ipText(const u8 *ip, char *o) {
  u32 k = 0;
  for (int i = 0; i < 4; i++) {
    k += putInt(o + k, ip[i]);
    if (i < 3)
      o[k++] = '.';
  }
  o[k] = 0;
}

// ---- HSFZ ---------------------------------------------------------------------------------------------------------------------
#include "most.h"

struct Hsfz {
  kombi::Client c;  // its TCP helpers (connect with timeout, send, receive with SO_RCVTIMEO)
  int fd;
  u8 ip[4];
  char where[16];
  bool viaMost;  // no gateway: the head unit's UDS tunnel over MOST (most.h)
  int connFails;  // failed connects in a row (the gateway itself is gone, not only a silent DME)

  bool connectTo(const u8 *a) {
    c.init(a, (unsigned short)(getenv("KT_GW_PORT") ? toInt(getenv("KT_GW_PORT"), 6801) : 6801), 1500);
    memcpy(ip, a, 4);
    ipText(ip, where);
    fd = c.connectFd(1500);
    return fd >= 0;
  }
  void drop() {
    if (fd >= 0)
      close(fd);
    fd = -1;
  }
  // the UDS reply length (positive reply after the prefix check), -1 link, -2 negative (*neg = its code)
  int request(u8 ecu, const u8 *uds, u32 n, const u8 *prefix, u32 pn, u8 *reply, u32 cap, int *neg) {
    *neg = 0;
    if (viaMost) {
      int r = most::request(ecu, uds, n, 2000);
      if (r < 1)
        return -1;
      const u8 *b = most::g_resp;
      if (r == 3 && b[0] == 0x7f) {
        *neg = b[2];
        return -2;
      }
      if ((u32)r < pn || differ(b, prefix, pn) || (u32)r > cap)
        return -1;
      memcpy(reply, b, (u32)r);
      return r;
    }
    if (fd < 0) {
      if ((fd = c.connectFd(1500)) < 0) {
        connFails++;
        return -1;
      }
      connFails = 0;
    }
    u8 q[40] = { 0, 0, 0, 0, 0, 1, 0xf4, ecu };
    if (n > sizeof q - 8)
      return -1;
    q[3] = (u8)(n + 2);
    memcpy(q + 8, uds, n);
    *neg = 0;
    if (!c.sendAll(fd, q, 8 + n)) {
      drop();
      return -1;
    }
    static u8 body[2048];
    for (int frames = 0; frames < 32; frames++) {
      u8 h[6];
      if (!c.recvExact(fd, h, 6)) {
        drop();
        return -1;
      }
      u32 len = (u32)h[0] << 24 | (u32)h[1] << 16 | (u32)h[2] << 8 | h[3];
      u32 ctrl = (u32)h[4] << 8 | h[5];
      if (len > sizeof body || !c.recvExact(fd, body, len)) {
        drop();
        return -1;
      }
      if (ctrl == 0x12) {  // alive check
        const u8 alive[8] = { 0, 0, 0, 2, 0, 0x13, 0, 0xf4 };
        if (!c.sendAll(fd, alive, 8)) {
          drop();
          return -1;
        }
        continue;
      }
      if (ctrl != 1 || len < 3 || body[0] != ecu || body[1] != 0xf4)
        continue;  // the acknowledgement (0x0002) and other traffic
      if (len == 5 && body[2] == 0x7f && body[3] == uds[0]) {
        if (body[4] == 0x78)
          continue;  // response pending
        *neg = body[4];
        return -2;
      }
      if (len - 2 < pn || differ(body + 2, prefix, pn))
        continue;
      if (len - 2 > cap)
        return -1;
      memcpy(reply, body + 2, len - 2);
      return (int)(len - 2);
    }
    return -1;
  }
  // OBD 01 <pid> to the DME: the data bytes after 41 <pid>, their count; -1 none
  int obd(u8 pid, u8 *data, u32 cap, int *neg) {
    const u8 q[2] = { 0x01, pid }, p[2] = { 0x41, pid };
    u8 r[64];
    int n = request(0x12, q, 2, p, 2, r, sizeof r, neg);
    if (n < 2)
      return -1;
    u32 k = (u32)n - 2;
    if (k > cap)
      k = cap;
    memcpy(data, r + 2, k);
    return (int)k;
  }
};

// HSFZ discovery: UDP 6811 to 169.254.255.255, the one gateway whose reply carries DIAGADR10 (head units answer with other tags)
bool discover(u8 *found) {
#ifdef KOMBI_HOST
  int (*so)(int, int, int) = socket;
  long (*st)(int, const void *, unsigned long, int, const void *, unsigned) =
      (long (*)(int, const void *, unsigned long, int, const void *, unsigned))sendto;
  long (*rf)(int, void *, unsigned long, int, void *, unsigned *) =
      (long (*)(int, void *, unsigned long, int, void *, unsigned *))recvfrom;
  int (*ss)(int, int, int, const void *, unsigned) = (int (*)(int, int, int, const void *, unsigned))setsockopt;
  const int kDgram = SOCK_DGRAM, kBroadcast = SO_BROADCAST;
#else
  void *h = dlopen("libsocket.so.3", 2);
  if (!h)
    h = dlopen("libsocket.so.2", 2);
  if (!h)
    return false;
  int (*so)(int, int, int) = (int (*)(int, int, int))dlsym(h, "socket");
  long (*st)(int, const void *, unsigned long, int, const void *, unsigned) =
      (long (*)(int, const void *, unsigned long, int, const void *, unsigned))dlsym(h, "sendto");
  long (*rf)(int, void *, unsigned long, int, void *, unsigned *) =
      (long (*)(int, void *, unsigned long, int, void *, unsigned *))dlsym(h, "recvfrom");
  int (*ss)(int, int, int, const void *, unsigned) = (int (*)(int, int, int, const void *, unsigned))dlsym(h, "setsockopt");
  const int kDgram = 2, kBroadcast = 0x0020;
  if (!so || !st || !rf || !ss)
    return false;
#endif
  const char *dest = getenv("KT_DISCOVER_ADDR");  // tests: a.b.c.d:port instead of the broadcast
  u8 dip[4] = { 169, 254, 255, 255 };
  unsigned short dport = 6811;
  if (dest && *dest)
    kombi::parseAddr(dest, dip, dport);
  int f = so(kombi::kAfInet, kDgram, 0);
  if (f < 0)
    return false;
  int one = 1;
  ss(f, kombi::kSolSocket, kBroadcast, &one, sizeof one);
  kombi::Tv tv;
  tv.set(300);
  ss(f, kombi::kSolSocket, kombi::kSoRcvTimeo, &tv.t, sizeof tv.t);
  kombi::SockAddr a;
  memset(&a, 0, sizeof a);
  a.setFamily();
  a.port[0] = (u8)(dport >> 8);
  a.port[1] = (u8)dport;
  memcpy(a.addr, dip, 4);
  const u8 query[6] = { 0, 0, 0, 0, 0, 0x11 };
  int matches = 0;
  if (st(f, query, sizeof query, 0, &a, sizeof a) == (long)sizeof query) {
    for (int i = 0; i < 6; i++) {  // ~1.8 s of replies
      u8 r[1024];
      kombi::SockAddr from;
      unsigned fl = sizeof from;
      long n = rf(f, r, sizeof r, 0, &from, &fl);
      if (n < 6 || r[4] != 0 || r[5] != 0x11)
        continue;
      if (!dest && !(from.addr[0] == 169 && from.addr[1] == 254))
        continue;
      for (long j = 6; j + 9 <= n; j++) {
        if (differ(r + j, "DIAGADR10", 9) || (j + 9 < n && r[j + 9] >= '0' && r[j + 9] <= '9'))
          continue;
        if (matches && differ(found, from.addr, 4)) {
          close(f);
          return false;  // two gateways: not ours to choose
        }
        memcpy(found, from.addr, 4);
        matches = 1;
        break;
      }
    }
  }
  close(f);
  return matches != 0;
}

// the gateway, connected: KT_GW, the shared ID6 setting, the reference address, discovery
bool findGatewayHsfz(Hsfz &g);
// KT_DIAG: hsfz (only the gateway), most (only the tunnel), else the gateway and then the tunnel
bool findGateway(Hsfz &g) {
  g.fd = -1;
  g.viaMost = false;
  g.connFails = 0;
  const char *d = getenv("KT_DIAG");
  if (!(d && eq(d, "most")) && findGatewayHsfz(g))
    return true;
  if (d && eq(d, "hsfz"))
    return false;
  if (!most::open(3000)) {
    out("kombitext: MOST: ");
    out(most::g_why);
    out("\n");
    most::close();
    return false;
  }
  g.viaMost = true;
  cpy(g.where, sizeof g.where, "MOST", 0xffff);
  return true;
}
bool findGatewayHsfz(Hsfz &g) {
  u8 ip[4];
  const char *env = getenv("KT_GW");
  if (env && *env) {
    if (!parseIp(env, ip, true)) {  // изрично зададен (и за тестовете)
      out("kombitext: KT_GW не е IPv4 адрес\n");
      return false;
    }
    return g.connectTo(ip);
  }
  char b[64];
  int fd = open("/var/opt/hmi/data/ID5/gateway-ip.txt", 0);
  if (fd >= 0) {
    long n = read(fd, b, sizeof b - 1);
    close(fd);
    b[n > 0 ? n : 0] = 0;
    if (parseIp(b, ip) && g.connectTo(ip))
      return true;
  }
  const u8 ref[4] = { 169, 254, 21, 3 };
  if (g.connectTo(ref))
    return true;
  return discover(ip) && g.connectTo(ip);
}

// ---- the readings -------------------------------------------------------------------------------------------------------------
struct Item {
  const char *key, *label, *suffix;
  int value;
  bool ok;
};

// one reading into it->value; false = no answer (shown as --)
bool readItem(Hsfz &g, Item &it) {
  u8 d[8];
  int neg = 0, n;
  if (eq(it.key, "oil")) {
    if ((n = g.obd(0x5C, d, sizeof d, &neg)) < 1 || d[0] - 40 > 170)
      return false;
    it.value = d[0] - 40;
  } else if (eq(it.key, "coolant")) {
    if ((n = g.obd(0x05, d, sizeof d, &neg)) < 1)
      return false;
    it.value = d[0] - 40;
  } else if (eq(it.key, "intake")) {
    if ((n = g.obd(0x0F, d, sizeof d, &neg)) < 1)
      return false;
    it.value = d[0] - 40;
  } else if (eq(it.key, "volt")) {  // tenths of a volt
    if ((n = g.obd(0x42, d, sizeof d, &neg)) < 2)
      return false;
    it.value = (int)(((u32)d[0] << 8 | d[1]) / 100);
    if (it.value < 60 || it.value > 180)
      return false;
  } else if (eq(it.key, "boost")) {  // kPa over ambient
    u8 e[8];
    if ((n = g.obd(0x0B, d, sizeof d, &neg)) < 1 || g.obd(0x33, e, sizeof e, &neg) < 1)
      return false;
    it.value = (int)d[0] - (int)e[0];
  } else
    return false;
  return true;
}

void itemText(const Item &it, char *text, u32 cap, char *num, u32 ncap) {
  u32 k = append(text, 0, cap, it.label);
  k = append(text, k, cap, " ");
  if (!it.ok) {
    append(text, k, cap, "--");
    append(num, 0, ncap, "0");
    return;
  }
  char v[16];
  if (eq(it.key, "volt")) {
    u32 j = putInt(v, it.value / 10);
    v[j++] = '.';
    putInt(v + j, it.value % 10);
  } else
    putInt(v, it.value);
  k = append(text, k, cap, v);
  append(text, k, cap, it.suffix);
  append(num, 0, ncap, v);
}

int runObd() {
  Hsfz g;
  if (!findGateway(g)) {
    out("kombitext: няма връзка с диагностичния шлюз (опитах gateway-ip.txt, 169.254.21.3, търсене и MOST)\n");
    return 6;
  }
  out("kombitext: шлюз ");
  out(g.where);
  out("\n");
  const char *p = getenv("KT_PID");
  u32 pid = 0;
  for (; p && *p; p++) {
    char ch = *p;
    u32 v = ch >= '0' && ch <= '9' ? (u32)(ch - '0') : ch >= 'a' && ch <= 'f' ? (u32)(ch - 'a' + 10) : ch >= 'A' && ch <= 'F' ? (u32)(ch - 'A' + 10) : 99;
    if (v > 15)
      break;
    pid = pid * 16 + v;
  }
  u8 d[32];
  int neg = 0;
  int n = g.obd((u8)pid, d, sizeof d, &neg);
  const char *hex = "0123456789ABCDEF";
  char line[128];
  u32 k = append(line, 0, sizeof line, "01 ");
  line[k++] = hex[pid >> 4 & 15];
  line[k++] = hex[pid & 15];
  k = append(line, k, sizeof line, n >= 0 ? " -> 41 .. " : neg ? " -> отказ 7F, код " : " -> няма отговор");
  if (n >= 0)
    for (int i = 0; i < n && k + 4 < sizeof line; i++) {
      line[k++] = hex[d[i] >> 4];
      line[k++] = hex[d[i] & 15];
      line[k++] = ' ';
    }
  else if (neg) {
    line[k++] = hex[neg >> 4 & 15];
    line[k++] = hex[neg & 15];
  }
  line[k] = 0;
  out(line);
  out("\n");
  g.drop();
  most::close();
  return n >= 0 ? 0 : 7;
}

// KT_MODE=most KT_REQ="0105 22F405": the tunnel step by step, then each request to the DME (0x12) and its raw reply
int runMost() {
  out("kombitext: MOST: отварям тунела към двигателя...\n");
  if (!most::open(4000)) {
    out("kombitext: MOST: НЕ: ");
    out(most::g_why);
    out("\n");
    most::close();
    return 9;
  }
  out("kombitext: MOST: тунелът е отворен\n");
  const char *hex = "0123456789ABCDEF";
  const char *p = getenv("KT_REQ");
  if (!p || !*p)
    p = "0100 0105";
  int good = 0;
  while (*p) {
    u8 q[16];
    u32 n = 0;
    int half = -1;
    for (; *p && *p != ' ' && *p != ','; p++) {
      char ch = *p;
      int v = ch >= '0' && ch <= '9' ? ch - '0' : ch >= 'a' && ch <= 'f' ? ch - 'a' + 10 : ch >= 'A' && ch <= 'F' ? ch - 'A' + 10 : -1;
      if (v < 0)
        continue;
      if (half < 0)
        half = v;
      else if (n < sizeof q) {
        q[n++] = (u8)(half << 4 | v);
        half = -1;
      }
    }
    while (*p == ' ' || *p == ',')
      p++;
    if (!n)
      continue;
    char line[160];
    u32 k = 0;
    for (u32 i = 0; i < n; i++) {
      line[k++] = hex[q[i] >> 4];
      line[k++] = hex[q[i] & 15];
    }
    int r = most::request(0x12, q, n, 2000);
    k = append(line, k, sizeof line, r > 0 ? " -> " : r == -1 ? " -> няма отговор" : r == -3 ? " -> тунелът отказа" : " -> връзката падна");
    for (int i = 0; i < r && i < 24 && k + 4 < sizeof line; i++) {
      line[k++] = hex[most::g_resp[i] >> 4];
      line[k++] = hex[most::g_resp[i] & 15];
      line[k++] = ' ';
    }
    line[k] = 0;
    out(line);
    out("\n");
    if (r > 0 && most::g_resp[0] != 0x7f)
      good++;
  }
  most::close();
  return good ? 0 : 7;
}

// the "B47 Монитор" pages (monitor.h): served from the engine loop too, so one process holds the MOST tunnel
bool monitorTick(Hsfz &g, u32 now);
u32 clockMs();

int runEngine(kombi::Output &o, const char *marker) {
  const char *flag = getenv("KT_FILE");
  if (!flag || !*flag || !exists(flag)) {
    out("kombitext: engine иска KT_FILE (файл, докато е там, работи)\n");
    return 4;
  }
  static Hsfz g;
  if (!findGateway(g)) {
    out("kombitext: няма връзка с диагностичния шлюз (опитах gateway-ip.txt, 169.254.21.3, търсене и MOST)\n");
    return 6;
  }
  out("kombitext: шлюз ");
  out(g.where);
  out("\n");

  static Item items[5];
  u32 ni = 0;
  const char *list = getenv("KT_ITEMS");
  if (!list || !*list)
    list = "oil,coolant";
  static const Item known[5] = { { "oil", "Масло", "°C", 0, false },
                                 { "coolant", "Антифриз", "°C", 0, false },
                                 { "intake", "Въздух", "°C", 0, false },
                                 { "volt", "Акумулатор", "V", 0, false },
                                 { "boost", "Турбо", "kPa", 0, false } };
  for (const char *s = list; *s && ni < 5;) {
    char w[16];
    u32 k = 0;
    while (*s && *s != ',' && k + 1 < sizeof w)
      w[k++] = *s++;
    w[k] = 0;
    if (*s == ',')
      s++;
    for (u32 j = 0; j < 5; j++)
      if (eq(w, known[j].key))
        items[ni++] = known[j];
  }
  if (!ni) {
    out("kombitext: KT_ITEMS няма познати показатели (oil, coolant, intake, volt, boost)\n");
    return 4;
  }

  int pollMs = toInt(getenv("KT_POLL_MS"), 1000), rotateMs = toInt(getenv("KT_ROTATE_MS"), 4000);
  if (pollMs < 200)
    pollMs = 200;
  if (rotateMs < pollMs)
    rotateMs = pollMs;
  const char *force = getenv("KT_FORCE");
  bool forced = force && eq(force, "1");

  u32 now = 1000, cur = 0, sinceRotate = 0, sinceRead = (u32)rotateMs;  // read at once
  bool yielding = false, hadData = false;
  static kombi::Man km;
  Msg m;
  fromEnv(m);
  char lastText[96] = "", lastNum[16] = "";
  int rc = 0;
  while (exists(flag)) {
    if (sinceRead >= 2000 || sinceRead >= (u32)rotateMs) {  // every reading every 2 s at most
      bool anyBefore = false, anyNow = false;
      for (u32 i = 0; i < ni; i++)
        anyBefore = anyBefore || items[i].ok;
      for (u32 i = 0; i < ni; i++) {
        bool was = items[i].ok;
        items[i].ok = readItem(g, items[i]);
        if (was != items[i].ok) {
          out("kombitext: ");
          out(items[i].label);
          out(items[i].ok ? ": има данни\n" : ": няма отговор\n");
        }
      }
      for (u32 i = 0; i < ni; i++)
        anyNow = anyNow || items[i].ok;
      // Колата е спала (нито един показател не отговаря) и се събуди: километражът се е рестартирал и е забравил нашия
      // маршрут, а обновяванията „на място“ пак получават E_OK. Затова тогава маршрутът се праща цял отначало.
      if (anyNow && !anyBefore && hadData) {
        out("kombitext: данните пак идват: пращам всичко на километража наново\n");
        if (!yielding)
          o.reset();
        lastText[0] = 0;
      }
      hadData = hadData || anyNow;
      if (!g.viaMost && g.connFails >= 3 && !getenv("KT_DIAG")) {  // ENET извадено: пазачът ще пусне MOST
        out("kombitext: шлюзът изчезна (ENET извадено?): спирам, за да тръгна наново\n");
        rc = 8;
        break;
      }
      sinceRead = 0;
    }
    monitorTick(g, clockMs());
    if (sinceRotate >= (u32)rotateMs) {
      if (++cur >= ni)  // без деление: QNX libc няма __aeabi_uidivmod
        cur = 0;
      sinceRotate = 0;
    }
    bool carplay = !forced && exists(marker);
    if (carplay && !yielding) {
      out("kombitext: CarPlay показва маршрут: изчаквам\n");
      o.reset();  // its graph replaces ours: no cancel
      yielding = true;
      lastText[0] = 0;
    } else if (!carplay && yielding) {
      out("kombitext: CarPlay маршрутът свърши: продължавам\n");
      yielding = false;
    }
    if (!yielding) {
      itemText(items[cur], m.text, sizeof m.text, m.dist, sizeof m.dist);
      if (!eq(m.text, lastText) || !eq(m.dist, lastNum)) {
        toMan(m, km);
        if (!showMan(o, km, now)) {
          out("kombitext: километражът не прие текста: ");
          out(o.c.detail);
          out("\n");
          rc = 5;
          break;
        }
        cpy(lastText, sizeof lastText, m.text, 0xffff);
        cpy(lastNum, sizeof lastNum, m.dist, 0xffff);
      }
    }
    usleep((unsigned)pollMs * 1000);
    now += (u32)pollMs;
    sinceRotate += (u32)pollMs;
    sinceRead += (u32)pollMs;
  }
  g.drop();
  most::close();
  if (!yielding) {
    o.shown = true;
    o.clear();
  }
  out(o.clearFailed ? "kombitext: изчистването НЕ успя (пусни: kombitext.sh clear)\n" : "kombitext: край, изчистено\n");
  return rc;
}
