"""End-to-end tests for the native Sonara Liquid Glass Windows installer."""

import hashlib
import json
import os
import shutil
import struct
import subprocess
import tempfile
import unittest
import winreg
from pathlib import Path

DESKTOP_ROOT = Path(__file__).parents[1]
INSTALLER_BUILD = DESKTOP_ROOT / "build" / "windows" / "installer" / "x64" / "Release"
STUB_EXE = INSTALLER_BUILD / "SonaraSetupStub.exe"
PACKER_EXE = INSTALLER_BUILD / "sonara_installer_packer.exe"
BUILD_SCRIPT = DESKTOP_ROOT / "scripts" / "build-installer.ps1"

APP_ID = "{B7A8E4D2-3C91-4F6E-9A25-8D41F2C6E901}"
MAGIC = b"SNRAINST"
FOOTER_FMT = "<8sIIQQQQ"
FOOTER_SIZE = struct.calcsize(FOOTER_FMT)


def sandbox_key_suffix(sandbox_root: Path) -> str:
    name = sandbox_root.name or "default"
    h = 14695981039346656037
    for ch in str(sandbox_root).lower():
        h ^= ord(ch)
        h = (h * 1099511628211) & 0xFFFFFFFFFFFFFFFF
    return f"{name}-{h:016x}"


def delete_reg_tree(root, subkey: str) -> None:
    try:
        with winreg.OpenKey(root, subkey, 0, winreg.KEY_ALL_ACCESS) as key:
            while True:
                try:
                    child = winreg.EnumKey(key, 0)
                except OSError:
                    break
                delete_reg_tree(root, f"{subkey}\\{child}")
        winreg.DeleteKey(root, subkey)
    except FileNotFoundError:
        pass


def reg_key_exists(root, subkey: str) -> bool:
    try:
        with winreg.OpenKey(root, subkey, 0, winreg.KEY_READ):
            return True
    except FileNotFoundError:
        return False


def read_reg_value(root, subkey: str, name: str):
    with winreg.OpenKey(root, subkey, 0, winreg.KEY_READ) as key:
        return winreg.QueryValueEx(key, name)[0]


def write_reg_value(root, subkey: str, name: str, value: str) -> None:
    with winreg.CreateKey(root, subkey) as key:
        winreg.SetValueEx(key, name, 0, winreg.REG_SZ, value)


def make_mock_bundle(bundle_dir: Path) -> dict[str, bytes]:
    files = {
        "Sonara.exe": b"MZ-MOCK-SONARA-EXE-" + b"A" * 4096,
        "SonaraUpdater.exe": b"MZ-MOCK-UPDATER-EXE-" + b"B" * 1024,
        "flutter_windows.dll": b"MZ-MOCK-FLUTTER-DLL-" + b"C" * 8192,
        "libmpv-2.dll": b"MZ-MOCK-LIBMPV-DLL-" + b"D" * 4096,
        "data/app.so": b"ELF-OR-SO-DATA-" + os.urandom(2048),
        "data/icudtl.dat": b"ICUDTL-" + b"E" * 2048,
        "data/flutter_assets/assets/app_icon.png": b"\x89PNG\r\n\x1a\nMOCKICON",
        "data/flutter_assets/FontManifest.json": b"[]",
    }
    for rel, content in files.items():
        target = bundle_dir / rel
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(content)
    # Legacy binary that packer must exclude.
    (bundle_dir / "YesPlayMusic.exe").write_bytes(b"LEGACY-EXE-SHOULD-BE-EXCLUDED")
    (bundle_dir / "unins000.exe").write_bytes(b"LEGACY-UNINS-SHOULD-BE-EXCLUDED")
    (bundle_dir / "unins000.dat").write_bytes(b"LEGACY-DAT-SHOULD-BE-EXCLUDED")
    return files


def read_footer_and_meta(setup_exe: Path):
    data = setup_exe.read_bytes()
    footer_raw = data[-FOOTER_SIZE:]
    magic, fmt_ver, flags, payload_off, payload_sz, meta_off, meta_sz = struct.unpack(
        FOOTER_FMT, footer_raw
    )
    meta = json.loads(data[meta_off : meta_off + meta_sz].decode("utf-8"))
    return {
        "magic": magic,
        "formatVersion": fmt_ver,
        "flags": flags,
        "payloadOffset": payload_off,
        "payloadSize": payload_sz,
        "metaOffset": meta_off,
        "metaSize": meta_sz,
        "payloadBytes": data[payload_off : payload_off + payload_sz],
        "meta": meta,
    }


def ensure_built() -> None:
    if STUB_EXE.is_file() and PACKER_EXE.is_file():
        return
    subprocess.run(
        [
            "powershell",
            "-ExecutionPolicy",
            "Bypass",
            "-File",
            str(BUILD_SCRIPT),
            "-Arch",
            "x64",
        ],
        check=True,
    )


class WindowsNativeInstallerTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        ensure_built()
        cls.tmp = tempfile.TemporaryDirectory(prefix="sonara-inst-test-")
        cls.root = Path(cls.tmp.name)
        cls.bundle_dir = cls.root / "bundle"
        cls.expected_files = make_mock_bundle(cls.bundle_dir)
        cls.setup_exe = cls.root / "Sonara-9.9.9-windows-x64-setup.exe"
        proc = subprocess.run(
            [
                str(PACKER_EXE),
                "--stub",
                str(STUB_EXE),
                "--source",
                str(cls.bundle_dir),
                "--output",
                str(cls.setup_exe),
                "--version",
                "9.9.9",
                "--arch",
                "x64",
            ],
            capture_output=True,
            text=True,
        )
        assert proc.returncode == 0, f"packer failed: {proc.stderr}"

    @classmethod
    def tearDownClass(cls) -> None:
        cls.tmp.cleanup()

    def _new_sandbox(self):
        sb = Path(tempfile.mkdtemp(prefix="sonara-sb-"))
        suffix = sandbox_key_suffix(sb)
        reg_root = f"Software\\SonaraInstallerTest\\{suffix}"
        env = os.environ.copy()
        env["SONARA_INSTALLER_TEST_SANDBOX"] = str(sb)

        def cleanup():
            delete_reg_tree(winreg.HKEY_CURRENT_USER, reg_root)
            shutil.rmtree(sb, ignore_errors=True)

        self.addCleanup(cleanup)
        return sb, reg_root, env

    def test_01_packer_footer_pe_and_sha256(self):
        info = read_footer_and_meta(self.setup_exe)
        self.assertEqual(info["magic"], MAGIC)
        self.assertEqual(info["formatVersion"], 1)
        self.assertEqual(info["payloadOffset"], STUB_EXE.stat().st_size)
        self.assertEqual(info["meta"]["version"], "9.9.9")
        self.assertEqual(info["meta"]["arch"], "x64")
        self.assertEqual(info["meta"]["appId"], APP_ID)
        self.assertEqual(info["meta"]["fileCount"], len(self.expected_files))
        digest = hashlib.sha256(info["payloadBytes"]).hexdigest()
        self.assertEqual(info["meta"]["payloadSha256"], digest)
        # Verify PE header of stub executable.
        self.assertTrue(self.setup_exe.read_bytes().startswith(b"MZ"))

    def test_02_silent_install_verifies_files_and_registry(self):
        sb, reg_root, env = self._new_sandbox()
        target = sb / "InstallDir"
        res = subprocess.run(
            [str(self.setup_exe), "/SILENT", f"/DIR={target}", "/CURRENTUSER"],
            env=env,
            capture_output=True,
            text=True,
            timeout=30,
        )
        self.assertEqual(res.returncode, 0, res.stderr)

        for rel, content in self.expected_files.items():
            installed = target / rel
            self.assertTrue(installed.is_file(), f"Missing {rel}")
            self.assertEqual(installed.read_bytes(), content, f"Mismatch in {rel}")

        # Legacy files must never be packed or installed.
        self.assertFalse((target / "YesPlayMusic.exe").exists())
        self.assertFalse((target / "unins000.exe").exists())
        self.assertFalse((target / "unins000.dat").exists())

        # Uninstaller must be pure stub size (far smaller than full installer).
        uninst = target / "SonaraUninstall.exe"
        self.assertTrue(uninst.is_file())
        self.assertEqual(uninst.stat().st_size, STUB_EXE.stat().st_size)

        # Shortcut created inside sandbox with valid Windows Shell Link header.
        shortcut = sb / "shortcuts" / "user_programs" / "Sonara.lnk"
        self.assertTrue(shortcut.is_file())
        lnk_bytes = shortcut.read_bytes()
        self.assertGreater(len(lnk_bytes), 100)
        self.assertEqual(lnk_bytes[:4], b"\x4c\x00\x00\x00")

        # Sandbox uninstall registry populated.
        arp = f"{reg_root}\\Uninstall\\{APP_ID}"
        self.assertTrue(reg_key_exists(winreg.HKEY_CURRENT_USER, arp))
        self.assertEqual(read_reg_value(winreg.HKEY_CURRENT_USER, arp, "DisplayVersion"), "9.9.9")
        self.assertEqual(read_reg_value(winreg.HKEY_CURRENT_USER, arp, "InstallLocation"), str(target))

        # Firewall rules logged inside sandbox (never mutates host firewall).
        fw_log = (sb / "firewall.log").read_text(encoding="utf-8")
        self.assertIn("Sonara Connect TCP", fw_log)
        self.assertIn("Sonara Connect UDP", fw_log)
        self.assertIn("Sonara Connect mDNS", fw_log)

    def test_03_upgrade_from_legacy_inno_setup(self):
        sb, reg_root, env = self._new_sandbox()
        target = sb / "LegacyInstall"
        target.mkdir(parents=True)
        (target / "YesPlayMusic.exe").write_bytes(b"OLD")
        (target / "unins000.exe").write_bytes(b"OLD")
        (target / "unins000.dat").write_bytes(b"OLD")

        old_arp = f"{reg_root}\\Uninstall\\{APP_ID}_is1"
        write_reg_value(winreg.HKEY_CURRENT_USER, old_arp, "InstallLocation", str(target))
        write_reg_value(winreg.HKEY_CURRENT_USER, old_arp, "DisplayVersion", "1.6.0")

        run_key = f"{reg_root}\\Run"
        old_cmd = f'"{target / "YesPlayMusic.exe"}" --minimized'
        write_reg_value(winreg.HKEY_CURRENT_USER, run_key, "MusicPlayerNext", old_cmd)

        legacy_lnk = sb / "shortcuts" / "user_programs" / "MusicPlayerNext.lnk"
        legacy_lnk.parent.mkdir(parents=True, exist_ok=True)
        legacy_lnk.write_bytes(b"OLD-LNK")

        res = subprocess.run(
            [str(self.setup_exe), "/SILENT", "/SP-"],
            env=env,
            timeout=30,
        )
        self.assertEqual(res.returncode, 0)

        # Legacy files & Inno key cleaned up.
        self.assertFalse((target / "YesPlayMusic.exe").exists())
        self.assertFalse((target / "unins000.exe").exists())
        self.assertFalse((target / "unins000.dat").exists())
        self.assertFalse(legacy_lnk.exists())
        self.assertFalse(reg_key_exists(winreg.HKEY_CURRENT_USER, old_arp))

        # AutoStart migrated with --minimized preserved.
        new_cmd = read_reg_value(winreg.HKEY_CURRENT_USER, run_key, "Sonara")
        self.assertEqual(new_cmd, f'"{target / "Sonara.exe"}" --minimized')

        # New files and new uninstall key exist.
        self.assertTrue((target / "Sonara.exe").is_file())
        self.assertTrue((target / "SonaraUninstall.exe").is_file())
        self.assertTrue(reg_key_exists(winreg.HKEY_CURRENT_USER, f"{reg_root}\\Uninstall\\{APP_ID}"))

    def test_04_silent_uninstall_preserves_user_data_by_default(self):
        sb, reg_root, env = self._new_sandbox()
        target = sb / "App"
        data_dir = sb / "appdata" / "Sonara"
        data_dir.mkdir(parents=True)
        (data_dir / "prefs.json").write_text('{"theme":"liquid"}', encoding="utf-8")

        subprocess.run(
            [str(self.setup_exe), "/SILENT", f"/DIR={target}", "/CURRENTUSER"],
            env=env,
            check=True,
            timeout=30,
        )
        uninst = target / "SonaraUninstall.exe"
        # Invoke with --uninstall-target from a temp copy to simulate synchronous completion.
        tmp_uninst = sb / "run_uninst.exe"
        shutil.copy2(uninst, tmp_uninst)
        res = subprocess.run(
            [str(tmp_uninst), f"--uninstall-target={target}", "/SILENT"],
            env=env,
            timeout=30,
        )
        self.assertEqual(res.returncode, 0)
        self.assertFalse(target.exists())
        self.assertFalse((sb / "shortcuts" / "user_programs" / "Sonara.lnk").exists())
        self.assertFalse(reg_key_exists(winreg.HKEY_CURRENT_USER, f"{reg_root}\\Uninstall\\{APP_ID}"))
        # User data MUST remain intact.
        self.assertTrue((data_dir / "prefs.json").is_file())

    def test_05_silent_uninstall_purge_data_removes_user_data(self):
        sb, reg_root, env = self._new_sandbox()
        target = sb / "AppPurge"
        data_dir = sb / "appdata" / "Sonara"
        data_dir.mkdir(parents=True)
        (data_dir / "prefs.json").write_text('{"purge":true}', encoding="utf-8")

        subprocess.run(
            [str(self.setup_exe), "/SILENT", f"/DIR={target}", "/CURRENTUSER"],
            env=env,
            check=True,
            timeout=30,
        )
        tmp_uninst = sb / "run_uninst_purge.exe"
        shutil.copy2(target / "SonaraUninstall.exe", tmp_uninst)
        res = subprocess.run(
            [str(tmp_uninst), f"--uninstall-target={target}", "/SILENT", "/PURGE-DATA"],
            env=env,
            timeout=30,
        )
        self.assertEqual(res.returncode, 0)
        self.assertFalse(target.exists())
        self.assertFalse(data_dir.exists())

    def test_06_tampered_payload_is_rejected(self):
        sb, reg_root, env = self._new_sandbox()
        tampered = sb / "tampered-setup.exe"
        raw = bytearray(self.setup_exe.read_bytes())
        info = read_footer_and_meta(self.setup_exe)
        flip_pos = info["payloadOffset"] + 16
        raw[flip_pos] ^= 0xFF
        tampered.write_bytes(raw)

        target = sb / "ShouldNotExist"
        res = subprocess.run(
            [str(tampered), "/SILENT", f"/DIR={target}", "/CURRENTUSER"],
            env=env,
            timeout=30,
        )
        self.assertNotEqual(res.returncode, 0)
        self.assertFalse((target / "Sonara.exe").exists())

    def test_07_stub_has_no_dynamic_vcruntime_dependency(self):
        raw = STUB_EXE.read_bytes().lower()
        self.assertNotIn(b"vcruntime140.dll", raw)
        self.assertNotIn(b"msvcp140.dll", raw)

    def test_08_legacy_musicplayernext_dir_migrates_to_sonara(self):
        sb, reg_root, env = self._new_sandbox()
        legacy_dir = sb / "ProgramFiles" / "MusicPlayerNext"
        expected_dir = sb / "ProgramFiles" / "Sonara"
        legacy_dir.mkdir(parents=True)

        arp = f"{reg_root}\\Uninstall\\{APP_ID}"
        old_arp = f"{reg_root}\\Uninstall\\{APP_ID}_is1"
        write_reg_value(winreg.HKEY_CURRENT_USER, arp, "InstallLocation", str(legacy_dir))
        write_reg_value(winreg.HKEY_CURRENT_USER, arp, "DisplayVersion", "1.7.7")
        write_reg_value(winreg.HKEY_CURRENT_USER, old_arp, "InstallLocation", str(legacy_dir))
        write_reg_value(winreg.HKEY_CURRENT_USER, old_arp, "DisplayVersion", "1.7.4")

        run_key = f"{reg_root}\\Run"
        write_reg_value(
            winreg.HKEY_CURRENT_USER,
            run_key,
            "MusicPlayerNext",
            f'"{legacy_dir / "YesPlayMusic.exe"}" --minimized',
        )

        res = subprocess.run(
            [str(self.setup_exe), "/SILENT", "/SP-"],
            env=env,
            timeout=30,
        )
        self.assertEqual(res.returncode, 0)
        self.assertTrue((expected_dir / "Sonara.exe").is_file())
        self.assertTrue((expected_dir / "SonaraUninstall.exe").is_file())
        self.assertEqual(read_reg_value(winreg.HKEY_CURRENT_USER, arp, "InstallLocation"), str(expected_dir))
        self.assertFalse(reg_key_exists(winreg.HKEY_CURRENT_USER, old_arp))
        self.assertEqual(
            read_reg_value(winreg.HKEY_CURRENT_USER, run_key, "Sonara"),
            f'"{expected_dir / "Sonara.exe"}" --minimized',
        )


if __name__ == "__main__":
    unittest.main()
