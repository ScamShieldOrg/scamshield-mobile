package com.scamshield.scamshield_mobile.sync

import android.content.Context
import android.util.Log
import androidx.room.RoomDatabase
import com.scamshield.scamshield_mobile.call.CallScreeningRepository
import com.scamshield.scamshield_mobile.call.db.*
import com.scamshield.scamshield_mobile.voip.AnalyzedCallRecord
import com.scamshield.scamshield_mobile.voip.AnalyzedCallStore
import com.scamshield.scamshield_mobile.watcher.SmsAnalysisRepository
import com.scamshield.scamshield_mobile.watcher.SmsDigestScheduler
import com.scamshield.scamshield_mobile.watcher.SmsNotificationInterval
import com.scamshield.scamshield_mobile.watcher.db.*
import org.json.JSONObject

class ProtectionBridge internal constructor(
    private val context: Context,
    private val calls: CallScreeningDatabase,
    private val sms: SmsAnalysisDatabase,
) {
    constructor(context: Context) : this(
        context = context,
        calls = CallScreeningDatabase.getInstance(context),
        sms = SmsAnalysisDatabase.getInstance(context),
    )

    private val callDao = calls.callScreeningDao()
    private val smsDao = sms.smsAnalysisDao()
    private val groups = listOf("TTL","BLOCK","WATCH","SETTINGS","CALL","MESSAGE")

    private fun databases(group: String) = when (group) {
        "WATCH", "MESSAGE" -> listOf<RoomDatabase>(sms)
        "SETTINGS" -> listOf(calls, sms)
        else -> listOf<RoomDatabase>(calls)
    }

    private fun requireOwner(owner: String) {
        require(owner.startsWith("user:") && owner == callDao.getDeviceState()?.activeAccountKey &&
            owner == smsDao.getDeviceState()?.activeAccountKey)
    }

    fun handle(method: String, args: Map<*,*>): Any {
        val owner = args["owner"] as String
        requireOwner(owner)
        val group = args["group"] as? String ?: ""
        when (method) {
            "historyTtlDays" -> return CallScreeningRepository.getInstance(context).getAnalyzedHistoryTtlDays(owner)
            "options" -> {
                prune(owner)
                return calls.openHelper.readableDatabase.query(
                    "SELECT itemKey FROM sync_entries WHERE accountKey=? AND kind='OPT' AND itemValue='1'",
                    arrayOf(owner)).use { c -> buildList { while(c.moveToNext()) add(c.getString(0)) } }
            }
            "configure" -> {
                val selected = args["groups"] as List<*>
                for (db in listOf(calls,sms)) db.runInTransaction {
                    val sql = db.openHelper.writableDatabase
                    for (name in groups + "ASKED") {
                        val on = name in selected || name == "ASKED" ||
                            (name == "TTL" && ("CALL" in selected || "MESSAGE" in selected))
                        if (on && !Outbox.enabled(sql,owner,name)) {
                            sql.execSQL("DELETE FROM sync_entries WHERE accountKey=? AND kind='CURSOR' AND itemKey=?",arrayOf(owner,name))
                        }
                        meta(db,owner,"OPT",name,if(on) "1" else "0")
                    }
                }
                (args["historyTtlDays"] as? Number)?.let { days ->
                    requireOwner(owner)
                    check(CallScreeningRepository.getInstance(context).setAnalyzedHistoryTtlDays(days.toInt(), owner))
                    prune(owner)
                    AnalyzedCallStore.notifyListeners()
                    SmsAnalysisRepository.getInstance(context).notifyListeners()
                }
                return true
            }
        }
        require(group in groups)
        val dbs = databases(group)
        for (db in dbs) require(Outbox.enabled(db.openHelper.readableDatabase,owner,group))
        return when(method) {
            "pending" -> dbs.flatMap { pending(it,owner,group) }.take(50)
            "cursor" -> dbs.minOf { db ->
                db.openHelper.readableDatabase.query(
                    "SELECT itemValue FROM sync_entries WHERE accountKey=? AND kind='CURSOR' AND itemKey=?",
                    arrayOf(owner,group)).use { if(it.moveToFirst()) it.getLong(0) else 0L }
            }
            "apply" -> {
                val items = args["items"] as List<*>
                val cursor = args["cursor"] as? Number
                val sent = args["sent"] as? List<*> ?: emptyList<String>()
                var smsIntervalChanged = false
                for (db in dbs) db.runInTransaction {
                    val active = if(db === calls) callDao.getDeviceState()?.activeAccountKey else smsDao.getDeviceState()?.activeAccountKey
                    require(active == owner)
                    for ((index, raw) in items.withIndex()) {
                        val item = JSONObject(raw as Map<*,*>)
                        val change = item.getJSONObject("change")
                        require(group == change.getString("group"))
                        val key = change.getString("key")
                        if (group == "SETTINGS" && (key == "calls" || key == "callAutoBlock") != (db === calls)) continue
                        if (merge(db,owner,group,key,item,change,sent.getOrNull(index) as? String)) {
                            smsIntervalChanged = true
                        }
                    }
                    val serverTime = (args["serverTime"] as? Number)?.toLong()
                    if (serverTime != null) meta(db,owner,"CLOCK","offset",
                        (serverTime - System.currentTimeMillis()).toString())
                    if (cursor != null) meta(db,owner,"CURSOR",group,cursor.toString())
                }
                if (items.isNotEmpty()) {
                    if (group == "TTL") prune(owner)
                    if (group == "SETTINGS" && smsIntervalChanged) {
                        SmsDigestScheduler.syncScheduleForActiveAccount(context, forceReset = true)
                    }
                    CallScreeningRepository.getInstance(context).notifyListeners()
                    AnalyzedCallStore.notifyListeners()
                    SmsAnalysisRepository.getInstance(context).notifyListeners()
                }
                true
            }
            else -> error("Unknown operation")
        }
    }

    private fun meta(db: RoomDatabase, owner: String, kind: String, key: String, value: String) {
        db.openHelper.writableDatabase.execSQL("""INSERT OR REPLACE INTO sync_entries
            (accountKey,kind,itemKey,itemValue,changedAt,operationId,pending,deleted,revision)
            VALUES(?,?,?,?,0,'',0,0,0)""",arrayOf(owner,kind,key,value))
    }

    private fun pending(db: RoomDatabase, owner: String, group: String) =
        db.openHelper.readableDatabase.query("""SELECT operationId,itemKey,itemValue,changedAt,occurredAt,deleted
            FROM sync_entries WHERE accountKey=? AND kind=? AND pending=1 ORDER BY changedAt,itemKey LIMIT 50""",
            arrayOf(owner,group)).use { c -> buildList {
                while(c.moveToNext()) {
                    val id = c.getString(0)
                    add(mapOf("operationId" to if(id.length==32) id.replace(
                        Regex("(.{8})(.{4})(.{4})(.{4})(.{12})"),"$1-$2-$3-$4-$5") else id,
                        "group" to group,"key" to c.getString(1),"value" to c.getString(2),
                        "changedAt" to c.getLong(3),"occurredAt" to if(c.isNull(4)) null else c.getLong(4),
                        "deleted" to (c.getInt(5)!=0)))
                }
            } }

    private fun merge(db: RoomDatabase, owner: String, group: String, key: String, item: JSONObject,
                      change: JSONObject, sent: String?): Boolean {
        val sql = db.openHelper.writableDatabase
        val revision = item.getLong("revision")
        var localId = "cloud:$group:$key"
        var smsIntervalChanged = false
        sql.query("""SELECT operationId,pending,revision,localId FROM sync_entries
            WHERE accountKey=? AND kind=? AND itemKey=?""",arrayOf(owner,group,key)).use { c ->
            if(c.moveToFirst()) {
                if(c.getInt(1)==1 && c.getString(0).replace("-","") != sent?.replace("-","")) return false
                if(c.getLong(2)>=revision) return false
                if(!c.isNull(3)) localId=c.getString(3)
            }
        }
        val deleted = change.getBoolean("deleted")
        val value = if(change.isNull("value")) null else change.getString("value")
        val time = change.getLong("changedAt")
        val occurred = change.optLong("occurredAt",time)
        val result = item.optJSONObject("result")
        when(group) {
            "BLOCK" -> if(deleted) callDao.deleteBlockedNumber(owner,key)
                else if(!callDao.isNumberBlocked(owner,key)) callDao.upsertBlockedNumber(BlockedNumberEntity(owner,key,key,time,time))
            "WATCH" -> {
                val maskedKey = if (key.length <= 3) "***" else "***${key.takeLast(3)}"
                Log.i("ScamShieldSync", "SYNC_WATCH_MERGE action=${if (deleted) "DELETE" else "INSERT"} key=$maskedKey rev=$revision")
                if (deleted) smsDao.deleteWatchedSender(owner, key)
                else smsDao.insertWatchedSenderIgnore(WatchedSmsSenderEntity(owner, key, key, "", time, time))
            }
            "TTL", "SETTINGS" -> if (db === calls) {
                val old = callDao.getSettings(owner) ?: CallScreeningSettingsEntity(owner)
                callDao.upsertSettings(
                    when {
                        group == "TTL" -> old.copy(analyzedHistoryTtlDays = value!!.toInt(), updatedAtMs = time)
                        key == "callAutoBlock" -> old.copy(autoBlockOnScam = value == "1", updatedAtMs = time)
                        key == "calls" -> old.copy(enabled = value == "1", updatedAtMs = time)
                        else -> old
                    },
                )
            } else {
                val old = smsDao.getSettings(owner) ?: SmsWatcherSettingsEntity(owner)
                smsDao.upsertSettings(
                    when (key) {
                        "sms" -> old.copy(smsEnabled = value == "1", updatedAtMs = time)
                        "zalo" -> old.copy(zaloEnabled = value == "1", updatedAtMs = time)
                        "smsAutoUnwatch" -> old.copy(autoUnwatchOnScam = value == "1", updatedAtMs = time)
                        "smsNotifyInterval" -> {
                            val nextIntervalEnum = SmsNotificationInterval.fromMinutes(value?.toIntOrNull())
                            val nextInterval = nextIntervalEnum.minutes
                            val oldInterval = SmsNotificationInterval.fromMinutes(old.notificationIntervalMinutes).minutes
                            if (nextInterval != oldInterval) {
                                smsIntervalChanged = true
                            }
                            val nextLastDigestAtMs = SmsNotificationInterval.resolveNextLastDigestAtMs(
                                oldIntervalMinutes = old.notificationIntervalMinutes,
                                newIntervalMinutes = nextInterval,
                                oldLastDigestAtMs = old.lastDigestAtMs,
                                nowMs = System.currentTimeMillis(),
                            )
                            old.copy(
                                notificationIntervalMinutes = nextInterval,
                                lastDigestAtMs = nextLastDigestAtMs,
                                updatedAtMs = time,
                            )
                        }
                        else -> old
                    },
                )
            }
            "CALL" -> if(deleted) callDao.deleteAnalyzedCallById(owner,localId)
                else if(result!=null && callDao.getAnalyzedCallById(owner,localId)==null) {
                    val record = AnalyzedCallRecord.fromJson(JSONObject().apply {
                        put("id",localId); put("clientRecordingId","mobile-$key"); put("serverRecordingId",key)
                        put("callNumber",value); put("answeredAtMs",occurred); put("endedAtMs",occurred)
                        put("updatedAtMs",occurred); if (!result.isNull("direction")) put("direction",result.getString("direction"))
                        put("durationSec",result.optInt("duration")); put("verdict",result.getString("verdict"))
                        put("riskScore",result.optDouble("riskScore",0.0)); if (!result.isNull("scamType")) put("scamType",result.getString("scamType"))
                    })
                    callDao.upsertAnalyzedCall(AnalyzedCallEntity(owner,localId,occurred,occurred,"COMPLETED",record.toJson().toString()))
                    callDao.trimAnalyzedCalls(owner,60)
                }
            "MESSAGE" -> if(deleted) smsDao.deleteMessageById(owner,localId)
                else if(result!=null && smsDao.getMessageById(owner,localId)==null) {
                    val sender = value!!.substringAfter(':')
                    smsDao.upsertMessage(AnalyzedSmsEntity(owner,localId,sender,sender.removePrefix("ZALO:"),
                        value.substringBefore(':'),"",occurred,"COMPLETED",verdict=result.getString("verdict"),
                        riskScore=result.optDouble("riskScore",0.0),checkId=key,updatedAtMs=occurred,
                        scamType=if(result.isNull("scamType")) "" else result.getString("scamType")))
                    smsDao.trimMessagesForAccount(owner,500)
                }
        }
        sql.execSQL("""INSERT OR REPLACE INTO sync_entries
            (accountKey,kind,itemKey,itemValue,changedAt,occurredAt,operationId,pending,deleted,revision,localId)
            VALUES(?,?,?,?,?,?,?,0,?,?,?)""",arrayOf<Any?>(owner,group,key,value,time,occurred,
                change.getString("operationId"),if(deleted) 1 else 0,revision,localId))
        return smsIntervalChanged
    }

    fun prune(owner: String) {
        val days = callDao.getSettings(owner)?.analyzedHistoryTtlDays ?: 10
        val cutoff = System.currentTimeMillis() - days * 86400000L
        // Do not allow an offline result to be uploaded after it expired locally.
        for ((db, kind) in listOf(calls to "CALL", sms to "MESSAGE")) db.runInTransaction {
            val sql = db.openHelper.writableDatabase
            val expired = sql.query("""SELECT itemKey FROM sync_entries
                WHERE accountKey=? AND kind=? AND pending=1 AND deleted=0 AND occurredAt<=?""",
                arrayOf<Any>(owner,kind,cutoff)).use { c ->
                    buildList { while (c.moveToNext()) add(c.getString(0)) }
                }
            for (id in expired) Outbox.write(db,owner,kind,id,deleted=true)
            sql.execSQL("""UPDATE sync_entries SET itemValue=NULL, occurredAt=NULL, deleted=1
                WHERE accountKey=? AND kind=? AND pending=0 AND occurredAt<=?""",
                arrayOf<Any>(owner,kind,cutoff))
            if (kind == "MESSAGE") sql.execSQL("""DELETE FROM analyzed_sms_messages
            WHERE accountKey=? AND status<>'ANALYZING' AND receivedAtMs<=?""",arrayOf<Any>(owner,cutoff))
        }
        CallScreeningRepository.getInstance(context).readAnalyzedCalls(owner)
    }
}
