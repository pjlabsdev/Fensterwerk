#!/usr/bin/env python3
"""Prueft den MCP-Server ohne App, ohne VM und ohne Dialog. Aufruf: python3 Source/tests/test_fensterwerk_mcp.py"""
import importlib.util, json, os, stat, subprocess, sys, tempfile, unittest
from pathlib import Path
from types import SimpleNamespace
from unittest import mock

SERVER = Path(__file__).resolve().parents[1] / 'pjlabs/fensterwerk_mcp.py'
spec = importlib.util.spec_from_file_location('fensterwerk_mcp', SERVER); m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
IDENTITY = {'SystemManufacturer': 'Dell Inc.', 'SystemProduct': 'OptiPlex 7050', 'SystemSerial': '5BT4N32',
            'SystemUUID': '4C4C4544-0042-3510-8054-B7C04F4E3332', 'DiskSerial': 'S3Z8NB0K', 'MACAddress': '18:66:DA:12:34:56',
            'CPUTemplate': 'Skylake-Client', 'CPUModel': 'Intel(R) Core(TM) i7-7700 CPU @ 3.60GHz', 'CPUID1EAX': '000906E9', 'CPUID1EBX': '04100800', 'CPUID1ECX': '7FFAFBBF', 'CPUID1EDX': 'BFEBFBFF'}


class Server(unittest.TestCase):
    def setUp(self):
        d = tempfile.TemporaryDirectory(); self.addCleanup(d.cleanup)
        self.rights = os.path.join(d.name, 'fw', 'rechte.json')
        config = dict({k: '' for k in IDENTITY}, CPUCount=4, MemoryMiB=4096, WindowsGPU='vga', DisplayResolution='', NetworkIsolated=True,
                      DriveShareEnabled=False, TextClipboardEnabled=False, MCPAccess='ask')
        self.vm = {'id': 'VM-1', 'name': 'Test', 'guest': 'win10', 'running': False, 'fensterwerk': config}
        self.others = []
        self.sent, self.dialogs, self.answer = [], [], 'Einmal erlauben'
        for name, value in (('RIGHTS', self.rights), ('app_running', lambda: [m.APPS[0]]), ('debug', self.debug)):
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


if __name__ == '__main__': unittest.main()
