#!/usr/bin/env python3
"""Check that every visible text exists in every offered language.

Needs only Python, so it runs in the cross build, on a Mac and on Linux.
scripts/test-localization adds the checks that need the Apple tools.
To offer another language, add its column to the catalogs, its
MainMenu.strings, its code to LANGUAGES, and its name in AppDelegate.m.
"""
import collections
import json
from pathlib import Path
import re
import sys
import xml.etree.ElementTree as ET

LANGUAGES = ('de',)
SOURCE = Path(__file__).resolve().parents[1]
APP = SOURCE / 'VirtualIntelMac'
LITERAL = r'@"((?:[^"\\\n]|\\.)*)"'
CALL = re.compile(r'VIMLocalized\(@"([^"\n]+)",\s*' + LITERAL + r'\)')
SPECIFIER = re.compile(r'%(?:(\d+)\$)?[-+ #0]*(?:\d+|\*)?(?:\.(?:\d+|\*))?(?:hh|ll|[hljztL])?([@diuoxXfFeEgGaAcCsSp%])')
# Properties that always show their text to the user.
VISIBLE = re.compile(
    r'(?:\.(?:messageText|informativeText|toolTip|placeholderString|prompt|label|title|accessibilityLabel|stringValue)\s*=\s*'
    r'|(?:labelWithString|wrappingLabelWithString|buttonWithTitle|checkboxWithTitle|radioButtonWithTitle|addButtonWithTitle|addItemWithTitle|initWithTitle):\s*'
    r')' + LITERAL)
# Product names, units and notation that read the same in every language.
NAMES = set('SATA AHCI ICH NVMe IDE VirtIO UUID BIOS UEFI OpenGL CPU HVDBT QEMU TCG MCP MAC DVD USB FPS '
            'Claude Fensterwerk Windows macOS Deutsch English exe true'.split())


# The app shows its own name. The original projects appear in the About window only, as arguments.
FORMER = re.compile(r'Chimera|Virtual ?Intel ?Mac', re.I)


def is_name(text):
    return all(word in NAMES for word in re.findall(r'[A-Za-zÄÖÜäöüß]{3,}', SPECIFIER.sub(' ', text)))


def arguments(text):
    result, index = collections.Counter(), 0
    for match in SPECIFIER.finditer(text):
        if match[2] == '%':
            continue
        index += 1
        result[int(match[1] or index), re.sub(r'^%\d+\$', '%', match[0])] += 1
    return result


def main():
    problems = []
    entries = {}
    for name in ('Localizable', 'InfoPlist', 'InstallerProgress'):
        for key, entry in json.loads((APP / f'{name}.xcstrings').read_text())['strings'].items():
            if entry.get('shouldTranslate') is False:
                continue
            values = {language: item['stringUnit']['value'] for language, item in entry['localizations'].items()}
            if name == 'Localizable':
                entries[key] = values['en']
            for language, value in values.items():
                if FORMER.search(value):
                    problems.append(f'{name}: {key} still shows the former name in {language}')
            for language in LANGUAGES:
                if not values.get(language):
                    problems.append(f'{name}: {key} has no {language} text')
                elif arguments(values['en']) != arguments(values[language]):
                    problems.append(f'{name}: {key} uses different placeholders in {language}')
            for language in values.keys() - {'en', *LANGUAGES}:
                problems.append(f'{name}: {key} contains {language}, which the app does not offer')
    used = set()
    for path in sorted(APP.glob('*.[mh]')):
        code = '\n'.join('' if line.startswith('#define VIMLocalized') else line for line in path.read_text().split('\n'))
        calls = CALL.findall(code)
        if len(calls) != len(re.findall(r'\bVIMLocalized\(', code)):
            problems.append(f'{path.name}: VIMLocalized needs a literal key and a literal English text')
        for key, fallback in calls:
            used.add(key)
            if key not in entries:
                problems.append(f'{path.name}: {key} is missing from the catalog')
            elif json.loads(f'"{fallback}"') != entries[key]:
                problems.append(f'{path.name}: {key} differs from the English catalog text')
        for match in VISIBLE.finditer(code):
            if not is_name(match[1]):
                line = code.count('\n', 0, match.start(1)) + 1
                problems.append(f'{path.name}:{line}: “{match[1]}” is not in the catalog')
    titles = {element.get('id'): element.get('title') for element in ET.parse(APP / 'Base.lproj/MainMenu.xib').iter()
              if element.tag in ('menu', 'menuItem') and element.get('title')}
    for language in LANGUAGES:
        menu = dict(re.findall(r'^"((?:[^"\\]|\\.)*)"\s*=\s*"((?:[^"\\]|\\.)*)";', (APP / f'{language}.lproj/MainMenu.strings').read_text(), re.M))
        for identifier, title in titles.items():
            if not menu.get(identifier + '.title') or not menu.get(title):
                problems.append(f'MainMenu: “{title}” has no {language} text')
    for problem in problems:
        print(problem, file=sys.stderr)
    if problems:
        return 1
    print(f'{len(entries)} texts are complete in: en, {", ".join(LANGUAGES)}. {len(entries.keys() - used)} catalog entries are not referenced by a literal key.')
    return 0


if __name__ == '__main__':
    sys.exit(main())
