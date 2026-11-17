"""Regression coverage for Apple's ITMS-90208 bundle rejection."""
import contextlib
import io
from pathlib import Path
import plistlib
import struct
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from apple_bundle_versions import _binary_targets, bundle_versions, check_bundle_versions, version


def binary(minimum=(17, 0, 0), platform=2, legacy=False):
    packed = minimum[0] << 16 | minimum[1] << 8 | minimum[2]
    command = (struct.pack('<IIII', 0x25, 16, packed, 0) if legacy else
               struct.pack('<IIIIII', 0x32, 24, platform, packed, 0, 0))
    return struct.pack('<IIIIIIII', 0xfeedfacf, 0x100000c, 0, 6, 1, len(command), 0, 0) + command


def universal(*slices):
    offset = 8 + 20 * len(slices)
    entries = []
    for item in slices:
        entries.append(struct.pack('>IIIII', 0x100000c, 0, offset, len(item), 0))
        offset += len(item)
    return struct.pack('>II', 0xcafebabe, len(slices)) + b''.join(entries) + b''.join(slices)


class BundleVersionsTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.app = self.make_bundle('PageFlow.app', '17.0', (17, 0, 0))
        self.framework = self.make_bundle('PageFlow.app/Frameworks/onnxruntime.framework',
                                          '15.1', (17, 0, 0))
        self.frameworks = [(self.framework, 'com.microsoft.onnxruntime')]

    def make_bundle(self, name, declared, actual):
        folder = self.root / name
        folder.mkdir(parents=True, exist_ok=True)
        (folder / 'binary').write_bytes(binary(actual))
        with (folder / 'Info.plist').open('wb') as handle:
            plistlib.dump({'CFBundleExecutable': 'binary', 'MinimumOSVersion': declared,
                          'CFBundleIdentifier': 'com.microsoft.onnxruntime',
                          'OtherMetadata': 'preserved'}, handle)
        return folder

    def check(self, repair=False):
        with contextlib.redirect_stdout(io.StringIO()):
            return check_bundle_versions(self.app, self.frameworks, repair=repair)

    def test_90208_mismatch_is_rejected_before_upload(self):
        with self.assertRaisesRegex(RuntimeError, 'below its Mach-O'):
            self.check()

    def test_prepare_raises_plist_to_real_stub_requirement(self):
        original_binary = (self.framework / 'binary').read_bytes()
        self.assertEqual(self.check(repair=True), {self.framework})
        info, declared, actual = bundle_versions(self.framework)
        self.assertEqual((declared, actual), ((17, 0, 0), (17, 0, 0)))
        self.assertEqual(info['OtherMetadata'], 'preserved')
        self.assertEqual((self.framework / 'binary').read_bytes(), original_binary)
        self.assertEqual(self.check(), set())
        self.assertEqual(self.check(repair=True), set())

    def test_newer_binary_cannot_be_disguised_by_lowering_plist(self):
        (self.framework / 'binary').write_bytes(binary((18, 0, 0)))
        with self.assertRaisesRegex(RuntimeError, 'newer iOS than the application'):
            self.check(repair=True)
        self.assertEqual(bundle_versions(self.framework)[1], (15, 1, 0))

    def test_app_metadata_must_support_its_own_binary(self):
        (self.app / 'binary').write_bytes(binary((18, 0, 0)))
        with self.assertRaisesRegex(RuntimeError, 'Application binary'):
            self.check(repair=True)

    def test_every_universal_slice_is_checked(self):
        (self.framework / 'binary').write_bytes(universal(binary((15, 0, 0)), binary((18, 0, 0))))
        with self.assertRaisesRegex(RuntimeError, 'newer iOS than the application'):
            self.check(repair=True)

    def test_legacy_iphoneos_load_command_is_supported(self):
        self.assertEqual(_binary_targets(memoryview(binary((12, 4, 1), legacy=True))), [(12, 4, 1)])

    def test_simulator_binary_is_rejected(self):
        with self.assertRaisesRegex(ValueError, 'non-iOS'):
            _binary_targets(memoryview(binary(platform=7)))

    def test_corrupt_or_static_archive_binary_is_rejected(self):
        for data in [b'!<arch>\n', binary()[:-1], universal(binary())[:-1]]:
            with self.subTest(data=data[:4]):
                with self.assertRaises((ValueError, struct.error)):
                    _binary_targets(memoryview(data))

    def test_versions_use_integer_components(self):
        self.assertGreater(version('17.10'), version('17.9'))
        self.assertEqual(version('17'), version('17.0.0'))
        with self.assertRaises(ValueError):
            version('unknown')


if __name__ == '__main__':
    unittest.main()
