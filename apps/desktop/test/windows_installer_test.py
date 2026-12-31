import re
import unittest
from fnmatch import fnmatchcase
from pathlib import Path

INSTALLER = Path(__file__).parents[1] / "windows" / "packaging" / "installer.iss"


def condition(expr, defines):
    match = re.fullmatch(r"([A-Za-z_][A-Za-z0-9_]*)\s*==\s*\"([^\"]*)\"", expr.strip())
    if not match:
        raise AssertionError(f"unsupported test preprocessor condition: {expr}")
    return defines.get(match.group(1)) == match.group(2)


def preprocess_installer(defines):
    """Evaluate the small ISPP conditional subset used by installer.iss."""
    defines = dict(defines)
    output = []
    stack = []
    active = True

    for raw in INSTALLER.read_text().splitlines():
        line = raw.strip()
        directive = line.split(None, 1)[0] if line.startswith("#") else ""
        rest = line[len(directive) :].strip()

        if directive in ("#if", "#ifdef", "#ifndef"):
            parent_active = active
            if directive == "#if":
                cond = condition(rest, defines)
            elif directive == "#ifdef":
                cond = rest in defines
            else:
                cond = rest not in defines
            stack.append([parent_active, parent_active and cond, parent_active and cond])
            active = stack[-1][1]
            continue
        if directive == "#elif":
            parent_active, _, branch_taken = stack[-1]
            cond = parent_active and not branch_taken and condition(rest, defines)
            stack[-1][1] = cond
            stack[-1][2] = branch_taken or cond
            active = cond
            continue
        if directive == "#else":
            parent_active, _, branch_taken = stack[-1]
            cond = parent_active and not branch_taken
            stack[-1][1] = cond
            stack[-1][2] = True
            active = cond
            continue
        if directive == "#endif":
            stack.pop()
            active = stack[-1][1] if stack else True
            continue

        if not active:
            continue
        if directive == "#define":
            name, value = rest.split(None, 1)
            if value.startswith('"') and value.endswith('"'):
                value = value[1:-1]
            defines[name] = value
            continue
        if directive == "#error":
            raise AssertionError(rest)
        output.append(raw)

    if stack:
        raise AssertionError("unclosed preprocessor conditional")
    text = "\n".join(output)
    for name, value in defines.items():
        text = text.replace("{#" + name + "}", value)
    return text


class WindowsInstallerTest(unittest.TestCase):
    def test_x64_transformation_keeps_existing_architecture_behavior(self):
        text = preprocess_installer({"AppArch": "x64"})
        self.assertIn("OutputBaseFilename=Sonara-0.0.0-windows-x64-setup", text)
        self.assertIn("ArchitecturesAllowed=x64compatible", text)
        self.assertIn("ArchitecturesInstallIn64BitMode=x64compatible", text)
        self.assertIn('Source: "..\\..\\build\\windows\\x64\\runner\\Release\\*"', text)
        self.assertNotIn("ArchitecturesAllowed=arm64", text)

    def test_arm64_transformation_uses_native_architecture(self):
        text = preprocess_installer({"AppArch": "arm64"})
        self.assertIn("OutputBaseFilename=Sonara-0.0.0-windows-arm64-setup", text)
        self.assertIn("ArchitecturesAllowed=arm64", text)
        self.assertIn("ArchitecturesInstallIn64BitMode=arm64", text)
        self.assertIn('Source: "..\\..\\build\\windows\\arm64\\runner\\Release\\*"', text)
        self.assertNotIn("x64compatible", text)

    def test_release_overrides_source_and_output_name(self):
        text = preprocess_installer(
            {
                "AppArch": "arm64",
                "SourceDir": r"C:\build\Release",
                "OutputBaseFilename": "Sonara-9.9.9-windows-arm64-setup",
            }
        )
        self.assertIn('Source: "C:\\build\\Release\\*"', text)
        self.assertIn("OutputBaseFilename=Sonara-9.9.9-windows-arm64-setup", text)

    def test_sonara_keeps_upgrade_identity_and_shortcuts(self):
        text = preprocess_installer({})
        self.assertIn('AppId={{B7A8E4D2-3C91-4F6E-9A25-8D41F2C6E901}', text)
        self.assertIn('AppName=Sonara', text)
        self.assertIn(r'Name: "{app}\YesPlayMusic.exe"; Check: IsUpgrade', text)
        self.assertIn('UsePreviousAppDir=yes', text)
        self.assertEqual(text.count('AppUserModelID: "Sw1m813.Sonara"'), 2)
        self.assertIn(r'UninstallDisplayIcon={app}\Sonara.exe', text)
        self.assertIn(r'Name: "{autoprograms}\Sonara"; Filename: "{app}\Sonara.exe"', text)

    def test_upgrade_checks_runtime_files_without_forcing_apps_closed(self):
        for arch in ("x64", "arm64"):
            with self.subTest(arch=arch):
                text = preprocess_installer({"AppArch": arch})
                setup = text.split("[Setup]", 1)[1].split("\n[", 1)[0]
                settings = dict(re.findall(r"^(\w+)=(.+)$", setup, re.MULTILINE))
                self.assertEqual(settings["CloseApplications"], "yes")
                self.assertEqual(settings["SetupLogging"], "yes")
                patterns = settings["CloseApplicationsFilter"].lower().split(",")
                for name in (
                    "Sonara.exe", "YesPlayMusic.exe", "SonaraUpdater.exe",
                    "flutter_windows.dll", "libmpv-2.dll", "ypm_qjs.dll",
                    "app.so", "icudtl.dat",
                ):
                    self.assertTrue(
                        any(fnmatchcase(name.lower(), pattern) for pattern in patterns),
                        f"Restart Manager filter misses {name}",
                    )

    def test_unknown_architecture_is_a_compile_time_error(self):
        with self.assertRaises(AssertionError):
            preprocess_installer({"AppArch": "arm32"})


if __name__ == "__main__":
    unittest.main()
