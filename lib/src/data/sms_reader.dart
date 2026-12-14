/// Reading the phone's SMS inbox, for the "add from messages" sheet.
///
/// Transport only, mirroring `SmsInboxReader.kt`: this file asks Android for the
/// inbox and reports which of several things happened. Every judgement about
/// what a message *means* lives in `sms_spending.dart`, which is pure Dart and
/// therefore testable on a machine with no phone.
library;

import 'package:flutter/services.dart';

import '../domain/sms_spending.dart';

// One import for callers: the message type belongs to the pure layer, and is
// re-exported here so a screen never has to know that.
export '../domain/sms_spending.dart' show SmsMessage;

/// What a read attempt actually produced.
///
/// These are distinct on purpose. The old build had no way to read SMS at all,
/// and the failure that matters most is the one that looks like "no messages
/// found" when it is really "you never granted permission" — a person told the
/// second will look in settings; a person told the first will assume the app is
/// broken.
enum SmsReadOutcome {
  /// Messages came back.
  ok,

  /// The person said no to READ_SMS.
  permissionDenied,

  /// The device has no SMS provider at all: a tablet, or an emulator.
  noProvider,

  /// Permission is granted and the box is genuinely empty in this window.
  empty,

  /// Something went wrong that is not the person's fault.
  failed,

  /// A second read was asked for while the first was still waiting on the
  /// permission dialog.
  busy,
}

class SmsReadResult {
  const SmsReadResult(this.outcome, [this.messages = const <SmsMessage>[]]);

  final SmsReadOutcome outcome;
  final List<SmsMessage> messages;
}

const MethodChannel _channel = MethodChannel('com.aistudio.ledgercalc/sms');

SmsReadOutcome _outcomeFrom(String? name) => switch (name) {
      'ok' => SmsReadOutcome.ok,
      'permissionDenied' => SmsReadOutcome.permissionDenied,
      'noProvider' => SmsReadOutcome.noProvider,
      'empty' => SmsReadOutcome.empty,
      'busy' => SmsReadOutcome.busy,
      _ => SmsReadOutcome.failed,
    };

/// Reads the inbox, newest first, for messages at or after [sinceMs].
///
/// Requests `READ_SMS` itself if it does not have it — that is the whole point
/// of the tap this is called from. Never call it on launch.
Future<SmsReadResult> readInbox({required int sinceMs, int limit = 400}) async {
  try {
    final Map<Object?, Object?>? raw =
        await _channel.invokeMethod<Map<Object?, Object?>>('readInbox', <String, Object?>{
      'sinceMs': sinceMs,
      'limit': limit,
    });
    if (raw == null) return const SmsReadResult(SmsReadOutcome.failed);
    final SmsReadOutcome outcome = _outcomeFrom(raw['outcome'] as String?);
    final List<Object?>? rows = raw['messages'] as List<Object?>?;
    final List<SmsMessage> messages = <SmsMessage>[
      for (final Object? row in rows ?? const <Object?>[])
        if (row is Map<Object?, Object?>)
          SmsMessage(
            id: '${row['id'] ?? ''}',
            sender: '${row['sender'] ?? ''}',
            body: '${row['body'] ?? ''}',
            receivedAt: (row['receivedAt'] as num?)?.toInt() ?? 0,
          ),
    ];
    return SmsReadResult(outcome, messages);
  } on PlatformException {
    // A desktop or a test binding has no channel: that is not a crash, it is
    // "this build cannot read SMS here".
    return const SmsReadResult(SmsReadOutcome.noProvider);
  } on MissingPluginException {
    return const SmsReadResult(SmsReadOutcome.noProvider);
  }
}

/// Whether the permission is already held, without asking for it.
Future<bool> hasSmsPermission() async {
  try {
    return await _channel.invokeMethod<bool>('hasPermission') ?? false;
  } on PlatformException {
    return false;
  } on MissingPluginException {
    return false;
  }
}
