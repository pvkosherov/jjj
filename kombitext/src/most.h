// most.h — part of kombitext.cpp (inside its anonymous namespace): requests to the DME through the head unit's own UDS tunnel
// over MOST, for when the HSFZ gateway cannot be reached (it can only while an ENET cable is in the OBD socket).
//
// A port of ID6 Apps' MOST fallback (https://github.com/inotbarnacle/ID6_apps_prerelease, source/native/src/common/most:
// dsi_abi.h, dsi_bind.c, dsi_client.c, most_link.c, most_proto.c; MIT License, Copyright (c) 2026 ID6 Apps contributors) to the
// freestanding build: no pthread mutexes or condition variables (their QNX layouts would have to be copied), but flags shared with
// the DSI thread through atomics, which the caller polls; the request and reply bytes go across the same way.
//
// DSI client of DSYSMOSTServer (role "MOSTSubSystem", version 4.5, libsys_dsi_base.cpp-ne.so.4, opened at run time):
//   open:    responseMOSTClient (our client id) -> request 0x01 registers key 0x06F0 -> informationConnect lists it (target up)
//   request: request 0x02 on the control channel to FBlock 0x06 instance 0xF0, FktID 0x050, OpType 0, payload
//            63 F0 31 01 0F 0B <ecu> <len:2> <inner UDS>; the reply is a FktID 0x050 report 71 01 0F 0B <ecu> <len:2> <inner>,
//            7F 31 78 pending, 7F 31 xx the tunnel refused it
// Untested on a G-series head unit and for OBD service 01: `kombitext.sh most` shows each step.

#ifdef KOMBI_HOST
#include <pthread.h>
extern "C" {
void DSIInit(void);
int DSIClientInit(void *app, const char *ifname, const char *role, int major, int minor);
int DSIClientRun(void *app);
int DSIClientStop(void *app, int unused);
void DSIClientFree(void *app);
int DSIClientSendRegister(void *app, const unsigned *ids, int n, unsigned session);
int DSIClientSetNotification(void *app, unsigned attr);
int DSIClientSendRequest(void *app, unsigned id, unsigned session, void *stream);
unsigned DSICreateId(void);
void DSIOpen(void *stream);
void DSIClose(void *stream);
int DSIWrite(void *stream, const void *p, int size, int align);
int DSIRead(void *stream, void *p, int size, int align);
int DSIWriteString2(void *stream, const char **s);
void fake_dsi_set_cb(void *app, unsigned off, void *fn);
}
#else
extern "C" {
int pthread_create(int *, const void *, void *(*)(void *), void *);
}
#endif

namespace most {

typedef unsigned short u16;

// the library's functions (dsi_abi.h)
struct Dsi {
  void (*Init)(void);
  int (*ClientInit)(void *app, const char *ifname, const char *role, int major, int minor);
  int (*ClientRun)(void *app);
  int (*ClientStop)(void *app, int unused);
  void (*ClientFree)(void *app);
  int (*ClientSendRegister)(void *app, const u32 *ids, int n, u32 session);
  int (*ClientSetNotification)(void *app, u32 attr);
  int (*ClientSendRequest)(void *app, u32 id, u32 session, void *stream);
  u32 (*CreateId)(void);
  void (*Open)(void *stream);
  void (*Close)(void *stream);
  int (*Write)(void *stream, const void *p, int size, int align);
  int (*Read)(void *stream, void *p, int size, int align);
  int (*WriteString2)(void *stream, const char **s);
};
Dsi dsi;

const u32 kAppBytes = 460, kStreamBytes = 64;
const u32 kOnConnected = 0xCC, kOnDisconnected = 0xD0, kOnResponse = 0xD4, kOnExitLoop = 0xDC;  // in the app block
const u32 kEventType = 4, kEventId = 8, kStreamError = 0x14;
const u16 kKey = 0x06F0;
const u8 kFblock = 0x06, kInst = 0xF0, kDiagSrc = 0x63;
const u16 kFkt = 0x050, kRoutine = 0x0F0B;

u32 g_app[(kAppBytes + 3) / 4] __attribute__((aligned(8)));
const char *g_why = "";  // the last step that failed, for the log

// shared with the DSI thread (atomics)
int g_running, g_haveClient, g_targetUp, g_down, g_exited, g_registryNoKey, g_sendLock;
u32 g_client;
u16 g_device, g_termDev;
// the request in flight
u8 g_req[16];
u32 g_reqLen;
int g_waiting, g_ready, g_pending, g_refused;
u8 g_resp[512];
u32 g_respLen;

int ld(const int &v) {
  return __atomic_load_n(&v, __ATOMIC_ACQUIRE);
}
void st(int &v, int x) {
  __atomic_store_n(&v, x, __ATOMIC_RELEASE);
}
void lock() {
  while (__atomic_exchange_n(&g_sendLock, 1, __ATOMIC_ACQUIRE))
    usleep(1000);
}
void unlock() {
  __atomic_store_n(&g_sendLock, 0, __ATOMIC_RELEASE);
}

bool bind() {
#ifdef KOMBI_HOST
  dsi.Init = DSIInit;
  dsi.ClientInit = DSIClientInit;
  dsi.ClientRun = DSIClientRun;
  dsi.ClientStop = DSIClientStop;
  dsi.ClientFree = DSIClientFree;
  dsi.ClientSendRegister = (int (*)(void *, const u32 *, int, u32))DSIClientSendRegister;
  dsi.ClientSetNotification = DSIClientSetNotification;
  dsi.ClientSendRequest = DSIClientSendRequest;
  dsi.CreateId = DSICreateId;
  dsi.Open = DSIOpen;
  dsi.Close = DSIClose;
  dsi.Write = DSIWrite;
  dsi.Read = DSIRead;
  dsi.WriteString2 = DSIWriteString2;
  return true;
#else
  static const char *const names[14] = { "DSIInit",          "DSIClientInit",         "DSIClientRun",        "DSIClientStop",
                                         "DSIClientFree",    "DSIClientSendRegister", "DSIClientSetNotification",
                                         "DSIClientSendRequest", "DSICreateId",       "DSIOpen",             "DSIClose",
                                         "DSIWrite",         "DSIRead",               "DSIWriteString2" };
  // the broker library calls libsocket without listing it: loaded first, for everyone (RTLD_NOW | RTLD_GLOBAL)
  if (!dlopen("libsocket.so.3", 0x0102))
    dlopen("libsocket.so.2", 0x0102);
  void *lib = dlopen("libsys_dsi_base.cpp-ne.so.4", 0x0102);
  if (!lib)
    lib = dlopen("/opt/sys/lib/libsys_dsi_base.cpp-ne.so.4", 0x0102);
  if (!lib) {
    g_why = "няма библиотеката libsys_dsi_base.cpp-ne.so.4";
    return false;
  }
  void **slot = (void **)&dsi;
  for (u32 i = 0; i < 14; i++) {
    void *f = dlsym(lib, names[i]);
    if (!f) {
      g_why = names[i];
      return false;
    }
    slot[i] = f;
  }
  return true;
#endif
}

void setCb(u32 off, void *fn) {
#ifdef KOMBI_HOST
  fake_dsi_set_cb(g_app, off, fn);
#else
  memcpy((char *)g_app + off, &fn, sizeof fn);
#endif
}

bool failed(const void *stream) {
  int e;
  memcpy(&e, (const char *)stream + kStreamError, sizeof e);
  return e != 0;
}
void w32(void *s, u32 v) {
  dsi.Write(s, &v, 4, 4);
}
void w16(void *s, u16 v) {
  dsi.Write(s, &v, 2, 2);
}
void w8(void *s, u8 v) {
  dsi.Write(s, &v, 1, 1);
}
// sends the open stream as request id and closes it; the caller holds the send lock
bool finish(void *stream, u32 id, u32 session) {
  bool ok = ld(g_running) && !failed(stream) && dsi.ClientSendRequest(g_app, id, session, stream) != -1;
  dsi.Close(stream);
  return ok;
}

bool keyRequest(u32 id) {  // 0x01 register, 0x05 unregister our key
  if (!ld(g_haveClient))
    return false;
  u32 stream[kStreamBytes / 4] __attribute__((aligned(8)));
  lock();
  dsi.Open(stream);
  w32(stream, g_client);
  w32(stream, 1);
  w16(stream, kKey);
  bool ok = finish(stream, id, dsi.CreateId());
  unlock();
  return ok;
}

bool sendFn(const u8 *payload, u32 n) {
  if (!ld(g_haveClient) || !ld(g_targetUp))
    return false;
  u32 stream[kStreamBytes / 4] __attribute__((aligned(8)));
  lock();
  dsi.Open(stream);
  w32(stream, g_client);
  w32(stream, 0);  // transport: control channel
  w32(stream, 1);  // kind: message
  w32(stream, 0);  // flags
  w16(stream, g_termDev);
  w16(stream, g_device);
  w8(stream, kFblock);
  w8(stream, kInst);
  w16(stream, kFkt);
  w8(stream, 0);  // OpType
  w32(stream, g_client & 0xFFFFu);
  w32(stream, n);
  if (n)
    dsi.Write(stream, payload, (int)n, 1);
  bool ok = finish(stream, 0x02, dsi.CreateId());
  unlock();
  return ok;
}

// ---- callbacks, on the DSI thread ----
void onConnected(void *) {
  static const u32 ids[12] = { 0x80000000u, 0x80000001u, 0x80000002u, 0x80000003u, 0x80000004u, 0x80000005u,
                               0x80000006u, 0x80000007u, 0xC0000000u, 0xC0000001u, 0xC0000002u, 0xC0000004u };
  static const u32 attrs[4] = { 0xC0000002u, 0xC0000004u, 0xC0000001u, 0xC0000000u };
  u32 stream[kStreamBytes / 4] __attribute__((aligned(8)));
  const char *name = "kombitext";
  u32 session = dsi.CreateId();
  lock();
  dsi.ClientSendRegister(g_app, ids, 12, session);
  dsi.Open(stream);
  dsi.WriteString2(stream, &name);
  finish(stream, 0x0F, session);
  for (int i = 0; i < 4; i++)
    dsi.ClientSetNotification(g_app, attrs[i]);
  unlock();
}
void onDisconnected(void *) {
  st(g_haveClient, 0);
  st(g_targetUp, 0);
  st(g_down, 1);
}
void onExitLoop(void *) {
}

bool rd(void *stream, void *v, int n) {
  dsi.Read(stream, v, n, n);
  return !failed(stream);
}

// a tunnel report: [src][tgt] then 71 01 0F 0B <ecu> <len:2> <inner>, or 7F 31 78 (pending), or 7F 31 xx (refused)
void onReport(const u8 *p, u32 n) {
  if (!ld(g_waiting) || ld(g_ready) || n < 2)
    return;
  if (n >= 5 && p[2] == 0x7F && p[3] == 0x31) {
    st(p[4] == 0x78 ? g_pending : g_refused, 1);
    return;
  }
  const u8 *q = p + 2;
  u32 m = n - 2;
  if (m < 7 || q[0] != 0x71 || q[1] != 0x01 || q[2] != (kRoutine >> 8) || q[3] != (kRoutine & 0xFF))
    return;
  u32 len = (u32)q[5] << 8 | q[6];
  if (len > m - 7 || len > sizeof g_resp || len < 1)
    return;
  const u8 *in = q + 7;
  // is it the reply to our request? (a negative reply names the service; a positive one echoes the PID / DID)
  if (in[0] == 0x7F) {
    if (len < 3 || in[1] != g_req[0])
      return;
    if (in[2] == 0x78) {
      st(g_pending, 1);
      return;
    }
  } else {
    if (in[0] != (u8)(g_req[0] + 0x40))
      return;
    u32 echo = g_req[0] == 0x22 ? 2 : g_req[0] == 0x01 ? 1 : 0;
    if (echo && (len < 1 + echo || g_reqLen < 1 + echo || differ(in + 1, g_req + 1, echo)))
      return;
  }
  memcpy(g_resp, in, len);
  g_respLen = len;
  st(g_ready, 1);
}

void readMessage(void *stream) {
  u32 transport = 0, kind = 0, flags = 0, client = 0, len = 0;
  u16 target = 0, source = 0, fkt = 0;
  u8 fb = 0, inst = 0, op = 0;
  static u8 buf[0x1000];  // static: the DSI thread's stack is small
  if (!rd(stream, &transport, 4) || !rd(stream, &kind, 4) || ((kind == 1 || kind == 2) && !rd(stream, &flags, 4)) ||
      !rd(stream, &target, 2) || !rd(stream, &source, 2) || !rd(stream, &fb, 1) || !rd(stream, &inst, 1) ||
      !rd(stream, &fkt, 2) || !rd(stream, &op, 1) || !rd(stream, &client, 4) || !rd(stream, &len, 4))
    return;
  if (len > sizeof buf)
    return;
  if (len) {
    dsi.Read(stream, buf, (int)len, 1);
    if (failed(stream))
      return;
  }
  if (kind == 2 && ((flags >= 4 && flags <= 9) || (flags >= 0x13 && flags <= 0x15)))
    return;  // transmission status, not a report
  if ((kind == 1 || kind == 2) && fb == kFblock && inst == kInst && fkt == kFkt)
    onReport(buf, len);
}

void readConnect(void *stream, bool up) {
  u32 n;
  if (!rd(stream, &n, 4))
    return;
  if (n > 16)
    n = 16;
  for (u32 i = 0; i < n; i++) {
    u16 dev = 0, key;
    if (up && !rd(stream, &dev, 2))
      return;
    if (!rd(stream, &key, 2))
      return;
    if (key == kKey) {
      if (up) {
        g_termDev = dev;
        st(g_targetUp, 1);
      } else {
        st(g_targetUp, 0);
        st(g_down, 1);
      }
      return;
    }
  }
}

void readRegistry(void *stream) {
  u32 n;
  if (!rd(stream, &n, 4) || n > 4096)
    return;
  for (u32 i = 0; i < n; i++) {
    u16 dev, key;
    if (!rd(stream, &dev, 2) || !rd(stream, &key, 2))
      return;
    if (key == kKey)
      return;
  }
  st(g_registryNoKey, 1);
}

void onResponse(void *, void *stream, const void *event) {
  u32 type, id;
  memcpy(&type, (const char *)event + kEventType, 4);
  memcpy(&id, (const char *)event + kEventId, 4);
  if (type == 0x201 || type == 0x204 || type == 0x205)
    return;
  if (id == 0x80000000u) {
    u32 client;
    u16 dev;
    if (!rd(stream, &client, 4) || !rd(stream, &dev, 2))
      return;
    g_client = client;
    g_device = dev;
    st(g_haveClient, 1);
  } else if (id == 0x80000001u)
    readMessage(stream);
  else if (id == 0x80000003u)
    readConnect(stream, true);
  else if (id == 0x80000004u)
    readConnect(stream, false);
  else if (id == 0xC0000001u)
    readRegistry(stream);
}

void *thread(void *) {
  dsi.Init();
  if (dsi.ClientInit(g_app, "DSYSMOSTServer", "MOSTSubSystem", 4, 5) == 0) {
    setCb(kOnConnected, (void *)onConnected);
    setCb(kOnDisconnected, (void *)onDisconnected);
    setCb(kOnResponse, (void *)onResponse);
    setCb(kOnExitLoop, (void *)onExitLoop);
    st(g_running, 1);
    dsi.ClientRun(g_app);  // until stopped
    st(g_running, 0);
    lock();
    dsi.ClientFree(g_app);
    unlock();
  }
  st(g_exited, 1);
  st(g_down, 1);
  return 0;
}

// polls until done() or ms passed; false on timeout
template <typename F>
bool waitFor(F done, int ms) {
  for (int t = 0; t < ms; t += 10) {
    if (done())
      return true;
    usleep(10000);
  }
  return done();
}

bool g_open;

// the tunnel up, each phase within ms; on failure g_why says which
bool open(int ms) {
  if (g_open)
    return !ld(g_down);
  if (!bind())
    return false;
#ifdef KOMBI_HOST
  pthread_t t;
  if (pthread_create(&t, 0, thread, 0) != 0) {
#else
  int t;
  if (pthread_create(&t, 0, thread, 0) != 0) {
#endif
    g_why = "pthread_create";
    return false;
  }
  g_open = true;
  if (!waitFor([] { return ld(g_haveClient) || ld(g_down); }, ms) || !ld(g_haveClient)) {
    g_why = ld(g_exited) ? "DSIClientInit / DSIClientRun не тръгна" : "DSYSMOSTServer не отговори (няма responseMOSTClient)";
    return false;
  }
  if (!keyRequest(0x01)) {
    g_why = "регистрацията на 06F0 не се изпрати";
    return false;
  }
  if (!waitFor([] { return ld(g_targetUp) || ld(g_down); }, ms) || !ld(g_targetUp)) {
    g_why = ld(g_registryNoKey) ? "няма тунел 06.F0 (регистърът го няма)" : "тунелът 06.F0 не се появи";
    return false;
  }
  return true;
}

// unregisters our key and the client, stops the DSI loop (bounded: 3 s), as ID6 Apps' most_close
void close() {
  if (!g_open)
    return;
  if (ld(g_haveClient)) {
    keyRequest(0x05);
    u32 stream[kStreamBytes / 4] __attribute__((aligned(8)));
    lock();
    dsi.Open(stream);
    finish(stream, 0x10, dsi.CreateId());
    unlock();
  }
  for (int t = 0; t < 3000 && !ld(g_exited); t += 50) {
    if (ld(g_running))
      dsi.ClientStop(g_app, 0);
    usleep(50000);
  }
  g_open = false;
}

// one request to ecu: the reply length in g_resp (a negative reply too), -1 timeout, -2 link down, -3 the tunnel refused it
int request(u8 ecu, const u8 *uds, u32 n, int ms) {
  if (!g_open || ld(g_down) || !ld(g_targetUp) || n < 1 || n > sizeof g_req)
    return -2;
  memcpy(g_req, uds, n);
  g_reqLen = n;
  st(g_ready, 0);
  st(g_pending, 0);
  st(g_refused, 0);
  st(g_waiting, 1);
  u8 frame[32] = { kDiagSrc, kInst, 0x31, 0x01, (u8)(kRoutine >> 8), (u8)(kRoutine & 0xFF), ecu, (u8)(n >> 8), (u8)n };
  memcpy(frame + 9, uds, n);
  if (!sendFn(frame, 9 + n)) {
    st(g_waiting, 0);
    return -2;
  }
  int rc = -1;
  for (int total = 0, left = ms; total < 5000 || total < ms;) {  // a pending reply extends the wait up to 5 s
    if (ld(g_ready)) {
      rc = (int)g_respLen;
      break;
    }
    if (ld(g_refused)) {
      rc = -3;
      break;
    }
    if (ld(g_down)) {
      rc = -2;
      break;
    }
    if (__atomic_exchange_n(&g_pending, 0, __ATOMIC_ACQ_REL))
      left = ms;
    if (left <= 0)
      break;
    usleep(10000);
    left -= 10;
    total += 10;
  }
  st(g_waiting, 0);
  return rc;
}

}  // namespace most
