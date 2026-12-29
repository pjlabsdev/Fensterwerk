#!/usr/bin/env python3
"""Prueft den MCP-Server ohne App, ohne VM und ohne Dialog. Aufruf: python3 Source/tests/test_fensterwerk_mcp.py"""
import base64, gzip, importlib.util, io, json, os, shutil, stat, subprocess, sys, tempfile, unittest
from pathlib import Path
from types import SimpleNamespace
from unittest import mock

SERVER = Path(__file__).resolve().parents[1] / 'pjlabs/fensterwerk_mcp.py'
spec = importlib.util.spec_from_file_location('fensterwerk_mcp', SERVER); m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
IDENTITY = {'SystemManufacturer': 'Dell Inc.', 'SystemProduct': 'OptiPlex 7050', 'SystemSerial': '5BT4N32',
            'SystemUUID': '4C4C4544-0042-3510-8054-B7C04F4E3332', 'DiskSerial': 'S3Z8NB0K', 'MACAddress': '18:66:DA:12:34:56',
            'CPUTemplate': 'Skylake-Client', 'CPUModel': 'Intel(R) Core(TM) i7-7700 CPU @ 3.60GHz', 'CPUID1EAX': '000906E9', 'CPUID1EBX': '04100800', 'CPUID1ECX': '7FFAFBBF', 'CPUID1EDX': 'BFEBFBFF'}


class Base(unittest.TestCase):
    def setUp(self):
        d = tempfile.TemporaryDirectory(); self.addCleanup(d.cleanup)
        self.rights = os.path.join(d.name, 'fw', 'rechte.json')
        config = dict({k: '' for k in IDENTITY}, CPUCount=4, MemoryMiB=4096, WindowsGPU='vga', DisplayResolution='', NetworkIsolated=True,
                      SharedFoldersEnabled=True, ClipboardSyncEnabled=True, DetachRoomEnabled=False, MCPAccess='ask')
        self.vm = {'id': 'VM-1', 'name': 'Test', 'guest': 'win10', 'running': False, 'fensterwerk': config}
        self.others = []
        self.sent, self.dialogs, self.answer = [], [], 'Einmal erlauben'
        for name, value in (('RIGHTS', self.rights), ('app_running', lambda: [m.APPS[0]]), ('debug', self.debug), ('beside', lambda path: True)):
            p = mock.patch.object(m, name, value); p.start(); self.addCleanup(p.stop)
        p = mock.patch.object(m.subprocess, 'run', self.dialog); p.start(); self.addCleanup(p.stop)

    def debug(self, req, t=30, app=None):
        self.sent.append(req)
        return {'ok': True, 'vms': [self.vm] + self.others} if req['op'] == 'list' else {'ok': True}

    def dialog(self, args, **kw):
        self.assertEqual(args[0], '/usr/bin/osascript'); self.dialogs.append(args[3:])
        a = self.answer if isinstance(self.answer, str) else self.answer.pop(0)
        return SimpleNamespace(stdout=a + '\n', returncode=0)

    def call(self, tool, **args):
        r = m.handle({'method': 'tools/call', 'params': {'name': tool, 'arguments': args}})
        return r.get('isError', False), r['content'][0]['text']

    def configured(self): return [r['settings'] for r in self.sent if r['op'] == 'configure']


class Server(Base):
    def test_identity_is_shown_confirmed_and_sent_unchanged(self):
        error, _ = self.call('vm_set_config', einstellungen=IDENTITY)
        self.assertFalse(error); self.assertEqual(self.configured(), [IDENTITY]); self.assertEqual(len(self.dialogs), 1)
        for value in IDENTITY.values(): self.assertIn(value, self.dialogs[0][0])

    def test_refusal_and_timeout_change_nothing(self):
        for self.answer in ('', 'timeout'):
            error, _ = self.call('vm_set_config', einstellungen=IDENTITY); self.assertTrue(error)
        self.assertEqual(self.configured(), []); self.assertFalse(os.path.exists(self.rights))

    def test_standing_right_covers_settings_of_this_vm_only(self):
        self.answer = ['Immer erlauben …', 'Nur das erlauben']; self.assertFalse(self.call('vm_set_config', einstellungen=IDENTITY)[0])
        self.assertEqual(json.loads(Path(self.rights).read_text()), {'VM-1': ['einstellen']})
        self.answer = ''; self.assertFalse(self.call('vm_set_config', einstellungen={'SystemSerial': 'X'})[0]); self.assertEqual(len(self.dialogs), 2)
        self.vm['id'] = 'VM-2'; self.assertTrue(self.call('vm_set_config', einstellungen={'SystemSerial': 'X'})[0])

    def test_everything_can_be_allowed_at_once(self):
        self.answer = ['Immer erlauben …', 'Alles erlauben']; self.assertFalse(self.call('vm_set_config', einstellungen=IDENTITY)[0])
        self.assertEqual(json.loads(Path(self.rights).read_text()), {'VM-1': sorted(m.KINDS)}); self.assertEqual(len(self.dialogs), 2)
        self.assertEqual(self.dialogs[1][1:], ['Ablehnen', 'Alles erlauben', 'Nur das erlauben'])
        for text in m.KINDS.values(): self.assertIn(text, self.dialogs[1][0])
        self.answer = ''
        for kind in m.KINDS: m.confirm(self.vm, kind, 'x')
        with self.assertRaises(m.Err): m.confirm(self.vm, 'netz', 'x')
        self.assertTrue(self.call('vm_set_config', einstellungen={'NetworkIsolated': False})[0])
        self.vm['id'] = 'VM-2'; self.assertTrue(self.call('vm_set_config', einstellungen={'SystemSerial': 'X'})[0])

    def test_backing_out_of_the_second_question_grants_nothing(self):
        for second in ('', 'timeout'):
            self.answer = ['Immer erlauben …', second]; self.assertTrue(self.call('vm_set_config', einstellungen=IDENTITY)[0])
        self.assertEqual(self.configured(), []); self.assertFalse(os.path.exists(self.rights))

    def test_opening_the_network_always_asks(self):
        m.grant(self.vm, ['einstellen']); self.answer = ''
        self.assertTrue(self.call('vm_set_config', einstellungen={'SystemSerial': 'X', 'NetworkIsolated': False})[0])
        self.assertEqual(self.dialogs[0][1:], ['Ablehnen', 'Einmal erlauben']); self.assertEqual(self.configured(), [])

    def test_rights_file_others_can_write_is_ignored(self):
        m.grant(self.vm, ['einstellen']); os.chmod(self.rights, stat.S_IRUSR | stat.S_IWUSR | stat.S_IWOTH); self.assertEqual(m.rights(), {})

    def test_access_levels(self):
        for level, may_read in (('off', False), ('read', True)):
            self.vm['fensterwerk']['MCPAccess'] = level
            self.assertTrue(self.call('vm_set_config', einstellungen=IDENTITY)[0]); self.assertEqual(self.call('vm_config')[0], not may_read)
        self.assertEqual((self.configured(), self.dialogs), ([], []))

    def test_copies_with_the_same_id_are_told_apart_by_place(self):
        self.vm['vm_bundle'] = '/a/Test.vintelmac'; self.others = [dict(self.vm, vm_bundle='/b/Test.vintelmac')]
        self.assertEqual([v['ort'] for v in json.loads(self.call('vm_list')[1])], ['/a/Test.vintelmac', '/b/Test.vintelmac'])
        for query in ({}, {'vm': 'Test'}, {'vm': 'VM-1'}):
            error, text = self.call('vm_set_config', einstellungen={'SystemSerial': 'X'}, **query); self.assertTrue(error); self.assertIn('/b/Test.vintelmac', text)
        self.assertEqual((self.configured(), self.dialogs), ([], []))
        self.assertFalse(self.call('vm_set_config', vm='/b/Test.vintelmac', einstellungen={'SystemSerial': 'X'})[0])
        self.assertEqual([r['vm'] for r in self.sent if r['op'] == 'configure'], ['/b/Test.vintelmac'])

    def test_unknown_keys_and_older_app_are_refused_before_asking(self):
        for key in ('MCPAccess', 'DiskBus', 'SharedFolders', 'Unsinn'): self.assertTrue(self.call('vm_set_config', einstellungen={key: 'x'})[0])
        del self.vm['fensterwerk']['SystemSerial']; error, text = self.call('vm_set_config', einstellungen={'SystemSerial': 'X'})
        self.assertTrue(error); self.assertIn('0.4', text); self.assertEqual((self.configured(), self.dialogs), ([], []))

    def test_description_still_works(self): self.assertFalse(self.call('vm_set_config', einstellungen={'Description': 'x'})[0])

    def test_config_shows_identity(self):
        self.vm['fensterwerk'].update(IDENTITY); shown = json.loads(self.call('vm_config')[1])
        self.assertEqual({k: shown[k] for k in IDENTITY}, IDENTITY)

    def test_app_and_server_allow_the_same_keys(self):
        folder = SERVER.parents[1] / 'VirtualIntelMac'
        body = (folder / 'VIMFensterwerk.m').read_text().split('VIMFWRemoteKeys(void) {')[1].split('\n}')[0]
        identity = (folder / 'VIMFWIdentity.h').read_text().split('VIMFWIdentityKeys(void) {')[1].split('\n}')[0]
        self.assertEqual(set(m.re.findall(r'@"(\w+)"', body + identity)), set(m.LABEL))


class Agent(Base):
    """Der Helfer in Windows ist hier eine Attrappe: Geprueft wird, was der Server ihm schickt und wovor er fragt."""
    def setUp(self):
        super().setUp(); self.vm['running'] = True; self.vm['session'] = {'qga_socket': '/tmp/fw/qga'}; self.asked = []; self.reply = {}
        for name, value in (('agent', self.agent), ('RECIPES', os.path.join(os.path.dirname(self.rights), 'rezepte.json')), ('t_shot', lambda a: [{'type': 'image', 'data': '', 'mimeType': 'image/jpeg'}])):
            p = mock.patch.object(m, name, value); p.start(); self.addCleanup(p.stop)

    def agent(self, vm, req, t=30, wait=None):
        self.asked.append(req)
        if req['op'] == 'ablauf': return dict({'schritte': [], 'fertig': True, 'ms': 1}, **self.reply)
        return dict({'ausgefuehrt': len(req.get('befehle', [])), 'fehler_anzahl': 0, 'ergebnisse': [], 'ms': 1}, **self.reply)

    def test_flow_is_shown_as_a_whole_before_it_starts(self):
        steps = [{'setze': 'Feld', 'wert': 'A1'}, {'druecke': 'OK'}]
        self.assertFalse(self.call('vm_ablauf', schritte=steps)[0]); self.assertEqual(self.asked[0]['schritte'], steps); self.assertEqual(len(self.dialogs), 1)
        for word in ('A1', 'OK'): self.assertIn(word, self.dialogs[0][0])
        self.answer = ''; self.assertTrue(self.call('vm_ablauf', schritte=steps)[0]); self.assertEqual(len(self.asked), 1)

    def test_commands_in_a_flow_need_their_own_right(self):
        self.answer = ['Einmal erlauben', '']; self.assertTrue(self.call('vm_ablauf', schritte=[{'druecke': 'OK'}, {'powershell': 'Get-Date'}])[0])
        self.assertEqual(len(self.dialogs), 2); self.assertEqual(self.asked, [])

    def test_unclear_steps_are_refused_before_asking(self):
        for steps in ([], [{'wert': 'x'}], [{'druecke': 'A', 'text': 'b'}], ['OK']): self.assertTrue(self.call('vm_ablauf', schritte=steps)[0])
        self.assertEqual((self.dialogs, self.asked), ([], []))

    def test_recipe_keeps_placeholders_and_refuses_missing_values(self):
        steps = [{'setze': 'Name', 'wert': '{name}'}, {'text': '{} {1}'}]
        self.assertFalse(self.call('vm_ablauf', schritte=steps, werte={'name': 'K1'}, speichern_als='Benennen')[0]); self.assertEqual(m.recipes(), {'Benennen': steps})
        self.assertFalse(self.call('vm_ablauf', rezept='Benennen', werte={'name': 'K2'})[0]); self.assertEqual(self.asked[1]['schritte'], [{'setze': 'Name', 'wert': 'K2'}, {'text': '{} {1}'}])
        error, text = self.call('vm_ablauf', rezept='Benennen'); self.assertTrue(error); self.assertIn('name', text); self.assertEqual(len(self.asked), 2)

    def test_stopped_flow_says_where_and_is_not_saved(self):
        self.reply = {'fertig': False, 'angehalten_bei': 2, 'grund': 'Maus bewegt'}
        r = m.handle({'method': 'tools/call', 'params': {'name': 'vm_ablauf', 'arguments': {'schritte': [{'text': 'a'}, {'text': 'b'}], 'speichern_als': 'X'}}})
        self.assertTrue(r['content'][0]['text'].startswith('Angehalten bei Schritt 2: Maus bewegt')); self.assertEqual(r['content'][1]['type'], 'image'); self.assertEqual(m.recipes(), {})

    def test_mass_change_backs_up_the_project_first(self):
        change = [{'aktion': 'XEsSetProjectPropertyAction', 'parameter': {'PropertyId': '{id}'}}]; rows = [{'id': i} for i in range(21)]
        self.assertTrue(self.call('eplan_befehle', befehle=change, zeilen=rows)[0]); self.assertEqual(self.asked, [])
        self.assertFalse(self.call('eplan_befehle', befehle=change, zeilen=rows, projekt='C:\\P\\A.elk')[0]); sent = self.asked[0]['befehle']
        self.assertEqual(len(sent), 22); self.assertEqual(sent[0]['aktion'], 'backup'); self.assertEqual(sent[0]['parameter']['DESTINATIONPATH'], 'C:\\P'); self.assertEqual(sent[21]['parameter']['PropertyId'], '20')
        self.assertFalse(self.call('eplan_befehle', befehle=change, zeilen=rows[:3], projekt='C:\\P\\A.elk')[0]); self.assertEqual(len(self.asked[1]['befehle']), 3)

    def test_single_command_that_changes_many_devices_backs_up_too(self):
        number = [{'aktion': 'renumber', 'parameter': {'TYPE': 'DEVICES', 'PROJECTNAME': 'C:\\P\\A.elk'}}]
        self.assertFalse(self.call('eplan_befehle', befehle=number, projekt='C:\\P\\A.elk')[0]); self.assertEqual([c['aktion'] for c in self.asked[0]['befehle']], ['backup', 'renumber'])
        self.call('eplan_befehle', befehle=number, projekt='C:\\P\\A.elk', sicherung=False); self.assertEqual(len(self.asked[1]['befehle']), 1)

    def test_loops_are_unrolled_and_values_read_on_the_way_stay_open(self):
        steps = [{'lies': 'Nr', 'als': 'nr'}, {'wiederhole': [{'setze': 'Feld', 'wert': '{x}-{nr}'}], 'zeilen': [{'x': 1}, {'x': 2}]}, {'wenn': {'wert': '{nr}', 'gleich': '5'}, 'dann': [{'druecke': '{knopf}'}]},
                 {'wiederhole': [{'tasten': 'tab'}], 'solange': {'nicht': {'element': 'Ende'}}}]
        error, text = self.call('vm_ablauf', schritte=steps); self.assertTrue(error); self.assertIn('knopf', text); self.assertEqual(self.dialogs, [])
        self.assertFalse(self.call('vm_ablauf', schritte=steps, werte={'knopf': 'OK'})[0]); sent = self.asked[0]['schritte']
        self.assertEqual(sent[1], {'runden': [[{'setze': 'Feld', 'wert': '1-{nr}'}], [{'setze': 'Feld', 'wert': '2-{nr}'}]]}); self.assertEqual(sent[2]['dann'], [{'druecke': 'OK'}]); self.assertEqual(sent[3]['hoechstens'], 100)
        self.assertEqual(m.missing(steps), ['knopf'])

    def test_unclear_conditions_and_loops_are_refused_before_asking(self):
        ok = [{'tasten': 'tab'}]; deep = ok
        for _ in range(7): deep = [{'wenn': {'element': 'A'}, 'dann': deep}]
        for step in ({'wenn': {'element': 'A'}}, {'wenn': {'unsinn': 1}, 'dann': ok}, {'wenn': {'nicht': {}}, 'dann': ok}, {'wiederhole': ok}, {'wiederhole': ok, 'zeilen': []}, {'wiederhole': ok, 'zeilen': [{}], 'solange': {'element': 'A'}},
                     {'text': 'a', 'als': 'b'}, {'wenn': {'element': 'A'}, 'dann': [{'unsinn': 1}]}, {'wiederhole': ok, 'zeilen': [{'a': 1}] * 2001}, deep[0]): self.assertTrue(self.call('vm_ablauf', schritte=[step])[0], step)
        self.assertEqual((self.dialogs, self.asked), ([], []))

    def test_changes_spread_over_a_loop_still_get_a_backup(self):
        def flow(n, **extra): return [{'wiederhole': [{'eplan': dict({'befehle': [{'aktion': 'XEsSetProjectPropertyAction', 'parameter': {'PropertyId': '{id}'}}], 'projekt': 'C:\\P\\A.elk'}, **extra)}], 'zeilen': [{'id': i} for i in range(n)]}]
        self.assertFalse(self.call('vm_ablauf', schritte=flow(21))[0]); rounds = self.asked[0]['schritte'][0]['runden']
        self.assertEqual([len(r[0]['eplan']['befehle']) for r in rounds], [2] + [1] * 20); self.assertEqual(rounds[0][0]['eplan']['befehle'][0]['aktion'], 'backup')
        self.assertFalse(self.call('vm_ablauf', schritte=flow(20))[0]); self.assertEqual(len(self.asked[1]['schritte'][0]['runden'][0][0]['eplan']['befehle']), 1)
        self.assertFalse(self.call('vm_ablauf', schritte=flow(21, sicherung=False))[0]); self.assertEqual(len(self.asked[2]['schritte'][0]['runden'][0][0]['eplan']['befehle']), 1)
        self.assertTrue(self.call('vm_ablauf', schritte=flow(21, projekt='{p}'), werte={'q': 1})[0]); self.assertEqual(len(self.asked), 3)

    def test_halted_flow_goes_on_from_a_step_with_its_values(self):
        self.reply = {'fertig': False, 'angehalten_bei': '2.runde3.1', 'grund': 'weg', 'werte': {'nr': '7'}, 'zustand': {'fenster': 'X', 'elemente': ['1 Button „OK“ @1,2']}}
        steps = [{'lies': 'A', 'als': 'nr'}, {'text': '{nr}'}]; error, text = self.call('vm_ablauf', schritte=steps)
        for word in ('ab_schritt=2', '"nr": "7"', 'von vorn', 'Button „OK“'): self.assertIn(word, text)
        self.reply = {}; self.assertFalse(self.call('vm_ablauf', schritte=steps, ab_schritt=2, werte={'nr': '7'})[0]); self.assertEqual((self.asked[1]['ab_schritt'], self.asked[1]['werte']), (2, {'nr': '7'}))
        for bad in (0, 3): self.assertTrue(self.call('vm_ablauf', schritte=steps, ab_schritt=bad)[0])

    def test_recipe_from_the_menu_asks_for_values_and_keeps_the_rights(self):
        m.save_recipe('Benennen', [{'setze': 'Name', 'wert': '{name}'}]); self.addCleanup(m.who.__setitem__, 0, 'Claude')
        self.answer = ['=K7', 'Einmal erlauben', '']; self.assertEqual(m.run_recipe('Benennen', 'VM-1'), 0)
        self.assertEqual(self.asked[0]['schritte'], [{'setze': 'Name', 'wert': 'K7'}]); self.assertIn('Der Ablauf „Benennen“ möchte', self.dialogs[1][0]); self.assertEqual(self.dialogs[2][0], 'gut')
        self.answer = ['=K7', '', '']; self.assertEqual(m.run_recipe('Benennen', 'VM-1'), 1); self.assertEqual(len(self.asked), 1); self.assertEqual(self.dialogs[-1][0], 'halt')
        self.answer = ['']; self.assertEqual(m.run_recipe('Benennen', 'VM-1'), 1); self.assertEqual(len(self.asked), 1)

    def test_reading_a_window_asks_nothing(self):
        self.reply = {'fenster': 'EPLAN', 'offen': ['EPLAN'], 'elemente': ['1 Button „OK“ @1,2']}
        error, text = self.call('vm_fenster_lesen'); self.assertFalse(error); self.assertIn('OK', text); self.assertEqual(self.dialogs, [])

    def test_powershell_as_user_goes_to_the_agent(self):
        self.reply = {'ausgabe': 'hallo'}; error, text = self.call('guest_powershell', skript='1', als='benutzer')
        self.assertFalse(error); self.assertIn('hallo', text); self.assertEqual(self.asked[0]['op'], 'powershell')


EPJ = """<?xml version="1.0" encoding="utf-8" ?>
<EplanPxfRoot Name="Probe" Type="Project" Version="2025.0.3">
 <O14 Build="1" A1="14/1"><P11 P10000="EPL"/>
  <O4 A1="4/2"><P11 P11011="en_US@Motor;de_DE@Motorabgang;" P11901_29="??_??@von 2;"/><P49 P1100="A" P1200="S1" P11012="1"/>
   <O17 A1="17/3"><S40x1201 A762="100/217.5"/><P11 P20011="Haupt@schalter"/><P144 P20013="Q" P20014="1"/><P150 P1100="A" P1200="S1" P20013="Q" P20014="1"/><S53x5 A4="1"><S54x505 A961="2"/></S53x5><S31x5 A5="Schutz"/></O17>
   <O17 A1="17/4"><P150 P1100="A" P1200="S1" P20013="Q" P20014="1"/></O17><O30 A1="30/5"/></O4></O14></EplanPxfRoot>"""


class LongCommands(Base):
    """Was der Dialog nicht ganz zeigt, muss vollstaendig danebenstehen."""
    def shown(self, detail, code=0):
        seen = []
        def beside(path): seen.append(Path(path).read_text(encoding='utf-8')); return not code
        with mock.patch.object(m, 'beside', beside): m.confirm(self.vm, 'powershell', 'etwas tun:', detail)
        return seen

    def test_long_or_tall_text_is_opened_in_full(self):
        for detail in ('a' * 900 + 'VERSTECKT' + 'b' * 900, 'harmlos' + '\n' * 60 + 'VERSTECKT'):
            self.assertEqual(self.shown(detail), [detail]); self.assertIn('gekürzt', str(self.dialogs[-1])); self.assertLess(str(self.dialogs[-1]).count('\\n'), 40)

    def test_short_text_stays_in_the_dialog(self):
        self.assertEqual(self.shown('Get-Date'), []); self.assertIn('Get-Date', str(self.dialogs[-1]))

    def test_nothing_runs_when_the_text_cannot_be_shown(self):
        with self.assertRaisesRegex(m.Err, 'nicht anzeigen'): self.shown('a' * 2000, 1)
        self.assertEqual(self.dialogs, [])


@unittest.skipUnless(shutil.which('mcs') and shutil.which('mono'), 'braucht Mono')
class ReadValues(unittest.TestCase):
    """Gelesene Werte in PowerShell-Schritten: die Funktion Script aus pjagent.cs, fuer sich uebersetzt."""
    def test_values_cannot_become_commands(self):
        s = (SERVER.parent / 'pjagent.cs').read_text(encoding='utf-8'); part = s[s.index('    static readonly Regex Plain'):s.index('    // Eine Bedingung ohne')]
        cases = [('C:\\Daten\\Plan 1.txt', 1), ('=A1+B2-K1', 1), ('', 1), ('100 €', 1), ('a - b', 1), ('-5', 1), ("x'; calc; '", 0), ('$(calc)', 0), ('a"b', 0), ('a’b', 0), ('a“b', 0), ('a`b', 0), ('a\nb', 0), ('a\n', 0), ('a;b', 0), ('a|b', 0), ('a&b', 0),
                 ('x -Recurse', 0), ('-Force', 0), ('{b}', 0), ('(1)', 0), ('@x', 0), ('#x', 0)]
        code = 'using System; using System.Linq; using System.Text; using System.Text.RegularExpressions; using Map = System.Collections.Generic.Dictionary<string, object>;\nclass Fehler : Exception { public Fehler(string s) : base(s) { } }\nclass T {\n' + part + '''
  static void Main() { string line; while ((line = Console.ReadLine()) != null) { var p = line.Split(' ').Select(x => Encoding.UTF8.GetString(Convert.FromBase64String(x.Substring(1)))).ToArray(); string r;
    try { r = "+" + Script(p[0], new Map { { "w", p[1] } }); } catch (Fehler e) { r = "!" + e.Message; } Console.WriteLine(Convert.ToBase64String(Encoding.UTF8.GetBytes(r))); } } }'''
        enc = lambda x: '.' + base64.b64encode(x.encode()).decode()
        with tempfile.TemporaryDirectory() as d:
            Path(d, 't.cs').write_text(code, encoding='utf-8'); subprocess.run(['mcs', '-langversion:5', '-out:' + d + '/t.exe', d + '/t.cs'], check=True, capture_output=True)
            ask = [("Get-Item '{w}' ${w}", v) for v, _ in cases] + [("Get-Item $werte['w']", "x'; calc; '$1"), ('Get-Date', "x'")]
            out = subprocess.run(['mono', d + '/t.exe'], input='\n'.join(enc(a) + ' ' + enc(b) for a, b in ask).encode(), check=True, capture_output=True).stdout.split()
        out = [base64.b64decode(x).decode() for x in out]
        for (v, ok), r in zip(cases, out): self.assertEqual(r, "+Get-Item '%s' ${w}" % v) if ok else self.assertTrue(r.startswith('!') and '$werte' in r, (v, r))
        self.assertEqual(out[-2], "+$werte=@{'w'=[Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('%s'))}\nGet-Item $werte['w']" % enc("x'; calc; '$1")[1:]); self.assertEqual(out[-1], '+Get-Date')


class Turn(unittest.TestCase):
    def test_second_claude_waits_for_the_first(self):
        with tempfile.TemporaryDirectory() as d:
            vm = {'session': {'qga_socket': d + '/qga'}}
            with m.turn(vm, 1):
                with self.assertRaisesRegex(m.Err, 'beschäftigt'):
                    with m.turn(vm, 0.05): pass
            with m.turn(vm, 0): pass


class Copy(Base):
    """Projektkopie: EPLAN und der Helfer sind Attrappen, die SQLite-Datei ist echt."""
    P = 'C:\\P\\A.elk'
    def setUp(self):
        super().setUp(); self.vm['running'] = True; self.vm['session'] = {'qga_socket': '/tmp/fw/qga'}; self.k = m.copy_module(); self.state, self.data, self.exports, self.gone = 'eins', EPJ.encode(), 0, []
        m.grant(self.vm, ['lesen', 'powershell'])
        for o, name, value in ((m, 'agent', self.agent), (self.k, 'FOLDER', os.path.join(os.path.dirname(self.rights), 'projekte'))):
            p = mock.patch.object(o, name, value); p.start(); self.addCleanup(p.stop)

    def agent(self, vm, req, t=30, wait=None):
        if req['op'] == 'stand': return {'stand': self.state, 'geaendert': '2026-12-28 20:00:00'}
        if req['op'] == 'eplan': self.exports += 1; return {'ausgefuehrt': 1, 'fehler_anzahl': 0, 'ergebnisse': []}
        if req['op'] == 'datei': b = self.data[req['ab']:req['ab'] + 100]; return {'daten': base64.b64encode(gzip.compress(b)).decode(), 'laenge': len(b), 'groesse': len(self.data)}
        self.gone.append(req['skript']); return {'ausgabe': ''}

    def test_first_question_reads_the_project_and_later_ones_do_not(self):
        error, text = self.call('eplan_daten', projekt=self.P, suche='haupt'); self.assertFalse(error, text); self.assertIn('=A+S1-Q1\t=A+S1/1\t20011\tHaupt@schalter', text)
        self.assertIn('=A+S1-Q1\t2\t=A+S1/1', self.call('eplan_daten', projekt=self.P, sql='SELECT * FROM geraete')[1]); self.assertIn('Motorabgang', self.call('eplan_daten', projekt=self.P, sql='SELECT * FROM seiten')[1])
        self.assertIn('100.0\t217.5', self.call('eplan_daten', projekt=self.P, sql="SELECT x, y FROM objekte WHERE id='17/3'")[1]); self.assertIn('Schutz', self.call('eplan_daten', projekt=self.P, suche='schutz')[1])
        self.assertEqual(self.exports, 1); self.assertEqual(len(self.gone), 1); self.assertEqual(stat.S_IMODE(os.stat(self.k.place('VM-1', self.P)).st_mode), 0o600)

    def test_changed_project_is_read_again_or_called_outdated(self):
        self.call('eplan_daten', projekt=self.P, suche='Q1'); self.state = 'zwei'; self.data = EPJ.replace('P20014="1"', 'P20014="9"').encode()
        self.assertIn('VERALTET', self.call('eplan_daten', projekt=self.P, suche='Q1', neu_lesen=False)[1]); self.assertEqual(self.exports, 1)
        text = self.call('eplan_daten', projekt=self.P, suche='-Q')[1]; self.assertIn('-Q9', text); self.assertNotIn('-Q1', text); self.assertNotIn('ACHTUNG', text); self.assertEqual(self.exports, 2)
        self.vm['running'] = False; self.assertIn('UNGEPRÜFT', self.call('eplan_daten', projekt=self.P, suche='-Q')[1]); self.assertEqual(self.exports, 2)

    def test_broken_file_keeps_the_old_copy_and_cleans_up(self):
        self.call('eplan_daten', projekt=self.P, suche='Q1'); self.state = 'zwei'
        for self.data in (b'<EplanPxfRoot><O4', b'<x/>', b'<!DOCTYPE x [<!ENTITY a "b">]><EplanPxfRoot/>'): self.assertTrue(self.call('eplan_daten', projekt=self.P, suche='Q1')[0])
        self.assertIn('-Q1', self.call('eplan_daten', projekt=self.P, suche='Q1', neu_lesen=False)[1]); self.assertEqual(os.listdir(self.k.FOLDER), [os.path.basename(self.k.place('VM-1', self.P))]); self.assertEqual(len(self.gone), 4)

    def test_only_queries_reach_the_copy(self):
        self.call('eplan_daten', projekt=self.P, suche='Q1'); before = Path(self.k.place('VM-1', self.P)).read_bytes()
        fremd = self.k.place('VM-1', self.P) + '.fremd'
        for sql in ('DELETE FROM werte', 'DROP TABLE werte', "ATTACH '%s' AS x" % fremd, 'PRAGMA user_version=5', "SELECT load_extension('x')", 'SELECT 1; SELECT 2', 'WITH RECURSIVE c(n) AS (SELECT 1 UNION ALL SELECT n+1 FROM c) SELECT count(*) FROM c'):
            with mock.patch.object(self.k, 'SECONDS', 0.2): self.assertTrue(self.call('eplan_daten', projekt=self.P, sql=sql)[0], sql)
        self.assertEqual(Path(self.k.place('VM-1', self.P)).read_bytes(), before); self.assertFalse(os.path.exists(fremd))

    def test_search_takes_wildcards_literally(self):
        self.call('eplan_daten', projekt=self.P, suche='Q1'); self.assertIn(' 0 Zeilen', self.call('eplan_daten', projekt=self.P, suche='%')[1]); self.assertIn(' 0 Zeilen', self.call('eplan_daten', projekt=self.P, suche="Q_'")[1])


class Protocol(unittest.TestCase):
    def test_stdio(self):
        lines = ['{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}', 'kaputt', '{"jsonrpc":"2.0","method":"notifications/initialized"}',
                 '{"jsonrpc":"2.0","id":2,"method":"tools/list"}', '{"jsonrpc":"2.0","id":3,"method":"gibtsnicht"}',
                 '{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"gibtsnicht"}}']
        p = subprocess.run([sys.executable, str(SERVER)], input='\n'.join(lines).encode(), capture_output=True, timeout=30)
        r = [json.loads(l) for l in p.stdout.splitlines()]
        self.assertEqual([x['id'] for x in r], [1, None, 2, 3, 4])
        self.assertEqual(r[0]['result']['serverInfo']['name'], 'fensterwerk'); self.assertEqual([x['error']['code'] for x in (r[1], r[3], r[4])], [-32700, -32601, -32602])
        tools = {t['name']: t for t in r[2]['result']['tools']}
        for key in IDENTITY: self.assertIn(key, tools['vm_set_config']['description'])

    def test_guide_names_only_what_exists_and_every_step_is_described(self):
        guide = m.handle({'method': 'initialize'})['instructions']; props = {k for _, d in m.TOOLS.values() for k in d['inputSchema']['properties']}
        for name in set(m.re.findall(r'\b(?:vm|guest|eplan)_\w+', guide)): self.assertIn(name, m.TOOLS)
        for name in ('rezepte_zeigen', 'rezept', 'werte', 'zeilen', 'als', 'ab_schritt', 'speichern_als', 'projekt'): self.assertIn(name, guide); self.assertIn(name, props)
        # Manche Programme schneiden Anleitung und Beschreibungen nach 2 KB ab.
        for t in [guide] + [d['description'] for _, d in m.TOOLS.values()]: self.assertLessEqual(len(t.encode()), 2048)
        for step in m.STEPS: self.assertIn('{"%s"' % step, m.TOOLS['vm_ablauf'][1]['description'])


if __name__ == '__main__': unittest.main()
