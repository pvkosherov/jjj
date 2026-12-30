#!/usr/bin/env python3
"""The "B47 Монитор" plugin (src/b47mon.cpp) on the host: a stand-in PluginApp records handlers, models and the timer. Also
checks that plugin/make_b47mon.py's XML, the plugin and the collector (src/monitor.h) use the same ids."""
import os, re, subprocess, sys, tempfile, unittest
import xml.etree.ElementTree as ET
import zipfile

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
BUILD = tempfile.mkdtemp()
EXE = os.path.join(BUILD, 'b47mon_host')
subprocess.run(['c++', '-DKT_MENU_HOST', '-Wall', '-Werror', '-o', EXE, os.path.join(ROOT, 'src', 'b47mon.cpp')], check=True)
subprocess.run([sys.executable, os.path.join(ROOT, 'plugin', 'make_b47mon.py'), BUILD], check=True)
subprocess.run([sys.executable, os.path.join(ROOT, 'plugin', 'make_menu.py'), BUILD], check=True)


def text(path):
    with open(path, encoding='utf-8') as f:
        return f.read()


class Plugin(unittest.TestCase):
    def setUp(self):
        self.t = tempfile.TemporaryDirectory()
        self.shm = self.t.name
        self.env = dict(os.environ, KT_MENU_SHM=self.shm)

    def tearDown(self):
        self.t.cleanup()

    def run_app(self, *steps):
        out = subprocess.run([EXE] + list(steps), env=self.env, capture_output=True, check=True).stdout.decode('latin-1')
        return dict(l.split('=', 1) for l in out.strip().split('\n'))

    def want(self):
        p = os.path.join(self.shm, 'b47mon.want')
        if not os.path.exists(p):
            return None
        with open(p) as f:
            return f.read().split()

    def fixture(self, text):
        with open(os.path.join(self.shm, 'fixture.txt'), 'w', encoding='latin-1') as f:
            f.write(text)

    def test_init_blank_and_timer(self):
        m = self.run_app()
        self.assertNotIn('70', m)                            # the captions come from the text file
        self.assertTrue(all(ord(c) < 256 for v in m.values() for c in v))   # the HMI reads Latin-1
        self.assertEqual(m['50'], '-')
        self.assertEqual(m['68'], '-')
        self.assertEqual(m['49'], '...')
        self.assertEqual(m['page'], '0 timers=1')
        self.assertIsNone(self.want())                       # nothing on screen: nobody asked

    def test_page_shown_reads_and_hidden_stops(self):
        self.fixture('50=44 \xb0C\n52=780 rpm\n60=20,5 g\n49=Live \xb7 MOST\n')
        m = self.run_app('v101=1', 'F', 't', 't')
        self.assertEqual(m['50'], '44 \xb0C')
        self.assertEqual(m['52'], '780 rpm')
        self.assertEqual(m['60'], '-')                       # the other page's models are left alone
        self.assertEqual(m['49'], 'Live \xb7 MOST')
        self.assertEqual(m['page'], '1 timers=3')            # each tick posts the next one
        w = self.want()
        self.assertEqual(w[1], '1')
        self.assertGreaterEqual(int(w[0]), 3)                # the counter moves every tick
        self.run_app('v102=1', 'v102=0', 't')
        self.assertIsNone(self.want())                       # hidden: the request is gone

    def test_dpf_by_menu_pick(self):
        self.fixture('60=20,5 g\n62=OFF\n50=99 \xb0C\n')
        m = self.run_app('a32', 'F', 't')
        self.assertEqual(m['60'], '20,5 g')
        self.assertEqual(m['62'], 'OFF')
        self.assertEqual(m['50'], '-')
        self.assertEqual(self.want()[1], '2')

    def test_shown_page_clears_old_numbers(self):
        with open(os.path.join(self.shm, 'b47mon.txt'), 'w') as f:
            f.write('50=1 C\n')
        m = self.run_app('v101=1', 't')
        self.assertEqual(m['50'], '-')                       # deleted on open, the collector writes new ones


class Layout(unittest.TestCase):
    def setUp(self):
        self.app = ET.parse(os.path.join(BUILD, 'B47Mon.xml')).getroot().find('pluginApp')
        self.src = text(os.path.join(ROOT, 'src', 'b47mon.cpp'))
        self.mon = text(os.path.join(ROOT, 'src', 'monitor.h'))

    def test_my_vehicle_entry(self):
        self.assertEqual(self.app.get('applicationType'), 'VehicleInformation')
        import zipfile
        with zipfile.ZipFile(os.path.join(BUILD, 'KombiMenu_ALL_Texts.zip')) as z:
            self.assertIn('21=B47 Монитор\n', z.read('bg.txt').decode('utf-8'))
            self.assertIn('1=Километраж\n', z.read('bg.txt').decode('utf-8'))
            self.assertIn('de.txt', z.namelist())
        self.assertIn('B47Mon_ALL_Texts.zip', text(os.path.join(BUILD, 'B47Mon.manifest')))

    def test_ids_agree(self):
        models = {int(m.get('id')) for m in list(self.app.iter('raDataModel')) + list(self.app.iter('textIdModel'))}
        values = set(range(50, 59)) | set(range(60, 69))
        captions = {m + 20 for m in values} | {90, 91}
        self.assertEqual(models, {49} | values | captions | {10, 11, 12})
        collector = {int(m) for m in re.findall(r'\{ \d, (\d+), 0x', self.mon)}
        self.assertEqual(collector, values)
        texts = {int(m.get('id')) for m in self.app.iter('textIdModel')}
        self.assertEqual(texts, captions | {10, 11, 12})
        rich = {int(m.get('id')) for m in self.app.iter('raDataModel')}
        self.assertEqual(rich, {49} | values)
        with zipfile.ZipFile(os.path.join(BUILD, 'KombiMenu_ALL_Texts.zip')) as z:
            bg = dict(l.split('=', 1) for l in z.read('bg.txt').decode('utf-8').split('\n') if l)
        for t in self.app.iter('textIdModel'):
            self.assertIn(t.get('textId'), bg)
        self.assertEqual(bg['30'], 'Антифриз')
        self.assertEqual(bg['48'], 'Катализатор')
        for e in list(self.app.iter('hmiState')) + [self.app, self.app.find('entryButton')]:
            self.assertIn(int(e.get('textModel') or e.get('model')), texts)
        states = {int(s.get('id')) for s in self.app.iter('hmiState')}
        self.assertEqual(states, {100, 101, 102})
        for st in (101, 102):
            self.assertIn('addHandler(%du, 11u' % st, self.src)
        ra = {int(a.get('id')) for a in self.app.iter('raAction')}
        self.assertEqual(ra, {31, 32})
        for a in ra:
            self.assertIn('addHandler(%du, d)' % a, self.src)
        actions = {int(a.get('id')) for a in self.app.find('actions')}
        for b in self.app.iter('button'):
            self.assertIn(int(b.get('action')), actions)
        for lbl in self.app.iter('label'):
            if lbl.get('model'):
                self.assertIn(int(lbl.get('model')), models)

    def test_labels_on_screen(self):
        for lbl in self.app.iter('label'):
            p = {int(x.get('id')): int(x.get('value')) for x in lbl.iter('property')}
            self.assertLessEqual(p[20] + p[9], 1280)
            self.assertLessEqual(p[21] + p[10], 480)


if __name__ == '__main__':
    unittest.main(verbosity=2)
