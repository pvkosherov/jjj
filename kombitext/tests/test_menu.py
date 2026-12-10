#!/usr/bin/env python3
"""The KombiMenu menu plugin (src/menu.cpp) on the host: a stand-in PluginApp records handlers and models; kombitext.sh calls
are written to a file instead of run. Also checks that plugin/make_menu.py's XML and the handlers agree."""
import os, re, subprocess, sys, tempfile, unittest

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
BUILD = tempfile.mkdtemp()
EXE = os.path.join(BUILD, 'menu_host')
subprocess.run(['c++', '-DKT_MENU_HOST', '-Wall', '-Werror', '-o', EXE, os.path.join(ROOT, 'src', 'menu.cpp')], check=True)


class Menu(unittest.TestCase):
    def setUp(self):
        self.t = tempfile.TemporaryDirectory()
        self.d = os.path.join(self.t.name, 'd')
        self.shm = os.path.join(self.t.name, 'shm')
        os.makedirs(self.d)
        os.makedirs(self.shm)
        open(os.path.join(self.d, 'kombitext.sh'), 'w').close()
        self.calls = os.path.join(self.t.name, 'calls')
        self.env = dict(os.environ, KT_MENU_D=self.d, KT_MENU_SHM=self.shm, KT_MENU_CALLS=self.calls)

    def tearDown(self):
        self.t.cleanup()

    def run_menu(self, *actions):
        out = subprocess.run([EXE] + [str(a) for a in actions], env=self.env, capture_output=True, text=True, check=True).stdout
        return dict(kv.split('=') for kv in out.split())

    def called(self):
        try:
            with open(self.calls) as f:
                return f.read().split('\n')[:-1]
        except FileNotFoundError:
            return []

    def read(self, name):
        with open(os.path.join(self.d, name)) as f:
            return f.read().strip()

    def test_defaults(self):
        m = self.run_menu()
        self.assertEqual(m, {'show': '0', 'auto': '0', 'coolant': '1', 'intake': '1', 'volt': '1', 'boost': '0', 'oil': '0'})
        self.assertEqual(self.called(), [])

    def test_show_on_off(self):
        self.assertEqual(self.run_menu(5)['show'], '1')
        self.assertEqual(self.called(), ['engine coolant,intake,volt'])
        open(os.path.join(self.shm, 'kombitext.engine'), 'w').close()     # what engine leaves while it runs
        self.assertEqual(self.run_menu(5)['show'], '0')
        self.assertEqual(self.called()[-1], 'stop')

    def test_autostart_state_and_toggle(self):
        with open(os.path.join(self.d, 'autostart'), 'w') as f:
            f.write('coolant,volt\n')
        m = self.run_menu()
        self.assertEqual((m['auto'], m['show'], m['intake'], m['volt']), ('1', '1', '0', '1'))   # will show: autostart, not paused
        open(os.path.join(self.shm, 'kombitext.paused'), 'w').close()
        self.assertEqual(self.run_menu()['show'], '0')
        self.assertEqual(self.run_menu(6)['auto'], '0')
        self.assertFalse(os.path.exists(os.path.join(self.d, 'autostart')))
        self.assertEqual(self.run_menu(6)['auto'], '1')
        self.assertEqual(self.called()[-1], 'autostart on coolant,volt')

    def test_items(self):
        m = self.run_menu(30, 8)            # + boost, - intake
        self.assertEqual((m['boost'], m['intake']), ('1', '0'))
        self.assertEqual(self.read('items'), 'coolant,volt,boost')
        self.assertEqual(self.called(), [])                                    # not showing: nothing restarted
        with open(os.path.join(self.d, 'autostart'), 'w') as f:
            f.write('coolant,volt,boost\n')
        self.run_menu(31)                    # + oil while autostart (shows): restarted, autostart follows
        self.assertEqual(self.read('items'), 'coolant,volt,boost,oil')
        self.assertEqual(self.read('autostart'), 'coolant,volt,boost,oil')
        self.assertEqual(self.called(), ['restart coolant,volt,boost,oil'])

    def test_last_item_stays(self):
        with open(os.path.join(self.d, 'items'), 'w') as f:
            f.write('volt\n')
        m = self.run_menu(9)
        self.assertEqual(m['volt'], '1')
        self.assertEqual(self.read('items'), 'volt')


class Xml(unittest.TestCase):
    def test_xml_matches_handlers(self):
        out = tempfile.mkdtemp()
        subprocess.run([sys.executable, os.path.join(ROOT, 'plugin', 'make_menu.py'), out], check=True)
        src = open(os.path.join(ROOT, 'src', 'menu.cpp'), encoding='utf-8').read()
        handlers = {5, 6} | {int(a) for a in re.findall(r'\{ "\w+", (\d+), \d+, false \}', src)}
        models = {12, 14} | {int(m) for m in re.findall(r'\{ "\w+", \d+, (\d+), false \}', src)}
        for name in ('KombiMenu.xml', 'KombiMenu-vehicle.xml'):
            x = open(os.path.join(out, name), encoding='utf-8').read()
            self.assertEqual({int(a) for a in re.findall(r'<checkbox action="(\d+)"', x)}, handlers)
            self.assertEqual({int(a) for a in re.findall(r'<raBoolModel id="(\d+)"', x)}, models)
        self.assertIn('applicationType="Navigation"', open(os.path.join(out, 'KombiMenu.xml'), encoding='utf-8').read())


if __name__ == '__main__':
    unittest.main(verbosity=2)
