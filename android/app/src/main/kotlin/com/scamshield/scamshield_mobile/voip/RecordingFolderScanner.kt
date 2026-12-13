package com.scamshield.scamshield_mobile.voip

import android.content.ContentUris
import android.content.Context
import android.net.Uri
import android.os.Build
import android.provider.DocumentsContract
import android.provider.MediaStore
import com.scamshield.scamshield_mobile.call.CallNumberMatcher
import java.io.File
import java.util.Locale
import kotlin.math.abs

data class RecordingCandidate(
    val uriString: String,
    val displayName: String,
    val sizeBytes: Long,
    val lastModifiedMs: Long,
    val relativePath: String = "",
) {
    fun dedupKey(): String = "$displayName|$sizeBytes|$lastModifiedMs"
}

data class TaggedCandidate(
    val candidate: RecordingCandidate,
    val sourceMode: String,
    val fromSaf: Boolean,
)

data class ResolvedRecording(
    val candidate: RecordingCandidate,
    val callNumber: String,
    val direction: String? = null,
    val callStartMs: Long? = null,
    val callEndMs: Long? = null,
    val durationSec: Long? = null,
)

data class SelectedRecording(
    val sourceMode: String,
    val match: ResolvedRecording?,
    val scannedCount: Int,
    val skippedWithoutPhoneCount: Int = 0,
) {
    val candidate: RecordingCandidate? get() = match?.candidate
}

data class PickerRecordingItem(
    val id: String,
    val audioUri: String,
    val displayName: String,
    val sizeBytes: Long,
    val lastModifiedMs: Long,
    val relativePath: String,
    val sourceMode: String,
    val callNumber: String,
    val contactName: String,
    val direction: String,
    val callTimestampMs: Long,
    val endedAtMs: Long,
    val durationSec: Long,
    val analysisState: String,
    val existingRecordId: String,
    val verdict: String,
) {
    fun toMap(): Map<String, Any?> = mapOf(
        "id" to id,
        "audioUri" to audioUri,
        "displayName" to displayName,
        "sizeBytes" to sizeBytes,
        "lastModifiedMs" to lastModifiedMs,
        "relativePath" to relativePath,
        "sourceMode" to sourceMode,
        "callNumber" to callNumber,
        "contactName" to contactName,
        "direction" to direction,
        "callTimestampMs" to callTimestampMs,
        "endedAtMs" to endedAtMs,
        "durationSec" to durationSec,
        "analysisState" to analysisState,
        "existingRecordId" to existingRecordId,
        "verdict" to verdict,
    )
}

data class PickerScanResult(
    val items: List<PickerRecordingItem>,
    val skippedWithoutPhoneCount: Int,
    val callLogPermissionGranted: Boolean,
) {
    fun toMap(): Map<String, Any?> = mapOf(
        "items" to items.map { it.toMap() },
        "skippedWithoutPhoneCount" to skippedWithoutPhoneCount,
        "callLogPermissionGranted" to callLogPermissionGranted,
    )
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
    private val CALL_NAME_HINTS = listOf(
        "call",
        "cuocgoi",
        "cuộc gọi",
        "incoming",
        "outgoing",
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

    fun resolvePhoneNumber(displayName: String, callNumber: String? = null): String? {
        return CallNumberMatcher.sanitizePhoneNumber(callNumber)
            ?: extractPhoneFromFilename(displayName)
    }

    fun hasConflictingCallerNumber(displayName: String, callNumber: String?): Boolean {
        val validCall = CallNumberMatcher.sanitizePhoneNumber(callNumber) ?: return false
        val callCanonical = CallNumberMatcher.normalize(validCall)
        val extracted = extractPhoneFromFilename(displayName) ?: return false
        val fileCanonical = CallNumberMatcher.normalize(extracted)
        if (fileCanonical.length < CallNumberMatcher.MIN_VALID_PHONE_DIGITS) return false
        return fileCanonical != callCanonical && fileCanonical.takeLast(6) != callCanonical.takeLast(6)
    }

    fun matchesCallerNumber(displayName: String, callNumber: String?): Boolean {
        val validCall = CallNumberMatcher.sanitizePhoneNumber(callNumber) ?: return false
        val callCanonical = CallNumberMatcher.normalize(validCall)
        val extracted = extractPhoneFromFilename(displayName)
        if (extracted != null) {
            val fileCanonical = CallNumberMatcher.normalize(extracted)
            if (fileCanonical == callCanonical || fileCanonical.takeLast(6) == callCanonical.takeLast(6)) {
                return true
            }
        }
        val nameDigits = displayName.filter { it.isDigit() }
        return nameDigits.contains(callCanonical.takeLast(6))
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
        if (hasConflictingCallerNumber(displayName, callNumber)) {
            return false
        }
        if (CALL_PATH_HINTS.any { pathLower.contains(it) }) {
            return true
        }
        if (matchesCallerNumber(displayName, callNumber)) {
            return true
        }
        if (extractPhoneFromFilename(displayName) != null) {
            return true
        }
        if (CALL_NAME_HINTS.any { nameLower.contains(it) }) {
            return true
        }
        if (GENERIC_RECORD_HINTS.any { pathLower.contains(it) }) {
            return nameLower.contains("call") || extractPhoneFromFilename(displayName) != null
        }
        return false
    }

    private const val MILLIS_PER_DAY = 86_400_000L
    private const val DEDUP_TIMESTAMP_TOLERANCE_MS = 2_000L
    private const val CALL_LOG_QUERY_MARGIN_MS = 60_000L

    private data class ResolvedTagged(
        val tagged: TaggedCandidate,
        val resolved: ResolvedRecording,
        val matchedCallLog: CallLogEntry?,
    )

    private data class TaggedSelectionResult(
        val chosen: ResolvedTagged?,
        val skippedWithoutPhoneKeys: Set<String>,
    )

    private data class DraftPickerItem(
        val tagged: TaggedCandidate,
        val callNumber: String,
        val contactName: String,
        val direction: String,
        val callTimestampMs: Long,
        val endedAtMs: Long,
        val durationSec: Long,
        val hasCallLogMatch: Boolean,
    )

    fun mergeAndDeduplicateSources(
        safCandidates: List<RecordingCandidate>,
        mediaStoreCandidates: List<RecordingCandidate>,
    ): List<TaggedCandidate> {
        val merged = ArrayList<TaggedCandidate>(safCandidates.size + mediaStoreCandidates.size)
        val seenDedupKeys = HashSet<String>()
        val seenByNameAndSize = HashMap<Pair<String, Long>, MutableList<Long>>()

        fun tryAdd(candidate: RecordingCandidate, sourceMode: String, fromSaf: Boolean) {
            val key = candidate.dedupKey()
            if (key in seenDedupKeys) return
            val nameSizeKey = candidate.displayName.lowercase(Locale.ROOT) to candidate.sizeBytes
            val existingTimestamps = seenByNameAndSize[nameSizeKey]
            if (existingTimestamps != null &&
                existingTimestamps.any { abs(it - candidate.lastModifiedMs) <= DEDUP_TIMESTAMP_TOLERANCE_MS }
            ) {
                return
            }
            seenDedupKeys.add(key)
            seenByNameAndSize.getOrPut(nameSizeKey) { ArrayList() }.add(candidate.lastModifiedMs)
            merged.add(TaggedCandidate(candidate = candidate, sourceMode = sourceMode, fromSaf = fromSaf))
        }

        for (candidate in safCandidates) {
            tryAdd(candidate, sourceMode = "SAF", fromSaf = true)
        }
        for (candidate in mediaStoreCandidates) {
            tryAdd(candidate, sourceMode = "MEDIA_STORE", fromSaf = false)
        }
        return merged
    }

    private fun selectFromTagged(
        candidates: List<TaggedCandidate>,
        processedKeys: Set<String>,
        callStartMs: Long? = null,
        callEndMs: Long? = null,
        callNumber: String? = null,
        isAutomatic: Boolean = false,
        callLogs: List<CallLogEntry> = emptyList(),
    ): TaggedSelectionResult {
        val eligible = candidates
            .filter { it.candidate.sizeBytes > 100L && isAudioFileName(it.candidate.displayName) }
            .filter { it.candidate.dedupKey() !in processedKeys }
            .filterNot { hasConflictingCallerNumber(it.candidate.displayName, callNumber) }
            .filter { tagged ->
                val candidate = tagged.candidate
                val pathLower = candidate.relativePath.replace('\\', '/').lowercase(Locale.ROOT)
                if (EXCLUDED_HINTS.any { pathLower.contains(it) }) {
                    false
                } else if (tagged.fromSaf && !isAutomatic) {
                    true
                } else {
                    isLikelyCallRecordingPath(candidate.relativePath, candidate.displayName, callNumber)
                }
            }
            .filter { tagged ->
                if (callStartMs == null || callEndMs == null) {
                    true
                } else {
                    tagged.candidate.lastModifiedMs in (callStartMs - 10_000L)..(callEndMs + 30_000L)
                }
            }

        val resolved = ArrayList<ResolvedTagged>(eligible.size)
        val skippedWithoutPhoneKeys = LinkedHashSet<String>()
        val sanitizedTriggerNumber = CallNumberMatcher.sanitizePhoneNumber(callNumber)
        for (tagged in eligible) {
            val candidate = tagged.candidate
            val matchedLog = CallLogRecordingMatcher.matchRecording(
                candidate = candidate,
                callLogs = callLogs,
                preferredCallNumber = callNumber,
            )
            val phone = sanitizedTriggerNumber
                ?: matchedLog?.number
                ?: extractPhoneFromFilename(candidate.displayName)
            if (phone != null) {
                resolved.add(
                    ResolvedTagged(
                        tagged = tagged,
                        resolved = ResolvedRecording(
                            candidate = candidate,
                            callNumber = phone,
                            direction = matchedLog?.direction,
                            callStartMs = matchedLog?.dateMs,
                            callEndMs = matchedLog?.endedAtMs,
                            durationSec = matchedLog?.durationSec,
                        ),
                        matchedCallLog = matchedLog,
                    ),
                )
            } else {
                skippedWithoutPhoneKeys.add(candidate.dedupKey())
            }
        }

        val recencyComparator = compareBy<ResolvedTagged>(
            { it.resolved.candidate.lastModifiedMs },
            { if (it.tagged.fromSaf) 1 else 0 },
        )
        if (sanitizedTriggerNumber != null) {
            val numberMatch = resolved
                .filter { item ->
                    matchesCallerNumber(item.resolved.candidate.displayName, sanitizedTriggerNumber) ||
                        (item.matchedCallLog != null &&
                            CallLogRecordingMatcher.numbersMatch(item.matchedCallLog.number, sanitizedTriggerNumber))
                }
                .maxWithOrNull(recencyComparator)
            if (numberMatch != null) {
                return TaggedSelectionResult(numberMatch, skippedWithoutPhoneKeys)
            }
        }
        return TaggedSelectionResult(
            chosen = resolved.maxWithOrNull(recencyComparator),
            skippedWithoutPhoneKeys = skippedWithoutPhoneKeys,
        )
    }

    fun selectMatchingRecording(
        candidates: List<RecordingCandidate>,
        processedKeys: Set<String>,
        callStartMs: Long? = null,
        callEndMs: Long? = null,
        callNumber: String? = null,
        requireCallPath: Boolean = false,
        callLogs: List<CallLogEntry> = emptyList(),
    ): RecordingCandidate? {
        val tagged = candidates.map {
            TaggedCandidate(
                candidate = it,
                sourceMode = if (requireCallPath) "MEDIA_STORE" else "SAF",
                fromSaf = !requireCallPath,
            )
        }
        return selectFromTagged(
            candidates = tagged,
            processedKeys = processedKeys,
            callStartMs = callStartMs,
            callEndMs = callEndMs,
            callNumber = callNumber,
            isAutomatic = false,
            callLogs = callLogs,
        ).chosen?.resolved?.candidate
    }

    fun selectFromSources(
        safCandidates: List<RecordingCandidate>,
        mediaStoreCandidates: () -> List<RecordingCandidate>,
        processedKeys: Set<String>,
        callStartMs: Long? = null,
        callEndMs: Long? = null,
        callNumber: String? = null,
        isAutomatic: Boolean = false,
        callLogs: List<CallLogEntry> = emptyList(),
    ): SelectedRecording {
        val media = mediaStoreCandidates()
        val merged = mergeAndDeduplicateSources(safCandidates, media)
        val selection = selectFromTagged(
            candidates = merged,
            processedKeys = processedKeys,
            callStartMs = callStartMs,
            callEndMs = callEndMs,
            callNumber = callNumber,
            isAutomatic = isAutomatic,
            callLogs = callLogs,
        )
        val mode = when {
            selection.chosen != null -> selection.chosen.tagged.sourceMode
            safCandidates.isNotEmpty() -> "SAF+MEDIA_STORE"
            else -> "MEDIA_STORE"
        }
        return SelectedRecording(
            sourceMode = mode,
            match = selection.chosen?.resolved,
            scannedCount = merged.size,
            skippedWithoutPhoneCount = selection.skippedWithoutPhoneKeys.size,
        )
    }

    fun findBestRecording(
        context: Context,
        safTreeUriOrPath: String,
        processedKeys: Set<String>,
        callStartMs: Long? = null,
        callEndMs: Long? = null,
        callNumber: String? = null,
        isAutomatic: Boolean = false,
        callLogs: List<CallLogEntry>? = null,
    ): SelectedRecording {
        val trimmed = safTreeUriOrPath.trim()
        val safCandidates = if (trimmed.isNotEmpty()) scanFolder(context, trimmed) else emptyList()
        val resolvedCallLogs = callLogs ?: if (callStartMs != null && callEndMs != null) {
            CallLogRecordingMatcher.queryRecentCalls(
                context = context,
                minTimestampMs = maxOf(0L, callStartMs - CALL_LOG_QUERY_MARGIN_MS),
                maxTimestampMs = callEndMs + CALL_LOG_QUERY_MARGIN_MS,
            )
        } else {
            val nowMs = System.currentTimeMillis()
            CallLogRecordingMatcher.queryRecentCalls(
                context = context,
                minTimestampMs = maxOf(0L, nowMs - 30L * MILLIS_PER_DAY),
            )
        }
        return selectFromSources(
            safCandidates = safCandidates,
            mediaStoreCandidates = { scanMediaStore(context) },
            processedKeys = processedKeys,
            callStartMs = callStartMs,
            callEndMs = callEndMs,
            callNumber = callNumber,
            isAutomatic = isAutomatic,
            callLogs = resolvedCallLogs,
        )
    }

    fun buildPickerList(
        safCandidates: List<RecordingCandidate>,
        mediaStoreCandidates: List<RecordingCandidate>,
        callLogs: List<CallLogEntry>,
        existingById: Map<String, AnalyzedCallRecord>,
        callLogPermissionGranted: Boolean,
        nowMs: Long,
        maxItems: Int = 20,
        maxAgeDays: Int = 30,
        durationResolver: (String) -> Long = { 0L },
    ): PickerScanResult {
        val effectiveMaxItems = maxItems.coerceAtLeast(0)
        val cutoffMs = nowMs - maxAgeDays.toLong() * MILLIS_PER_DAY
        val merged = mergeAndDeduplicateSources(safCandidates, mediaStoreCandidates)

        val drafts = ArrayList<DraftPickerItem>()
        val skippedWithoutPhoneKeys = LinkedHashSet<String>()
        for (tagged in merged) {
            val candidate = tagged.candidate
            if (candidate.sizeBytes <= 100L || !isAudioFileName(candidate.displayName)) continue
            val pathLower = candidate.relativePath.replace('\\', '/').lowercase(Locale.ROOT)
            if (EXCLUDED_HINTS.any { pathLower.contains(it) }) continue
            if (candidate.lastModifiedMs < cutoffMs) continue
            if (!tagged.fromSaf && !isLikelyCallRecordingPath(candidate.relativePath, candidate.displayName)) {
                continue
            }

            val matchedLog = CallLogRecordingMatcher.matchRecording(
                candidate = candidate,
                callLogs = callLogs,
            )
            val phone = matchedLog?.number ?: extractPhoneFromFilename(candidate.displayName)
            if (phone == null) {
                skippedWithoutPhoneKeys.add(candidate.dedupKey())
                continue
            }

            val callTimestampMs = matchedLog?.dateMs ?: candidate.lastModifiedMs
            val endedAtMs = matchedLog?.endedAtMs ?: candidate.lastModifiedMs
            val durationSec = matchedLog?.durationSec ?: 0L
            val direction = matchedLog?.direction ?: AnalyzedCallRecord.DIRECTION_INCOMING
            val contactName = matchedLog?.cachedName.orEmpty()
            drafts.add(
                DraftPickerItem(
                    tagged = tagged,
                    callNumber = phone,
                    contactName = contactName,
                    direction = direction,
                    callTimestampMs = callTimestampMs,
                    endedAtMs = endedAtMs,
                    durationSec = durationSec,
                    hasCallLogMatch = matchedLog != null,
                ),
            )
        }

        drafts.sortWith(
            compareByDescending<DraftPickerItem> { it.callTimestampMs }
                .thenByDescending { it.tagged.candidate.lastModifiedMs },
        )

        val items = drafts.take(effectiveMaxItems).map { draft ->
            val candidate = draft.tagged.candidate
            val finalDurationSec = if (draft.durationSec <= 0L) {
                durationResolver(candidate.uriString).coerceAtLeast(0L)
            } else {
                draft.durationSec
            }
            val finalCallTimestampMs = if (!draft.hasCallLogMatch && finalDurationSec > 0L) {
                maxOf(0L, draft.endedAtMs - finalDurationSec * 1000L)
            } else {
                draft.callTimestampMs
            }

            val id = candidate.dedupKey()
            val existing = existingById[id]
            val analysisState = when (existing?.status) {
                AnalyzedCallRecord.STATUS_ANALYZING -> "ANALYZING"
                AnalyzedCallRecord.STATUS_COMPLETED -> "COMPLETED"
                AnalyzedCallRecord.STATUS_FAILED -> "FAILED"
                else -> "UNANALYZED"
            }
            val existingRecordId = if (analysisState == "UNANALYZED") "" else existing?.id.orEmpty()
            val verdict = if (analysisState == "UNANALYZED") "" else existing?.verdict.orEmpty()

            PickerRecordingItem(
                id = id,
                audioUri = candidate.uriString,
                displayName = candidate.displayName,
                sizeBytes = candidate.sizeBytes,
                lastModifiedMs = candidate.lastModifiedMs,
                relativePath = candidate.relativePath,
                sourceMode = draft.tagged.sourceMode,
                callNumber = draft.callNumber,
                contactName = draft.contactName,
                direction = draft.direction,
                callTimestampMs = finalCallTimestampMs,
                endedAtMs = draft.endedAtMs,
                durationSec = finalDurationSec,
                analysisState = analysisState,
                existingRecordId = existingRecordId,
                verdict = verdict,
            )
        }

        return PickerScanResult(
            items = items,
            skippedWithoutPhoneCount = skippedWithoutPhoneKeys.size,
            callLogPermissionGranted = callLogPermissionGranted,
        )
    }

    fun scanRecordingsForPicker(
        context: Context,
        safTreeUriOrPath: String,
        existingById: Map<String, AnalyzedCallRecord>,
        callLogPermissionGranted: Boolean,
        maxItems: Int = 20,
        maxAgeDays: Int = 30,
        durationResolver: (String) -> Long = { uri ->
            PostCallAnalysisClient.readAudioDurationSec(context, uri)
        },
    ): PickerScanResult {
        val nowMs = System.currentTimeMillis()
        val trimmed = safTreeUriOrPath.trim()
        val safCandidates = if (trimmed.isNotEmpty()) scanFolder(context, trimmed) else emptyList()
        val mediaStoreCandidates = scanMediaStore(context)
        val callLogs = if (callLogPermissionGranted) {
            CallLogRecordingMatcher.queryRecentCalls(
                context = context,
                minTimestampMs = maxOf(0L, nowMs - maxAgeDays.toLong() * MILLIS_PER_DAY - CALL_LOG_QUERY_MARGIN_MS),
                limit = 250,
            )
        } else {
            emptyList()
        }
        return buildPickerList(
            safCandidates = safCandidates,
            mediaStoreCandidates = mediaStoreCandidates,
            callLogs = callLogs,
            existingById = existingById,
            callLogPermissionGranted = callLogPermissionGranted,
            nowMs = nowMs,
            maxItems = maxItems,
            maxAgeDays = maxAgeDays,
            durationResolver = durationResolver,
        )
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
