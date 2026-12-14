package com.aistudio.ledgercalc.xmkzpl

import android.Manifest
import android.content.pm.PackageManager
import android.database.Cursor
import android.net.Uri
import android.provider.Telephony
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Reads the phone's SMS inbox for the "add from messages" sheet.
 *
 * Transport only. Every judgement about what a message *means* — whether it is
 * spending, a card repayment, a bill reminder or junk — happens in Dart, where
 * it can be unit-tested on a machine with no phone. This file's whole job is to
 * hand back sender, body and timestamp, and to say honestly which of the
 * several ways a read can fail actually happened.
 *
 * The old build could not read SMS at all: no permission was declared and there
 * was no channel, so the feature had nowhere to start. `READ_SMS` is a
 * dangerous permission and is requested at the moment the person taps the
 * button, never on launch.
 */
class SmsInboxReader(private val host: MainActivity) {
    companion object {
        const val CHANNEL = "com.aistudio.ledgercalc/sms"
        const val PERMISSION_CODE = 4713

        /** Newest-first window cap. A sheet is a review list, not an archive. */
        private const val MAX_ROWS = 2000
    }

    /** A read waiting for the person to answer the permission dialog. */
    private var pendingResult: MethodChannel.Result? = null
    private var pendingSince: Long = 0
    private var pendingLimit: Int = 0

    fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "readInbox" -> {
                val since = (call.argument<Number>("sinceMs") ?: 0L).toLong()
                val limit = (call.argument<Number>("limit") ?: 400).toInt()
                read(since, limit, result)
            }
            "hasPermission" -> result.success(
                host.checkSelfPermission(Manifest.permission.READ_SMS) ==
                    PackageManager.PERMISSION_GRANTED,
            )
            else -> result.notImplemented()
        }
    }

    private fun read(sinceMs: Long, limit: Int, result: MethodChannel.Result) {
        if (host.checkSelfPermission(Manifest.permission.READ_SMS) !=
            PackageManager.PERMISSION_GRANTED
        ) {
            // One read at a time: a second tap while the dialog is up would
            // otherwise overwrite the first result and strand it forever.
            if (pendingResult != null) {
                result.success(outcome("busy"))
                return
            }
            pendingResult = result
            pendingSince = sinceMs
            pendingLimit = limit
            host.requestPermissions(arrayOf(Manifest.permission.READ_SMS), PERMISSION_CODE)
            return
        }
        result.success(query(sinceMs, limit))
    }

    /** Called by the activity when the permission dialog is answered. */
    fun onPermissionResult(granted: Boolean) {
        val result = pendingResult ?: return
        val since = pendingSince
        val limit = pendingLimit
        pendingResult = null
        if (!granted) {
            result.success(outcome("permissionDenied"))
            return
        }
        result.success(query(since, limit))
    }

    private fun outcome(
        name: String,
        rows: List<Map<String, Any?>> = emptyList(),
    ): Map<String, Any?> = mapOf("outcome" to name, "messages" to rows)

    private fun query(sinceMs: Long, limit: Int): Map<String, Any?> {
        val provider: Uri = Telephony.Sms.Inbox.CONTENT_URI
        val capped = if (limit <= 0) 400 else minOf(limit, MAX_ROWS)
        val rows = ArrayList<Map<String, Any?>>(capped)
        var cursor: Cursor? = null
        try {
            cursor = host.contentResolver.query(
                provider,
                arrayOf(
                    Telephony.Sms._ID,
                    Telephony.Sms.ADDRESS,
                    Telephony.Sms.BODY,
                    Telephony.Sms.DATE,
                ),
                if (sinceMs > 0) "${Telephony.Sms.DATE} >= ?" else null,
                if (sinceMs > 0) arrayOf(sinceMs.toString()) else null,
                "${Telephony.Sms.DATE} DESC",
            )
            if (cursor == null) {
                // A tablet, an emulator or a device with no SMS provider: the
                // content provider does not exist, which is a device fact and
                // not a failure of the app.
                return outcome("noProvider")
            }
            while (cursor.moveToNext() && rows.size < capped) {
                val body = cursor.getString(2) ?: ""
                if (body.isEmpty()) continue
                rows.add(
                    mapOf(
                        "id" to cursor.getString(0),
                        "sender" to (cursor.getString(1) ?: ""),
                        "body" to body,
                        "receivedAt" to cursor.getLong(3),
                    ),
                )
            }
        } catch (e: SecurityException) {
            return outcome("permissionDenied")
        } catch (e: Exception) {
            return outcome("failed")
        } finally {
            try {
                cursor?.close()
            } catch (_: Exception) {
            }
        }
        return if (rows.isEmpty()) outcome("empty")
        else mapOf("outcome" to "ok", "messages" to rows)
    }
}
