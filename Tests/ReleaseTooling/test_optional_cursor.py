"""Exercise the real release gate through its provider checks with synthetic UI and preferences."""
from datetime import datetime, timedelta
import importlib.util
import json
from pathlib import Path
import plistlib
import re
import tempfile
import unittest
from unittest.mock import Mock, patch

SPEC = importlib.util.spec_from_file_location('gate', Path(__file__).resolve().parents[2] / 'scripts/release-gate.py')
gate = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(gate)


class SettingsReached(Exception):
    pass


class OptionalCursorTests(unittest.TestCase):
    def setUp(self):
        self.out = Path(self.enterContext(tempfile.TemporaryDirectory()))
        for folder in ('logs', 'shots', 'Limitaur.app/Contents'):
            (self.out / folder).mkdir(parents=True)
        (self.out / 'Limitaur.app/Contents/Info.plist').write_bytes(plistlib.dumps({'CFBundleIdentifier': gate.DOMAIN}))
        self.record = {'steps': []}
        self.config = []
        self.ui = Mock(shots=self.out / 'shots')
        self.ui.windows.return_value = []
        self.ui.wait.side_effect = self.wait_for_ui
        self.ui.keystroke.side_effect = self.keystroke
        self.enterContext(patch.multiple(gate, PENDING=self.out / 'backup', PENDING_ABSENT=self.out / 'absent',
                                         sh=self.shell, UI=Mock(return_value=self.ui), stop=Mock()))
        self.enterContext(patch.object(gate.subprocess, 'run', return_value=Mock(returncode=0)))
        self.launch = self.enterContext(patch.object(gate.subprocess, 'Popen', side_effect=self.launch_app))

    def shell(self, *args, **kwargs):
        if args[:2] == ('defaults', 'export') and args[-1] == '-':
            output = plistlib.dumps({'profiles': json.dumps(self.config)}).decode()
        else:
            output = 'true' if args[-1] == 'trusted' else ''
        if args[:2] in (('defaults', 'write'), ('defaults', 'delete')):
            self.assertNotIn('profiles', args)
        return Mock(returncode=0, stdout=output)

    def launch_app(self, args, **kwargs):
        kwargs['stdout'].close()
        Path(args[args.index('--stats') + 1]).write_text(json.dumps({name: {'ok': 0} for name in self.cards}))
        return Mock(pid=123)

    def wait_for_ui(self, what, probe, **kwargs):
        result = probe()
        if not result:
            raise gate.GateFailure(what)
        return result

    def keystroke(self, key, **kwargs):
        if key == 'r':
            Path(self.record['stats']).write_text(json.dumps({name: {'ok': 1} for name in self.cards}))
        if key == ',':
            raise SettingsReached()

    def exercise(self, config, bars, cards, missing=None, adjust=None):
        self.config = ([{'id': f'{name}-default', 'providerID': {'rawValue': name}, 'enabled': enabled, 'label': 'Demo'}
                        for name, enabled in config.items()] if isinstance(config, dict) else config)
        self.cards = cards
        reset = datetime.now().astimezone() + timedelta(days=1)
        absolute = reset.strftime('%A, %B %d, %Y at %I:%M:%S %p %Z')
        windows = [(name, 'Weekly' if name == 'claude' else 'Monthly spend', 20) for name in bars]
        if bars == ['claude']:
            windows.append(('claude', 'Monthly spend', 10))
        summary = [f"{name}, Demo, {metric}, {pct:.2f} percent, reset {reset:%m/%d/%y, %H:%M}, fresh"
                   for name, metric, pct in windows]
        help_lines = [f'{pct}%　{name.title()} · Demo · {metric}' + ('' if missing == 'hover' else ' — resets in 1d')
                      for name, metric, pct in windows]
        nodes = [{'role': 'AXMenuBarItem', 'subrole': 'AXMenuExtra', 'path': '0', 'frame': [0, 0, 55, 30],
                  'desc': '; '.join(summary), 'help': '\n'.join(help_lines)}, {'role': 'AXPopover', 'path': '1'}]
        for index, name in enumerate(cards):
            group = f'1.{index}'
            nodes.append({'role': 'AXGroup', 'path': group})
            fields = [('AXStaticText', 'value', name.title()), ('AXUnknown', 'desc', 'Healthy')]
            metrics = [('Weekly', 20), ('Monthly spend', 10)] if name == 'claude' else [('Monthly spend', 20)]
            countdown = '' if missing == 'clicked' else ', resets in 1d'
            fields.extend(('AXUnknown', 'desc', f'{metric}, {pct}%{countdown}, {absolute}') for metric, pct in metrics)
            fields.extend(('AXStaticText', 'value', row) for row in ('Spent this cycle: $1.00', 'Spend limit: $10.00'))
            for child, (role, field, value) in enumerate(fields):
                nodes.append({'role': role, 'path': f'{group}.{child}', field: value})
        if adjust:
            adjust(nodes)
        self.ui.tree.return_value = nodes
        gate.ui_pass(self.record, self.out, self.out / 'uihelper.swift')

    def test_cursor_disabled_or_absent_claude_reaches_settings(self):
        for config in ({'claude': True, 'cursor': False}, {'claude': True}):
            with self.subTest(config=config), self.assertRaises(SettingsReached):
                self.exercise(config, ['claude'], ['claude'])

    def test_missing_live_cursor_coverage_is_recorded(self):
        with self.assertRaises(SettingsReached):
            self.exercise({'claude': True}, ['claude'], ['claude'])
        omission = r'disabled|absent|skip|off|false|not |unavailable|omitted|without'
        evidence = json.dumps(self.record).lower()
        self.assertRegex(evidence, rf'cursor.{{0,75}}(?:{omission})|(?:{omission}).{{0,75}}cursor')

    def test_disabled_claude_blocks_before_launch(self):
        with self.assertRaisesRegex(gate.GateFailure, '(?i)claude'):
            self.exercise({'claude': False, 'cursor': True}, ['cursor'], ['cursor'])
        self.launch.assert_not_called()

    def test_enabled_cursor_missing_from_bars_fails(self):
        with self.assertRaises(gate.GateFailure):
            self.exercise({'claude': True, 'cursor': True}, ['claude'], ['claude', 'cursor'])
        self.launch.assert_called_once()

    def test_enabled_cursor_missing_from_cards_fails(self):
        with self.assertRaises(gate.GateFailure):
            self.exercise({'claude': True, 'cursor': True}, ['claude', 'cursor'], ['claude'])
        self.launch.assert_called_once()

    def test_both_enabled_reach_settings(self):
        providers = ['claude', 'cursor']
        with self.assertRaises(SettingsReached):
            self.exercise(dict.fromkeys(providers, True), providers, providers)

    def test_known_reset_requires_countdowns_on_both_surfaces(self):
        providers = ['claude', 'cursor']
        for surface in ('hover', 'clicked'):
            with self.subTest(surface=surface), self.assertRaises(gate.GateFailure):
                self.exercise(dict.fromkeys(providers, True), providers, providers, missing=surface)

    def test_unknown_resets_explicit_on_all_surfaces(self):
        def unknown(nodes):
            item = nodes[0]
            item['desc'] = re.sub(r'reset [^;]+?, fresh', 'reset unknown, fresh', item['desc'])
            item['help'] = item['help'].replace('resets in 1d', 'reset unknown')
            for node in nodes[1:]:
                if 'resets in' in node.get('desc', ''):
                    node['desc'] = node['desc'].split('resets in')[0] + 'reset unknown'

        with self.assertRaises(SettingsReached):
            self.exercise({'claude': True}, ['claude'], ['claude'], adjust=unknown)

    def test_known_resets_for_usage_below_half_percent(self):
        def low_usage(nodes):
            item = nodes[0]
            item['desc'] = re.sub(r'\d+\.00 percent', '0.25 percent', item['desc'])
            item['help'] = re.sub(r'^\d+%', '0.25%', item['help'], flags=re.MULTILINE)
            for node in nodes[1:]:
                if 'resets in' in node.get('desc', ''):
                    node['desc'] = re.sub(r'\d+%', '<1%', node['desc'])

        with self.assertRaises(SettingsReached):
            self.exercise({'claude': True}, ['claude'], ['claude'], adjust=low_usage)

    def test_another_window_cannot_supply_a_missing_countdown(self):
        providers = ['claude', 'cursor']
        for surface in ('hover', 'clicked'):
            def damage_cursor(nodes):
                if surface == 'hover':
                    lines = nodes[0]['help'].splitlines()
                    nodes[0]['help'] = '\n'.join(line.removesuffix(' — resets in 1d') if '　Cursor · ' in line
                                                 else line for line in lines)
                else:
                    for node in nodes:
                        if node['path'].startswith('1.1.') and 'resets in' in node.get('desc', ''):
                            node['desc'] = node['desc'].replace(', resets in 1d', '')

            with self.subTest(surface=surface), self.assertRaises(gate.GateFailure):
                self.exercise(dict.fromkeys(providers, True), providers, providers, adjust=damage_cursor)

    def test_secondary_claude_enables_live_checks_with_main_switch_off(self):
        config = [{'id': 'claude-default', 'providerID': {'rawValue': 'claude'}, 'enabled': False, 'label': 'Main'},
                  {'id': 'claude-extra', 'providerID': {'rawValue': 'claude'}, 'enabled': True, 'label': 'Demo'}]

        def settings_fixture(nodes):
            window = {'role': 'AXWindow', 'subrole': 'AXStandardWindow', 'path': '2',
                      'frame': [10, 10, 560, 350], 'title': 'General'}
            group = {'role': 'AXRadioGroup', 'title': 'Indicators', 'path': '2.0'}
            radios = [{'role': 'AXRadioButton', 'path': f'2.0.{i}'} for i in range(8)]
            providers = {'role': 'AXButton', 'title': 'Providers', 'path': '2.1'}
            add = {'role': 'AXButton', 'title': 'Add another account', 'path': '2.2.1'}
            saved_slots = nodes[0]['desc'].split('; ')
            def key(text, **kwargs):
                if text == ',':
                    nodes.extend([window, group, *radios, providers])
                else:
                    self.keystroke(text, **kwargs)
            def press(node):
                if node in radios:
                    count = radios.index(node) + 1
                    nodes[0]['frame'][2] = 24 * count + 5
                    nodes[0]['desc'] = '; '.join((saved_slots + ['unavailable slot'] * 8)[:count])
                elif node is providers:
                    window.update(title='Providers', frame=[10, 10, 560, 490])
                    nodes.extend([{'role': 'AXSwitch', 'title': name + ' enabled', 'value': 0, 'path': f'2.{i}'}
                                  for i, name in enumerate(('Claude', 'Cursor'), 3)])
                    nodes.extend([{'role': 'AXGroup', 'path': '2.2'},
                                  {'role': 'AXHeading', 'desc': 'Codex', 'path': '2.2.0'}, add])
                elif node is add:
                    raise SettingsReached()
            self.ui.keystroke.side_effect = key
            self.ui.press.side_effect = press

        with self.assertRaises(SettingsReached):
            self.exercise(config, ['claude'], ['claude'], adjust=settings_fixture)

    def test_each_selected_claude_window_requires_a_dropdown_reset_row(self):
        for absent in (False, True):
            def damage_weekly(nodes):
                weekly = next(node for node in nodes if node.get('desc', '').startswith('Weekly,'))
                if absent:
                    nodes.remove(weekly)
                else:
                    weekly['desc'] = 'Weekly, 20%'

            with self.subTest(row='absent' if absent else 'title and percent'):
                with self.assertRaisesRegex(gate.GateFailure, r'(?i)weekly|(?:slot|window) 1\b'):
                    self.exercise({'claude': True}, ['claude'], ['claude'], adjust=damage_weekly)
