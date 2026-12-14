package com.scamshield.scamshield_mobile.sync

import androidx.room.Entity
import androidx.room.RoomDatabase
import androidx.room.migration.Migration
import androidx.sqlite.db.SupportSQLiteDatabase
import java.util.UUID

@Entity(tableName = "sync_entries", primaryKeys = ["accountKey", "kind", "itemKey"])
data class SyncEntry(
    val accountKey: String,
    val kind: String,
    val itemKey: String,
    val itemValue: String?,
    val changedAt: Long,
    val occurredAt: Long?,
    val operationId: String,
    val pending: Boolean,
    val deleted: Boolean,
    val revision: Long,
    val localId: String?,
)

class SyncMigration(from: Int, private val calls: Boolean) : Migration(from, from + 1) {
    override fun migrate(db: SupportSQLiteDatabase) {
        db.execSQL("""CREATE TABLE IF NOT EXISTS sync_entries (
            accountKey TEXT NOT NULL, kind TEXT NOT NULL, itemKey TEXT NOT NULL, itemValue TEXT,
            changedAt INTEGER NOT NULL, occurredAt INTEGER, operationId TEXT NOT NULL,
            pending INTEGER NOT NULL, deleted INTEGER NOT NULL, revision INTEGER NOT NULL, localId TEXT,
            PRIMARY KEY(accountKey,kind,itemKey))""")
        // Seed preferences and lists only. Historical analyses never enter the outbox.
        fun seed(table: String, kind: String, key: String, value: String, condition: String = "1") {
            db.execSQL("""INSERT OR IGNORE INTO sync_entries SELECT accountKey,'$kind',$key,$value,
                max(1,updatedAtMs),NULL,lower(hex(randomblob(16))),1,0,0,NULL FROM $table WHERE $condition""")
        }
        if (calls) {
            seed("blocked_numbers","BLOCK","canonicalNumber","NULL")
            seed("call_screening_settings","SETTINGS","'calls'","enabled","enabled=0")
            seed("call_screening_settings","TTL","'days'","analyzedHistoryTtlDays","analyzedHistoryTtlDays<>10")
        } else {
            seed("watched_sms_senders","WATCH","canonicalSender","NULL")
            seed("sms_watcher_settings","SETTINGS","'sms'","smsEnabled","smsEnabled=0")
            seed("sms_watcher_settings","SETTINGS","'zalo'","zaloEnabled","zaloEnabled=1")
        }
    }
}

// All writes below use the same Room transaction as the corresponding domain change.
object Outbox {
    // A legacy claim must not override a newer user operation or tombstone.
    fun seedClaim(db: RoomDatabase, owner: String, kind: String, key: String, updatedAt: Long, value: String? = null) {
        if (!owner.startsWith("user:") || key.isBlank()) return
        db.openHelper.writableDatabase.execSQL("""INSERT OR IGNORE INTO sync_entries
            (accountKey,kind,itemKey,itemValue,changedAt,operationId,pending,deleted,revision)
            VALUES (?,?,?,?,?,?,1,0,0)""",
            arrayOf<Any?>(owner, kind, key, value, updatedAt.coerceAtLeast(1L), UUID.randomUUID().toString()))
    }

    fun write(db: RoomDatabase, owner: String, kind: String, key: String, value: String? = null,
              deleted: Boolean = false, occurred: Long? = null, localId: String? = null) {
        if (key.isBlank() || !owner.startsWith("user:")) return
        val sql = db.openHelper.writableDatabase
        val history = kind == "CALL" || kind == "MESSAGE"
        val enabled = enabled(sql, owner, kind)
        if (history && deleted && !enabled) {
            sql.execSQL("DELETE FROM sync_entries WHERE accountKey=? AND kind=? AND itemKey=?", arrayOf(owner,kind,key))
            return
        }
        // Estimate server time at the action, never when retrying the same operation.
        val offset = sql.query("SELECT itemValue FROM sync_entries WHERE accountKey=? AND kind='CLOCK' AND itemKey='offset'",
            arrayOf(owner)).use { if (it.moveToFirst()) it.getLong(0) else 0L }
        val now = System.currentTimeMillis() + offset
        sql.execSQL("""INSERT OR REPLACE INTO sync_entries
            (accountKey,kind,itemKey,itemValue,changedAt,occurredAt,operationId,pending,deleted,revision,localId)
            VALUES (?,?,?,?,max(?,coalesce((SELECT changedAt+1 FROM sync_entries
            WHERE accountKey=? AND kind=? AND itemKey=?),0)),?,?,1,?,0,?)""",
            arrayOf<Any?>(owner,kind,key,value,now,owner,kind,key,occurred,UUID.randomUUID().toString(),
                if (deleted) 1 else 0,localId))
    }

    fun enabled(sql: SupportSQLiteDatabase, owner: String, group: String) =
        sql.query("SELECT 1 FROM sync_entries WHERE accountKey=? AND kind='OPT' AND itemKey=? AND itemValue='1'",
            arrayOf(owner,group)).use { it.moveToFirst() }
}
