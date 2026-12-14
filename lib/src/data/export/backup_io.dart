// Where a backup file goes, and how it comes back.
//
// Saving reuses the same native saver the PDF export uses, so a backup lands in
// Download/<folder> beside the statements — one place the person already knows.
//
// Reading is the part that needs the platform: on Android an app cannot open an
// arbitrary file in Download, so the person picks it through the system file
// picker and the bytes come back over a channel (see MainActivity's `pickBackup`).
// Everywhere else — desktop, tests — a plain path read is enough.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../backup.dart';
import 'export_storage.dart';

/// A backup that was written to disk.
class SavedBackup {
  const SavedBackup({
    required this.saved,
    required this.entryCount,
    required this.groupCount,
    required this.bytes,
  });

  final SavedFile saved;
  final int entryCount;
  final int groupCount;
  final int bytes;

  String get fileName => saved.fileName;
  String get location => saved.location;
}

/// A backup file the person picked, before it is restored.
class PickedBackup {
  const PickedBackup({required this.name, required this.text});

  final String name;
  final String text;

  /// The file's own date when it carries one, so the UI can say "made on …".
  DateTime? get exportedAt {
    try {
      final doc = BackupDocument.parse(text);
      if (doc.exportedAt == 0) return null;
      return DateTime.fromMillisecondsSinceEpoch(doc.exportedAt);
    } catch (_) {
      return null;
    }
  }
}

class BackupIo {
  BackupIo._();

  static const MethodChannel _channel = MethodChannel('com.aistudio.ledgercalc/export');

  /// `ledgercalc-backup-20261212-0730.json` — sorts by date, no spaces, and a
  /// second backup the same minute replaces the first rather than piling up.
  static String fileNameFor(DateTime at) {
    String two(int n) => n.toString().padLeft(2, '0');
    return 'ledgercalc-backup-${at.year}${two(at.month)}${two(at.day)}'
        '-${two(at.hour)}${two(at.minute)}.json';
  }

  /// Writes [doc] as JSON into the export folder.
  static Future<SavedBackup> save(BackupDocument doc, {required String folder}) async {
    final text = doc.toPrettyJson();
    final bytes = Uint8List.fromList(utf8.encode(text));
    final saved = await ExportStorage.save(
      bytes: bytes,
      fileName: fileNameFor(DateTime.now()),
      folder: folder,
      mime: 'application/json',
    );
    return SavedBackup(
      saved: saved,
      entryCount: doc.entryCount,
      groupCount: doc.groups.length,
      bytes: bytes.length,
    );
  }

  /// Android only: is a file picker available?
  static bool get canPick {
    try {
      return Platform.isAndroid || Platform.isIOS;
    } catch (_) {
      return false;
    }
  }

  /// Opens the system file picker and returns the chosen backup's text.
  ///
  /// Throws [BackupException] with a sentence for the person: cancelling is not
  /// an error, and comes back as null.
  static Future<PickedBackup?> pick() async {
    try {
      final raw = await _channel.invokeMapMethod<String, Object?>('pickBackup');
      if (raw == null) return null;
      final bytes = raw['bytes'];
      if (bytes is! Uint8List) {
        throw const BackupException('That file could not be read. Try picking it again.');
      }
      return PickedBackup(
        name: (raw['name'] as String?) ?? 'backup.json',
        text: utf8.decode(bytes, allowMalformed: true),
      );
    } on PlatformException catch (e) {
      if ((e.code).toLowerCase().contains('cancel')) return null;
      throw BackupException(e.message ?? 'That file could not be opened.');
    } on MissingPluginException {
      throw const BackupException(
        'Picking a file is not available in this build. '
        'Copy the backup into the app folder and restore from there.',
      );
    }
  }

  /// Desktop and tests: read a backup from a path.
  static Future<PickedBackup> readFile(String path) async {
    final file = File(path);
    if (!await file.exists()) {
      throw BackupException('No file at $path.');
    }
    return PickedBackup(name: p.basename(path), text: await file.readAsString());
  }

  /// Every backup already sitting in [folder], newest first. Desktop only; on
  /// Android the picker is the way in, because the app cannot list Download.
  static Future<List<PickedBackup>> listIn(String folder) async {
    if (canPick) return const [];
    Directory root;
    try {
      root = await ExportStorage.exportRoot();
    } catch (_) {
      return const [];
    }
    final dir = Directory(p.join(root.path, folder));
    if (!await dir.exists()) return const [];
    final files = await dir
        .list()
        .where((f) => f is File && f.path.toLowerCase().endsWith('.json'))
        .cast<File>()
        .toList();
    files.sort((a, b) => b.path.compareTo(a.path));
    return [
      for (final f in files) PickedBackup(name: p.basename(f.path), text: await f.readAsString()),
    ];
  }
}
