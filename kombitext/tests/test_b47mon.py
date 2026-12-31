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
        self.assertNotIn('96', m)                            # only the declared models
        self.assertTrue(all(ord(c) < 256 for v in m.values() for c in v))   # the HMI reads Latin-1
        self.assertEqual(m['50'], '-')
        self.assertEqual(m['67'], '-')
        self.assertNotIn('68', m)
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


    def test_other_pages(self):
        for page, first, n in ((3, 70, 9), (5, 90, 4), (6, 100, 3), (7, 110, 2), (8, 120, 5), (9, 130, 7), (10, 140, 4)):
            m = self.run_app('a%d' % (30 + page))
            self.assertEqual(m['page'], '%d timers=1' % page)
            self.assertEqual(m['49'], '... (%d)' % page)
            self.assertEqual([m[str(first + i)] for i in range(n)], ['-'] * n)
            self.assertNotIn(str(first + n), m)
            self.assertEqual(self.want()[1], str(page))

    def test_pictures(self):
        self.fixture('120=20,5 g\n400=10\n401=3\n405=9\n')
        m = self.run_app('a38', 'F', 't')
        self.assertEqual(m['120'], '20,5 g')
        self.assertEqual(m['400'], 'image 61010')            # the DPF's frame 10
        self.assertEqual(m['401'], 'image 61100')            # another page's picture: stays at frame 0
        self.assertEqual(self.want()[1], '8')
        self.fixture('140=44 %\n405=9\n404=20\n')
        m = self.run_app('a40', 'F', 't')
        self.assertEqual((m['140'], m['405'], m['401']), ('44 %', 'image 61209', 'image 61100'))
        self.assertEqual(self.want()[1], '10')               # two digits
        m = self.run_app('a39')
        self.assertEqual([m[str(400 + j)] for j in range(1, 5)], ['image 61100'] * 4)   # blank: frame 0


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
        cells = {1: 9, 2: 8, 3: 9, 4: 9, 5: 4, 6: 3, 7: 2, 8: 5, 9: 7, 10: 4}   # kCells in b47mon.cpp
        self.assertIn('kCells[kPages + 1] = { 0, 9, 8, 9, 9, 4, 3, 2, 5, 7, 4 }', self.src)
        values = {40 + 10 * p + i for p, n in cells.items() for i in range(n)}
        captions = {m + 100 for m in values}
        titles = {10} | {10 + p for p in cells} | {300 + p for p in cells}
        rich = {int(m.get('id')) for m in self.app.iter('raDataModel')}
        texts = {int(m.get('id')) for m in self.app.iter('textIdModel')}
        self.assertEqual(rich, {49} | values)
        self.assertEqual(texts, captions | titles)
        collector = {int(m) for m in re.findall(r'\{ \d+, (\d+), 0x', self.mon)}
        self.assertEqual(collector, values)
        # the pictures: models 400.. in the XML, the plugin and the collector; every frame in the images zip
        images = {int(m.get('id')): int(m.get('imageId')) for m in self.app.iter('imageIdModel')}
        self.assertEqual(images, {400: 61000, 401: 61100, 402: 61100, 403: 61100, 404: 61100, 405: 61200, 406: 61300, 407: 61400, 408: 61300, 409: 61300, 410: 61300})
        self.assertIn('kImageBase[kImages] = { 61000, 61100, 61100, 61100, 61100, 61200 }', self.src)
        self.assertIn('kImagePage[kImages] = { 8, 9, 9, 9, 9, 10 }', self.src)
        self.assertEqual(sorted(int(m) for m in re.findall(r'k\w+, (40\d), -?\d+, \d+ \}', self.mon)), [400, 401, 402, 403, 404, 405])
        with zipfile.ZipFile(os.path.join(BUILD, 'B47Mon_ALL_Images.zip')) as z:
            names = set(z.namelist())
        need = {'61300.png', '61400.png'} | {'%d.png' % (b + f) for b in (61000, 61100, 61200) for f in range(21)}
        self.assertEqual(names, need)
        self.assertIn('<ImageDBFile>{pluginDir}/B47Mon_ALL_Images.zip</ImageDBFile>', text(os.path.join(BUILD, 'B47Mon.manifest')))
        for img in self.app.iter('image'):
            self.assertIn(int(img.get('model')), images)
        with zipfile.ZipFile(os.path.join(BUILD, 'KombiMenu_ALL_Texts.zip')) as z:
            bg = dict(l.split('=', 1) for l in z.read('bg.txt').decode('utf-8').split('\n') if l)
        for t in self.app.iter('textIdModel'):
            self.assertIn(t.get('textId'), bg)
        self.assertEqual((bg['150'], bg['167'], bg['27']), ('Антифриз', 'Ресурс DPF', 'Скоростна кутия'))
        self.assertEqual(bg['201'], 'Пълнене на съединителите A-E')
        for e in list(self.app.iter('hmiState')) + [self.app, self.app.find('entryButton')]:
            self.assertIn(int(e.get('textModel') or e.get('model')), texts)
        states = {int(s.get('id')) for s in self.app.iter('hmiState')}
        self.assertEqual(states, {100} | {100 + p for p in cells})
        self.assertIn('addHandler(100u + (unsigned)p, 11u, d)', self.src)
        self.assertIn('addHandler(30u + (unsigned)p, d)', self.src)
        ra = {int(a.get('id')) for a in self.app.iter('raAction')}
        self.assertEqual(ra, {30 + p for p in cells})
        actions = {int(a.get('id')) for a in self.app.find('actions')}
        for b in self.app.iter('button'):
            self.assertIn(int(b.get('action')), actions)
        models = rich | texts
        for lbl in self.app.iter('label'):
            self.assertIn(int(lbl.get('model')), models)

    def test_labels_on_screen(self):
        for st in self.app.iter('hmiState'):
            boxes = []
            for lbl in list(st.iter('label')) + list(st.iter('image')):
                p = {int(x.get('id')): int(x.get('value')) for x in lbl.iter('property') if x.get('value').isdigit()}
                self.assertLessEqual(p[20] + p[9], 1280)
                self.assertLessEqual(p[21] + p[10], 480)
                boxes.append((p[20], p[21], p[20] + p[9], p[21] + p[10]))
            for i, a in enumerate(boxes):           # no two labels overlap
                for b in boxes[i + 1:]:
                    self.assertFalse(a[0] < b[2] and b[0] < a[2] and a[1] < b[3] and b[1] < a[3], (st.get('id'), a, b))
        ids = [int(c.get('id')) for c in self.app.iter() if c.tag in ('label', 'image', 'button')]
        self.assertEqual(len(ids), len(set(ids)))


if __name__ == '__main__':
    unittest.main(verbosity=2)
