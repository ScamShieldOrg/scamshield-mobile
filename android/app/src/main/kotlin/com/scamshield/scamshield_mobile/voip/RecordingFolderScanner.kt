package com.scamshield.scamshield_mobile.voip

import android.content.ContentUris
import android.content.Context
import android.net.Uri
import android.os.Build
import android.provider.DocumentsContract
import android.provider.MediaStore
import java.io.File
import java.util.Locale

data class RecordingCandidate(
    val uriString: String,
    val displayName: String,
    val sizeBytes: Long,
    val lastModifiedMs: Long,
    val relativePath: String = "",
) {
    fun dedupKey(): String = "$displayName|$sizeBytes|$lastModifiedMs"
}

object RecordingFolderScanner {
    private val AUDIO_EXTENSIONS = setOf(
        "m4a", "amr", "aac", "mp3", "wav", "3gp", "3gpp", "ogg", "flac", "mp4", "awb",
    )
    private val CALL_PATH_HINTS = listOf(
        "record/call",
        "recordings/call",
        "call_rec",
        "callrecord",
        "call recordings",
        "sound_recorder/call",
        "call_recordings",
    )
    private val GENERIC_RECORD_HINTS = listOf("recordings/", "record/", "sound_recorder/")
    private val EXCLUDED_HINTS = listOf("ringtones/", "notifications/", "alarms/", "podcasts/", "audiobooks/")
    private val PHONE_IN_FILENAME = Regex("""(?<!\d)(0\d{8,10}|\+?84\d{8,10})(?!\d)""")

    fun isAudioFileName(name: String): Boolean {
        val dot = name.lastIndexOf('.')
        if (dot < 0 || dot == name.lastIndex) return false
        val ext = name.substring(dot + 1).lowercase(Locale.ROOT)
        return ext in AUDIO_EXTENSIONS
    }

    fun extractPhoneFromFilename(name: String): String? {
        return PHONE_IN_FILENAME.find(name)?.value
    }

    fun isLikelyCallRecordingPath(
        relativePath: String,
        displayName: String,
        callNumber: String? = null,
    ): Boolean {
        val pathLower = relativePath.replace('\\', '/').lowercase(Locale.ROOT)
        val nameLower = displayName.lowercase(Locale.ROOT)

        if (EXCLUDED_HINTS.any { pathLower.contains(it) }) {
            return false
        }
        if (CALL_PATH_HINTS.any { pathLower.contains(it) }) {
            return true
        }
        val callDigits = callNumber?.filter { it.isDigit() }.orEmpty()
        if (callDigits.length >= 6 && nameLower.contains(callDigits.takeLast(6))) {
            return true
        }
        if (GENERIC_RECORD_HINTS.any { pathLower.contains(it) }) {
            return nameLower.contains("call") || extractPhoneFromFilename(displayName) != null
        }
        return false
    }

    /**
     * Pure selection logic (unit-testable without Android framework).
     * When requireCallPath is true (MediaStore mode), filters out music/ringtones and
     * prioritizes call recordings matching the caller's number digits if available.
     */
    fun selectMatchingRecording(
        candidates: List<RecordingCandidate>,
        processedKeys: Set<String>,
        callStartMs: Long? = null,
        callEndMs: Long? = null,
        callNumber: String? = null,
        requireCallPath: Boolean = false,
    ): RecordingCandidate? {
        val filtered = candidates
            .filter { it.sizeBytes > 100L && isAudioFileName(it.displayName) }
            .filter { it.dedupKey() !in processedKeys }
            .filter { candidate ->
                if (!requireCallPath) {
                    true
                } else {
                    isLikelyCallRecordingPath(candidate.relativePath, candidate.displayName, callNumber)
                }
            }
            .filter { candidate ->
                if (callStartMs == null || callEndMs == null) {
                    true
                } else {
                    candidate.lastModifiedMs in (callStartMs - 10_000L)..(callEndMs + 30_000L)
                }
            }
        val callDigits = callNumber?.filter { it.isDigit() }.orEmpty()
        if (callDigits.length >= 6) {
            val numberMatch = filtered
                .filter { it.displayName.filter { ch -> ch.isDigit() }.contains(callDigits.takeLast(6)) }
                .maxByOrNull { it.lastModifiedMs }
            if (numberMatch != null) return numberMatch
        }
        return filtered.maxByOrNull { it.lastModifiedMs }
    }

    fun resolveCandidates(
        context: Context,
        safTreeUriOrPath: String,
    ): Pair<String, List<RecordingCandidate>> {
        val trimmed = safTreeUriOrPath.trim()
        if (trimmed.isNotEmpty()) {
            val safResults = scanFolder(context, trimmed)
            if (safResults.isNotEmpty()) {
                return "SAF" to safResults
            }
        }
        val mediaResults = scanMediaStore(context)
        return "MEDIA_STORE" to mediaResults
    }

    fun scanMediaStore(context: Context): List<RecordingCandidate> {
        val collection = MediaStore.Audio.Media.EXTERNAL_CONTENT_URI
        val projection = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            arrayOf(
                MediaStore.Audio.Media._ID,
                MediaStore.Audio.Media.DISPLAY_NAME,
                MediaStore.Audio.Media.RELATIVE_PATH,
                MediaStore.Audio.Media.SIZE,
                MediaStore.Audio.Media.DATE_MODIFIED,
            )
        } else {
            arrayOf(
                MediaStore.Audio.Media._ID,
                MediaStore.Audio.Media.DISPLAY_NAME,
                MediaStore.Audio.Media.DATA,
                MediaStore.Audio.Media.SIZE,
                MediaStore.Audio.Media.DATE_MODIFIED,
            )
        }
        val out = ArrayList<RecordingCandidate>()
        try {
            context.contentResolver.query(
                collection,
                projection,
                null,
                null,
                "${MediaStore.Audio.Media.DATE_MODIFIED} DESC",
            )?.use { cursor ->
                val idIdx = cursor.getColumnIndex(MediaStore.Audio.Media._ID)
                val nameIdx = cursor.getColumnIndex(MediaStore.Audio.Media.DISPLAY_NAME)
                val pathIdx = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    cursor.getColumnIndex(MediaStore.Audio.Media.RELATIVE_PATH)
                } else {
                    cursor.getColumnIndex(MediaStore.Audio.Media.DATA)
                }
                val sizeIdx = cursor.getColumnIndex(MediaStore.Audio.Media.SIZE)
                val modIdx = cursor.getColumnIndex(MediaStore.Audio.Media.DATE_MODIFIED)

                var count = 0
                while (cursor.moveToNext() && count < 200) {
                    val id = if (idIdx >= 0) cursor.getLong(idIdx) else continue
                    val name = if (nameIdx >= 0) cursor.getString(nameIdx) ?: "" else ""
                    val relPath = if (pathIdx >= 0) cursor.getString(pathIdx) ?: "" else ""
                    val size = if (sizeIdx >= 0) cursor.getLong(sizeIdx) else 0L
                    val modSec = if (modIdx >= 0) cursor.getLong(modIdx) else 0L
                    if (!isAudioFileName(name)) continue
                    val contentUri = ContentUris.withAppendedId(collection, id)
                    out.add(
                        RecordingCandidate(
                            uriString = contentUri.toString(),
                            displayName = name,
                            sizeBytes = size,
                            lastModifiedMs = modSec * 1000L,
                            relativePath = relPath,
                        ),
                    )
                    count += 1
                }
            }
        } catch (_: SecurityException) {
            return emptyList()
        }
        return out
    }

    fun oemInitialDocumentUri(manufacturer: String): Uri {
        val m = manufacturer.lowercase(Locale.ROOT)
        val docId = when {
            m.contains("vivo") || m.contains("iqoo") -> "primary:Recordings/Record/Call"
            m.contains("samsung") -> "primary:Recordings/Call"
            m.contains("xiaomi") || m.contains("redmi") || m.contains("poco") -> "primary:MIUI/sound_recorder/call_rec"
            m.contains("oppo") || m.contains("realme") || m.contains("oneplus") -> "primary:Music/Recordings/Call Recordings"
            m.contains("huawei") || m.contains("honor") -> "primary:Sounds/CallRecord"
            else -> "primary:Recordings"
        }
        return DocumentsContract.buildDocumentUri("com.android.externalstorage.documents", docId)
    }

    fun scanFolder(context: Context, folderUriOrPath: String): List<RecordingCandidate> {
        val trimmed = folderUriOrPath.trim()
        if (trimmed.isEmpty()) return emptyList()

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
                        relativePath = dir.absolutePath,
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
                        relativePath = parentDocId,
                    ),
                )
            }
        }
    }
}
