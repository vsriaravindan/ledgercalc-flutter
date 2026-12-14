package com.aistudio.ledgercalc.xmkzpl

import android.Manifest
import android.app.Activity
import android.content.ContentValues
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.provider.OpenableColumns
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream

/**
 * Saves exported statements where the person can actually find them:
 * Download/<folder> on Android 10 and newer through MediaStore, and the public
 * Download folder on older releases behind the legacy storage permission.
 *
 * The old build wrote exports to the app's private cache, which no file manager
 * can open and which Android deletes under pressure. A plain File write to the
 * public Download folder stopped working in API 29, hence MediaStore.
 */
class MainActivity : FlutterActivity() {
    private val channel = "com.aistudio.ledgercalc/export"
    private val legacyPermissionCode = 4711

    /// The "add from messages" reader. Its permission flow is separate from the
    /// storage one above; both answer through `onRequestPermissionsResult`, so
    /// each is dispatched by its own request code.
    private val smsReader by lazy { SmsInboxReader(this) }


    /// Held while a save waits for the person to grant storage access on
    /// Android 7-9, so the export finishes instead of failing on a permission
    /// prompt the old build never showed.
    private var waitingSave: (() -> Map<String, Any?>)? = null
    private var waitingResult: MethodChannel.Result? = null

    /// Held while the system file picker is open, so a restore survives the
    /// activity being recreated and so a second tap cannot open two pickers.
    private val pickRequestCode = 4712
    private var pickResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "save" -> {
                        val bytes = call.argument<ByteArray>("bytes")
                        val folder = call.argument<String>("folder") ?: "ledgercalc"
                        val fileName = call.argument<String>("fileName")
                        val mime = call.argument<String>("mime") ?: "application/octet-stream"
                        if (bytes == null || fileName.isNullOrEmpty()) {
                            result.error("bad_args", "bytes and fileName are required", null)
                            return@setMethodCallHandler
                        }
                        val needsPermission = Build.VERSION.SDK_INT < Build.VERSION_CODES.Q &&
                            checkSelfPermission(Manifest.permission.WRITE_EXTERNAL_STORAGE) !=
                            PackageManager.PERMISSION_GRANTED
                        if (needsPermission) {
                            // Ask, then do the save in onRequestPermissionsResult.
                            waitingSave = { save(bytes, folder, fileName, mime) }
                            waitingResult = result
                            requestPermissions(
                                arrayOf(Manifest.permission.WRITE_EXTERNAL_STORAGE),
                                legacyPermissionCode,
                            )
                            return@setMethodCallHandler
                        }
                        try {
                            result.success(save(bytes, folder, fileName, mime))
                        } catch (e: Exception) {
                            result.error("save_failed", e.message ?: e.toString(), null)
                        }
                    }
                    "downloadFolder" -> result.success("Download")
                    "pickBackup" -> pickBackup(result)
                    else -> result.notImplemented()
                }
            }

        // The SMS reader rides its own channel so the export one stays untouched.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, SmsInboxReader.CHANNEL)
            .setMethodCallHandler { call, result -> smsReader.onMethodCall(call, result) }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == SmsInboxReader.PERMISSION_CODE) {
            smsReader.onPermissionResult(
                grantResults.isNotEmpty() &&
                    grantResults[0] == PackageManager.PERMISSION_GRANTED,
            )
            return
        }
        if (requestCode != legacyPermissionCode) return

        val action = waitingSave
        val result = waitingResult
        waitingSave = null
        waitingResult = null
        if (result == null) return
        val granted = grantResults.isNotEmpty() &&
            grantResults[0] == PackageManager.PERMISSION_GRANTED
        if (!granted || action == null) {
            result.error(
                "permission_denied",
                "storage permission not granted: allow it and export again",
                null,
            )
            return
        }
        try {
            result.success(action())
        } catch (e: Exception) {
            result.error("save_failed", e.message ?: e.toString(), null)
        }
    }

    /// Opens the system file picker for a .json backup and returns its bytes.
    ///
    /// An app cannot read a file the person put in Download without this: since
    /// API 29 the storage permission grants nothing there, and a raw path would
    /// only work for files this app itself wrote.
    private fun pickBackup(result: MethodChannel.Result) {
        if (pickResult != null) {
            result.error("busy", "A file is already being picked.", null)
            return
        }
        pickResult = result
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "application/json"
            putExtra(
                Intent.EXTRA_MIME_TYPES,
                arrayOf("application/json", "text/plain", "application/octet-stream"),
            )
        }
        try {
            startActivityForResult(intent, pickRequestCode)
        } catch (e: Exception) {
            pickResult = null
            result.error("no_picker", e.message ?: "No file picker on this device.", null)
        }
    }

    @Deprecated("startActivityForResult is the route the channel's save flow already uses")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != pickRequestCode) return
        val result = pickResult ?: return
        pickResult = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            // BackupIo treats an error code containing "cancel" as "they changed
            // their mind", not as a failure worth a message.
            result.error("cancelled", "No file was picked.", null)
            return
        }
        try {
            val bytes = contentResolver.openInputStream(uri)?.use { it.readBytes() }
                ?: throw IllegalStateException("The file could not be opened.")
            val name = queryFileName(uri) ?: "backup.json"
            result.success(mapOf("bytes" to bytes, "name" to name))
        } catch (e: Exception) {
            result.error("read_failed", e.message ?: e.toString(), null)
        }
    }

    private fun queryFileName(uri: Uri): String? =
        contentResolver.query(uri, null, null, null, null)?.use { c ->
            val i = c.getColumnIndex(OpenableColumns.DISPLAY_NAME)
            if (i >= 0 && c.moveToFirst()) c.getString(i) else null
        }

    private fun save(
        bytes: ByteArray,
        folder: String,
        fileName: String,
        mime: String,
    ): Map<String, Any?> {
        val clean = folder.trim().trim('/').ifEmpty { "ledgercalc" }
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            saveViaMediaStore(bytes, clean, fileName, mime)
        } else {
            saveLegacy(bytes, clean, fileName)
        }
    }

    private fun saveViaMediaStore(
        bytes: ByteArray,
        folder: String,
        fileName: String,
        mime: String,
    ): Map<String, Any?> {
        val relative = "${Environment.DIRECTORY_DOWNLOADS}/$folder"
        val resolver = applicationContext.contentResolver
        val collection = MediaStore.Downloads.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)

        // A second export of the same statement replaces the first instead of
        // leaving "statement (1).pdf" behind. Failing to clean up is harmless.
        try {
            resolver.delete(
                collection,
                "${MediaStore.MediaColumns.DISPLAY_NAME} = ? AND " +
                    "${MediaStore.MediaColumns.RELATIVE_PATH} LIKE ?",
                arrayOf(fileName, "$relative%"),
            )
        } catch (_: Exception) {
        }

        val values = ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, fileName)
            put(MediaStore.MediaColumns.MIME_TYPE, mime)
            put(MediaStore.MediaColumns.RELATIVE_PATH, relative)
            put(MediaStore.MediaColumns.IS_PENDING, 1)
        }
        val uri = resolver.insert(collection, values)
            ?: throw IllegalStateException("Android refused to create the file in $relative")
        try {
            resolver.openOutputStream(uri)?.use {
                it.write(bytes)
                it.flush()
            } ?: throw IllegalStateException("Could not open the new file for writing")
            val done = ContentValues().apply { put(MediaStore.MediaColumns.IS_PENDING, 0) }
            resolver.update(uri, done, null, null)
        } catch (e: Exception) {
            try {
                resolver.delete(uri, null, null)
            } catch (_: Exception) {
            }
            throw e
        }
        return mapOf(
            "path" to "$relative/$fileName",
            "uri" to uri.toString(),
            "location" to "Download/$folder/$fileName",
        )
    }

    @Suppress("DEPRECATION")
    private fun saveLegacy(bytes: ByteArray, folder: String, fileName: String): Map<String, Any?> {
        if (checkSelfPermission(Manifest.permission.WRITE_EXTERNAL_STORAGE) !=
            PackageManager.PERMISSION_GRANTED
        ) {
            // Android 7-9 only: without the grant there is no public folder to
            // write to, and the Dart side turns this into a plain sentence.
            throw SecurityException("storage permission not granted")
        }
        val dir = File(
            Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS),
            folder,
        )
        if (!dir.exists() && !dir.mkdirs()) {
            throw IllegalStateException("Could not create ${dir.absolutePath}")
        }
        val out = File(dir, fileName)
        FileOutputStream(out).use {
            it.write(bytes)
            it.flush()
        }
        return mapOf(
            "path" to out.absolutePath,
            "uri" to null,
            "location" to "Download/$folder/$fileName",
        )
    }
}
