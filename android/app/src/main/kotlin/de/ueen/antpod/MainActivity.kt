package de.ueen.antpod

import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.provider.OpenableColumns
import android.provider.DocumentsContract
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * Adds the "antpod/files" channel:
 *   saveFile(name, mime, path)  lets the user pick where to save a copy of
 *                               [path] (file_selector can't save on Android);
 *                               true when saved, false when cancelled.
 *   openDownloads()             opens the downloaded episodes in the Files
 *                               app ([EpisodesProvider]); false when no app
 *                               could.
 *   copyUri(uri)                copies an opened file (a content:// uri
 *                               from "open with" or pickAudio) into the
 *                               cache under its own name; its path.
 *   pickAudio(extensions)       lets the user pick audio (or video) files;
 *                               their uris (audio and video types, or a
 *                               name with one of [extensions]), null when
 *                               cancelled. Only the
 *                               uris: file_selector would hand Dart the
 *                               whole file in memory, too much for an
 *                               audiobook.
 */
class MainActivity : AudioServiceActivity() {
    companion object {
        private const val SAVE_REQUEST = 0x5A7E
        private const val PICK_REQUEST = 0x5A7F
    }

    /** The file being saved and the call waiting for the picker. */
    private var pendingSave: Pair<File, MethodChannel.Result>? = null

    /** The call waiting for the audio picker, and the extensions it takes. */
    private var pendingPick: Pair<List<String>, MethodChannel.Result>? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "antpod/files")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "saveFile" -> saveFile(
                        call.argument<String>("name")!!,
                        call.argument<String>("mime")!!,
                        call.argument<String>("path")!!,
                        result,
                    )
                    "openDownloads" -> result.success(openDownloads())
                    "copyUri" -> copyUri(Uri.parse(call.argument<String>("uri")!!), result)
                    "pickAudio" -> pickAudio(call.argument<List<String>>("extensions")!!, result)
                    else -> result.notImplemented()
                }
            }
    }

    private fun saveFile(name: String, mime: String, path: String, result: MethodChannel.Result) {
        pendingSave?.second?.success(false)
        pendingSave = File(path) to result
        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT)
            .addCategory(Intent.CATEGORY_OPENABLE)
            .setType(mime)
            .putExtra(Intent.EXTRA_TITLE, name)
        try {
            startActivityForResult(intent, SAVE_REQUEST)
        } catch (e: ActivityNotFoundException) {
            pendingSave = null
            result.error("no_picker", e.message, null)
        }
    }

    private fun pickAudio(extensions: List<String>, result: MethodChannel.Result) {
        pendingPick?.second?.success(null)
        pendingPick = extensions to result
        // m4b audiobooks are often typed as plain bytes: filtered by name below.
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT)
            .addCategory(Intent.CATEGORY_OPENABLE)
            .setType("*/*")
            .putExtra(
                Intent.EXTRA_MIME_TYPES,
                arrayOf("audio/*", "video/*", "application/ogg", "application/octet-stream"),
            )
            .putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
        try {
            startActivityForResult(intent, PICK_REQUEST)
        } catch (e: ActivityNotFoundException) {
            pendingPick = null
            result.error("no_picker", e.message, null)
        }
    }

    private fun picked(data: Intent?, extensions: List<String>): List<String> {
        val uris = mutableListOf<Uri>()
        val clip = data?.clipData
        if (clip != null) {
            for (i in 0 until clip.itemCount) clip.getItemAt(i).uri?.let { uris.add(it) }
        } else {
            data?.data?.let { uris.add(it) }
        }
        return uris.filter { uri ->
            val type = contentResolver.getType(uri) ?: ""
            type.startsWith("audio/") || type.startsWith("video/") ||
                type == "application/ogg" ||
                displayName(uri).substringAfterLast('.', "").lowercase() in extensions
        }.map { it.toString() }
    }

    @Deprecated("FlutterActivity is no ComponentActivity: no result API")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == PICK_REQUEST) {
            val (extensions, result) = pendingPick ?: return
            pendingPick = null
            result.success(if (resultCode == RESULT_OK) picked(data, extensions) else null)
            return
        }
        if (requestCode != SAVE_REQUEST) return
        val (file, result) = pendingSave ?: return
        pendingSave = null
        val uri = data?.data
        if (resultCode != RESULT_OK || uri == null) {
            result.success(false)
            return
        }
        Thread {
            val error = try {
                contentResolver.openOutputStream(uri, "w")!!.use { out ->
                    file.inputStream().use { it.copyTo(out) }
                }
                null
            } catch (e: Exception) {
                e
            }
            runOnUiThread {
                if (error == null) result.success(true)
                else result.error("write_failed", error.message, null)
            }
        }.start()
    }

    /** The file name [uri] goes by, else "audio". */
    private fun displayName(uri: Uri): String {
        val name = try {
            contentResolver.query(
                uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null,
            )?.use { c ->
                if (c.moveToFirst()) c.getString(0) else null
            }
        } catch (e: Exception) {
            null
        } ?: uri.lastPathSegment ?: "audio"
        return name.substringAfterLast('/').ifBlank { "audio" }
    }

    /** [uri] into a folder of its own in the cache, off the main thread. */
    private fun copyUri(uri: Uri, result: MethodChannel.Result) {
        Thread {
            val path = try {
                val name = displayName(uri)
                val dir = File(cacheDir, "open/${System.nanoTime()}").apply { mkdirs() }
                val dest = File(dir, name)
                contentResolver.openInputStream(uri)!!.use { input ->
                    dest.outputStream().use { input.copyTo(it) }
                }
                dest.path
            } catch (e: Exception) {
                null
            }
            runOnUiThread { result.success(path) }
        }.start()
    }

    /** The Files app at AntPod's place, else at its folder. */
    private fun openDownloads(): Boolean {
        val authority = "$packageName.episodes"
        EpisodesProvider.dir(this).mkdirs()
        val targets = listOf(
            DocumentsContract.buildRootUri(authority, EpisodesProvider.ROOT) to
                DocumentsContract.Root.MIME_TYPE_ITEM,
            DocumentsContract.buildDocumentUri(authority, EpisodesProvider.ROOT) to
                DocumentsContract.Document.MIME_TYPE_DIR,
        )
        for ((uri, type) in targets) {
            try {
                startActivity(
                    Intent(Intent.ACTION_VIEW)
                        .setDataAndType(uri, type)
                        .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION),
                )
                return true
            } catch (e: ActivityNotFoundException) {
                // Try the next one.
            }
        }
        return false
    }
}
