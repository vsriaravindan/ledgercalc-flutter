// Wire types for the frozen Supabase schema.
//
// These mirror the server tables exactly as they exist today. The schema cannot
// be changed, so every difference between our model and theirs is resolved in
// sync_mapper.dart, at the network boundary only.
//
//   shared_folders  id, local_folder_id, folder_name, secret_code,
//                   owner_device_id, owner_name, permission, created_at,
//                   used_count, currency
//   shared_members  id, shared_folder_id, device_id, display_name, is_owner,
//                   is_active, joined_at
//   shared_entries  id, shared_folder_id, local_entry_id, amount, label,
//                   expression, created_by, created_at, updated_at, updated_by,
//                   deleted_at, deleted_by
//   sync_events     id, shared_folder_id, event_type, entry_id, actor_name,
//                   amount, label, expression, old_amount, old_label,
//                   old_expression, created_at
import 'package:flutter/foundation.dart';

/// A folder that exists on the server and can be joined with a code.
@immutable
class SharedFolderRow {
  final int id;
  final int localFolderId;
  final String folderName;
  final String secretCode;
  final String ownerDeviceId;
  final String ownerName;
  final String permission;
  final String? createdAt;
  final int usedCount;
  final String currency;

  const SharedFolderRow({
    required this.id,
    required this.localFolderId,
    required this.folderName,
    required this.secretCode,
    required this.ownerDeviceId,
    required this.ownerName,
    this.permission = 'full',
    this.createdAt,
    this.usedCount = 0,
    this.currency = '₹',
  });

  factory SharedFolderRow.fromJson(Map<String, dynamic> j) => SharedFolderRow(
        id: _int(j['id']),
        localFolderId: _int(j['local_folder_id']),
        folderName: _str(j['folder_name']),
        secretCode: _str(j['secret_code']),
        ownerDeviceId: _str(j['owner_device_id']),
        ownerName: _str(j['owner_name']),
        permission: _str(j['permission']).isEmpty ? 'full' : _str(j['permission']),
        createdAt: _strOrNull(j['created_at']),
        usedCount: _int(j['used_count']),
        currency: _str(j['currency']).isEmpty ? '₹' : _str(j['currency']),
      );

  Map<String, dynamic> toInsertJson() => {
        'local_folder_id': localFolderId,
        'folder_name': folderName,
        'secret_code': secretCode,
        'owner_device_id': ownerDeviceId,
        'owner_name': ownerName,
        'permission': permission,
        'currency': currency,
      };
}

@immutable
class SharedMemberRow {
  final int id;
  final int sharedFolderId;
  final String deviceId;
  final String displayName;
  final bool isOwner;
  final bool isActive;
  final String? joinedAt;

  const SharedMemberRow({
    required this.id,
    required this.sharedFolderId,
    required this.deviceId,
    required this.displayName,
    this.isOwner = false,
    this.isActive = true,
    this.joinedAt,
  });

  factory SharedMemberRow.fromJson(Map<String, dynamic> j) => SharedMemberRow(
        id: _int(j['id']),
        sharedFolderId: _int(j['shared_folder_id']),
        deviceId: _str(j['device_id']),
        displayName: _str(j['display_name']),
        isOwner: j['is_owner'] == true,
        isActive: j['is_active'] != false,
        joinedAt: _strOrNull(j['joined_at']),
      );

  Map<String, dynamic> toInsertJson() => {
        'shared_folder_id': sharedFolderId,
        'device_id': deviceId,
        'display_name': displayName,
        'is_owner': isOwner,
      };
}

/// One row of `shared_entries`. `amount` is the one double in the app: the sign
/// carries income/expense and the magnitude is rupees. It is converted to
/// integer cents by the mapper and never used for arithmetic.
@immutable
class SharedEntryRow {
  final int id;
  final int sharedFolderId;
  final int? localEntryId;
  final double amount;
  final String label;
  final String expression;
  final String createdBy;
  final String? createdAt;
  final String? updatedAt;
  final String? updatedBy;
  final String? deletedAt;
  final String? deletedBy;

  const SharedEntryRow({
    required this.id,
    required this.sharedFolderId,
    required this.localEntryId,
    required this.amount,
    this.label = '',
    this.expression = '',
    this.createdBy = '',
    this.createdAt,
    this.updatedAt,
    this.updatedBy,
    this.deletedAt,
    this.deletedBy,
  });

  factory SharedEntryRow.fromJson(Map<String, dynamic> j) => SharedEntryRow(
        id: _int(j['id']),
        sharedFolderId: _int(j['shared_folder_id']),
        localEntryId: j['local_entry_id'] == null ? null : _int(j['local_entry_id']),
        amount: _double(j['amount']),
        label: _str(j['label']),
        expression: _str(j['expression']),
        createdBy: _str(j['created_by']),
        createdAt: _strOrNull(j['created_at']),
        updatedAt: _strOrNull(j['updated_at']),
        updatedBy: _strOrNull(j['updated_by']),
        deletedAt: _strOrNull(j['deleted_at']),
        deletedBy: _strOrNull(j['deleted_by']),
      );

  bool get isDeleted => deletedAt != null;

  Map<String, dynamic> toInsertJson() => {
        'shared_folder_id': sharedFolderId,
        if (localEntryId != null) 'local_entry_id': localEntryId,
        'amount': amount,
        'label': label,
        'expression': expression,
        'created_by': createdBy,
        if (createdAt != null) 'created_at': createdAt,
        if (deletedAt != null) 'deleted_at': deletedAt,
        if (deletedBy != null) 'deleted_by': deletedBy,
      };
}

/// Audit row. Written best-effort next to every push; never read for state.
@immutable
class SyncEventRow {
  final int sharedFolderId;
  final String eventType; // 'added' | 'edited' | 'deleted'
  final int? entryId;
  final String actorName;
  final double? amount;
  final String? label;
  final String? expression;
  final double? oldAmount;
  final String? oldLabel;
  final String? oldExpression;

  const SyncEventRow({
    required this.sharedFolderId,
    required this.eventType,
    required this.actorName,
    this.entryId,
    this.amount,
    this.label,
    this.expression,
    this.oldAmount,
    this.oldLabel,
    this.oldExpression,
  });

  Map<String, dynamic> toInsertJson() => {
        'shared_folder_id': sharedFolderId,
        'event_type': eventType,
        if (entryId != null) 'entry_id': entryId,
        'actor_name': actorName,
        if (amount != null) 'amount': amount,
        if (label != null) 'label': label,
        if (expression != null) 'expression': expression,
        if (oldAmount != null) 'old_amount': oldAmount,
        if (oldLabel != null) 'old_label': oldLabel,
        if (oldExpression != null) 'old_expression': oldExpression,
      };
}

/// What a share or join produced. `folder` is null when the call failed and
/// [error] says why — a plain sentence fit to show in a snackbar.
@immutable
class SyncOutcome {
  final bool ok;
  final String? error;
  const SyncOutcome.succeeded()
      : ok = true,
        error = null;
  const SyncOutcome.failed(this.error) : ok = false;
}

int _int(Object? v) {
  if (v == null) return 0;
  if (v is int) return v;
  if (v is num) return v.toInt();
  return int.tryParse(v.toString()) ?? 0;
}

double _double(Object? v) {
  if (v == null) return 0;
  if (v is double) return v;
  if (v is num) return v.toDouble();
  return double.tryParse(v.toString()) ?? 0;
}

String _str(Object? v) => v?.toString() ?? '';
String? _strOrNull(Object? v) => v?.toString();
