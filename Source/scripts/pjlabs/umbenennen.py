#!/usr/bin/env python3
"""Setzt Name, Bundle-ID und Projektlinks von Fensterwerk. Nach jeder Uebernahme aus dem
Ursprungsprojekt erneut ausfuehren; mehrfaches Ausfuehren schadet nicht."""
import pathlib, sys
ROOT = pathlib.Path(__file__).resolve().parents[3]
RULES = [('com.aotianneo.chimeravm', 'dev.pjlabs.fensterwerk'), ('ChimeraVM', 'Fensterwerk'),
         ('github.com/AotianNeo/VirtualIntelMacOnAppleSilicon', 'github.com/pjlabsdev/Fensterwerk')]
SKIP_DIRS = {'vendor', 'prebuilt', '.git', 'pjlabs', 'build', 'DerivedData'}
SKIP_FILES = {'README.md', 'LICENSE', 'HERKUNFT.md', 'benchmarks.svg'}
n = 0
for base in (ROOT / 'Source', ROOT / '.github', ROOT / 'docs'):
    for p in base.rglob('*'):
        if not p.is_file() or p.is_symlink() or p.name in SKIP_FILES or SKIP_DIRS & set(p.relative_to(ROOT).parts): continue
        try: s = p.read_bytes().decode('utf-8')
        except UnicodeDecodeError: continue
        t = s
        for a, b in RULES: t = t.replace(a, b)
        if t != s: p.write_bytes(t.encode('utf-8')); n += 1
print(n, 'Dateien angepasst')
