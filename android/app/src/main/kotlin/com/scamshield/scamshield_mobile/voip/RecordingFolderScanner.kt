package com.scamshield.scamshield_mobile.voip

import android.content.Context
import android.net.Uri
import android.provider.DocumentsContract
import java.io.File
import java.util.Locale

data class RecordingCandidate(
    val uriString: String,
    val displayName: String,
    val sizeBytes: Long,
    val lastModifiedMs: Long,
) {
    fun dedupKey(): String = "$displayName|$sizeBytes|$lastModifiedMs"
}

object RecordingFolderScanner {
    private val AUDIO_EXTENSIONS = setOf(
        "m4a", "amr", "aac", "mp3", "wav", "3gp", "3gpp", "ogg", "flac", "mp4", "awb",
    )

    fun isAudioFileName(name: String): Boolean {
        val dot = name.lastIndexOf('.')
        if (dot < 0 || dot == name.lastIndex) return false
        val ext = name.substring(dot + 1).lowercase(Locale.ROOT)
        return ext in AUDIO_EXTENSIONS
    }

    /**
     * Pure selection logic (unit-testable without Android framework).
     * When callStartMs/callEndMs are provided, picks the newest unprocessed audio file
     * modified inside [callStartMs - 10s, callEndMs + 30s]. When null (manual rescan),
     * picks the newest unprocessed audio file overall.
     */
    fun selectMatchingRecording(
        candidates: List<RecordingCandidate>,
        processedKeys: Set<String>,
        callStartMs: Long? = null,
        callEndMs: Long? = null,
    ): RecordingCandidate? {
        val filtered = candidates
            .filter { it.sizeBytes > 100L && isAudioFileName(it.displayName) }
            .filter { it.dedupKey() !in processedKeys }
            .filter { candidate ->
                if (callStartMs == null || callEndMs == null) {
                    true
                } else {
                    candidate.lastModifiedMs in (callStartMs - 10_000L)..(callEndMs + 30_000L)
                }
            }
        return filtered.maxByOrNull { it.lastModifiedMs }
    }

    fun scanFolder(context: Context, folderUriOrPath: String): List<RecordingCandidate> {
        val trimmed = folderUriOrPath.trim()
        if (trimmed.isEmpty()) return emptyList()

        // Support direct filesystem path (e.g. file:///... or /sdcard/...) for AVD/debug tests
        if (trimmed.startsWith("/") || trimmed.startsWith("file://")) {
            val dir = if (trimmed.startsWith("file://")) File(Uri.parse(trimmed).path ?: "") else File(trimmed)
            return scanLocalDirectory(dir, maxDepth = 1)
        }

        val treeUri = Uri.parse(trimmed)
        val rootDocId = try {
            DocumentsContract.getTreeDocumentId(treeUri)
        } catch (_: Exception) {
            return emptyList()
        }
        val out = ArrayList<RecordingCandidate>()
        querySafChildren(context, treeUri, rootDocId, depth = 0, maxDepth = 1, out = out)
        return out
    }

    private fun scanLocalDirectory(dir: File, maxDepth: Int, depth: Int = 0): List<RecordingCandidate> {
        if (!dir.exists() || !dir.isDirectory) return emptyList()
        val results = ArrayList<RecordingCandidate>()
        val children = dir.listFiles() ?: return emptyList()
        for (child in children) {
            if (child.isDirectory && depth < maxDepth) {
                results.addAll(scanLocalDirectory(child, maxDepth, depth + 1))
            } else if (child.isFile && isAudioFileName(child.name)) {
                results.add(
                    RecordingCandidate(
                        uriString = Uri.fromFile(child).toString(),
                        displayName = child.name,
                        sizeBytes = child.length(),
                        lastModifiedMs = child.lastModified(),
                    ),
                )
            }
        }
        return results
    }

    private fun querySafChildren(
        context: Context,
        treeUri: Uri,
        parentDocId: String,
        depth: Int,
        maxDepth: Int,
        out: MutableList<RecordingCandidate>,
    ) {
        val childrenUri = DocumentsContract.buildChildDocumentsUriUsingTree(treeUri, parentDocId)
        val projection = arrayOf(
            DocumentsContract.Document.COLUMN_DOCUMENT_ID,
            DocumentsContract.Document.COLUMN_DISPLAY_NAME,
            DocumentsContract.Document.COLUMN_MIME_TYPE,
            DocumentsContract.Document.COLUMN_SIZE,
            DocumentsContract.Document.COLUMN_LAST_MODIFIED,
        )
        context.contentResolver.query(childrenUri, projection, null, null, null)?.use { cursor ->
            val idIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DOCUMENT_ID)
            val nameIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DISPLAY_NAME)
            val mimeIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_MIME_TYPE)
            val sizeIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_SIZE)
            val modIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_LAST_MODIFIED)

            while (cursor.moveToNext()) {
                val docId = if (idIdx >= 0) cursor.getString(idIdx) else continue
                val name = if (nameIdx >= 0) cursor.getString(nameIdx) ?: "" else ""
                val mime = if (mimeIdx >= 0) cursor.getString(mimeIdx) ?: "" else ""
                val size = if (sizeIdx >= 0) cursor.getLong(sizeIdx) else 0L
                val modified = if (modIdx >= 0) cursor.getLong(modIdx) else 0L

                if (mime == DocumentsContract.Document.MIME_TYPE_DIR) {
                    if (depth < maxDepth) {
                        querySafChildren(context, treeUri, docId, depth + 1, maxDepth, out)
                    }
                    continue
                }
                if (!isAudioFileName(name)) continue
                val docUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, docId)
                out.add(
                    RecordingCandidate(
                        uriString = docUri.toString(),
                        displayName = name,
                        sizeBytes = size,
                        lastModifiedMs = modified,
                    ),
                )
            }
        }
    }
}
