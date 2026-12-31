import 'dart:ffi';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sonara/updater.dart';

void main() {
  test('macOS and Windows architectures use compatible independent feeds', () {
    expect(appcastFileName(Abi.macosX64), 'appcast-macos-x64.xml');
    expect(appcastFileName(Abi.macosArm64), 'appcast-macos.xml');
    expect(appcastFileName(Abi.windowsX64), 'appcast-windows.xml');
    expect(appcastFileName(Abi.windowsArm64), 'appcast-windows-arm64.xml');
  });

  test('detects native, legacy Inno, and portable Windows directories', () {
    final temp = Directory.systemTemp.createTempSync('sonara-updater-test-');
    addTearDown(() => temp.deleteSync(recursive: true));

    final portable = Directory(p.join(temp.path, 'portable'))..createSync();
    expect(isWindowsInstalledDirectory(portable), isFalse);

    final nativeDir = Directory(p.join(temp.path, 'native'))..createSync();
    File(p.join(nativeDir.path, 'SonaraUninstall.exe')).writeAsStringSync('');
    expect(isWindowsInstalledDirectory(nativeDir), isTrue);

    final innoDir = Directory(p.join(temp.path, 'inno'))..createSync();
    File(p.join(innoDir.path, 'unins000.exe')).writeAsStringSync('');
    expect(isWindowsInstalledDirectory(innoDir), isTrue);
  });
}
