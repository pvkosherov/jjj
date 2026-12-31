// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Required Notice: Copyright (c) 2026 nanaisu - NBT-AAD (https://github.com/Sq00ky/Supra-iDrive6-Android-Auto)
// Required Notice: CarPlay Advanced by st1ng (https://github.com/st1ng/nbtevo-carplay-advanced)
//
// libB47Mon.so — "B47 Монитор" в Моят автомобил: страници с данни на живо на екрана на мултимедията (HMI плъгин).
//
// Плъгинът само показва: докато страница е на екрана, пише b47mon.want ("<брояч> <страница>") два пъти в секунда и чете
// b47mon.txt ("<модел>=<текст>"), които пише kombitext (monitor.h; пуска го пазачът boot.sh, щом види b47mon.want).
//
// Връзката с HMI-то е като в src/menu.cpp (копие на vtable-а на bmw::PluginApp със сменени onInit и invokeDataUpdate).
// Таймерът (Message 0x40000003, върнат в invokeDataUpdate) и събитието за видимост на страница (addHandler(страница, 11),
// Parcel с bool) са по iDriveDeck 0.8.1 (MIT, https://github.com/inotbarnacle/iDriveDeck, source/native/sdk/bmw_list.h и
// src/plugins/dpf_deck.cpp). Страниците: plugin/make_b47mon.py (B47Mon.xml).
//
// Страници: 101..110 (Двигател, DPF, Турбо, Впръскване, Акумулатор, Скоростна кутия, Грешки, Схема DPF, Схема дюзи,
// Схема акумулатор); стойностите на страница p са модели 40 + 10 p + i (kCells[p] на брой), 49 ред за състоянието.
// Действия 31..40 = избрана страница. Картинките на схемите: модели 400..405, кадър 0..20 от b47mon.txt
// (bmw::ImageID kImageBase + кадър, в B47Mon_ALL_Images.zip; updateModel с ImageID е по iDriveDeck sport_deck.cpp).
#ifdef KT_MENU_HOST
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#else
extern "C" {
void *malloc(__SIZE_TYPE__);
void free(void *);
void *memcpy(void *, const void *, __SIZE_TYPE__);
void *memset(void *, int, __SIZE_TYPE__);
int open(const char *, int, ...);
long read(int, void *, unsigned long);
long write(int, const void *, unsigned long);
int close(int);
int unlink(const char *);
int rename(const char *, const char *);
char *getenv(const char *);
}
#define O_RDONLY 0
#define O_WRONLY 1
#define O_CREAT 0x100
#define O_TRUNC 0x200
#define O_APPEND 8
inline void *operator new(__SIZE_TYPE__, void *p) {
  return p;
}
extern "C" __attribute__((visibility("hidden"))) void __aeabi_memclr8(void *p, __SIZE_TYPE__ n) {
  memset(p, 0, n);
}
extern "C" __attribute__((visibility("hidden"))) void __aeabi_memclr4(void *p, __SIZE_TYPE__ n) {
  memset(p, 0, n);
}
extern "C" __attribute__((visibility("hidden"))) void __aeabi_memclr(void *p, __SIZE_TYPE__ n) {
  memset(p, 0, n);
}
extern "C" __attribute__((visibility("hidden"))) void __aeabi_memcpy8(void *d, const void *s, __SIZE_TYPE__ n) {
  memcpy(d, s, n);
}
extern "C" __attribute__((visibility("hidden"))) void __aeabi_memcpy4(void *d, const void *s, __SIZE_TYPE__ n) {
  memcpy(d, s, n);
}
extern "C" __attribute__((visibility("hidden"))) void __aeabi_memcpy(void *d, const void *s, __SIZE_TYPE__ n) {
  memcpy(d, s, n);
}
#endif

// ---- the HMI framework (bmw_list.h of iDriveDeck, the parts used here) -------------------------------------------------------------
#ifdef KT_MENU_HOST
namespace bmw {
class Parcel {  // host stand-in: up to 4 words
public:
  unsigned w[4];
  unsigned n, pos;
  Parcel() : n(0), pos(0) {}
  void writeUInt32(unsigned v) {
    if (n < 4)
      w[n++] = v;
  }
  bool readUInt32(unsigned &v) const {
    if (pos >= n)
      return false;
    v = w[const_cast<Parcel *>(this)->pos++];
    return true;
  }
  bool readBool(bool &b) const {
    unsigned v;
    if (!readUInt32(v))
      return false;
    b = v != 0;
    return true;
  }
};
template <class R, class A1 = void, class A2 = void, class A3 = void, class A4 = void>
struct Delegate {
  void *object;
  R (*stub)(void *, A1);
};
typedef Delegate<bool, const Parcel &> ActionDelegate;
class PluginApp {  // host stand-in: records handlers and models, keeps one pending timer
public:
  ActionDelegate actions[256];
  ActionDelegate visibility[256];
  char models[512][96];
  unsigned timerKey, timerGen;
  int timers;
  void addHandler(unsigned id, const ActionDelegate &d) {
    actions[id & 255] = d;
  }
  void addHandler(unsigned state, unsigned event, const ActionDelegate &d) {
    if (event == 11)
      visibility[state & 255] = d;
  }
  void updateModel(unsigned id, const char *s) {
    if (id < 512)
      snprintf(models[id], sizeof models[id], "%s", s);
  }
  void updateImage(unsigned id, unsigned image) {
    if (id < 512)
      snprintf(models[id], sizeof models[id], "image %u", image);
  }
  bool onInit() {
    return true;
  }
};
}  // namespace bmw
#else
namespace bmw {
class IDispatcher;
class Bundle;
template <typename T>
class BasicString {
public:
  BasicString(const T *s);
  ~BasicString();
  T *m_data;
};
enum RHMIInterfaceVersion {
  RHMI_INTERFACE_VERSION_1 = 1
};
class Parcel {
  unsigned raw_[5];  // 20 bytes; the real constructor and destructor manage it
public:
  Parcel();
  ~Parcel();
  void writeUInt32(unsigned);
  bool readUInt32(unsigned &) const;
  bool readBool(bool &) const;
};
class Message {
  union {
    unsigned long long alignment;
    unsigned char storage[80];
  } opaque_;
public:
  Message(unsigned id, const Parcel &data);
  ~Message();
};
struct ImageID {
  unsigned id, type;
  explicit ImageID(unsigned id);
};
template <typename R, typename A1, typename A2, typename A3, typename A4>
struct Delegate {
  void *object;
  R (*stub)(void *, A1);
};
typedef Delegate<bool, const Parcel &, void, void, void> ActionDelegate;
class PluginApp {
public:
  PluginApp(IDispatcher &disp, BasicString<char> name, unsigned major, unsigned minor, RHMIInterfaceVersion rhmi,
            const Bundle &params, const Bundle &config);
  void addHandler(unsigned actionId, const ActionDelegate &handler);
  void addHandler(unsigned state, unsigned event, const ActionDelegate &handler);
  void updateModel(unsigned modelId, const BasicString<char> &text);
  void updateModel(unsigned modelId, const ImageID &image);
  bool onInit();
  unsigned char m_storage[0x200];
};
}  // namespace bmw
#endif

namespace {

const unsigned kPollKey = 0x42344D4Eu;  // "B4MN"
const unsigned kStatusModel = 49;
enum {
  kSlotInvokeDataUpdate = 19,
  kSlotOnInit = 22,
  kSlotPostDelayed = 9,  // post(const Message &, unsigned ms)
  kVtblSlots = 41
};

const char *shmDir() {
#ifdef KT_MENU_HOST
  if (getenv("KT_MENU_SHM"))
    return getenv("KT_MENU_SHM");
#endif
  return "/dev/shmem";
}
unsigned len(const char *s) {
  unsigned n = 0;
  while (s[n])
    n++;
  return n;
}
void join(char *out, unsigned cap, const char *a, const char *b, const char *c = "") {
  const char *parts[3] = { a, b, c };
  unsigned k = 0;
  for (int i = 0; i < 3; i++)
    for (const char *p = parts[i]; *p && k + 1 < cap; p++)
      out[k++] = *p;
  out[k] = 0;
}
bool same(const char *a, const char *b) {
  while (*a && *a == *b)
    a++, b++;
  return *a == *b;
}
void shm(char *out, unsigned cap, const char *name) {
  join(out, cap, shmDir(), "/", name);
}
unsigned putUnsigned(char *o, unsigned v) {
  char t[12];
  unsigned n = 0, k = 0;
  do {
    t[n++] = (char)('0' + v % 10);
    v /= 10;
  } while (v);
  while (n)
    o[k++] = t[--n];
  o[k] = 0;
  return k;
}

// ---- the page state -----------------------------------------------------------------------------------------------------------
// the pages: how many value models each has (plugin/make_b47mon.py PAGES, src/monitor.h kReadings)
const int kPages = 10;
const unsigned kCells[kPages + 1] = { 0, 9, 8, 9, 9, 4, 3, 2, 5, 7, 4 };
enum { kMaxModel = 150 };
// the pictures: model 400 + j on page kImagePage[j], frame f = image kImageBase[j] + f (plugin/make_b47mon.py IMAGES)
const unsigned kFirstImage = 400, kImages = 6, kFrames = 21;
const int kImagePage[kImages] = { 8, 9, 9, 9, 9, 10 };
const unsigned kImageBase[kImages] = { 61000, 61100, 61100, 61100, 61100, 61200 };
unsigned firstModel(int page) {
  return 40 + 10 * (unsigned)page;
}

bmw::PluginApp *g_app;
#ifndef KT_MENU_HOST
void *g_vtbl[2 + kVtblSlots];
#endif
bool (*g_baseInvokeDataUpdate)(bmw::PluginApp *, unsigned, const bmw::Parcel &);
unsigned g_generation, g_counter, g_ticks;
int g_page;               // 1 engine, 2 DPF, 0 none on screen
bool g_sawVisibility;     // the HMI sends visibility events: they decide
unsigned g_pickedUntil;   // without them: the page picked in the menu counts for a while (ticks)
bool g_wantWritten;
char g_shown[kMaxModel][64];    // what each model shows now (only changes go to the HMI)
unsigned g_frame[kImages];      // the frame each picture shows + 1 (0: not sent yet)

void setText(unsigned model, const char *text) {
  if (model >= kMaxModel || same(g_shown[model], text))
    return;
  join(g_shown[model], sizeof g_shown[model], text, "");
#ifdef KT_MENU_HOST
  g_app->updateModel(model, text);
#else
  g_app->updateModel(model, bmw::BasicString<char>(text));
#endif
}

// /dev/shmem/b47mon.plugin.log: what the HMI tells the plugin (kombitext.sh mon shows it); at most ~200 lines
unsigned g_logLines;
void logLine(const char *a, unsigned n = 0xffffffffu) {
  if (g_logLines >= 200)
    return;
  g_logLines++;
  char p[96], line[96];
  shm(p, sizeof p, "b47mon.plugin.log");
  join(line, sizeof line, a, "");
  unsigned k = len(line);
  if (n != 0xffffffffu && k + 14 < sizeof line) {
    line[k++] = ' ';
    k += putUnsigned(line + k, n);
  }
  line[k++] = '\n';
  int fd = open(p, O_WRONLY | O_CREAT | O_APPEND, 0644);
  if (fd < 0)
    return;
  write(fd, line, k);
  close(fd);
}

void setFrame(unsigned j, unsigned frame) {
  if (j >= kImages || frame >= kFrames || g_frame[j] == frame + 1)
    return;
  g_frame[j] = frame + 1;
#ifdef KT_MENU_HOST
  g_app->updateImage(kFirstImage + j, kImageBase[j] + frame);
#else
  g_app->updateModel(kFirstImage + j, bmw::ImageID(kImageBase[j] + frame));
#endif
}

void blankPage(int page) {
  for (unsigned j = 0; j < kImages; j++)
    if (kImagePage[j] == page)
      setFrame(j, 0);
  unsigned from = firstModel(page);
  for (unsigned m = from; m < from + kCells[page]; m++)
    setText(m, "-");
  setText(kStatusModel, "...");  // ASCII / Latin-1 only: the HMI reads these as Latin-1
}

void writeWant() {
  // straight into the file: /dev/shmem is QNX shared memory, rename() fails there (seen in the car)
  char p[96], line[32];
  shm(p, sizeof p, "b47mon.want");
  unsigned k = putUnsigned(line, ++g_counter);
  line[k++] = ' ';
  k += putUnsigned(line + k, (unsigned)g_page);
  line[k++] = '\n';
  int fd = open(p, O_WRONLY | O_CREAT | O_TRUNC, 0644);
  if (fd < 0) {
    logLine("cannot write b47mon.want");
    return;
  }
  bool ok = write(fd, line, k) == (long)k;
  close(fd);
  if (ok)
    g_wantWritten = true;
  else
    logLine("cannot write b47mon.want (short)");
}

// b47mon.txt into the models: "<model>=<text>" lines; only the visible page's models (and the status line)
void readValues() {
  char p[96];
  static char b[2048];
  shm(p, sizeof p, "b47mon.txt");
  int fd = open(p, O_RDONLY);
  if (fd < 0)
    return;
  long n = read(fd, b, sizeof b - 1);
  close(fd);
  if (n <= 0)
    return;
  while (n > 0 && b[n - 1] != '\n')  // the collector rewrites the file in place: only whole lines
    n--;
  b[n] = 0;
  unsigned lo = firstModel(g_page), hi = lo + kCells[g_page];
  for (char *s = b; *s;) {
    char *e = s;
    while (*e && *e != '\n')
      e++;
    char *eqs = s;
    while (eqs < e && *eqs != '=')
      eqs++;
    if (eqs < e) {
      unsigned model = 0;
      for (char *d = s; d < eqs && *d >= '0' && *d <= '9'; d++)
        model = model * 10 + (unsigned)(*d - '0');
      char v[64];
      unsigned k = 0;
      for (char *d = eqs + 1; d < e && k + 1 < sizeof v; d++)
        v[k++] = *d;
      v[k] = 0;
      if (model == kStatusModel || (model >= lo && model < hi))
        setText(model, v);
      else if (model >= kFirstImage && model < kFirstImage + kImages && kImagePage[model - kFirstImage] == g_page) {
        unsigned f = 0;
        for (const char *d = v; *d >= '0' && *d <= '9' && f < kFrames; d++)
          f = f * 10 + (unsigned)(*d - '0');
        setFrame(model - kFirstImage, f);
      }
    }
    s = *e ? e + 1 : e;
  }
}

// ---- the timer: every 500 ms -------------------------------------------------------------------------------------------------------
void postPoll() {
  if (!g_app)
    return;
#ifdef KT_MENU_HOST
  g_app->timerKey = kPollKey;
  g_app->timerGen = g_generation;
  g_app->timers++;
#else
  bmw::Parcel parcel;
  parcel.writeUInt32(kPollKey);
  parcel.writeUInt32(g_generation);
  bmw::Message msg(0x40000003u, parcel);
  void **vt = *reinterpret_cast<void ***>(g_app);
  reinterpret_cast<void (*)(bmw::PluginApp *, const bmw::Message &, unsigned)>(vt[kSlotPostDelayed])(g_app, msg, 500u);
#endif
}

void tick() {
  g_ticks++;
  if (g_ticks <= 3 || g_ticks % 240 == 0)
    logLine("tick", g_ticks);
  if (!g_sawVisibility && g_page && g_ticks > g_pickedUntil)
    g_page = 0;  // no visibility events: after a while the readings stop by themselves
  if (g_page) {
    writeWant();
    readValues();
  } else if (g_wantWritten) {
    char p[96];
    shm(p, sizeof p, "b47mon.want");
    unlink(p);
    g_wantWritten = false;
  }
}

void showPage(int page) {
  if (page == g_page)
    return;
  logLine("page", (unsigned)page);
  g_page = page;
  if (page) {
    char p[96];
    shm(p, sizeof p, "b47mon.txt");
    unlink(p);  // no old numbers: the collector writes new ones within about a second
    blankPage(page);
    char wait[16] = "... (";
    unsigned k = 5 + putUnsigned(wait + 5, (unsigned)page);
    wait[k++] = ')';
    wait[k] = 0;
    setText(kStatusModel, wait);  // on screen: the page event came, no data yet
    writeWant();
  }
}

template <int Page>
bool onVisibility(void *, const bmw::Parcel &event) {
  bool shown = false;
  if (!event.readBool(shown)) {
    logLine("visibility without a bool, page", (unsigned)Page);
    return false;
  }
  logLine(shown ? "visible, page" : "hidden, page", (unsigned)Page);
  g_sawVisibility = true;
  if (shown)
    showPage(Page);
  else if (g_page == Page)
    showPage(0);
  return true;
}
template <int Page>
bool onPick(void *, const bmw::Parcel &) {  // the menu button: counts until a visibility event says otherwise
  g_pickedUntil = g_ticks + 2 * 600;        // 10 minutes
  logLine("button, page", (unsigned)Page);
  showPage(Page);
  return true;
}

bool appInvokeDataUpdate(bmw::PluginApp *self, unsigned key, const bmw::Parcel &data) {
  if (key != kPollKey)
    return g_baseInvokeDataUpdate ? g_baseInvokeDataUpdate(self, key, data) : false;
  unsigned generation = 0;
  if (!data.readUInt32(generation))
    return false;
  if (generation == g_generation) {
    tick();
    postPoll();
  }
  return true;
}

bool appOnInit(bmw::PluginApp *self) {
  bmw::ActionDelegate d;
  d.object = self;
  typedef bool (*Stub)(void *, const bmw::Parcel &);
  static const Stub shown[kPages] = { onVisibility<1>, onVisibility<2>, onVisibility<3>, onVisibility<4>,
                                      onVisibility<5>, onVisibility<6>, onVisibility<7>, onVisibility<8>,
                                      onVisibility<9>, onVisibility<10> };
  static const Stub picked[kPages] = { onPick<1>, onPick<2>, onPick<3>, onPick<4>, onPick<5>,
                                       onPick<6>, onPick<7>, onPick<8>, onPick<9>, onPick<10> };
  for (int p = 1; p <= kPages; p++) {
    d.stub = shown[p - 1];
    self->addHandler(100u + (unsigned)p, 11u, d);  // the page's visibility
    d.stub = picked[p - 1];
    self->addHandler(30u + (unsigned)p, d);        // its button
  }
  bool ok = self->onInit();  // non-virtual call = the base one
  g_app = self;
  memset(g_shown, 0, sizeof g_shown);
  memset(g_frame, 0, sizeof g_frame);
  g_page = 0;
  g_sawVisibility = false;
  g_generation++;
  for (int p = 1; p <= kPages; p++)
    blankPage(p);
  postPoll();
  logLine(ok ? "onInit ok" : "onInit: base failed");
  return ok;
}

}  // namespace

#ifdef KT_MENU_HOST
// tests: init, then steps: "v101=1" visibility, "a31" action, "F" fixture.txt becomes b47mon.txt, "t" one timer tick;
// prints the models 49..149 and the pictures 400..405
int main(int argc, char **argv) {
  static bmw::PluginApp app;
  memset(&app, 0, sizeof app);
  appOnInit(&app);
  for (int i = 1; i < argc; i++) {
    const char *s = argv[i];
    bmw::Parcel p;
    if (s[0] == 'v') {
      unsigned st = (unsigned)atoi(s + 1);
      const char *eqs = strchr(s, '=');
      p.writeUInt32(eqs && eqs[1] == '1');
      if (app.visibility[st & 255].stub)
        app.visibility[st & 255].stub(&app, p);
    } else if (s[0] == 'a') {
      unsigned a = (unsigned)atoi(s + 1);
      if (app.actions[a & 255].stub)
        app.actions[a & 255].stub(&app, p);
    } else if (s[0] == 'F') {  // the collector's answer arrives: fixture.txt -> b47mon.txt
      char a[256], b[256];
      shm(a, sizeof a, "fixture.txt");
      shm(b, sizeof b, "b47mon.txt");
      rename(a, b);
    } else if (s[0] == 't') {  // the HMI hands the key as the argument and the generation in the parcel
      p.writeUInt32(app.timerGen);
      appInvokeDataUpdate(&app, app.timerKey, p);
    }
  }
  for (unsigned m = 49; m < 406; m++)
    if (app.models[m][0])
      printf("%u=%s\n", m, app.models[m]);
  printf("page=%d timers=%d\n", g_page, app.timers);
  return 0;
}
#else
extern "C" void *B47Mon_create(bmw::IDispatcher &disp, const char *name, const bmw::Bundle &params, const bmw::Bundle &config) {
  void *obj = malloc(0x200);
  if (!obj)
    return 0;
  memset(obj, 0, 0x200);
  new (obj) bmw::PluginApp(disp, bmw::BasicString<char>(name ? name : "B47Mon"), 1, 0, bmw::RHMI_INTERFACE_VERSION_1, params, config);
  void **base = *reinterpret_cast<void ***>(obj);
  memcpy(g_vtbl, base - 2, sizeof(g_vtbl));
  g_baseInvokeDataUpdate =
      reinterpret_cast<bool (*)(bmw::PluginApp *, unsigned, const bmw::Parcel &)>(g_vtbl[2 + kSlotInvokeDataUpdate]);
  g_vtbl[2 + kSlotOnInit] = reinterpret_cast<void *>(&appOnInit);
  g_vtbl[2 + kSlotInvokeDataUpdate] = reinterpret_cast<void *>(&appInvokeDataUpdate);
  *reinterpret_cast<void ***>(obj) = g_vtbl + 2;
  logLine("create ok");
  return obj;
}
extern "C" void B47Mon_destroy(void *app) {
  if (!app)
    return;
  g_generation++;  // a timer still queued does nothing
  g_app = 0;
  void **vt = *reinterpret_cast<void ***>(app);
  reinterpret_cast<void (*)(void *)>(vt[0])(app);
  free(app);
}
struct pai {
  unsigned version;
  const char *name;
  const char *vendor;
  unsigned rhmi;
  void *create;
  void *destroy;
};
__attribute__((used, visibility("default"))) struct pai pluginAppInfo = { 1, "B47Mon", "kombitext", 1, (void *)B47Mon_create,
                                                                          (void *)B47Mon_destroy };
#endif
