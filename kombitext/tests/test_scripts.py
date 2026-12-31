#!/usr/bin/env python3
"""kombitext.sh autostart (the start_screen.sh line) and boot.sh (the watcher), on the host with bash as the head unit's ksh/sh."""
import os, subprocess, tempfile, time, unittest

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
SS_TEXT = "#!/bin/ksh\n# factory start_screen.sh\nCPM_BOOT=/x/boot.sh; [ -f $CPM_BOOT ] && /bin/ksh $CPM_BOOT   # CarPlayMenu boot hook\nwaitfor /dev/screen\necho done\n"


class Box:
    def __init__(self):
        self.t = tempfile.TemporaryDirectory()
        r = self.t.name
        self.d = os.path.join(r, "kombitext")      # /var/... and /fs/sda1/... are the same folder
        self.shm = os.path.join(r, "shm")
        self.bin = os.path.join(r, "bin")
        for p in (self.d, self.shm, self.bin):
            os.makedirs(p)
        self.ss = os.path.join(self.bin, "start_screen.sh")
        with open(self.ss, "w") as f:
            f.write(SS_TEXT)
        for n in ("kombitext.sh", "boot.sh"):
            with open(os.path.join(ROOT, n)) as a, open(os.path.join(self.d, n), "w") as b:
                b.write(a.read())
        open(os.path.join(self.d, "libkombitext.so"), "w").close()
        self.env = dict(os.environ, KT_TEST_D=self.d, KT_TEST_DD=self.d, KT_TEST_SHM=self.shm, KT_TEST_SS=self.ss,
                        KT_TEST_KSH="bash", KT_TEST_SH="bash", KT_TEST_EVERY="1", KT_TEST_TICK="1", KT_BOOT_DELAY="0")

    def run(self, *args, script=None):
        return subprocess.run(["bash", script or os.path.join(self.d, "kombitext.sh"), *args], env=self.env,
                              capture_output=True, text=True, timeout=30)

    def ss_text(self):
        with open(self.ss) as f:
            return f.read()


class Hook(unittest.TestCase):
    def setUp(self):
        self.b = Box()

    def tearDown(self):
        open(os.path.join(self.b.shm, "stop-all"), "w").close()
        try:
            os.remove(os.path.join(self.b.d, "autostart"))
        except FileNotFoundError:
            pass
        time.sleep(1.5)
        self.b.t.cleanup()

    def test_on_adds_one_line_after_shebang_and_off_restores(self):
        r = self.b.run("autostart", "on", "coolant,volt")
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        lines = self.b.ss_text().split("\n")
        self.assertEqual(lines[0], "#!/bin/ksh")
        self.assertIn("kombitext boot hook", lines[1])
        self.assertIn(os.path.join(self.b.d, "boot.sh"), lines[1])
        self.assertTrue(lines[1].split("#")[0].rstrip().endswith("&"))   # background: boot never waits
        self.assertEqual("\n".join(lines[:1] + lines[2:]), SS_TEXT)
        with open(os.path.join(self.b.d, "backup", "start_screen.sh.orig")) as f:
            self.assertEqual(f.read(), SS_TEXT)
        with open(os.path.join(self.b.d, "autostart")) as f:
            self.assertEqual(f.read().strip(), "coolant,volt")
        # twice: still one line
        self.b.run("autostart", "on")
        self.assertEqual(self.b.ss_text().count("kombitext boot hook"), 1)
        self.assertIn("ВКЛЮЧЕН", self.b.run("autostart").stdout)
        r = self.b.run("autostart", "off")
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertEqual(self.b.ss_text(), SS_TEXT)
        self.assertFalse(os.path.exists(os.path.join(self.b.d, "autostart")))
        self.assertIn("изключен", self.b.run("autostart").stdout)

    def test_refuses_without_shebang(self):
        with open(self.b.ss, "w") as f:
            f.write("echo no shebang\n")
        r = self.b.run("autostart", "on")
        self.assertNotEqual(r.returncode, 0)
        self.assertEqual(self.b.ss_text(), "echo no shebang\n")
        self.assertFalse(os.path.exists(os.path.join(self.b.d, "autostart")))

    def test_hook_line_runs_boot_in_background(self):
        self.b.run("autostart", "on")
        line = self.b.ss_text().split("\n")[1]
        # the line with a boot.sh that would block: the script must go on at once
        with open(os.path.join(self.b.d, "boot.sh"), "w") as f:
            f.write("sleep 5\n")
        t = time.time()
        subprocess.run(["bash", "-c", line.replace("/bin/ksh", "bash")], timeout=10)
        self.assertLess(time.time() - t, 2)

    def test_uninstall_removes_line(self):
        self.b.run("autostart", "on")
        r = self.b.run("uninstall")
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertEqual(self.b.ss_text(), SS_TEXT)
        self.assertFalse(os.path.exists(self.b.d))


class MenuInstall(unittest.TestCase):
    def test_menu_on_vehicle_off(self):
        b = Box()
        try:
            plug = os.path.join(b.t.name, "Plugins")
            b.env["KT_TEST_PLUG"] = plug
            for n, text in (("libKombiMenu.so", "so"), ("KombiMenu.manifest", "m"), ("KombiMenu_ALL_Texts.zip", "z"),
                            ("KombiMenu.xml", 'applicationType="Navigation"'), ("KombiMenu-vehicle.xml", 'applicationType="VehicleInformation"')):
                with open(os.path.join(b.d, n), "w") as f:
                    f.write(text)
            xml = os.path.join(plug, "KombiMenu", "KombiMenu.xml")
            self.assertEqual(b.run("menu", "on").returncode, 0)
            self.assertIn("VehicleInformation", open(xml).read())
            self.assertIn("kombitext boot hook", b.ss_text())               # the watcher runs the menu's commands
            self.assertTrue(os.path.exists(os.path.join(b.d, "menu")))
            self.assertEqual(b.run("autostart", "off").returncode, 0)        # the line stays for the menu
            self.assertIn("kombitext boot hook", b.ss_text())
            self.assertEqual(b.run("menu", "nav").returncode, 0)
            self.assertIn("Navigation", open(xml).read())
            self.assertEqual(sorted(os.listdir(os.path.join(plug, "KombiMenu"))),
                             ["KombiMenu.manifest", "KombiMenu.xml", "KombiMenu_ALL_Texts.zip", "libKombiMenu.so"])
            self.assertEqual(b.run("menu", "off").returncode, 0)
            self.assertFalse(os.path.exists(os.path.join(plug, "KombiMenu")))
            self.assertNotIn("kombitext boot hook", b.ss_text())            # no autostart, no menu: line gone
            time.sleep(1.5)                                                  # the watcher leaves
            os.remove(os.path.join(b.d, "libKombiMenu.so"))
            self.assertNotEqual(b.run("menu", "on").returncode, 0)          # a file missing: nothing installed
            self.assertFalse(os.path.exists(os.path.join(plug, "KombiMenu")))
        finally:
            b.t.cleanup()


class Running(unittest.TestCase):
    def test_dead_engine_is_not_running(self):
        b = Box()
        try:
            open(os.path.join(b.shm, "kombitext.engine"), "w").close()
            with open(os.path.join(b.shm, "kombitext.pid"), "w") as f:
                f.write("999999\n")                                    # no such process
            self.assertNotEqual(b.run("running").returncode, 0)
            self.assertFalse(os.path.exists(os.path.join(b.shm, "kombitext.engine")))
            open(os.path.join(b.shm, "kombitext.engine"), "w").close()
            with open(os.path.join(b.shm, "kombitext.pid"), "w") as f:
                f.write("%d\n" % os.getpid())                          # alive, nothing logged
            self.assertEqual(b.run("running").returncode, 0)
        finally:
            b.t.cleanup()


class Watcher(unittest.TestCase):
    """boot.sh with a stand-in kombitext.sh that logs its commands; 'running' is true while the run flag exists."""

    def setUp(self):
        self.b = Box()
        with open(os.path.join(self.b.d, "kombitext.sh"), "w") as f:
            f.write('echo "$*" >> "$KT_TEST_SHM/calls"\n'
                    'case "$1" in\n'
                    '  running) [ -f "$KT_TEST_SHM/run" ] ;;\n'
                    '  engine) if [ -f "$KT_TEST_SHM/gw-ok" ]; then echo 1 > "$KT_TEST_SHM/run"; echo "шлюз ok"; '
                    'else echo "kombitext: няма връзка с диагностичния шлюз"; fi ;;\n'
                    'esac\n')

    def tearDown(self):
        for n in ("autostart", "menu", "mon"):
            try:
                os.remove(os.path.join(self.b.d, n))
            except FileNotFoundError:
                pass
        time.sleep(1.5)
        self.b.t.cleanup()

    def all_calls(self):
        try:
            with open(os.path.join(self.b.shm, "calls")) as f:
                return [l for l in f.read().split("\n") if l and l != "running"]
        except FileNotFoundError:
            return []

    def calls(self):
        try:
            with open(os.path.join(self.b.shm, "calls")) as f:
                return [l for l in f.read().split("\n") if l.startswith("engine")]
        except FileNotFoundError:
            return []

    def test_nothing_without_flag(self):
        r = subprocess.run(["bash", os.path.join(self.b.d, "boot.sh")], env=self.b.env, timeout=10)
        self.assertEqual(r.returncode, 0)
        self.assertEqual(self.calls(), [])

    def test_retries_until_gateway_then_restarts_after_stop(self):
        with open(os.path.join(self.b.d, "autostart"), "w") as f:
            f.write("coolant,intake\n")
        p = subprocess.Popen(["bash", os.path.join(self.b.d, "boot.sh")], env=self.b.env)
        time.sleep(2.5)
        self.assertGreaterEqual(len(self.calls()), 2)          # no gateway: tried again
        self.assertEqual(self.calls()[0], "engine coolant,intake")
        open(os.path.join(self.b.shm, "gw-ok"), "w").close()
        time.sleep(2)
        n = len(self.calls())
        time.sleep(2)
        self.assertEqual(len(self.calls()), n)                  # running: left alone
        # a second watcher leaves at once
        r = subprocess.run(["bash", os.path.join(self.b.d, "boot.sh")], env=self.b.env, timeout=5)
        self.assertEqual(r.returncode, 0)
        # stopped by the user (pause): not restarted
        open(os.path.join(self.b.shm, "kombitext.paused"), "w").close()
        os.remove(os.path.join(self.b.shm, "run"))
        time.sleep(2.5)
        self.assertEqual(len(self.calls()), n)
        # the engine died on its own (e.g. sleep): restarted
        os.remove(os.path.join(self.b.shm, "kombitext.paused"))
        time.sleep(2.5)
        self.assertGreater(len(self.calls()), n)
        with open(os.path.join(self.b.shm, "kombitext.boot.log")) as f:
            log = f.read()
        self.assertIn("не тръгна (опит 1): kombitext: няма връзка", log)
        self.assertIn("пуснат", log)
        os.remove(os.path.join(self.b.d, "autostart"))
        p.wait(timeout=5)
        self.assertFalse(os.path.exists(os.path.join(self.b.shm, "kombitext.boot.pid")))

    def test_menu_commands(self):
        open(os.path.join(self.b.d, "menu"), "w").close()                # menu only, no autostart
        p = subprocess.Popen(["bash", os.path.join(self.b.d, "boot.sh")], env=self.b.env)
        time.sleep(1.5)
        self.assertEqual(self.all_calls(), [])                           # nothing started on its own
        with open(os.path.join(self.b.d, "kombitext.cmd"), "a") as f:
            f.write("engine coolant,volt\nstop\nfoo bar\nengine x;reboot\nautostart on coolant\n")
        time.sleep(2.5)
        self.assertEqual(self.all_calls(), ["engine coolant,volt", "stop", "autostart on coolant"])
        self.assertFalse(os.path.exists(os.path.join(self.b.d, "kombitext.cmd")))
        os.remove(os.path.join(self.b.d, "menu"))
        p.wait(timeout=5)
        with open(os.path.join(self.b.shm, "kombitext.boot.log")) as f:
            log = f.read()
        self.assertIn("менюто: engine coolant,volt", log)
        self.assertIn("непозната команда: foo", log)
        self.assertIn("странна команда", log)

    def test_monitor_started_while_page_shown(self):
        open(os.path.join(self.b.d, "mon"), "w").close()                 # B47 Монитор only
        p = subprocess.Popen(["bash", os.path.join(self.b.d, "boot.sh")], env=self.b.env)
        time.sleep(1.5)
        self.assertEqual(self.all_calls(), [])                           # no page on screen: nothing
        with open(os.path.join(self.b.shm, "b47mon.want"), "w") as f:
            f.write("1 1\n")
        time.sleep(1.5)
        self.assertIn("monitor", self.all_calls())
        n = self.all_calls().count("monitor")
        with open(os.path.join(self.b.shm, "b47mon.pid"), "w") as f:      # it runs: left alone
            f.write("%d\n" % os.getpid())
        time.sleep(2)
        self.assertEqual(self.all_calls().count("monitor"), n)
        os.remove(os.path.join(self.b.shm, "b47mon.pid"))
        open(os.path.join(self.b.shm, "run"), "w").close()              # the engine reads for the page
        time.sleep(1)
        n = self.all_calls().count("monitor")
        time.sleep(2)
        self.assertEqual(self.all_calls().count("monitor"), n)
        os.remove(os.path.join(self.b.d, "mon"))
        p.wait(timeout=5)


class MonInstall(unittest.TestCase):
    def test_mon_on_off(self):
        b = Box()
        try:
            plug = os.path.join(b.t.name, "Plugins")
            b.env["KT_TEST_PLUG"] = plug
            for n in ("libB47Mon.so", "B47Mon.manifest", "B47Mon.xml", "B47Mon_ALL_Images.zip", "KombiMenu_ALL_Texts.zip"):
                with open(os.path.join(b.d, n), "w") as f:
                    f.write(n)
            r = b.run("mon", "on")
            self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
            self.assertEqual(sorted(os.listdir(os.path.join(plug, "B47Mon"))), ["B47Mon.manifest", "B47Mon.xml", "B47Mon_ALL_Images.zip", "B47Mon_ALL_Texts.zip", "libB47Mon.so"])
            self.assertIn("kombitext boot hook", b.ss_text())
            self.assertEqual(b.run("autostart", "off").returncode, 0)        # the line stays for the monitor
            self.assertIn("kombitext boot hook", b.ss_text())
            self.assertIn("B47 Монитор е инсталиран", b.run("mon").stdout)
            self.assertEqual(b.run("mon", "off").returncode, 0)
            self.assertFalse(os.path.exists(os.path.join(plug, "B47Mon")))
            self.assertNotIn("kombitext boot hook", b.ss_text())
            time.sleep(1.5)
        finally:
            b.t.cleanup()


if __name__ == "__main__":
    unittest.main(verbosity=2)
