"""Fensterwerk (PJ Labs): Kopie eines EPLAN-Projekts zum Nachschlagen. Liest eine Austauschdatei (.epj) in eine SQLite-Datei auf dem Mac.
Nur zum Lesen: Aenderungen am Projekt gehen immer ueber EPLAN."""
import hashlib, os, re, sqlite3, tempfile, time
from xml.parsers import expat

FORMAT = 1
FOLDER = os.path.expanduser('~/Library/Application Support/Fensterwerk/projekte')
ROWS, SECONDS = 500, 5
SCHEMA = '''CREATE TABLE info(name TEXT PRIMARY KEY, wert TEXT);
CREATE TABLE objekte(id TEXT PRIMARY KEY, art INTEGER, eltern TEXT, seite TEXT, bmk TEXT, x REAL, y REAL) WITHOUT ROWID;
CREATE TABLE werte(objekt TEXT, gruppe TEXT, nr INTEGER, idx INTEGER, wert TEXT);'''
VIEWS = '''CREATE INDEX werte_objekt ON werte(objekt, nr); CREATE INDEX werte_nr ON werte(nr, wert); CREATE INDEX objekte_bmk ON objekte(bmk); CREATE INDEX objekte_seite ON objekte(seite);
CREATE VIEW seiten AS SELECT id, bmk AS name, (SELECT wert FROM werte w WHERE w.objekt = o.id AND nr = 11011 LIMIT 1) AS beschreibung FROM objekte o WHERE art = 4;
CREATE VIEW geraete AS SELECT o.bmk, count(*) AS funktionen, group_concat(DISTINCT s.bmk) AS seiten FROM objekte o LEFT JOIN objekte s ON s.id = o.seite WHERE o.art <> 4 AND o.bmk <> '' GROUP BY o.bmk;'''
# Was der Nutzer sieht, steht in den P-Gruppen. Diese S-Gruppen tragen nur Zeichnung und Schrift.
DRAWING = {'S53x5', 'S54x505', 'S54x1432', 'S39x761', 'S40x1201', 'S61x183'}
LANGUAGE = re.compile(r'(?:^|;)([a-z?]{2}_[A-Z?]{2})@')

class Fehler(Exception): pass

def plain(s):
    """„de_DE@Motor;en_US@Motor;“ wird zu „Motor“: Deutsch vor sprachneutral vor der ersten Sprache."""
    if '@' not in s[:7]: return s
    p = LANGUAGE.split(s)
    if len(p) < 3 or p[0]: return s
    d = {}
    for k, x in zip(p[1::2], p[2::2]): d.setdefault(k, x[:-1] if x.endswith(';') else x)
    return d.get('de_DE') or d.get('??_??') or next(iter(d.values()))

def name_of(kind, v):
    """Kennzeichen aus den Einzelteilen: Anlage (1100), Ort (1200), dann Betriebsmittel (20013, 20014) oder Seite (11012)."""
    head = ''.join(sign + v[nr] for nr, sign in ((1100, '='), (1200, '+')) if v.get(nr))
    if kind == 4: return head + '/' + v.get(11012, '')
    own = v.get(20013, '') + v.get(20014, '')
    return head + '-' + own if own else ''

def load(source, target, info):
    """source: Datei (binaer lesbar). target: Pfad der neuen SQLite-Datei. Ersetzt eine alte erst, wenn alles gelesen ist."""
    os.makedirs(os.path.dirname(target), mode=0o700, exist_ok=True)
    fd, tmp = tempfile.mkstemp(dir=os.path.dirname(target), suffix='.neu'); os.close(fd)
    db = sqlite3.connect(tmp, isolation_level=None)
    try:
        db.executescript('PRAGMA journal_mode=OFF; PRAGMA synchronous=OFF;' + SCHEMA + 'BEGIN;')
        stack, objects, values, seen = [], [], [], {'root': False, 'n': 0}
        def flush():
            db.executemany('INSERT OR IGNORE INTO objekte VALUES (?,?,?,?,?,?,?)', objects); db.executemany('INSERT INTO werte VALUES (?,?,?,?,?)', values); objects.clear(); values.clear()
        def start(tag, a):
            if not seen['root']:
                if tag != 'EplanPxfRoot': raise Fehler('Das ist keine Austauschdatei von EPLAN.')
                seen['root'] = True; info['name'] = a.get('Name', ''); info['eplan'] = a.get('Version', ''); return
            head, rest = tag[0], tag[1:]
            if head == 'O' and rest.isdigit():
                seen['n'] += 1; key = a.get('A1') or '%s/?%d' % (rest, seen['n']); up = stack[-1] if stack else None
                stack.append({'id': key, 'art': int(rest), 'eltern': up and up['id'], 'seite': key if rest == '4' else up and up['seite'], 'namen': {}, 'x': None, 'y': None})
            elif stack and head == 'P' and rest.isdigit():
                o = stack[-1]
                for k, x in a.items():
                    nr, _, idx = k[1:].partition('_')
                    if k[0] != 'P' or not nr.isdigit() or x == '': continue
                    x = plain(x); nr = int(nr); values.append((o['id'], tag, nr, int(idx) if idx.isdigit() else 0, x))
                    # P150 ist das vollstaendige Kennzeichen, P144 nur das im Plan gezeigte.
                    if tag != 'P144': o['namen'][nr] = x
            elif stack and head == 'S':
                o = stack[-1]
                if tag == 'S40x1201' and o['x'] is None:
                    try: o['x'], o['y'] = map(float, a.get('A762', '').split('/'))
                    except ValueError: pass
                elif tag not in DRAWING: values.extend((o['id'], tag, int(k[1:]), 0, plain(x)) for k, x in a.items() if x != '' and k[1:].isdigit())
        def end(tag):
            if not (stack and tag[0] == 'O' and tag[1:].isdigit()): return
            o = stack.pop(); objects.append((o['id'], o['art'], o['eltern'], o['seite'], name_of(o['art'], o['namen']), o['x'], o['y']))
            if len(objects) > 5000 or len(values) > 50000: flush()
        def doctype(*_): raise Fehler('Die Datei enthält eine DTD und wird nicht gelesen.')
        p = expat.ParserCreate(); p.StartElementHandler, p.EndElementHandler, p.StartDoctypeDeclHandler = start, end, doctype; p.buffer_text = True
        try: p.ParseFile(source)
        except expat.ExpatError as e: raise Fehler('Die Austauschdatei ist beschädigt: %s' % e)
        flush(); info['format'] = FORMAT; info['gelesen'] = time.strftime('%Y-%m-%d %H:%M:%S')
        db.executemany('INSERT INTO info VALUES (?,?)', [(k, str(x)) for k, x in info.items()]); db.execute('COMMIT'); db.executescript(VIEWS + 'ANALYZE;'); db.close()
        os.chmod(tmp, 0o600); os.replace(tmp, target)
    except BaseException:
        db.close(); os.unlink(tmp); raise

def place(vm, project): return os.path.join(FOLDER, hashlib.sha256((vm + '\n' + project.lower()).encode()).hexdigest()[:24] + '.sqlite')

def info(path):
    try: db = sqlite3.connect('file:%s?mode=ro' % path.replace('%', '%25').replace('?', '%3f').replace('#', '%23'), uri=True)
    except sqlite3.Error: return None
    try: d = dict(db.execute('SELECT name, wert FROM info')); return d if d.get('format') == str(FORMAT) else None
    except sqlite3.Error: return None
    finally: db.close()

ALLOWED = {sqlite3.SQLITE_SELECT, sqlite3.SQLITE_READ, sqlite3.SQLITE_FUNCTION, getattr(sqlite3, 'SQLITE_RECURSIVE', 33)}
def ask(path, sql, args=()):
    """Nur Abfragen: Die Datei ist schreibgeschuetzt offen, andere Befehle lehnt SQLite ab. Bricht nach fuenf Sekunden ab."""
    db = sqlite3.connect('file:%s?mode=ro' % path.replace('%', '%25').replace('?', '%3f').replace('#', '%23'), uri=True)
    try:
        end = time.monotonic() + SECONDS; db.set_progress_handler(lambda: time.monotonic() > end, 20000)
        db.set_authorizer(lambda what, a, b, c, d: sqlite3.SQLITE_OK if what in ALLOWED and (b or '').lower() != 'load_extension' else sqlite3.SQLITE_DENY)
        c = db.execute(sql, args)
        if not c.description: raise Fehler('Nur Abfragen (SELECT) sind möglich.')
        rows = c.fetchmany(ROWS + 1); return [x[0] for x in c.description], rows[:ROWS], len(rows) > ROWS
    except sqlite3.Error as e: raise Fehler('Abfrage abgelehnt: %s' % ('zu langsam, bitte eingrenzen' if 'interrupted' in str(e) else e))
    finally: db.close()

FIND = '''SELECT o.bmk, s.bmk AS seite, w.nr AS eigenschaft, w.wert FROM objekte o LEFT JOIN objekte s ON s.id = o.seite LEFT JOIN werte w ON w.objekt = o.id AND w.wert LIKE ? ESCAPE '\\'
WHERE w.objekt IS NOT NULL OR o.bmk LIKE ? ESCAPE '\\' ORDER BY o.bmk, seite'''
def search(path, words):
    like = '%' + re.sub(r'([\\%_])', r'\\\1', words) + '%'; return ask(path, FIND, (like, like))
