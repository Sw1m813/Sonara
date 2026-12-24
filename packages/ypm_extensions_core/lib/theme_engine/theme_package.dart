// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import 'theme_color_math.dart';
import 'theme_schema.dart';

/// Security validation failure raised when loading an invalid `.ypmtheme` ZIP.
class ThemePackageException implements Exception {
  const ThemePackageException(this.message);
  final String message;

  @override
  String toString() => 'ThemePackageException: $message';
}

/// Loaded and validated `.ypmtheme` package ready for Flutter font, image, and icon loading.
class LoadedThemePackage {
  const LoadedThemePackage({
    required this.manifest,
    required this.fontBytes,
    this.imageBytes = const {},
    this.iconBytes = const {},
    this.warnings = const [],
  });

  final YpmThemeManifest manifest;

  /// Normalized archive-relative font asset paths mapped to raw `.ttf`/`.otf` bytes.
  final Map<String, Uint8List> fontBytes;

  /// Normalized archive-relative wallpaper/preview paths mapped to raw image bytes.
  final Map<String, Uint8List> imageBytes;

  /// Normalized archive-relative icon override paths mapped to raw `.png`/`.svg` bytes.
  final Map<String, Uint8List> iconBytes;

  /// Non-fatal quality warnings (e.g., low WCAG contrast ratio).
  final List<String> warnings;
}

/// Loads and validates `.ypmtheme` ZIP archives with strict traversal, size, and SVG safety limits.
class YpmThemePackageLoader {
  const YpmThemePackageLoader._();

  static const int maxTotalUncompressedBytes = 40 * 1024 * 1024;
  static const int maxSingleFileBytes = 12 * 1024 * 1024;
  static const int maxEntries = 256;

  static final RegExp _iconNameRe = RegExp(r'^[a-zA-Z0-9._-]{1,64}$');
  static final RegExp _svgUnsafeRe = RegExp(
    r'<!doctype|<!entity|<script|javascript:|on[a-z]+\s*=',
    caseSensitive: false,
  );

  static bool _isAllowedImageExt(String lower) =>
      lower.endsWith('.png') ||
      lower.endsWith('.jpg') ||
      lower.endsWith('.jpeg') ||
      lower.endsWith('.webp');

  static LoadedThemePackage loadFromBytes(Uint8List zipBytes) {
    Archive archive;
    try {
      archive = ZipDecoder().decodeBytes(zipBytes);
    } catch (e) {
      throw ThemePackageException('Invalid ZIP archive: $e');
    }
    if (archive.length > maxEntries) {
      throw ThemePackageException(
        'Too many archive entries (${archive.length} > $maxEntries)',
      );
    }

    final files = <String, Uint8List>{};
    var totalBytes = 0;

    for (final file in archive) {
      if (!file.isFile) continue;
      final normalized = normalizeArchivePath(file.name);
      if (normalized == null) {
        throw ThemePackageException('Unsafe archive entry path: ${file.name}');
      }
      final rawSize = file.size;
      if (rawSize > maxSingleFileBytes) {
        throw ThemePackageException(
          'Entry "$normalized" exceeds single-file limit ($rawSize bytes)',
        );
      }
      final data = Uint8List.fromList(file.content as List<int>);
      if (data.length > maxSingleFileBytes) {
        throw ThemePackageException(
          'Entry "$normalized" exceeds single-file limit (${data.length} bytes)',
        );
      }
      totalBytes += data.length;
      if (totalBytes > maxTotalUncompressedBytes) {
        throw const ThemePackageException(
          'Theme package exceeds maximum uncompressed size limit (40 MB)',
        );
      }
      files[normalized] = data;
    }

    final manifestBytes = files['theme.json'];
    if (manifestBytes == null) {
      throw const ThemePackageException('Missing theme.json at archive root');
    }

    YpmThemeManifest manifest;
    try {
      final decoded = jsonDecode(utf8.decode(manifestBytes));
      if (decoded is! Map) {
        throw const FormatException('theme.json root must be a JSON object');
      }
      manifest = YpmThemeManifest.fromJson(decoded.cast<String, Object?>());
    } on FormatException catch (e) {
      throw ThemePackageException('Invalid theme.json: ${e.message}');
    } catch (e) {
      throw ThemePackageException('Invalid theme.json: $e');
    }

    final fontBytes = <String, Uint8List>{};
    void validateWeightMap(Map<int, String> weights, String label) {
      for (final entry in weights.entries) {
        final norm = normalizeArchivePath(entry.value);
        if (norm == null) {
          throw ThemePackageException('Unsafe $label path: ${entry.value}');
        }
        final lower = norm.toLowerCase();
        if (!lower.endsWith('.ttf') &&
            !lower.endsWith('.otf') &&
            !lower.endsWith('.ttc')) {
          throw ThemePackageException('Unsupported $label extension: $norm');
        }
        final bytes = files[norm];
        if (bytes == null) {
          throw ThemePackageException('Referenced $label file missing: $norm');
        }
        fontBytes[norm] = bytes;
      }
    }

    void validateFont(ThemeFontConfig? cfg) {
      if (cfg == null) return;
      validateWeightMap(cfg.weights, 'font');
      validateWeightMap(cfg.cjkWeights, 'cjk font');
    }

    validateFont(manifest.uiFont);
    validateFont(manifest.lyricsFont);

    final imageBytes = <String, Uint8List>{};
    void validateImage(String? rawPath, String fieldName) {
      if (rawPath == null || rawPath.trim().isEmpty) return;
      final norm = normalizeArchivePath(rawPath);
      if (norm == null) {
        throw ThemePackageException('Unsafe $fieldName path: $rawPath');
      }
      final lower = norm.toLowerCase();
      if (!_isAllowedImageExt(lower)) {
        throw ThemePackageException(
          'Unsupported $fieldName extension (png/jpg/webp only): $norm',
        );
      }
      final bytes = files[norm];
      if (bytes == null) {
        throw ThemePackageException('Referenced $fieldName missing: $norm');
      }
      imageBytes[norm] = bytes;
    }

    validateImage(manifest.previewImage, 'previewImage');
    validateImage(manifest.background.darkImage, 'background.darkImage');
    validateImage(manifest.background.lightImage, 'background.lightImage');
    validateImage(
      manifest.nowPlaying.backgroundImage,
      'nowPlaying.backgroundImage',
    );

    final iconBytes = <String, Uint8List>{};
    for (final entry in manifest.icons.overrides.entries) {
      if (!_iconNameRe.hasMatch(entry.key)) {
        throw ThemePackageException('Invalid icon override name: ${entry.key}');
      }
      final norm = normalizeArchivePath(entry.value);
      if (norm == null) {
        throw ThemePackageException('Unsafe icon path: ${entry.value}');
      }
      final lower = norm.toLowerCase();
      if (!lower.endsWith('.png') && !lower.endsWith('.svg')) {
        throw ThemePackageException(
          'Unsupported icon extension (png/svg only): $norm',
        );
      }
      final bytes = files[norm];
      if (bytes == null) {
        throw ThemePackageException('Referenced icon file missing: $norm');
      }
      if (lower.endsWith('.svg')) {
        final text = utf8.decode(bytes, allowMalformed: false);
        if (_svgUnsafeRe.hasMatch(text)) {
          throw ThemePackageException(
            'Unsafe SVG content rejected in icon: $norm',
          );
        }
      }
      iconBytes[norm] = bytes;
    }

    final warnings = <String>[];
    void checkContrast(String mode, ThemePaletteTokens? tokens) {
      if (tokens == null) return;
      final ratio = contrastRatio(tokens.textPrimary, tokens.background);
      if (ratio < 4.5) {
        warnings.add(
          '$mode palette textPrimary/background contrast is low (${ratio.toStringAsFixed(2)}:1 < 4.5:1)',
        );
      }
    }

    checkContrast('dark', manifest.darkTokens);
    checkContrast('light', manifest.lightTokens);

    return LoadedThemePackage(
      manifest: manifest,
      fontBytes: fontBytes,
      imageBytes: imageBytes,
      iconBytes: iconBytes,
      warnings: warnings,
    );
  }

  /// Normalizes a relative archive path and returns `null` if it escapes root.
  static String? normalizeArchivePath(String raw) {
    final replaced = raw.replaceAll('\\', '/').trim();
    if (replaced.isEmpty) return null;
    if (replaced.startsWith('/') || replaced.contains(':')) return null;

    final out = <String>[];
    for (final seg in replaced.split('/')) {
      if (seg.isEmpty || seg == '.') continue;
      if (seg == '..') return null;
      out.add(seg);
    }
    if (out.isEmpty) return null;
    return out.join('/');
  }
}

/// Packs a [YpmThemeManifest] and asset byte map into a `.ypmtheme` ZIP archive.
class YpmThemePackageBuilder {
  const YpmThemePackageBuilder._();

  static Uint8List build({
    required YpmThemeManifest manifest,
    Map<String, Uint8List> assets = const {},
  }) {
    final archive = Archive();
    final jsonBytes = utf8.encode(
      const JsonEncoder.withIndent('  ').convert(manifest.toJson()),
    );
    archive.addFile(ArchiveFile('theme.json', jsonBytes.length, jsonBytes));
    for (final entry in assets.entries) {
      final norm = YpmThemePackageLoader.normalizeArchivePath(entry.key);
      if (norm == null) {
        throw ThemePackageException('Unsafe asset path: ${entry.key}');
      }
      archive.addFile(ArchiveFile(norm, entry.value.length, entry.value));
    }
    final encoded = ZipEncoder().encode(archive);
    return Uint8List.fromList(encoded);
  }
}
