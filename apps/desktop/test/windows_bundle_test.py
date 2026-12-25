import importlib.util
from pathlib import Path
import struct
import tempfile
import unittest

spec = importlib.util.spec_from_file_location(
    "verify_windows_bundle", Path(__file__).parents[1] / "scripts" / "verify-windows-bundle.py"
)
checker = importlib.util.module_from_spec(spec)
spec.loader.exec_module(checker)


def write_pe(path, machine):
    path.parent.mkdir(parents=True, exist_ok=True)
    data = bytearray(128)
    data[:2] = b"MZ"
    struct.pack_into("<I", data, 0x3C, 64)
    data[64:68] = b"PE\0\0"
    struct.pack_into("<H", data, 68, machine)
    path.write_bytes(data)


class WindowsBundleTest(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        self.root = Path(self.directory.name)
        for name in checker.REQUIRED:
            write_pe(self.root / name, checker.MACHINES["arm64"])

    def test_native_arm64_bundle_and_nested_plugin(self):
        write_pe(self.root / "plugins" / "test.dll", checker.MACHINES["arm64"])
        report = checker.verify_bundle(self.root, "arm64")
        self.assertEqual(len(report), len(checker.REQUIRED) + 1)
        self.assertIn({"path": "plugins/test.dll", "architecture": "arm64"}, report)

    def test_rejects_x64_dependency_in_arm64_bundle(self):
        write_pe(self.root / "winsparkle.dll", checker.MACHINES["x64"])
        with self.assertRaisesRegex(ValueError, "Wrong architecture.*winsparkle"):
            checker.verify_bundle(self.root, "arm64")

    def test_rejects_missing_quickjs_runtime(self):
        (self.root / "ypm_qjs.dll").unlink()
        with self.assertRaisesRegex(ValueError, "missing ypm_qjs.dll"):
            checker.verify_bundle(self.root, "arm64")

    def test_rejects_corrupt_binary(self):
        (self.root / "sonara.exe").write_bytes(b"MZ")
        with self.assertRaisesRegex(ValueError, "Truncated DOS header"):
            checker.verify_bundle(self.root, "arm64")

    def test_accepts_native_x64_bundle(self):
        for name in checker.REQUIRED:
            write_pe(self.root / name, checker.MACHINES["x64"])
        self.assertTrue(checker.verify_bundle(self.root, "x64"))


if __name__ == "__main__":
    unittest.main()
