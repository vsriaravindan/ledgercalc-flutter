// Where an exported statement goes.
//
// On Android the file belongs in Download/ledgercalc, where a file manager can
// find it and where it survives the app being cleared from the recents list.
// The previous build wrote to the app's private cache, which is invisible to
// every other app and gets wiped under storage pressure — which is why an
// "exported" statement could not be found afterwards.
//
// The write goes through a small native channel (MainActivity.kt): from API 29
// up a plain File write to the public Download folder is refused, and MediaStore
// is the supported route. On desktop and in tests there is no channel, so the
// same call falls back to a folder under the user's documents/temp directory and
// still returns a real path.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// The default folder name inside Download, and the one the person can rename.
const String kDefaultExportFolder = 'ledgercalc';

/// The result of saving a file: [location] is the short form fit for a
/// snackbar ("Download/ledgercalc/statement.pdf"); [path] is what to hand to a
/// share sheet on platforms that need a real path.
class SavedFile {
  const SavedFile({
    required this.path,
    required this.location,
    required this.fileName,
    required this.uri,
    this.bytes,
  });

  final String path;
  final String location;
  final String fileName;

  /// A content:// uri on Android 10+, null elsewhere.
  final String? uri;

  /// Kept in memory so "Share now" does not have to read it back.
  final Uint8List? bytes;

  String get folder =>
      p.basename(p.dirname(location.replaceAll(r'\', '/'))) == '.'
          ? kDefaultExportFolder
          : p.basename(p.dirname(location.replaceAll(r'\', '/')));
}

class ExportStorage {
  ExportStorage._();

  static const MethodChannel _channel = MethodChannel('com.aistudio.ledgercalc/export');

  /// Android only: true when the native save path is present. Tests and the
  /// Linux build answer false and use the directory fallback.
  static bool get usesNativeSaver {
    try {
      return Platform.isAndroid;
    } catch (_) {
      return false;
    }
  }

  /// Writes [bytes] as [fileName] inside the folder under Download.
  ///
  /// Throws [ExportException] with a sentence a person can act on; the UI shows
  /// that sentence rather than a stack trace.
  static Future<SavedFile> save({
    required Uint8List bytes,
    required String fileName,
    required String folder,
    required String mime,
  }) async {
    final clean = _cleanFolder(folder);
    if (usesNativeSaver) {
      try {
        final raw = await _channel.invokeMapMethod<String, Object?>('save', {
          'bytes': bytes,
          'fileName': fileName,
          'folder': clean,
          'mime': mime,
        });
        if (raw == null) {
          throw const ExportException('The file was not saved. Try again.');
        }
        return SavedFile(
          path: (raw['path'] as String?) ?? fileName,
          location: (raw['location'] as String?) ?? 'Download/$clean/$fileName',
          fileName: fileName,
          uri: raw['uri'] as String?,
          bytes: bytes,
        );
      } on PlatformException catch (e) {
        // "storage permission not granted" is the one the person can fix.
        if ((e.message ?? '').toLowerCase().contains('permission')) {
          throw const ExportException(
            'Android refused to write to Download. Allow storage access for LedgerCalc and try again.',
          );
        }
        throw ExportException(e.message ?? 'The file could not be saved.');
      } on MissingPluginException {
        // Fall through to the directory path: an older install without the
        // native handler should still produce a file rather than an error.
      }
    }
    return _saveToDirectory(bytes: bytes, fileName: fileName, folder: clean);
  }

  /// Desktop and test fallback: a real file in a real folder, reported the same
  /// way so the UI needs no second code path.
  ///
  /// The reported location is always "Download/…", because that is the name the
  /// person is given and the folder Android uses. The desktop path would
  /// otherwise read "ubuntu/ledgercalc/…", which is not a place they know.
  static Future<SavedFile> _saveToDirectory({
    required Uint8List bytes,
    required String fileName,
    required String folder,
  }) async {
    final root = await exportRoot();
    final dir = Directory(p.join(root.path, folder));
    if (!await dir.exists()) await dir.create(recursive: true);
    final file = File(p.join(dir.path, fileName));
    await file.writeAsBytes(bytes, flush: true);
    return SavedFile(
      path: file.path,
      location: 'Download/$folder/$fileName',
      fileName: fileName,
      uri: null,
      bytes: bytes,
    );
  }

  /// The real folder behind the "Download" the person is told about.
  ///
  /// Android has no plain downloads directory an app may write to, so this is
  /// only reached on desktop and in tests; the fallbacks keep the same answer
  /// that [_saveToDirectory] used to compute inline, which is why listing a
  /// folder and saving into it cannot disagree.
  static Future<Directory> exportRoot() async {
    try {
      final downloads = await getDownloadsDirectory();
      if (downloads != null) return downloads;
    } catch (_) {
      // No platform implementation (a test): fall through.
    }
    try {
      final docs = await getApplicationDocumentsDirectory();
      return Directory(p.join(docs.path, 'Download'));
    } catch (_) {
      return Directory(p.join(Directory.systemTemp.path, 'Download'));
    }
  }

  /// The folder name as a person would type it: no slashes, no dots, never
  /// empty. A path fragment here would escape Download, so it is stripped.
  static String _cleanFolder(String raw) {
    final cleaned = raw
        .trim()
        .replaceAll(RegExp(r'[\\/:*?"<>|]'), '')
        .replaceAll(RegExp(r'^\.+'), '')
        .trim();
    return cleaned.isEmpty ? kDefaultExportFolder : cleaned;
  }

  /// Validates a folder name for the settings field. Null when it is usable, or
  /// the sentence to show when it is not.
  static String? validateFolder(String raw) {
    final t = raw.trim();
    if (t.isEmpty) return 'Give the folder a name.';
    if (t.length > 40) return 'Keep it under 40 characters.';
    if (RegExp(r'[\\/:*?"<>|]').hasMatch(t)) {
      return r'A folder name cannot contain \ / : * ? " or angle brackets.';
    }
    if (t.startsWith('.')) return 'A folder name cannot start with a dot.';
    return null;
  }

  /// What the Android side calls the public downloads root.
  static Future<String> downloadsLabel() async {
    if (!usesNativeSaver) return 'Downloads';
    try {
      return await _channel.invokeMethod<String>('downloadFolder') ?? 'Download';
    } catch (_) {
      return 'Download';
    }
  }
}

class ExportException implements Exception {
  const ExportException(this.message);
  final String message;
  @override
  String toString() => message;
}
