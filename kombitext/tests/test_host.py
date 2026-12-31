"""kombitext срещу симулиран километраж (FakeKombi от st1ng/nbtevo-carplay-advanced/tests/test_kombi.py).
Пуска се от build.sh след компилацията: python3 tests/test_host.py <upstream checkout>"""
import importlib.util
import socket
import struct
import threading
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


class FakeGateway(object):
    """HSFZ gateway on 127.0.0.1: acknowledges each request (ctrl 2), sometimes an alive check / 7F 78 pending first,
    then answers OBD 01 <pid> from self.pids (else 7F 01 12)."""
    def __init__(self, pids):
        self.pids, self.requests, self.alive_answers, self.clients = pids, [], 0, []
        self.srv = socket.socket()
        self.srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        self.srv.bind(('127.0.0.1', 0))
        self.srv.listen(4)
        self.port = self.srv.getsockname()[1]
        threading.Thread(target=self.serve, daemon=True).start()

    def serve(self):
        while True:
            try:
                c, _ = self.srv.accept()
            except OSError:
                return
            self.clients.append(c)
            threading.Thread(target=self.client, args=(c,), daemon=True).start()

    @staticmethod
    def frame(ctrl, body):
        return struct.pack('>IH', len(body), ctrl) + body

    def client(self, c):
        n = 0
        try:
            while True:
                h = tk.FakeKombi.recvn(c, 6)
                ln, ctrl = struct.unpack('>IH', h)
                body = tk.FakeKombi.recvn(c, ln)
                if ctrl == 0x13:
                    self.alive_answers += 1
                    continue
                assert ctrl == 1 and body[0] == 0xF4 and body[1] == 0x12, (ctrl, body)
                uds = body[2:]
                self.requests.append(bytes(uds))
                n += 1
                c.sendall(self.frame(2, body[:2] + uds))          # acknowledgement
                if n == 1:
                    c.sendall(self.frame(0x12, b'\x00\xf4'))      # alive check
                    c.sendall(self.frame(1, bytes([0x12, 0xF4, 0x7F, uds[0], 0x78])))
                pid = uds[1]
                if uds[0] == 1 and pid in self.pids:
                    c.sendall(self.frame(1, bytes([0x12, 0xF4, 0x41, pid]) + bytes(self.pids[pid])))
                else:
                    c.sendall(self.frame(1, bytes([0x12, 0xF4, 0x7F, uds[0], 0x12])))
        except (EOFError, OSError, AssertionError):
            c.close()

    def close(self):
        try:
            self.srv.shutdown(socket.SHUT_RDWR)
        except OSError:
            pass
        self.srv.close()
        for c in self.clients:          # the gateway is gone altogether (ENET unplugged)
            try:
                c.shutdown(socket.SHUT_RDWR)
            except OSError:
                pass
            c.close()


class KombiTextTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory()
        cls.exe = Path(cls.tmp.name) / 'kombitext-host'
        # ID6 Apps' fake DSI library and DME (tests/id6, MIT) stand in for the head unit's MOST tunnel
        objs = []
        for c in ('id6/fake_dsi.c', 'id6/fake_dme.c', 'most_fake_env.c'):
            o = Path(cls.tmp.name) / (Path(c).stem + '.o')
            subprocess.run(['cc', '-std=c99', '-DMOST_HOST', '-pthread', '-I', str(HERE / 'tests' / 'id6'), '-c',
                            str(HERE / 'tests' / c), '-o', str(o)], check=True)
            objs.append(str(o))
        subprocess.run(['c++', '-std=c++11', '-DKOMBI_HOST', '-pthread', '-I', str(UP / 'src'), '-o', str(cls.exe),
                        str(HERE / 'src' / 'kombitext.cpp')] + objs, check=True)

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

    def test_arrows_off(self):
        def dirs(reqs):
            out = {}
            for r in reqs:
                b = r['body']
                if r['method'] == 0xA and len(b) > 33 and b[8] == 15 and b[21] == 15:
                    out[int.from_bytes(b[4:8], 'big') & 0xffffff] = b[33]
            return out
        p = subprocess.run([str(self.exe)], env=self.env(KT_TEXT='Тест', KT_SECONDS=1), capture_output=True, text=True, timeout=20)
        reqs = self.k.take()
        self.assertTrue(any(r['method'] == 0x10 for r in reqs))          # as before: the template's lanes
        self.assertEqual(dirs(reqs)[0], 1)
        self.assertEqual(dirs(reqs)[1], 7)
        p = subprocess.run([str(self.exe)], env=self.env(KT_TEXT='Тест', KT_SECONDS=1, KT_DIR=0, KT_DIR_NEXT=0, KT_NOLANES=1),
                           capture_output=True, text=True, timeout=20)
        self.assertEqual(p.returncode, 0, p.stdout + p.stderr)
        reqs = self.k.take()
        self.check(reqs)
        self.assertIn('Тест', self.texts(reqs))
        self.assertFalse(any(r['method'] == 0x10 for r in reqs))
        self.assertEqual(set(dirs(reqs).values()), {0})
        for r in reqs:                                                     # no maneuver points at a lane model
            b = r['body']
            if r['method'] == 0xA and len(b) >= 62 and b[8] == 15 and b[21] == 15:
                self.assertEqual(int.from_bytes(b[54:58], 'big'), 0)

    def test_number_empty(self):
        p = subprocess.run([str(self.exe)], env=self.env(KT_TEXT='Тест', KT_DIST='34', KT_SECONDS=1, KT_NUM='empty'),
                           capture_output=True, text=True, timeout=20)
        self.assertEqual(p.returncode, 0, p.stdout + p.stderr)
        reqs = self.k.take()
        self.check(reqs)
        self.assertIn('Тест', self.texts(reqs))
        self.assertNotIn(('34', 3), self.dists(reqs))
        self.assertIn(('', 3), self.dists(reqs))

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

    def gw(self, pids):
        g = FakeGateway(pids)
        self.addCleanup(g.close)
        return g

    def test_obd_one_request(self):
        g = self.gw({0x05: [122]})
        p = subprocess.run([str(self.exe)], env=self.env(KT_MODE='obd', KT_PID='05', KT_GW='127.0.0.1', KT_GW_PORT=g.port),
                           capture_output=True, text=True, timeout=10)
        self.assertEqual(p.returncode, 0, p.stdout)
        self.assertIn('01 05 -> 41 .. 7A', p.stdout)
        self.assertEqual(g.requests, [b'\x01\x05'])
        self.assertEqual(g.alive_answers, 1)
        p = subprocess.run([str(self.exe)], env=self.env(KT_MODE='obd', KT_PID='5C', KT_GW='127.0.0.1', KT_GW_PORT=g.port),
                           capture_output=True, text=True, timeout=10)
        self.assertEqual(p.returncode, 7)
        self.assertIn('код 12', p.stdout)

    def test_discovery(self):
        g = self.gw({0x05: [100]})
        u = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        u.bind(('127.0.0.1', 0))
        self.addCleanup(u.close)
        def answer():
            data, addr = u.recvfrom(64)
            if data == b'\x00\x00\x00\x00\x00\x11':
                u.sendto(b'\x00\x00\x00\x20\x00\x11DIAGADR10BMWMAC0011223344', addr)
        threading.Thread(target=answer, daemon=True).start()
        e = self.env(KT_MODE='obd', KT_PID='05', KT_GW_PORT=g.port, KT_DISCOVER_ADDR='127.0.0.1:%d' % u.getsockname()[1])
        p = subprocess.run([str(self.exe)], env=e, capture_output=True, text=True, timeout=20)
        self.assertEqual(p.returncode, 0, p.stdout)
        self.assertIn('шлюз 127.0.0.1', p.stdout)

    def test_engine_rotates_oil_and_coolant(self):
        g = self.gw({0x5C: [127], 0x05: [122]})   # масло 87 °C, антифриз 82 °C
        flag = Path(self.tmp.name) / 'engine.run'
        flag.write_text('1')
        e = self.env(KT_MODE='engine', KT_FILE=flag, KT_GW='127.0.0.1', KT_GW_PORT=g.port, KT_ROTATE_MS=600, KT_POLL_MS=200)
        proc = subprocess.Popen([str(self.exe)], env=e, stdout=subprocess.PIPE, text=True)
        time.sleep(2.2)
        reqs = self.k.take()
        texts = self.texts(reqs)
        self.assertIn('Масло 87°C', texts)
        self.assertIn('Антифриз 82°C', texts)
        self.assertIn(('87', 3), self.dists(reqs))
        g.pids.pop(0x5C)                           # маслото спира да отговаря
        time.sleep(2.6)
        self.assertIn('Масло --', self.texts(self.k.take()))
        flag.unlink()
        out, _ = proc.communicate(timeout=20)
        self.assertEqual(proc.returncode, 0, out)
        self.assertIn('изчистено', out)
        self.assertIn('Масло: няма отговор', out)
        self.assertTrue(all(r in (b'\x01\x5c', b'\x01\x05') for r in g.requests), g.requests)  # само четене

    def test_engine_redraws_after_car_sleep(self):
        g = self.gw({0x05: [122]})
        flag = Path(self.tmp.name) / 'e3.run'
        flag.write_text('1')
        e = self.env(KT_MODE='engine', KT_FILE=flag, KT_ITEMS='coolant,intake', KT_GW='127.0.0.1', KT_GW_PORT=g.port,
                     KT_ROTATE_MS=400, KT_POLL_MS=200)
        proc = subprocess.Popen([str(self.exe)], env=e, stdout=subprocess.PIPE, text=True)
        time.sleep(1.5)
        first = self.k.take()
        graph = sorted(set(r['method'] for r in first))
        self.assertGreater(len(first), 4, graph)                  # the whole route graph
        saved = g.pids.pop(0x05)                                   # the car sleeps: nothing answers
        time.sleep(2.6)
        asleep = self.k.take()
        self.assertIn('Антифриз --', self.texts(asleep))
        self.assertLess(len([r for r in asleep if r['method'] == 0x2]), 1)   # only in-place updates while asleep
        g.pids[0x05] = saved                                       # it wakes up
        time.sleep(2.6)
        woke = self.k.take()
        flag.unlink()
        out, _ = proc.communicate(timeout=20)
        self.assertIn('наново', out)
        self.assertGreaterEqual(len([r for r in woke if r['method'] == 0x2]), 1, [r['method'] for r in woke])
        self.assertIn('Антифриз 82°C', self.texts(woke))

    def test_most_probe(self):
        e = self.env(KT_MODE='most', KT_REQ='0105 015C', KT_FAKE_MOST='up', KT_FAKE_RAW='0105=41057B;015C=7F0112')
        p = subprocess.run([str(self.exe)], env=e, capture_output=True, text=True, timeout=30)
        self.assertEqual(p.returncode, 0, p.stdout)
        self.assertIn('тунелът е отворен', p.stdout)
        self.assertIn('0105 -> 41 05 7B', p.stdout)
        self.assertIn('015C -> 7F 01 12', p.stdout)

    def test_most_no_server(self):
        e = self.env(KT_MODE='most', KT_FAKE_MOST='no-server')
        p = subprocess.run([str(self.exe)], env=e, capture_output=True, text=True, timeout=30)
        self.assertEqual(p.returncode, 9, p.stdout)
        self.assertIn('НЕ:', p.stdout)

    def test_engine_over_most_without_gateway(self):
        flag = Path(self.tmp.name) / 'e4.run'
        flag.write_text('1')
        e = self.env(KT_MODE='engine', KT_FILE=flag, KT_ITEMS='coolant,volt', KT_GW='127.0.0.1', KT_GW_PORT='1',
                     KT_ROTATE_MS=400, KT_POLL_MS=200, KT_FAKE_MOST='up', KT_FAKE_RAW='0105=41057B;0142=4142393C')
        proc = subprocess.Popen([str(self.exe)], env=e, stdout=subprocess.PIPE, text=True)
        time.sleep(4)
        texts = self.texts(self.k.take())
        flag.unlink()
        out, _ = proc.communicate(timeout=20)
        self.assertIn('шлюз MOST', out)
        self.assertIn('Антифриз 83°C', texts)
        self.assertIn('Акумулатор 14.6V', texts)

    def test_monitor_pages(self):
        shm = Path(tempfile.mkdtemp(dir=self.tmp.name))
        want = shm / 'b47mon.want'
        want.write_text('1 1\n')
        raw = ('22461B=62461B381E;22428E=62428E55CF;22427F=62427F2147;22452B=62452B00F1;224841=6248411A0F;'
               '224CF0=624CF07EB7;224748=6247481AB3;224846=6248460B45;2242BC=7F2231;'
               '2244BE=6244BE0542;2244BD=6244BD0FCE;225372=62537200;2244EF=6244EF172C;2244F8=6244F85596;'
               '2244BF=6244BF000F7252;2244B8=6244B80341;224C78=624C781518')
        e = self.env(KT_MODE='monitor', KT_SHM=shm, KT_GW='127.0.0.1', KT_GW_PORT='1', KT_FAKE_MOST='up', KT_FAKE_RAW=raw,
                     KT_RUN=shm / 'run')
        proc = subprocess.Popen([str(self.exe)], env=e, stdout=subprocess.PIPE, text=True)
        def lines():
            return dict(l.split('=', 1) for l in (shm / 'b47mon.txt').read_text('latin-1').strip().split('\n'))
        time.sleep(2.5)
        m = lines()
        self.assertEqual((m['50'], m['51'], m['52'], m['53'], m['54']), ('44 \xb0C', '19 \xb0C', '780 rpm', '71 mm', '-'))
        self.assertEqual((m['56'], m['57'], m['58']), ('0,02 bar', '313 bar', '15 \xb0C'))
        self.assertEqual(m['49'], 'Live \xb7 MOST')
        self.assertNotIn('60', m)
        want.write_text('2 2\n')
        time.sleep(2.5)
        m = lines()
        self.assertEqual((m['60'], m['61'], m['62'], m['63'], m['64']), ('20,5 g', '61,7 g', 'OFF', '136 \xb0C', '3 mbar'))
        self.assertEqual((m['65'], m['66'], m['67']), ('1012 km', '833', '54000 km'))
        self.assertNotIn('68', m)
        (shm / 'run').write_text('1')                     # the engine takes the pages over
        out, _ = proc.communicate(timeout=20)
        self.assertEqual(proc.returncode, 0, out)
        self.assertIn('engine поема', out)

    def test_monitor_turbo_injection_battery_gearbox(self):
        # the figures NBTmonitor's tests use (a B47 at idle, apps/dpf/reader/test_list_host.hpp), the gearbox's made up
        shm = Path(tempfile.mkdtemp(dir=self.tmp.name))
        want = shm / 'b47mon.want'
        want.write_text('1 3\n')
        raw = ';'.join('22%s=62%s%s' % (d, d, v) for d, v in (
            ('4841', '1A0F'), ('4CF0', '8105'), ('42C8', '2BBB'), ('4D67', '1CB3'), ('47DC', '01B3'), ('4843', '39D6'),
            ('4846', '0C5F'), ('427F', '2147'), ('4748', '1ADE'), ('4715', '1B4E'), ('45D4', '86BD'), ('5591', '7F78'),
            ('5592', '807E'), ('5593', '7FEE'), ('5594', '8012'), ('44D6', '0024'), ('43C2', 'B6'), ('4200', '83B6'),
            ('50A6', '0B05'), ('DA12', '007F'), ('413A', '00A80028FFEF00720053'),
            ('4140', '0027002400150019001E'))) + ';0142=4142393C'
        e = self.env(KT_MODE='monitor', KT_SHM=shm, KT_GW='127.0.0.1', KT_GW_PORT='1', KT_FAKE_MOST='up', KT_FAKE_RAW=raw,
                     KT_RUN=shm / 'run')
        proc = subprocess.Popen([str(self.exe)], env=e, stdout=subprocess.PIPE, text=True)
        def page(n, first):
            want.write_text('%d %d\n' % (n + 10, n))
            for _ in range(30):
                time.sleep(0.5)
                m = dict(l.split('=', 1) for l in (shm / 'b47mon.txt').read_text('latin-1').strip().split('\n') if '=' in l)
                if str(first) in m:
                    return m
            self.fail('page %d not read' % n)
        m = page(3, 70)
        self.assertEqual([m[str(i)] for i in range(70, 79)],
                         ['0,01 bar', '0,01 bar', '28,0 krpm', '43,5 kg/h', '48 \xb0C', '43 \xb0C', '1017 mbar', '1007 mbar',
                          '780 rpm'])
        m = page(4, 80)
        self.assertEqual([m[str(i)] for i in range(80, 89)],
                         ['315 bar', '320 bar', '5,3 mg', '-0,42 mg', '+0,38 mg', '-0,06 mg', '+0,05 mg', '-', '1,8 l/100km'])
        m = page(5, 90)
        self.assertEqual([m[str(i)] for i in range(90, 94)], ['55 %', '14,65 V', '13,12 V', '9 \xb0C'])
        m = page(6, 100)
        self.assertEqual([m[str(i)] for i in range(100, 103)],
                         ['79 \xb0C', 'A 168   B 40   C -17   D 114   E 83  mbar', 'A 39   B 36   C 21   D 25   E 30  ms'])
        (shm / 'run').write_text('1')
        proc.communicate(timeout=20)

    def test_monitor_faults_and_pictures(self):
        shm = Path(tempfile.mkdtemp(dir=self.tmp.name))
        want = shm / 'b47mon.want'
        want.write_text('1 7\n')
        # the same fake answers every unit: 3 codes, the first failing now, one without status (not a fault)
        raw = ('1902FF=5902FF2C900009480A12084A1F210C11223300;2244BE=6244BE0542;224841=6248411A0F;224CF0=624CF07EB7;'
               '2243C2=6243C2AB;225593=6255938094')
        e = self.env(KT_MODE='monitor', KT_SHM=shm, KT_GW='127.0.0.1', KT_GW_PORT='1', KT_FAKE_MOST='up', KT_FAKE_RAW=raw,
                     KT_RUN=shm / 'run')
        proc = subprocess.Popen([str(self.exe)], env=e, stdout=subprocess.PIPE, text=True)
        def page(n, first):
            want.write_text('%d %d\n' % (n + 10, n))
            for _ in range(30):
                time.sleep(0.5)
                m = dict(l.split('=', 1) for l in (shm / 'b47mon.txt').read_text('latin-1').strip().split('\n') if '=' in l)
                if str(first) in m:
                    return m
            self.fail('page %d not read' % n)
        m = page(7, 110)
        self.assertEqual(m['110'], '3: 2C9000* 480A12 4A1F21')
        self.assertEqual(m['111'], '3: 2C9000* 480A12 4A1F21')
        m = page(8, 120)
        self.assertEqual((m['120'], m['400']), ('20,5 g', '10'))        # the DPF's picture: 20,5 of 40 g
        m = page(10, 140)
        self.assertEqual((m['140'], m['405']), ('44 %', '9'))           # the battery's: 44 of 100 %
        m = page(9, 130)
        self.assertEqual((m['135'], m['403']), ('+0,45 mg', '15'))      # the needle: -1..+1 mg
        self.assertEqual((m['136'], m['404']), ('-', '0'))              # no answer: frame 0
        (shm / 'run').write_text('1')
        proc.communicate(timeout=20)

    def test_scan(self):
        e = self.env(KT_MODE='scan', KT_SCAN_FROM='4288', KT_SCAN_TO='428F', KT_GW='127.0.0.1', KT_GW_PORT='1',
                     KT_FAKE_MOST='up', KT_FAKE_RAW='22428C=62428C1C6A;22428E=62428E55CF')
        p = subprocess.run([str(self.exe)], env=e, capture_output=True, text=True, timeout=60)
        self.assertEqual(p.returncode, 0, p.stdout)
        self.assertIn('428C: 1C 6A\n428E: 55 CF\n', p.stdout)
        self.assertIn('отговориха 2', p.stdout)

    def test_monitor_leaves_when_nobody_looks(self):
        shm = Path(tempfile.mkdtemp(dir=self.tmp.name))
        (shm / 'b47mon.want').write_text('7 1\n')
        e = self.env(KT_MODE='monitor', KT_SHM=shm, KT_GW='127.0.0.1', KT_GW_PORT='1', KT_FAKE_MOST='up',
                     KT_FAKE_RAW='22461B=62461B381E', KT_TEST_CLOCK=shm / 'clock')
        (shm / 'clock').write_text('100')
        proc = subprocess.Popen([str(self.exe)], env=e, stdout=subprocess.PIPE, text=True)
        time.sleep(1.5)
        self.assertIsNone(proc.poll())
        (shm / 'clock').write_text('109')                 # the counter has not moved for 9 s
        out, _ = proc.communicate(timeout=20)
        self.assertIn('никой не гледа', out)
        self.assertIn('50=44 \xb0C', (shm / 'b47mon.txt').read_text('latin-1'))

    def test_engine_serves_the_pages(self):
        g = FakeGateway({0x05: [123]})
        shm = Path(tempfile.mkdtemp(dir=self.tmp.name))
        (shm / 'b47mon.want').write_text('1 1\n')
        flag = Path(self.tmp.name) / 'em.run'
        flag.write_text('1')
        e = self.env(KT_MODE='engine', KT_FILE=flag, KT_ITEMS='coolant', KT_SHM=shm, KT_GW='127.0.0.1', KT_GW_PORT=g.port,
                     KT_ROTATE_MS=600, KT_POLL_MS=200)
        proc = subprocess.Popen([str(self.exe)], env=e, stdout=subprocess.PIPE, text=True)
        time.sleep(3)
        flag.unlink()
        proc.communicate(timeout=20)
        g.close()
        self.assertIn(b'\x22\x46\x1b', g.requests)       # asked the DDE for the page (HSFZ here)
        self.assertIn('50=-', (shm / 'b47mon.txt').read_text('latin-1'))   # the fake gateway refuses: a dash

    def test_engine_leaves_when_gateway_goes(self):
        g = self.gw({0x05: [122]})
        flag = Path(self.tmp.name) / 'e5.run'
        flag.write_text('1')
        e = self.env(KT_MODE='engine', KT_FILE=flag, KT_ITEMS='coolant', KT_GW='127.0.0.1', KT_GW_PORT=g.port,
                     KT_ROTATE_MS=400, KT_POLL_MS=200)
        proc = subprocess.Popen([str(self.exe)], env=e, stdout=subprocess.PIPE, text=True)
        time.sleep(1.2)
        g.close()                                   # the ENET cable comes out
        out, _ = proc.communicate(timeout=30)
        self.assertEqual(proc.returncode, 8, out)
        self.assertIn('шлюзът изчезна', out)
        self.assertIn('изчистено', out)

    def test_engine_yields_to_carplay(self):
        g = self.gw({0x5C: [127], 0x05: [122]})
        flag, marker = Path(self.tmp.name) / 'e2.run', Path(self.tmp.name) / 'cp2.shown'
        flag.write_text('1')
        e = self.env(KT_MODE='engine', KT_FILE=flag, KT_MARKER=marker, KT_GW='127.0.0.1', KT_GW_PORT=g.port,
                     KT_ROTATE_MS=400, KT_POLL_MS=200)
        proc = subprocess.Popen([str(self.exe)], env=e, stdout=subprocess.PIPE, text=True)
        time.sleep(1.0)
        self.assertTrue(self.texts(self.k.take()))
        marker.write_text('1\n')
        time.sleep(0.6)
        self.k.take()
        time.sleep(1.2)
        self.assertEqual(self.k.take(), [])        # докато CarPlay води: нищо
        marker.unlink()
        time.sleep(1.0)
        self.assertTrue(self.texts(self.k.take()))  # после: пак
        flag.unlink()
        out, _ = proc.communicate(timeout=20)
        self.assertIn('изчаквам', out)
        self.assertIn('продължавам', out)


if __name__ == '__main__':
    unittest.main(argv=sys.argv[:1], verbosity=2)
