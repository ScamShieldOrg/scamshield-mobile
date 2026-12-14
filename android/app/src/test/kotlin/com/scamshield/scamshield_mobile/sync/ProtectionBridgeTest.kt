package com.scamshield.scamshield_mobile.sync

import android.content.Context
import com.scamshield.scamshield_mobile.call.db.CallScreeningDatabase
import com.scamshield.scamshield_mobile.call.db.BlockedNumberEntity
import com.scamshield.scamshield_mobile.call.db.CallScreeningSettingsEntity
import com.scamshield.scamshield_mobile.watcher.ScamCheckBackgroundClient
import androidx.test.core.app.ApplicationProvider
import com.scamshield.scamshield_mobile.call.CallScreeningRepository
import com.scamshield.scamshield_mobile.watcher.SmsAnalysisRepository
import com.scamshield.scamshield_mobile.watcher.WatchedSenderInput
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import java.util.UUID
import java.util.concurrent.FutureTask

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class ProtectionBridgeTest {
    @Test fun migrationSeedsEachAccountWithoutUploadingOldMessages() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val db = androidx.room.Room.inMemoryDatabaseBuilder(context,
            com.scamshield.scamshield_mobile.watcher.db.SmsAnalysisDatabase::class.java)
            .allowMainThreadQueries().build()
        try {
            val sql = db.openHelper.writableDatabase
            sql.execSQL("DROP TABLE sync_entries")
            for (owner in listOf("user:7","user:8")) {
                sql.execSQL("INSERT INTO watched_sms_senders VALUES(?, 'BANK','BANK','local name',1,2)",arrayOf(owner))
                sql.execSQL(
                    "INSERT INTO sms_watcher_settings (accountKey, smsEnabled, zaloEnabled, zaloWhitelistCsv, updatedAtMs) VALUES(?, 0, 0, 'local', 3)",
                    arrayOf(owner),
                )
            }
            db.smsAnalysisDao().upsertMessage(com.scamshield.scamshield_mobile.watcher.db.AnalyzedSmsEntity(
                "user:7","old","BANK","BANK","SMS","private",1,"COMPLETED",checkId="121"))
            SyncMigration(1,false).migrate(sql)
            sql.query("SELECT accountKey,kind,itemValue FROM sync_entries ORDER BY accountKey,kind").use { cursor ->
                assertEquals(4,cursor.count)
                for (owner in listOf("user:7","user:8")) {
                    assertTrue(cursor.moveToNext())
                    assertEquals(owner,cursor.getString(0))
                    assertEquals("SETTINGS",cursor.getString(1))
                    assertEquals("0",cursor.getString(2))
                    assertTrue(cursor.moveToNext())
                    assertEquals(owner,cursor.getString(0))
                    assertEquals("WATCH",cursor.getString(1))
                    assertTrue(cursor.isNull(2))
                }
            }
            assertEquals("private", db.smsAnalysisDao().getMessageById("user:7","old")?.body)
        } finally {
            db.close()
        }
    }

    @Test fun offlineMergeAndConversationRestoreStayScoped() {
        val task = FutureTask {
            val context = ApplicationProvider.getApplicationContext<Context>()
            val calls = CallScreeningRepository.getInstance(context)
            val sms = SmsAnalysisRepository.getInstance(context)
            val bridge = ProtectionBridge(context)
            val owner = "user:77"
            val db = CallScreeningDatabase.getInstance(context)
            val dao = db.callScreeningDao()
            val legacy = CallScreeningDatabase.UNASSIGNED_ACCOUNT_KEY
            calls.setActiveAccount(null)
            dao.upsertBlockedNumber(BlockedNumberEntity(legacy,"123","123",10,20))
            dao.upsertBlockedNumber(BlockedNumberEntity(legacy,"456","456",10,20))
            dao.upsertBlockedNumber(BlockedNumberEntity(owner,"456","456",30,40))
            dao.upsertSettings(CallScreeningSettingsEntity(legacy, enabled=false, analyzedHistoryTtlDays=8))
            assertTrue(calls.setActiveAccount(owner))
            assertTrue(sms.setActiveAccount(owner))
            val account = mapOf("owner" to owner)
            fun configure(vararg names: String) =
                bridge.handle("configure", account + ("groups" to names.toList()))
            fun pending(group: String) =
                bridge.handle("pending", account + ("group" to group)) as List<*>
            assertEquals(emptyList<String>(),bridge.handle("options",account))
            configure("BLOCK","SETTINGS","CALL")
            val claimed = pending("BLOCK").single() as Map<*,*>
            assertEquals("123", claimed["key"])
            assertEquals(20L, claimed["changedAt"])
            assertEquals("0", (pending("SETTINGS").single() as Map<*,*>)["value"])
            assertEquals("8", (pending("TTL").single() as Map<*,*>)["value"])
            // Only the sync entry survives local trimming.
            Outbox.write(db, owner, "CALL", "trimmed", localId="gone")
            Outbox.write(db, "user:78", "CALL", "other")
            assertTrue(calls.clearAnalyzedCalls(owner))
            assertEquals(true, (pending("CALL").single() as Map<*,*>)["deleted"])
            assertEquals("other", dao.survivingCallEntries("user:78").single().itemKey)
            sms.addWatchedSenders(listOf(WatchedSenderInput("0987654321")))
            assertThrows(IllegalArgumentException::class.java) { pending("WATCH") }
            bridge.handle("configure",account + mapOf("groups" to listOf("WATCH","MESSAGE"),"historyTtlDays" to 7))
            assertEquals(7, bridge.handle("historyTtlDays", account))
            assertEquals(7, calls.getAnalyzedHistoryTtlDays(owner))
            assertEquals("7", (pending("TTL").single() as Map<*,*>)["value"])
            val request = pending("WATCH").single() as Map<*,*>
            assertTrue(sms.removeWatchedSender("0987654321"))
            bridge.handle("apply",account + mapOf("group" to "WATCH",
                "sent" to listOf(request["operationId"]),
                "items" to listOf(mapOf("revision" to 1L, "change" to request))))
            assertEquals(true,(pending("WATCH").single() as Map<*,*>)["deleted"])
            assertNull(sms.isWatchedSmsSender("0987654321"))
            val time = System.currentTimeMillis()
            val items = listOf("SMS:0987654321","ZALO:ZALO:0987654321").mapIndexed { index, sender ->
                mapOf("revision" to index+2,"change" to mapOf(
                    "key" to (index+1).toString(),"value" to sender,"group" to "MESSAGE",
                    "changedAt" to time,"occurredAt" to time,"deleted" to false,
                    "operationId" to UUID.randomUUID().toString()),"result" to mapOf("verdict" to "UNKNOWN"))
            }
            repeat(2) {
                bridge.handle("apply",account + mapOf("group" to "MESSAGE","items" to items,"cursor" to 3))
            }
            assertEquals(2,sms.getWatchedSenderSummaries().size)
            val restored = sms.getMessagesForSender("0987654321").single()
            assertEquals("", restored.body)
            ScamCheckBackgroundClient.retryAnalysisBlocking(context, restored.id)
            assertEquals(restored, sms.getMessageById(restored.id))
            assertNull(sms.isWatchedSmsSender("0987654321"))
            assertTrue(sms.removeWatchedSender("ZALO:0987654321"))
            assertEquals("2",(pending("MESSAGE").single() as Map<*,*>)["key"])
            configure()
            assertTrue(sms.deleteAnalyzedSms("cloud:MESSAGE:1"))
            configure("MESSAGE")
            assertEquals(1,pending("MESSAGE").size)
            assertTrue(sms.setActiveAccount("user:78"))
            assertThrows(IllegalArgumentException::class.java) { pending("MESSAGE") }
            assertTrue(calls.setActiveAccount("user:78"))
            assertEquals(emptyList<String>(),bridge.handle("options",mapOf("owner" to "user:78")))
        }
        Thread(task).start()
        task.get()
    }

    @Test fun settingsSyncRoundTripsCallAutoBlockSmsAutoUnwatchAndSmsNotifyInterval() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val callDb = androidx.room.Room.inMemoryDatabaseBuilder(context, CallScreeningDatabase::class.java)
            .allowMainThreadQueries()
            .build()
        val smsDb = androidx.room.Room.inMemoryDatabaseBuilder(
            context,
            com.scamshield.scamshield_mobile.watcher.db.SmsAnalysisDatabase::class.java,
        )
            .allowMainThreadQueries()
            .build()
        val calls = CallScreeningRepository(
            context = context,
            database = callDb,
            legacyPrefsName = "test_bridge_settings_legacy",
            legacyAnalyzedPrefsName = "test_bridge_settings_v3",
            legacyAnalyzedV2PrefsName = "test_bridge_settings_v2",
        )
        val sms = SmsAnalysisRepository(database = smsDb)
        CallScreeningRepository.setInstanceForTesting(calls)
        SmsAnalysisRepository.setInstanceForTesting(sms)
        try {
            val bridge = ProtectionBridge(context, callDb, smsDb)
            val owner = "user:91"
            assertTrue(calls.setActiveAccount(owner))
            assertTrue(sms.setActiveAccount(owner))
            val account = mapOf("owner" to owner)

            bridge.handle("configure", account + ("groups" to listOf("SETTINGS")))

            assertTrue(calls.setAutoBlockOnScam(true, owner))
            assertTrue(
                sms.saveSettings(
                    smsEnabled = true,
                    zaloEnabled = false,
                    zaloWhitelist = listOf("Gia dinh"),
                    autoUnwatchOnScam = true,
                    notificationIntervalMinutes = 240,
                    accountKey = owner,
                ),
            )

            val pendingSettings = (bridge.handle("pending", account + ("group" to "SETTINGS")) as List<*>)
                .map { it as Map<*, *> }
                .associate { (it["key"] as String) to (it["value"] as String) }
            assertEquals("1", pendingSettings["callAutoBlock"])
            assertEquals("1", pendingSettings["smsAutoUnwatch"])
            assertEquals("240", pendingSettings["smsNotifyInterval"])

            // Acknowledge local changes so remote updates are not blocked by pending outbox entries
            val rawPending = (bridge.handle("pending", account + ("group" to "SETTINGS")) as List<*>)
                .map { it as Map<*, *> }
            val ackItems = rawPending.mapIndexed { idx, change ->
                mapOf("revision" to (idx + 1).toLong(), "change" to change)
            }
            val sentIds = rawPending.map { it["operationId"] as String }
            bridge.handle(
                "apply",
                account + mapOf(
                    "group" to "SETTINGS",
                    "sent" to sentIds,
                    "items" to ackItems,
                    "cursor" to 10L,
                ),
            )
            assertTrue((bridge.handle("pending", account + ("group" to "SETTINGS")) as List<*>).isEmpty())

            // Apply remote SETTINGS changes for another device
            val now = System.currentTimeMillis()
            val remoteItems = listOf(
                mapOf(
                    "revision" to 20L,
                    "change" to mapOf(
                        "group" to "SETTINGS",
                        "key" to "callAutoBlock",
                        "value" to "0",
                        "changedAt" to now,
                        "deleted" to false,
                        "operationId" to UUID.randomUUID().toString(),
                    ),
                ),
                mapOf(
                    "revision" to 21L,
                    "change" to mapOf(
                        "group" to "SETTINGS",
                        "key" to "smsAutoUnwatch",
                        "value" to "0",
                        "changedAt" to now,
                        "deleted" to false,
                        "operationId" to UUID.randomUUID().toString(),
                    ),
                ),
                mapOf(
                    "revision" to 22L,
                    "change" to mapOf(
                        "group" to "SETTINGS",
                        "key" to "smsNotifyInterval",
                        "value" to "480",
                        "changedAt" to now,
                        "deleted" to false,
                        "operationId" to UUID.randomUUID().toString(),
                    ),
                ),
            )
            bridge.handle(
                "apply",
                account + mapOf(
                    "group" to "SETTINGS",
                    "items" to remoteItems,
                    "cursor" to 22L,
                ),
            )

            assertFalse(calls.isAutoBlockOnScamEnabled(owner))
            val syncedSms = sms.loadSettings(owner)
            assertFalse(syncedSms.autoUnwatchOnScam)
            assertEquals(480, syncedSms.notificationIntervalMinutes)
            val digestAnchorBeforeSwitch = syncedSms.lastDigestAtMs
            assertTrue(digestAnchorBeforeSwitch > 0L)
            assertTrue(syncedSms.smsEnabled)
            assertFalse(syncedSms.zaloEnabled)

            // Switching digest -> another digest interval via cloud sync preserves lastDigestAtMs
            val switchDigestItem = listOf(
                mapOf(
                    "revision" to 23L,
                    "change" to mapOf(
                        "group" to "SETTINGS",
                        "key" to "smsNotifyInterval",
                        "value" to "60",
                        "changedAt" to now + 500L,
                        "deleted" to false,
                        "operationId" to UUID.randomUUID().toString(),
                    ),
                ),
            )
            bridge.handle(
                "apply",
                account + mapOf(
                    "group" to "SETTINGS",
                    "items" to switchDigestItem,
                    "cursor" to 23L,
                ),
            )
            val switchedSms = sms.loadSettings(owner)
            assertEquals(60, switchedSms.notificationIntervalMinutes)
            assertEquals(digestAnchorBeforeSwitch, switchedSms.lastDigestAtMs)

            // Remote invalid interval clamps safely to ALL (0)
            val resetItem = listOf(
                mapOf(
                    "revision" to 24L,
                    "change" to mapOf(
                        "group" to "SETTINGS",
                        "key" to "smsNotifyInterval",
                        "value" to "999",
                        "changedAt" to now + 1000L,
                        "deleted" to false,
                        "operationId" to UUID.randomUUID().toString(),
                    ),
                ),
            )
            bridge.handle(
                "apply",
                account + mapOf(
                    "group" to "SETTINGS",
                    "items" to resetItem,
                    "cursor" to 24L,
                ),
            )
            val clampedSms = sms.loadSettings(owner)
            assertEquals(0, clampedSms.notificationIntervalMinutes)
            assertEquals(0L, clampedSms.lastDigestAtMs)
        } finally {
            CallScreeningRepository.setInstanceForTesting(null)
            SmsAnalysisRepository.setInstanceForTesting(null)
            callDb.close()
            smsDb.close()
        }
    }
}
