"""kombitext срещу симулиран километраж (FakeKombi от st1ng/nbtevo-carplay-advanced/tests/test_kombi.py).
Пуска се от build.sh след компилацията: python3 tests/test_host.py <upstream checkout>"""
import importlib.util
import os
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parents[1]
UP = Path(os.environ.get('KT_UPSTREAM') or (sys.argv[1] if len(sys.argv) > 1 else HERE / 'upstream'))
spec = importlib.util.spec_from_file_location('upstream_test_kombi', UP / 'tests' / 'test_kombi.py')
tk = importlib.util.module_from_spec(spec)
spec.loader.exec_module(tk)


def utf16_at_bom(b):
    i = b.index(b'\xfe\xff', 18)
    n = b[i - 1]
    return b[i + 2:i + n - 2].decode('utf-16-be'), i + n


class KombiTextTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory()
        cls.exe = Path(cls.tmp.name) / 'kombitext-host'
        subprocess.run(['c++', '-std=c++11', '-DKOMBI_HOST', '-I', str(UP / 'src'), '-o', str(cls.exe),
                        str(HERE / 'src' / 'kombitext.cpp')], check=True)

    def setUp(self):
        self.k = tk.FakeKombi()

    def tearDown(self):
        self.k.close()

    def env(self, **kw):
        e = dict(os.environ, KT_ADDR='127.0.0.1:%d' % self.k.port, KT_POLL_MS='200')
        e.update({k: str(v) for k, v in kw.items()})
        return e

    def check(self, reqs):
        for r in reqs:
            self.assertEqual(r['svc'], 0xB006)
            self.assertEqual(r['client'], 0x7E01)
            self.assertIn(r['method'], (0x2, 0x3, 0x4, 0x9, 0xA, 0xB, 0xC, 0xE, 0x10))
            self.assertEqual(r['body'][0:4], b'\x00\x00\x00\xc8')

    def texts(self, reqs):  # TextResource 0x03 index 0 (улицата)
        out = []
        for r in reqs:
            b = r['body']
            if r['method'] == 0x3 and b[8] == 3 and int.from_bytes(b[5:8], 'big') == 0:
                out.append(utf16_at_bom(b)[0])
        return out

    def dists(self, reqs):
        out = []
        for r in reqs:
            b = r['body']
            if r['method'] == 0xA and b[8] == 29 and int.from_bytes(b[5:8], 'big') == 0:
                t, end = utf16_at_bom(b)
                out.append((t, b[end]))
        return out

    def test_show_text_then_cancel(self):
        p = subprocess.run([str(self.exe)], env=self.env(KT_TEXT='Масло 92°C', KT_DIST='92', KT_UNIT=3, KT_SECONDS=1),
                           capture_output=True, text=True, timeout=20)
        self.assertEqual(p.returncode, 0, p.stdout + p.stderr)
        reqs = self.k.take()
        self.check(reqs)
        self.assertIn('Масло 92°C', self.texts(reqs))
        self.assertIn(('92', 3), self.dists(reqs))
        # накрая: фабричната отмяна (guidance state 0)
        self.assertTrue(any(r['method'] == 0x9 and len(r['body']) > 30 and r['body'][30] == 0 for r in reqs[-6:]), p.stdout)
        self.assertIn('изчистено', p.stdout)

    def test_file_updates_and_stop(self):
        f = Path(self.tmp.name) / 'kt.txt'
        f.write_text('Първи\n1\n', encoding='utf-8')
        proc = subprocess.Popen([str(self.exe)], env=self.env(KT_FILE=f), stdout=subprocess.PIPE, text=True)
        time.sleep(0.8)
        first = self.k.take()
        self.assertIn('Първи', self.texts(first))
        f.write_text('Втори\n1\n', encoding='utf-8')
        time.sleep(0.8)
        second = self.k.take()
        self.assertEqual(self.texts(second)[-1], 'Втори')
        self.assertLess(len(second), len(first))  # in-place, не целия граф отново
        f.write_text('Втори\n250\n', encoding='utf-8')
        time.sleep(0.8)
        third = self.k.take()
        self.assertEqual(self.dists(third), [('250', 3)])
        f.unlink()
        out, _ = proc.communicate(timeout=20)
        self.assertEqual(proc.returncode, 0, out)
        self.assertIn('изчистено', out)
        self.check(first + second + third + self.k.take())

    def test_refuses_while_carplay_shows(self):
        m = Path(self.tmp.name) / 'cp.shown'
        m.write_text('123\n')
        p = subprocess.run([str(self.exe)], env=self.env(KT_TEXT='x', KT_MARKER=m), capture_output=True, text=True, timeout=10)
        self.assertEqual(p.returncode, 3, p.stdout)
        self.assertEqual(self.k.take(), [])

    def test_probe_and_clear(self):
        p = subprocess.run([str(self.exe)], env=self.env(KT_MODE='probe'), capture_output=True, text=True, timeout=10)
        self.assertEqual(p.stdout.strip(), 'kombi=1')
        self.assertEqual(self.k.take(), [])  # probe не праща нищо
        p = subprocess.run([str(self.exe)], env=self.env(KT_MODE='clear'), capture_output=True, text=True, timeout=10)
        self.assertEqual(p.returncode, 0, p.stdout)
        self.check(self.k.take())

    def test_rejected(self):
        self.k.reject = {0x2, 0x3, 0x4, 0x9, 0xA, 0xB, 0xC, 0xE, 0x10}
        p = subprocess.run([str(self.exe)], env=self.env(KT_TEXT='x', KT_SECONDS=1), capture_output=True, text=True, timeout=20)
        self.assertEqual(p.returncode, 5, p.stdout)


if __name__ == '__main__':
    unittest.main(argv=sys.argv[:1], verbosity=2)
