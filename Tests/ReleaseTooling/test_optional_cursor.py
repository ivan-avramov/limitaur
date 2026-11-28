"""Exercise the real release gate through its provider checks with synthetic UI and preferences."""
from datetime import datetime, timedelta
import importlib.util
import json
from pathlib import Path
import plistlib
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

    def exercise(self, config, bars, cards, missing=None):
        self.config = [{'providerID': {'rawValue': name}, 'enabled': enabled, 'label': 'Demo'} for name, enabled in config.items()]
        self.cards = cards
        reset = datetime.now().astimezone() + timedelta(days=1)
        absolute = reset.strftime('%A, %B %d, %Y at %I:%M:%S %p %Z')
        windows = [(name, 'Weekly' if name == 'claude' else 'Monthly spend', 20) for name in bars]
        if bars == ['claude']:
            windows.append(('claude', 'Monthly spend', 10))
        summary = [f"{name}, Demo, {metric}, {pct:.2f} percent, reset {reset:%m/%d/%y, %H:%M}, fresh"
                   for name, metric, pct in windows]
        help_lines = [f'{name.title()}, Demo, {metric}, {pct:.2f}%' + ('' if missing == 'hover' else ', resets in 1d')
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
