// The real Supabase transport: plain dart:io over PostgREST, no new dependency.
//
// Deliberately thin. It knows table names, query strings and status codes, and
// nothing about money, categories or ids — that lives in sync_mapper.dart so it
// can be tested without a socket.
//
// Every call has a short timeout: a shared ledger must never make the app feel
// hung. Failures surface as [SyncException] with the status code, and callers
// turn that into one plain sentence.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'sync_config.dart';
import 'sync_models.dart';
import 'sync_transport.dart';

class SupabaseTransport implements SyncTransport {
  SupabaseTransport({
    String? baseUrl,
    String? anonKey,
    Duration timeout = const Duration(seconds: 12),
  })  : _base = (baseUrl ?? kSupabaseUrl).replaceAll(RegExp(r'/+$'), ''),
        _key = anonKey ?? kSupabaseAnonKey,
        // ignore: prefer_initializing_formals
        _timeout = timeout;

  final String _base;
  final String _key;
  final Duration _timeout;

  HttpClient? _client;

  HttpClient get _http => _client ??= HttpClient()
    ..connectionTimeout = _timeout
    ..idleTimeout = const Duration(seconds: 5);

  Map<String, String> _headers({bool returnRepresentation = false}) => {
        'apikey': _key,
        'Authorization': 'Bearer $_key',
        'Content-Type': 'application/json',
        'Accept': 'application/json',
        if (returnRepresentation) 'Prefer': 'return=representation',
      };

  Uri _uri(String table, [Map<String, String> query = const {}]) =>
      Uri.parse('$_base/rest/v1/$table').replace(queryParameters: query);

  Future<String> _send(
    String method,
    Uri uri,
    Map<String, String> headers, {
    Object? body,
  }) async {
    try {
      final req = await _http.openUrl(method, uri).timeout(_timeout);
      headers.forEach(req.headers.set);
      final payload = body == null ? null : jsonEncode(body);
      if (payload != null) {
        final bytes = utf8.encode(payload);
        req.contentLength = bytes.length;
        req.add(bytes);
      }
      final res = await req.close().timeout(_timeout);
      final text = await res.transform(utf8.decoder).join().timeout(_timeout);
      if (res.statusCode >= 400) {
        throw SyncException(_summarise(text, res.statusCode), statusCode: res.statusCode);
      }
      return text;
    } on SyncException {
      rethrow;
    } on TimeoutException {
      throw const SyncException('Timed out reaching the sync server.');
    } on SocketException {
      throw const SyncException('No internet connection.');
    } on TlsException {
      throw const SyncException('Could not open a secure connection.');
    } catch (e) {
      throw SyncException(e.toString());
    }
  }

  /// Postgres errors arrive as JSON with `message`/`details`; show the first of
  /// those and never the whole body.
  String _summarise(String body, int status) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map && decoded['message'] is String) {
        final m = decoded['message'] as String;
        return m.length > 120 ? '${m.substring(0, 120)}…' : m;
      }
      if (decoded is List && decoded.isNotEmpty && decoded.first is Map) {
        final first = decoded.first as Map;
        if (first['message'] is String) return first['message'] as String;
      }
    } catch (_) {
      // not json; fall through
    }
    return 'Sync server returned $status.';
  }

  List<Map<String, dynamic>> _rows(String text) {
    if (text.trim().isEmpty) return const [];
    final decoded = jsonDecode(text);
    if (decoded is List) {
      return decoded.whereType<Map>().map((m) => Map<String, dynamic>.from(m)).toList();
    }
    if (decoded is Map) return [Map<String, dynamic>.from(decoded)];
    return const [];
  }

  // ------------------------------------------------------------- folders

  @override
  Future<List<SharedFolderRow>> findFoldersByCode(String secretCode) async {
    final text = await _send(
      'GET',
      _uri('shared_folders', {
        'select': '*',
        'secret_code': 'eq.$secretCode',
        'limit': '1',
      }),
      _headers(),
    );
    return _rows(text).map(SharedFolderRow.fromJson).toList();
  }

  @override
  Future<SharedFolderRow?> folderById(int folderId) async {
    final text = await _send(
      'GET',
      _uri('shared_folders', {
        'select': '*',
        'id': 'eq.$folderId',
        'limit': '1',
      }),
      _headers(),
    );
    final rows = _rows(text);
    return rows.isEmpty ? null : SharedFolderRow.fromJson(rows.first);
  }

  @override
  Future<SharedFolderRow> createFolder(SharedFolderRow draft) async {
    final text = await _send(
      'POST',
      _uri('shared_folders', {'select': '*'}),
      _headers(returnRepresentation: true),
      body: draft.toInsertJson(),
    );
    final rows = _rows(text);
    if (rows.isEmpty) {
      throw const SyncException('The server did not return the new folder.', statusCode: 500);
    }
    return SharedFolderRow.fromJson(rows.first);
  }

  @override
  Future<bool> setFolderUsedCount(int folderId, int usedCount) => _patch(
        'shared_folders',
        {'id': 'eq.$folderId'},
        {'used_count': usedCount},
      );

  @override
  Future<bool> setFolderCode(int folderId, String secretCode) => _patch(
        'shared_folders',
        {'id': 'eq.$folderId'},
        {'secret_code': secretCode},
      );

  // ------------------------------------------------------------- members

  @override
  Future<List<SharedMemberRow>> members(int folderId, {bool activeOnly = true}) async {
    final text = await _send(
      'GET',
      _uri('shared_members', {
        'select': '*',
        'shared_folder_id': 'eq.$folderId',
        if (activeOnly) 'is_active': 'eq.true',
        'order': 'joined_at.asc',
      }),
      _headers(),
    );
    return _rows(text).map(SharedMemberRow.fromJson).toList();
  }

  @override
  Future<SharedMemberRow> addMember(SharedMemberRow draft) async {
    final text = await _send(
      'POST',
      _uri('shared_members', {'select': '*'}),
      _headers(returnRepresentation: true),
      body: draft.toInsertJson(),
    );
    final rows = _rows(text);
    if (rows.isEmpty) {
      throw const SyncException('The server did not return the new member.', statusCode: 500);
    }
    return SharedMemberRow.fromJson(rows.first);
  }

  @override
  Future<bool> setMemberActive(int memberId, bool active) => _patch(
        'shared_members',
        {'id': 'eq.$memberId'},
        {'is_active': active},
      );

  @override
  Future<bool> deactivateDevice(int folderId, String deviceId) => _patch(
        'shared_members',
        {'shared_folder_id': 'eq.$folderId', 'device_id': 'eq.$deviceId'},
        {'is_active': false},
      );

  // ------------------------------------------------------------- entries

  @override
  Future<List<SharedEntryRow>> entries(int folderId, {bool includeDeleted = false}) async {
    final text = await _send(
      'GET',
      _uri('shared_entries', {
        'select': '*',
        'shared_folder_id': 'eq.$folderId',
        if (!includeDeleted) 'deleted_at': 'is.null',
        'order': 'created_at.desc',
      }),
      _headers(),
    );
    return _rows(text).map(SharedEntryRow.fromJson).toList();
  }

  @override
  Future<SharedEntryRow> addEntry(SharedEntryRow draft) async {
    final text = await _send(
      'POST',
      _uri('shared_entries', {'select': '*'}),
      _headers(returnRepresentation: true),
      body: draft.toInsertJson(),
    );
    final rows = _rows(text);
    if (rows.isEmpty) {
      throw const SyncException('The server did not return the saved entry.', statusCode: 500);
    }
    return SharedEntryRow.fromJson(rows.first);
  }

  @override
  Future<bool> patchEntry(int entryId, Map<String, dynamic> patch) =>
      _patch('shared_entries', {'id': 'eq.$entryId'}, patch);

  // ------------------------------------------------------------- events

  @override
  Future<void> addEvent(SyncEventRow event) async {
    await _send(
      'POST',
      _uri('sync_events'),
      _headers(),
      body: event.toInsertJson(),
    );
  }

  // ------------------------------------------------------------- plumbing

  Future<bool> _patch(String table, Map<String, String> where, Map<String, dynamic> patch) async {
    await _send('PATCH', _uri(table, where), _headers(), body: patch);
    return true;
  }

  /// Releasing the sockets matters on Android when the app goes to background.
  void close() {
    _client?.close(force: true);
    _client = null;
  }
}
