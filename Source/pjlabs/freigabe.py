#!/usr/bin/env python3
"""Fensterwerk: Ordner, Zwischenablage und abgelegte Dateien fuer Windows, ohne Dienste von Dritten.
Aufruf: freigabe.py --lauschen <unix-socket> [--spice <unix-socket>] [--zwischenablage PROGRAMM]
QEMU leitet 10.0.2.100:9843 im Netz der VM auf den Socket --lauschen, je Verbindung einzeln. Auf dem Mac ist kein Port offen.
--spice bedient zusaetzlich spice-webdavd in aelteren Einrichtungen (Rahmen je Paket: int64 Client-ID, uint16 Laenge LE, Daten; 0 = zu).
Auf stdin kommt je Zeile ein JSON-Objekt von der App:
  {"ordner": [{"name", "path", "ro"}], "zwischenablage": bool}   gilt sofort
  {"ablegen": {"dateien": [Pfade], "x": Pixel, "y": Pixel}}      Dateien, die auf das VM-Fenster gezogen wurden
Auf stdout stehen Zeilen fuer das Protokoll, dazu {"helfer": Version}, sobald sich pjaustausch aus Windows meldet."""
import base64, json, os, re, shutil, socket, struct, subprocess, sys, threading, time, unicodedata, uuid, mimetypes
from email.utils import formatdate
from http.server import BaseHTTPRequestHandler
from urllib.parse import parse_qs, quote, unquote, urlsplit
from xml.sax.saxutils import escape
import argparse
_p = argparse.ArgumentParser(); _p.add_argument('--lauschen'); _p.add_argument('--spice'); _p.add_argument('--zwischenablage')
OPT = _p.parse_args()
ROOT = '/'  # nur die Liste der Ordner, kein Pfad auf dem Mac
HOSTS = {'localhost', '127.0.0.1', '10.0.2.100'}
def say(o): print(o if isinstance(o, str) else json.dumps(o, ensure_ascii=False), flush=True)
def key(n): return unicodedata.normalize('NFC', n).casefold()
# Solche Namen kann Windows nicht anlegen, und in einer XML-Antwort machen sie die ganze Liste unlesbar (macOS: "Icon\r").
BAD = re.compile('[\x00-\x1f\ud800-\udfff\ufffe\uffff]')

class State:
    """Was die App gerade freigibt. v zaehlt jede Aenderung, die der Helfer in Windows wissen muss."""
    def __init__(self): self.c, self.v, self.shares, self.clip, self.drops = threading.Condition(), 1, {}, False, {}; self.helper, self.asking, self.asked = 0, 0, 0.0
    def configure(self, m):
        with self.c:
            if 'ordner' in m:
                self.shares = {key(o['name']): (o['name'], os.path.realpath(o['path']), bool(o.get('ro'))) for o in m['ordner']}
            if 'zwischenablage' in m: self.clip = bool(m['zwischenablage'])
            self.v += 1; self.c.notify_all()
    def drop(self, m):
        # Verknuepfungen bleiben draussen: Sie koennten auf Dateien zeigen, die niemand abgelegt hat.
        out, files = [], []
        def add(p, rel):
            if os.path.islink(p) or BAD.search(os.path.basename(p)): return
            d = os.path.isdir(p); files.append(p)
            out.append({'n': len(files) - 1, 'pfad': unicodedata.normalize('NFC', rel), 'ordner': d, 'groesse': 0 if d else os.path.getsize(p)})
            if d:
                for n in sorted(os.listdir(p)): add(os.path.join(p, n), rel + '/' + n)
        for p in m['dateien']: add(p.rstrip('/'), os.path.basename(p.rstrip('/')))
        if not out: return
        with self.c:
            i = uuid.uuid4().hex; self.drops[i] = (time.time(), files, {'id': i, 'x': int(m['x']), 'y': int(m['y']), 'dateien': out})
            self.v += 1; self.c.notify_all()
    def poll(self, v, fassung):
        with self.c:
            self.asking += 1
            if v == 0 or fassung != self.helper: self.helper = fassung; say({'helfer': fassung})
        try: return self.wait(v)
        finally:
            with self.c: self.asking -= 1; self.asked = time.time()
    def watch(self):
        # Der Helfer fragt ohne Pause nach. Bleibt er weg, ist niemand mehr angemeldet oder Windows startet neu.
        while True:
            time.sleep(5)
            with self.c:
                if self.helper and not self.asking and time.time() - self.asked > 45: self.helper = 0; say({'helfer': 0})
    def wait(self, v):
        with self.c:
            self.c.wait_for(lambda: self.v != v, 25)
            # Was nach zwei Minuten niemand abgeholt hat, soll nicht Stunden spaeter auftauchen.
            for i in [i for i, d in self.drops.items() if time.time() - d[0] > (120 if d[2] else 21600)]: del self.drops[i]
            new = [d[2] for d in self.drops.values() if d[2]]
            for i, d in list(self.drops.items()): self.drops[i] = (d[0], d[1], None)
            return {'v': self.v, 'zwischenablage': self.clip, 'ordner': [{'name': n, 'nur_lesen': ro} for n, _, ro in self.shares.values()], 'ablage': new}
STATE = State()

CHUNK = 60000
BODY = 32 << 20  # groesster Inhalt, der im Speicher gesammelt wird (Zwischenablage)
WRITES = {'PUT', 'DELETE', 'MKCOL', 'COPY', 'MOVE', 'PROPPATCH', 'LOCK'}

def within(path, folder):
    """Liegt path unterhalb von folder? Verglichen wird die Datei selbst: Der Mac kennt fuer denselben Ordner mehrere Schreibweisen."""
    d = os.path.dirname(path)
    while d != os.path.dirname(d):
        if os.path.exists(d) and os.path.exists(folder) and os.path.samefile(d, folder): return True
        d = os.path.dirname(d)
    return False

class Dav(BaseHTTPRequestHandler):
    protocol_version = 'HTTP/1.1'
    server_version = 'PJ-WebDAV'
    timeout = 90  # Verbindungen, die Windows ohne Abmeldung aufgibt, sollen keinen Prozess binden
    def log_message(self, *a): pass
    def address_string(self): return 'vm'
    def fs(self, url=None):
        """(Pfad, Ordner der Freigabe, nur lesen) oder None. Die Wurzel ist ('/', '/', True)."""
        p = unquote(urlsplit(url or self.path).path)
        if '\0' in p: return None
        # Erst aufloesen, dann die Freigabe suchen: /A/../B darf nicht die Rechte von A bekommen.
        parts = [x for x in os.path.normpath('/' + p.lstrip('/')).split('/') if x]
        if not parts: return ROOT, ROOT, True
        share = STATE.shares.get(key(parts[0]))
        if not share: raise FileNotFoundError
        name, root, ro = share; full = os.path.join(root, *parts[1:])
        for x in (os.path.realpath(full),) + ((os.path.realpath(os.path.dirname(full)),) if full != root else ()):
            if x != root and not x.startswith(root.rstrip(os.sep) + os.sep): return None
        return full, root, ro
    def reply(self, code, body=b'', ctype='text/xml; charset="utf-8"', extra=()):
        self.send_response(code)
        for k, v in extra: self.send_header(k, v)
        if body: self.send_header('Content-Type', ctype)
        if code not in (204, 304): self.send_header('Content-Length', str(len(body)))
        self.end_headers()
        if body and self.command != 'HEAD': self.wfile.write(body)
    def chunks(self):
        if 'chunked' in self.headers.get('Transfer-Encoding', '').lower():
            while True:
                n = int(self.rfile.readline().split(b';')[0], 16)
                if n < 0: raise ValueError
                if n == 0:
                    while self.rfile.readline().strip(): pass
                    return
                while n:
                    b = self.rfile.read(min(n, 1 << 20))
                    if not b: raise ConnectionError
                    n -= len(b); yield b
                self.rfile.readline()
        else:
            n = int(self.headers.get('Content-Length') or 0)
            if n < 0: raise ValueError
            while n:
                b = self.rfile.read(min(n, 1 << 20))
                if not b: raise ConnectionError
                n -= len(b); yield b
    def body(self):
        # Alles ausser PUT einer Datei bleibt klein. Die Grenze gilt auch ohne Content-Length.
        b = bytearray()
        for c in self.chunks():
            b += c
            if len(b) > BODY: raise ValueError
        return bytes(b)
    def handle_one_request(self):
        try: super().handle_one_request()
        except (ConnectionError, BrokenPipeError, ValueError): self.close_connection = True
    def guard(fn):
        def run(self):
            # Eine fremde Webseite im Browser der VM kaeme hier mit ihrem eigenen Rechnernamen an.
            if self.headers.get('Host', '').rsplit(':', 1)[0] not in HOSTS: self.close_connection = True; return self.reply(403)
            try: at = self.fs()
            except FileNotFoundError: self.body(); return self.reply(404)
            if at is None or at[2] and self.command in WRITES - {'COPY'}: self.body(); return self.reply(403)
            p, self.root, _ = at
            try: return fn(self, p)
            except (FileNotFoundError, NotADirectoryError): return self.reply(404)
            except PermissionError: return self.reply(403)
            except ConnectionError: raise  # abgebrochener Inhalt: nur die Verbindung schliessen
            except OSError as e: return self.reply(507 if e.errno == 28 else 500)
        return run
    def do_OPTIONS(self):
        self.body()
        self.reply(200, extra=[('DAV', '1, 2'), ('MS-Author-Via', 'DAV'), ('Allow',
            'OPTIONS, GET, HEAD, PUT, DELETE, MKCOL, COPY, MOVE, PROPFIND, PROPPATCH, LOCK, UNLOCK')])
    def entry(self, p, href, name=None):
        st = os.stat(p); d = os.path.isdir(p)
        if d and not href.endswith('/'): href += '/'
        ct = time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime(getattr(st, 'st_birthtime', st.st_ctime)))
        x = '<D:response><D:href>%s</D:href><D:propstat><D:prop><D:displayname>%s</D:displayname>' % (
            escape(quote(href)), escape(name or os.path.basename(p) or 'Fensterwerk'))
        x += '<D:creationdate>%s</D:creationdate><D:getlastmodified>%s</D:getlastmodified>' % (ct, formatdate(st.st_mtime, usegmt=True))
        x += '<D:resourcetype><D:collection/></D:resourcetype>' if d else (
            '<D:resourcetype/><D:getcontentlength>%d</D:getcontentlength><D:getetag>"%x-%x"</D:getetag>' % (st.st_size, st.st_mtime_ns, st.st_size))
        if name:
            v = os.statvfs(p)
            x += '<D:quota-available-bytes>%d</D:quota-available-bytes><D:quota-used-bytes>%d</D:quota-used-bytes>' % (
                v.f_bavail * v.f_frsize, (v.f_blocks - v.f_bavail) * v.f_frsize)
        return x + '<D:supportedlock><D:lockentry><D:lockscope><D:exclusive/></D:lockscope><D:locktype><D:write/></D:locktype></D:lockentry></D:supportedlock></D:prop><D:status>HTTP/1.1 200 OK</D:status></D:propstat></D:response>'
    @guard
    def do_PROPFIND(self, p):
        self.body(); base = unquote(urlsplit(self.path).path); deep = self.headers.get('Depth', '1') != '0'
        if BAD.search(base): return self.reply(404)
        own = next((n for n, r, _ in STATE.shares.values() if r == p), None) if p != ROOT else None
        out = [self.entry(p, base, own)]
        if p == ROOT:
            for n, r, _ in list(STATE.shares.values()) if deep else []:
                try: out.append(self.entry(r, '/' + n, n))
                except OSError: pass
        elif os.path.isdir(p) and deep:
            for n in sorted(os.listdir(p)):
                if BAD.search(n): continue
                c = os.path.join(p, n); r = os.path.realpath(c)
                if not r.startswith(self.root.rstrip(os.sep) + os.sep): continue
                try: out.append(self.entry(c, base.rstrip('/') + '/' + n))
                except OSError: pass
        self.reply(207, ('<?xml version="1.0" encoding="utf-8"?><D:multistatus xmlns:D="DAV:">' + ''.join(out) + '</D:multistatus>').encode())
    @guard
    def do_PROPPATCH(self, p):
        self.body(); os.stat(p)
        self.reply(207, ('<?xml version="1.0" encoding="utf-8"?><D:multistatus xmlns:D="DAV:"><D:response><D:href>%s</D:href><D:propstat><D:prop/><D:status>HTTP/1.1 200 OK</D:status></D:propstat></D:response></D:multistatus>' % escape(self.path)).encode())
    @guard
    def do_GET(self, p):
        if os.path.isdir(p):
            return self.reply(200, b'Fensterwerk', 'text/plain')
        self.send_file(p)
    def send_file(self, p):
        with open(p, 'rb') as f:
            size = os.fstat(f.fileno()).st_size; a, b, code = 0, size - 1, 200
            r = self.headers.get('Range', '')
            if r.startswith('bytes=') and ',' not in r:
                s, e = r[6:].split('-', 1)
                if s: a = int(s); b = min(int(e), size - 1) if e else size - 1
                else: a = max(0, size - int(e))
                if a >= size or a > b: return self.reply(416, extra=[('Content-Range', 'bytes */%d' % size)])
                code = 206
            self.send_response(code); self.send_header('Content-Type', mimetypes.guess_type(p)[0] or 'application/octet-stream')
            self.send_header('Content-Length', str(b - a + 1)); self.send_header('Accept-Ranges', 'bytes')
            self.send_header('Last-Modified', formatdate(os.fstat(f.fileno()).st_mtime, usegmt=True))
            if code == 206: self.send_header('Content-Range', 'bytes %d-%d/%d' % (a, b, size))
            self.end_headers()
            if self.command == 'HEAD': return
            f.seek(a); n = b - a + 1
            while n:
                d = f.read(min(n, 1 << 18))
                if not d: self.close_connection = True; return
                self.wfile.write(d); n -= len(d)
    do_HEAD = do_GET
    @guard
    def do_PUT(self, p):
        if os.path.isdir(p) or not os.path.isdir(os.path.dirname(p)): self.body(); return self.reply(409)
        new = not os.path.exists(p); tmp = os.path.join(os.path.dirname(p), '.pj-%s.part' % uuid.uuid4().hex)
        try:
            with open(tmp, 'wb') as f:
                for c in self.chunks(): f.write(c)
            if not new: shutil.copymode(p, tmp)
            os.replace(tmp, p)
        finally:
            if os.path.exists(tmp): os.unlink(tmp)
        self.reply(201 if new else 204)
    @guard
    def do_MKCOL(self, p):
        self.body()
        if os.path.exists(p): return self.reply(405)
        if not os.path.isdir(os.path.dirname(p)): return self.reply(409)
        os.mkdir(p); self.reply(201)
    def remove(self, p):
        if os.path.isdir(p) and not os.path.islink(p): shutil.rmtree(p)
        else: os.unlink(p)
    @guard
    def do_DELETE(self, p):
        self.body()
        if p == self.root: return self.reply(403)
        self.remove(p); self.reply(204)
    def transfer(self, p, move):
        self.body(); to = self.fs(self.headers.get('Destination', ''))
        if to is None or to[2] or p == self.root or to[0] == to[1] or within(to[0], p) or within(p, to[0]): return self.reply(403)
        q = to[0]
        os.stat(p)
        if not os.path.isdir(os.path.dirname(q)): return self.reply(409)
        ex = os.path.lexists(q)
        same = ex and os.path.samefile(p, q)
        if same and not move: return self.reply(403)
        if ex and not same:
            if self.headers.get('Overwrite', 'T').upper() == 'F': return self.reply(412)
            self.remove(q)
        if move: shutil.move(p, q)
        elif os.path.isdir(p): shutil.copytree(p, q, symlinks=True)
        else: shutil.copy2(p, q)
        self.reply(204 if ex else 201)
    @guard
    def do_MOVE(self, p): self.transfer(p, True)
    @guard
    def do_COPY(self, p): self.transfer(p, False)
    @guard
    def do_LOCK(self, p):
        self.body(); new = not os.path.exists(p)
        if new:
            if not os.path.isdir(os.path.dirname(p)): return self.reply(409)
            open(p, 'xb').close()
        old = self.headers.get('If', ''); i = old.find('opaquelocktoken:')
        tok = old[i:].split('>')[0] if i >= 0 else 'opaquelocktoken:%s' % uuid.uuid4()
        self.reply(201 if new else 200, ('<?xml version="1.0" encoding="utf-8"?><D:prop xmlns:D="DAV:"><D:lockdiscovery><D:activelock><D:locktype><D:write/></D:locktype><D:lockscope><D:exclusive/></D:lockscope><D:depth>0</D:depth><D:timeout>Second-3600</D:timeout><D:locktoken><D:href>%s</D:href></D:locktoken></D:activelock></D:lockdiscovery></D:prop>' % escape(tok)).encode(), extra=[('Lock-Token', '<%s>' % tok)])
    def do_UNLOCK(self): self.body(); self.reply(204)

class Clip:
    """Zwischenablage: Text und Bilder (PNG). Der Inhalt bleibt im Speicher."""
    def __init__(self):
        self.c, self.v, self.t, self.kind, self.p = threading.Condition(), 0, b'', '', None
        exe = OPT.zwischenablage
        if exe and os.access(exe, os.X_OK):
            self.p = subprocess.Popen([exe], stdin=subprocess.PIPE, stdout=subprocess.PIPE)
            threading.Thread(target=self.read, daemon=True).start()
    def read(self):
        for l in self.p.stdout:
            o = json.loads(l)
            if not STATE.clip: continue
            with self.c:
                if 'png' in o: self.t, self.kind = base64.b64decode(o['png']), 'image/png'
                else: self.t, self.kind = o['t'].encode(), 'text/plain; charset=utf-8'
                self.v += 1; self.c.notify_all()
    def get(self, h, q):
        try: v = int(q.get('v', ''))
        except ValueError: v = -1
        with self.c:
            if v >= 0: self.c.wait_for(lambda: self.v != v, 25)
            n, t, kind = self.v, self.t, self.kind
        ok = v >= 0 and n != v and STATE.clip
        h.reply(200 if ok else 204, t if ok else b'', kind, [('X-V', str(n))])
    def put(self, h):
        if int(h.headers.get('Content-Length') or 0) > BODY: h.close_connection = True; return h.reply(413)
        b = h.body(); png = h.headers.get('Content-Type', '') == 'image/png'
        if self.p and STATE.clip and b and (png or len(b) <= 1000000):
            o = {'png': base64.b64encode(b).decode()} if png else {'t': b.decode('utf-8', 'replace')}
            with self.c: self.p.stdin.write(json.dumps(o).encode() + b'\n'); self.p.stdin.flush()
        h.reply(204)
CLIP = Clip()

# Wege fuer den Helfer pjaustausch. Die Kopfzeile kann eine Webseite nicht ohne Erlaubnis dieses Servers mitschicken.
def own(old):
    def run(self):
        u = urlsplit(self.path)
        if not u.path.startswith('/.pj-'): return old(self)
        if self.headers.get('X-PJ-Clip') != '1': self.close_connection = True; return self.reply(403)
        q = {k: v[0] for k, v in parse_qs(u.query).items()}; get = self.command == 'GET'
        if u.path == '/.pj-clip': return CLIP.get(self, q) if get else CLIP.put(self)
        if u.path == '/.pj-ereignis' and get:
            return self.reply(200, json.dumps(STATE.poll(int(q.get('v', 0)), int(q.get('fassung', 0)))).encode(), 'application/json')
        parts = u.path.split('/')
        if parts[1] == '.pj-datei' and get and len(parts) == 4:
            d = STATE.drops.get(parts[2])
            if not d or not parts[3].isdigit() or int(parts[3]) >= len(d[1]): return self.reply(404)
            return Dav.send_file(self, d[1][int(parts[3])])
        if parts[1] == '.pj-fertig' and not get and len(parts) == 3:
            fault = self.body().decode('utf-8', 'replace')[:300]; STATE.drops.pop(parts[2], None)
            say('Ablage: ' + (fault or 'fertig')); return self.reply(204)
        self.body(); self.reply(404)
    return run
Dav.do_GET = own(Dav.do_GET)
Dav.do_PUT = own(Dav.do_PUT)

def http(sock):
    try: Dav(sock, ('vm', 0), None)
    except Exception as e: say('http ' + repr(e))
    finally:
        try: sock.shutdown(socket.SHUT_RDWR)
        except OSError: pass
        sock.close()

def listen(path):
    try: os.unlink(path)
    except FileNotFoundError: pass
    s = socket.socket(socket.AF_UNIX); old = os.umask(0o177)
    try: s.bind(path)
    finally: os.umask(old)
    s.listen(64)
    while True: threading.Thread(target=http, args=(s.accept()[0],), daemon=True).start()

def spice(path):
    s = socket.socket(socket.AF_UNIX)
    for _ in range(120):
        try: s.connect(path); break
        except OSError: time.sleep(0.5)
    else: return
    wl, clients = threading.Lock(), {}
    def send(cid, d):
        with wl: s.sendall(struct.pack('<qH', cid, len(d)) + d)
    def pump(cid, a):
        try:
            while True:
                d = a.recv(CHUNK)
                if not d: break
                send(cid, d)
        except OSError: pass
        if clients.get(cid) is a: clients.pop(cid, None)
        try: send(cid, b'')
        except OSError: pass
        a.close()
    f = s.makefile('rb')
    while True:
        h = f.read(10)
        if len(h) < 10: break
        cid, n = struct.unpack('<qH', h); d = f.read(n) if n else b''
        a = clients.get(cid)
        if n == 0:
            if a:
                clients.pop(cid, None)
                try: a.shutdown(socket.SHUT_RDWR)
                except OSError: pass
            continue
        if a is None:
            a, b = socket.socketpair(); clients[cid] = a
            threading.Thread(target=http, args=(b,), daemon=True).start()
            threading.Thread(target=pump, args=(cid, a), daemon=True).start()
        try: a.sendall(d)
        except OSError: pass

def main():
    threading.Thread(target=STATE.watch, daemon=True).start()
    if OPT.lauschen: threading.Thread(target=listen, args=(OPT.lauschen,), daemon=True).start()
    if OPT.spice: threading.Thread(target=spice, args=(OPT.spice,), daemon=True).start()
    # Endet die App, endet stdin und damit auch dieses Programm.
    for line in sys.stdin:
        try: m = json.loads(line)
        except ValueError: continue
        try:
            if 'ablegen' in m: STATE.drop(m['ablegen'])
            else: STATE.configure(m)
        except (OSError, KeyError) as e: say('Fehler: %r' % e)
if __name__ == '__main__': main()
