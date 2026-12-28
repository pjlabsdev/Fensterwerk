#!/usr/bin/env python3
"""Fensterwerk: Gegenstelle fuer spice-webdavd (Port org.spice-space.webdav.0) ohne SPICE.
Aufruf: freigabe.py <unix-socket> [--ordner PFAD] [--nur-lesen] [--zwischenablage PROGRAMM]
Rahmen je Paket: int64 Client-ID, uint16 Laenge (LE), Daten; Laenge 0 = Verbindung zu."""
import json, os, shutil, socket, struct, subprocess, sys, threading, time, uuid, mimetypes
from email.utils import formatdate
from http.server import BaseHTTPRequestHandler
from urllib.parse import quote, unquote, urlsplit
from xml.sax.saxutils import escape
import argparse, tempfile
_p = argparse.ArgumentParser(); _p.add_argument('socket'); _p.add_argument('--ordner'); _p.add_argument('--nur-lesen', action='store_true'); _p.add_argument('--zwischenablage')
OPT = _p.parse_args()
SOCK, READONLY = OPT.socket, OPT.nur_lesen or not OPT.ordner
# Ohne Ordner zeigt das Laufwerk ein leeres, schreibgeschuetztes Verzeichnis.
ROOT = os.path.realpath(OPT.ordner or tempfile.mkdtemp(prefix='fw-leer-'))
NAME = os.path.basename(ROOT)
CHUNK = 60000
WRITES = {'PUT', 'DELETE', 'MKCOL', 'COPY', 'MOVE', 'PROPPATCH', 'LOCK'}

class Dav(BaseHTTPRequestHandler):
    protocol_version = 'HTTP/1.1'
    server_version = 'PJ-WebDAV'
    def log_message(self, *a): pass
    def address_string(self): return 'vm'
    def fs(self, url=None):
        p = unquote(urlsplit(url or self.path).path)
        if '\0' in p: return None
        full = os.path.normpath(os.path.join(ROOT, p.lstrip('/')))
        parent = os.path.realpath(os.path.dirname(full)) if full != ROOT else ROOT
        real = os.path.realpath(full)
        for x in (full, real) + ((parent,) if full != ROOT else ()):
            if x != ROOT and not x.startswith(ROOT + os.sep): return None
        return full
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
            while n:
                b = self.rfile.read(min(n, 1 << 20))
                if not b: raise ConnectionError
                n -= len(b); yield b
    def body(self): return b''.join(self.chunks())
    def handle_one_request(self):
        try: super().handle_one_request()
        except (ConnectionError, BrokenPipeError, ValueError): self.close_connection = True
    def guard(fn):
        def run(self):
            p = self.fs()
            if p is None or READONLY and self.command in WRITES: self.body(); return self.reply(403)
            try: return fn(self, p)
            except FileNotFoundError: return self.reply(404)
            except PermissionError: return self.reply(403)
            except OSError as e: return self.reply(507 if e.errno == 28 else 500)
        return run
    def do_OPTIONS(self):
        self.body()
        self.reply(200, extra=[('DAV', '1, 2'), ('MS-Author-Via', 'DAV'), ('Allow',
            'OPTIONS, GET, HEAD, PUT, DELETE, MKCOL, COPY, MOVE, PROPFIND, PROPPATCH, LOCK, UNLOCK')])
    def entry(self, p, href):
        st = os.stat(p); d = os.path.isdir(p)
        if d and not href.endswith('/'): href += '/'
        ct = time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime(getattr(st, 'st_birthtime', st.st_ctime)))
        x = '<D:response><D:href>%s</D:href><D:propstat><D:prop><D:displayname>%s</D:displayname>' % (
            escape(quote(href)), escape(NAME if p == ROOT else os.path.basename(p)))
        x += '<D:creationdate>%s</D:creationdate><D:getlastmodified>%s</D:getlastmodified>' % (ct, formatdate(st.st_mtime, usegmt=True))
        x += '<D:resourcetype><D:collection/></D:resourcetype>' if d else (
            '<D:resourcetype/><D:getcontentlength>%d</D:getcontentlength><D:getetag>"%x-%x"</D:getetag>' % (st.st_size, st.st_mtime_ns, st.st_size))
        if p == ROOT:
            v = os.statvfs(p)
            x += '<D:quota-available-bytes>%d</D:quota-available-bytes><D:quota-used-bytes>%d</D:quota-used-bytes>' % (
                v.f_bavail * v.f_frsize, (v.f_blocks - v.f_bavail) * v.f_frsize)
        return x + '<D:supportedlock><D:lockentry><D:lockscope><D:exclusive/></D:lockscope><D:locktype><D:write/></D:locktype></D:lockentry></D:supportedlock></D:prop><D:status>HTTP/1.1 200 OK</D:status></D:propstat></D:response>'
    @guard
    def do_PROPFIND(self, p):
        self.body(); base = unquote(urlsplit(self.path).path)
        out = [self.entry(p, base)]
        if os.path.isdir(p) and self.headers.get('Depth', '1') != '0':
            for n in sorted(os.listdir(p)):
                c = os.path.join(p, n); r = os.path.realpath(c)
                if not r.startswith(ROOT + os.sep): continue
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
            return self.reply(200, NAME.encode(), 'text/plain')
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
        if p == ROOT: return self.reply(403)
        self.remove(p); self.reply(204)
    def transfer(self, p, move):
        self.body(); q = self.fs(self.headers.get('Destination', ''))
        if q is None or ROOT in (p, q) or q.startswith(p + os.sep): return self.reply(403)
        os.stat(p)
        if not os.path.isdir(os.path.dirname(q)): return self.reply(409)
        ex = os.path.lexists(q)
        same = ex and os.path.samefile(p, q)
        if same and not move: return self.reply(403)
        if ex and not same:
            if self.headers.get('Overwrite', 'T').upper() == 'F': return self.reply(412)
            self.remove(q)
        if move: os.rename(p, q)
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
    """Zwischenablage: /.pj-clip, im Gast bedient von pjclip.exe. Text bleibt im Speicher."""
    def __init__(self):
        self.c, self.v, self.t, self.p = threading.Condition(), 0, b'', None
        exe = OPT.zwischenablage
        if exe and os.access(exe, os.X_OK):
            self.p = subprocess.Popen([exe], stdin=subprocess.PIPE, stdout=subprocess.PIPE)
            threading.Thread(target=self.read, daemon=True).start()
    def read(self):
        for l in self.p.stdout:
            with self.c: self.t = json.loads(l)['t'].encode(); self.v += 1; self.c.notify_all()
    def get(self, h):
        try: v = int(h.path.split('v=')[1])
        except (IndexError, ValueError): v = -1
        with self.c:
            if v >= 0: self.c.wait_for(lambda: self.v != v, 25)
            n, t = self.v, self.t
        ok = v >= 0 and n != v
        h.reply(200 if ok else 204, t if ok else b'', 'text/plain; charset=utf-8', [('X-V', str(n))])
    def put(self, h):
        b = h.body()
        if len(b) <= 1000000 and self.p:
            with self.c:
                self.p.stdin.write(json.dumps({'t': b.decode('utf-8', 'replace')}).encode() + b'\n'); self.p.stdin.flush()
        h.reply(204)

CLIP = Clip()
def clip_route(old, fn):
    def run(self):
        if self.path.split('?')[0] != '/.pj-clip': return old(self)
        if self.headers.get('X-PJ-Clip') != '1': self.body(); return self.reply(403)
        fn(self)
    return run
Dav.do_GET = clip_route(Dav.do_GET, CLIP.get)
Dav.do_PUT = clip_route(Dav.do_PUT, CLIP.put)

def main():
    s = socket.socket(socket.AF_UNIX)
    for _ in range(120):
        try: s.connect(SOCK); break
        except OSError: time.sleep(0.5)
    else: sys.exit('kein Socket')
    print('verbunden', flush=True)
    wl, clients = threading.Lock(), {}
    def send(cid, d):
        with wl: s.sendall(struct.pack('<qH', cid, len(d)) + d)
    def http(sock):
        try: Dav(sock, ('vm', 0), None)
        except Exception as e: print('http', repr(e), flush=True)
        finally:
            try: sock.shutdown(socket.SHUT_RDWR)
            except OSError: pass
            sock.close()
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
    print('VM beendet', flush=True)
main()
