#!/usr/bin/env python3
"""Exercise the actual ZIP preflight with its own interpreter; never extract/sign a ZIP."""
import hashlib
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest
import warnings
import zipfile

ROOT = Path(__file__).resolve().parents[1]
PREFLIGHT = (ROOT / 'Tests/VerifyDistribution.sh').read_text().split("<<'PY'\n", 1)[1].split('\nPY\n', 1)[0]
BINARY = 'DockLock.app/Contents/MacOS/DockLock'

class DistributionValidationTests(unittest.TestCase):
    def verify(self, *, entries=None, change=None, raw_status=None, expected=True):
        for optimize in ('0', '1'):
            with self.subTest(optimize=optimize), tempfile.TemporaryDirectory(prefix='docklock-validation-') as temp:
                directory = Path(temp)
                archive = directory / 'DockLock-1.2.1.zip'
                with warnings.catch_warnings():
                    warnings.simplefilter('ignore', UserWarning)
                    with zipfile.ZipFile(archive, 'w') as package:
                        for entry in entries if entries is not None else [BINARY]:
                            package.writestr(entry, b'fixture-not-executable')
                state = dict(version='1.2.1', stage='complete', signed=True, hardenedRuntime=True,
                             notarized=True, stapled=True, package=archive.name,
                             sha256=hashlib.sha256(archive.read_bytes()).hexdigest())
                if change:
                    change(state)
                (directory / 'release-status.json').write_text(raw_status if raw_status is not None else json.dumps(state))
                environment = os.environ.copy()
                environment['PYTHONOPTIMIZE'] = optimize
                result = subprocess.run(['/usr/bin/python3', '-', str(archive)], input=PREFLIGHT,
                                        text=True, capture_output=True, env=environment)
                if expected:
                    self.assertEqual(result.returncode, 0, result.stderr)
                    self.assertIn('PASS:', result.stdout)
                else:
                    self.assertNotEqual(result.returncode, 0, 'Invalid package accepted: ' + result.stdout)
                    self.assertNotIn('PASS:', result.stdout)

    def test_valid_package(self):
        self.verify(entries=[BINARY, 'DockLock.app/Contents/Resources/'])
    def test_incomplete_stage(self):
        self.verify(change=lambda s: s.update(stage='building'), expected=False)
    def test_all_release_flags_must_be_true(self):
        for flag in ('signed', 'hardenedRuntime', 'notarized', 'stapled'):
            with self.subTest(flag=flag):
                self.verify(change=lambda s: s.update({flag: False}), expected=False)
    def test_truthy_non_boolean_flags_rejected(self):
        for flag in ('signed', 'hardenedRuntime', 'notarized', 'stapled'):
            with self.subTest(flag=flag):
                self.verify(change=lambda s: s.update({flag: 'false'}), expected=False)
    def test_wrong_package_name(self):
        self.verify(change=lambda s: s.update(package='another.zip'), expected=False)
    def test_wrong_hash(self):
        self.verify(change=lambda s: s.update(sha256='0' * 64), expected=False)
    def test_duplicate_archive_entries(self):
        self.verify(entries=[BINARY, BINARY], expected=False)
    def test_absolute_archive_path(self):
        self.verify(entries=[BINARY, '/tmp/outside'], expected=False)
    def test_parent_traversal(self):
        self.verify(entries=[BINARY, 'DockLock.app/../../outside'], expected=False)
    def test_missing_executable(self):
        self.verify(entries=['DockLock.app/Contents/Info.plist'], expected=False)
    def test_missing_status_field(self):
        self.verify(change=lambda s: s.pop('notarized'), expected=False)
    def test_invalid_status_json(self):
        self.verify(raw_status='{broken', expected=False)
    def test_non_object_status(self):
        self.verify(raw_status='[]', expected=False)

if __name__ == '__main__':
    unittest.main(verbosity=2)
