// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Required Notice: Copyright (c) 2026 nanaisu - NBT-AAD (https://github.com/Sq00ky/Supra-iDrive6-Android-Auto)
// Required Notice: CarPlay Advanced by st1ng (https://github.com/st1ng/nbtevo-carplay-advanced)
//
// libKombiText.so — менюто "Километраж" в iDrive (HMI плъгин), за да се пуска и спира kombitext без лаптоп.
// Плъгинът само пише файлове и пуска kombitext.sh (spawn P_NOWAITO, HMI-то не чака нищо); работата върши kombitext.sh.
//
// Връзката с HMI-то (bmw::PluginApp, копие на vtable-а със сменен onInit, pluginAppInfo) е по CarPlay Advanced src/cpm.cpp
// (ABI-то е картографирано от NBT-AAD). Описанието на менюто е в plugin/KombiText.xml, текстовете в plugin/texts.py.
//
// Меню (действие / модел; плъгин/KombiText.xml):
//   Километраж
//     5 / 12   Показвай в километража     вкл.: kombitext.sh engine <показатели>; изкл.: kombitext.sh stop
//     6 / 14   Автоматично при запалване   вкл.: kombitext.sh autostart on <показатели>; изкл.: изтрива autostart
//     Показатели (по една отметка): 7 / 16 Антифриз, 8 / 18 Въздух, 9 / 40 Акумулатор, 30 / 42 Турбо, 31 / 44 Масло
//              записват се в items (и в autostart, ако е включен); ако данните се показват, kombitext.sh restart
// Лог: /dev/shmem/kombitext.menu.log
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
int spawnl(int, const char *, const char *, ...);
char *getenv(const char *);
}
#define O_RDONLY 0
#define O_WRONLY 1
#define O_CREAT 0x100
#define O_APPEND 8
#define O_TRUNC 0x200
inline void *operator new(__SIZE_TYPE__, void *p) {
  return p;
}
// clang вика тези помощници за подравнени memset/memcpy; libc.so.3 на QNX ги няма (HMI-то отказва плъгина): локални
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

// ---- the HMI framework (as in CarPlay Advanced src/cpm.cpp) ----------------------------------------------------------------------
#ifdef KT_MENU_HOST
namespace bmw {
class Parcel;
typedef struct {
  void *object;
  bool (*stub)(void *, const Parcel &);
} ActionDelegate;
class PluginApp {  // host stand-in: records what the plugin does
public:
  bool (*handlers[256])(void *, const Parcel &);
  int models[256];
  void addHandler(unsigned id, const ActionDelegate &d) {
    handlers[id & 255] = d.stub;
  }
  void updateModel(unsigned id, bool v) {
    models[id & 255] = v ? 1 : 0;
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
class Parcel;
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
  void updateModel(unsigned modelId, bool value);
  bool onInit();
  unsigned char m_storage[0x200];
};
}  // namespace bmw
#endif

namespace {

// пътищата (KT_MENU_*: само за тестовете на компютъра)
const char *dirPath() {
#ifdef KT_MENU_HOST
  if (getenv("KT_MENU_D"))
    return getenv("KT_MENU_D");
#endif
  return "/var/opt/hmi/data/rw/kombitext";
}
const char *shmPath() {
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
// out = a + b (+ c), до cap-1 знака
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
void path(char *out, unsigned cap, const char *name) {
  join(out, cap, dirPath(), "/", name);
}
void shm(char *out, unsigned cap, const char *name) {
  join(out, cap, shmPath(), "/", name);
}
bool exists(const char *p) {
  int fd = open(p, O_RDONLY);
  if (fd < 0)
    return false;
  close(fd);
  return true;
}
bool writeText(const char *p, const char *text) {
  int fd = open(p, O_WRONLY | O_CREAT | O_TRUNC, 0644);
  if (fd < 0)
    return false;
  bool ok = write(fd, text, len(text)) == (long)len(text) && write(fd, "\n", 1) == 1;
  close(fd);
  return ok;
}
// първият ред на файла; false ако го няма
bool readLine(const char *p, char *out, unsigned cap) {
  out[0] = 0;
  int fd = open(p, O_RDONLY);
  if (fd < 0)
    return false;
  long n = read(fd, out, cap - 1);
  close(fd);
  if (n < 0)
    n = 0;
  out[n] = 0;
  for (long i = 0; i < n; i++)
    if (out[i] == '\n' || out[i] == '\r') {
      out[i] = 0;
      break;
    }
  return true;
}
void logLine(const char *a, const char *b = "") {
  char p[96], line[256];
  shm(p, sizeof p, "kombitext.menu.log");
  join(line, sizeof line, "KombiText: ", a, b);
  int fd = open(p, O_WRONLY | O_CREAT | O_APPEND, 0644);
  if (fd < 0)
    return;
  unsigned n = len(line);
  line[n] = '\n';
  write(fd, line, n + 1);
  close(fd);
}

// kombitext.sh <команда> [аргумент], без чакане (P_NOWAITO: и без зомби)
void runScript(const char *cmd, const char *arg = 0, const char *arg2 = 0) {
  char sh[128];
  path(sh, sizeof sh, "kombitext.sh");
  if (!exists(sh)) {
    logLine("няма ", sh);
    return;
  }
#ifdef KT_MENU_HOST
  if (const char *rec = getenv("KT_MENU_CALLS")) {  // тестовете: записва командата вместо да я пуска
    char line[256];
    join(line, sizeof line, cmd, arg ? " " : "", arg ? arg : "");
    if (arg2) {
      char l2[256];
      join(l2, sizeof l2, line, " ", arg2);
      join(line, sizeof line, l2, "");
    }
    int fd = open(rec, O_WRONLY | O_CREAT | O_APPEND, 0644);
    if (fd >= 0) {
      write(fd, line, len(line));
      write(fd, "\n", 1);
      close(fd);
    }
    return;
  }
#else
  if (spawnl(3 /* P_NOWAITO */, "/bin/sh", "sh", sh, cmd, arg, arg2, (char *)0) == -1)
    logLine("не можах да пусна kombitext.sh ", cmd);
  else
    logLine("kombitext.sh ", cmd);
#endif
}

// ---- the menu ------------------------------------------------------------------------------------------------------------------
const unsigned kActShow = 5, kModShow = 12, kActAuto = 6, kModAuto = 14;
struct Item {
  const char *key;
  unsigned action, model;
  bool on;
};
Item g_items[5] = { { "coolant", 7, 16, false },
                    { "intake", 8, 18, false },
                    { "volt", 9, 40, false },
                    { "boost", 30, 42, false },
                    { "oil", 31, 44, false } };
bool g_show, g_auto;
bmw::PluginApp *g_app;

// списъкът "coolant,intake,volt" от отметките
void itemList(char *out, unsigned cap) {
  out[0] = 0;
  for (int i = 0; i < 5; i++)
    if (g_items[i].on) {
      char t[96];
      join(t, sizeof t, out, out[0] ? "," : "", g_items[i].key);
      join(out, cap, t, "");
    }
}
// отметките от списъка (думите, разделени със запетая)
void parseItems(const char *s) {
  for (int i = 0; i < 5; i++)
    g_items[i].on = false;
  while (*s) {
    char w[16];
    unsigned k = 0;
    while (*s && *s != ',' && k + 1 < sizeof w)
      w[k++] = *s++;
    w[k] = 0;
    while (*s && *s != ',')
      s++;
    if (*s == ',')
      s++;
    for (int i = 0; i < 5; i++)
      if (same(w, g_items[i].key))
        g_items[i].on = true;
  }
}

void loadState() {
  char p[128], line[96];
  path(p, sizeof p, "items");
  if (!readLine(p, line, sizeof line) || !line[0]) {
    path(p, sizeof p, "autostart");
    if (!readLine(p, line, sizeof line) || !line[0])
      join(line, sizeof line, "coolant,intake,volt", "");
  }
  parseItems(line);
  bool any = false;
  for (int i = 0; i < 5; i++)
    any = any || g_items[i].on;
  if (!any)
    parseItems("coolant,intake,volt");
  path(p, sizeof p, "autostart");
  g_auto = exists(p);
  char run[96], pause[96];
  shm(run, sizeof run, "kombitext.engine");
  shm(pause, sizeof pause, "kombitext.paused");
  // показва се, или ще се покаже (автоматичният старт върви след HMI-то), освен ако е спряно
  g_show = exists(run) || (g_auto && !exists(pause));
}

void showModels() {
  if (!g_app)
    return;
  g_app->updateModel(kModShow, g_show);
  g_app->updateModel(kModAuto, g_auto);
  for (int i = 0; i < 5; i++)
    g_app->updateModel(g_items[i].model, g_items[i].on);
}

bool onShow(void *, const bmw::Parcel &) {
  g_show = !g_show;
  char items[96];
  itemList(items, sizeof items);
  if (g_show)
    runScript("engine", items);
  else
    runScript("stop");
  logLine(g_show ? "Показвай -> ДА " : "Показвай -> НЕ", g_show ? items : "");
  showModels();
  return true;
}

bool onAuto(void *, const bmw::Parcel &) {
  g_auto = !g_auto;
  char p[128], items[96];
  itemList(items, sizeof items);
  path(p, sizeof p, "items");
  writeText(p, items);  // показателите остават и без autostart
  path(p, sizeof p, "autostart");
  if (g_auto)
    runScript("autostart", "on", items);  // редът в start_screen.sh (ако го няма) и пазачът
  else
    unlink(p);  // пазачът спира сам; редът остава, без файла не прави нищо
  logLine(g_auto ? "Автоматично -> ДА " : "Автоматично -> НЕ", g_auto ? items : "");
  showModels();
  return true;
}

bool toggleItem(int i) {
  g_items[i].on = !g_items[i].on;
  char items[96], p[128];
  itemList(items, sizeof items);
  if (!items[0]) {  // поне един показател
    g_items[i].on = true;
    logLine("последният показател остава: ", g_items[i].key);
    showModels();
    return true;
  }
  path(p, sizeof p, "items");
  writeText(p, items);
  path(p, sizeof p, "autostart");
  if (exists(p))
    writeText(p, items);
  if (g_show)
    runScript("restart", items);
  logLine("показатели: ", items);
  showModels();
  return true;
}
bool onItem0(void *, const bmw::Parcel &) {
  return toggleItem(0);
}
bool onItem1(void *, const bmw::Parcel &) {
  return toggleItem(1);
}
bool onItem2(void *, const bmw::Parcel &) {
  return toggleItem(2);
}
bool onItem3(void *, const bmw::Parcel &) {
  return toggleItem(3);
}
bool onItem4(void *, const bmw::Parcel &) {
  return toggleItem(4);
}

bool appOnInit(bmw::PluginApp *self) {
  typedef bool (*Stub)(void *, const bmw::Parcel &);
  static const Stub items[5] = { onItem0, onItem1, onItem2, onItem3, onItem4 };
  bmw::ActionDelegate d;
  d.object = self;
  d.stub = onShow;
  self->addHandler(kActShow, d);
  d.stub = onAuto;
  self->addHandler(kActAuto, d);
  for (int i = 0; i < 5; i++) {
    d.stub = items[i];
    self->addHandler(g_items[i].action, d);
  }
  bool ok = self->onInit();  // невиртуално извикване = базовото
  g_app = self;
  loadState();
  showModels();
  logLine("onInit: менюто е готово");
  return ok;
}

#ifndef KT_MENU_HOST
// собствен vtable: копие на този на bmw::PluginApp със сменен onInit (CarPlay Advanced src/cpm.cpp)
enum {
  kSlotOnInit = 22,
  kVtblSlots = 41
};
void *g_vtbl[2 + kVtblSlots];
#endif

}  // namespace

#ifdef KT_MENU_HOST
// тестовете: init, после действия по номер; отпечатва моделите
int main(int argc, char **argv) {
  static bmw::PluginApp app;
  memset(&app, 0, sizeof app);
  appOnInit(&app);
  for (int i = 1; i < argc; i++) {
    unsigned a = (unsigned)atoi(argv[i]);
    if (a < 256 && app.handlers[a])
      app.handlers[a](&app, *(const bmw::Parcel *)0);
  }
  printf("show=%d auto=%d coolant=%d intake=%d volt=%d boost=%d oil=%d\n", app.models[kModShow], app.models[kModAuto], app.models[16],
         app.models[18], app.models[40], app.models[42], app.models[44]);
  return 0;
}
#else
extern "C" void *KombiText_create(bmw::IDispatcher &disp, const char *name, const bmw::Bundle &params, const bmw::Bundle &config) {
  void *obj = malloc(0x200);
  if (!obj)
    return 0;
  memset(obj, 0, 0x200);
  new (obj) bmw::PluginApp(disp, bmw::BasicString<char>(name ? name : "KombiText"), 1, 0, bmw::RHMI_INTERFACE_VERSION_1, params, config);
  void **base = *reinterpret_cast<void ***>(obj);
  memcpy(g_vtbl, base - 2, sizeof(g_vtbl));
  g_vtbl[2 + kSlotOnInit] = reinterpret_cast<void *>(&appOnInit);
  *reinterpret_cast<void ***>(obj) = g_vtbl + 2;
  logLine("create ok");
  return obj;
}
extern "C" void KombiText_destroy(void *app) {
  if (!app)
    return;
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
__attribute__((used, visibility("default"))) struct pai pluginAppInfo = { 1, "KombiText", "kombitext", 1, (void *)KombiText_create,
                                                                          (void *)KombiText_destroy };
#endif
