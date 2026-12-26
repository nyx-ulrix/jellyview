package nl.jknaapen.fladder

import android.app.DownloadManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.Uri
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.wifi.WifiManager
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import android.os.StatFs
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL

/**
 * Media downloads, done by the app itself. Android's DownloadManager can't be used: on Android 14+ its jobs get
 * 10 minutes, and JobScheduler refuses to start one whose file it thinks can't finish in that time, so big films
 * stall forever on some phones.
 *
 * - Each file is fetched over one HTTP connection into "<name>.part", which is renamed when complete.
 * - Any drop resumes from the last byte (HTTP Range), unless the file was replaced on the server meanwhile (If-Range:
 *   then it starts again); a moved route ([DownloadEngine.rebase]) resumes on the new
 *   address.
 * - Network errors retry with backoff (2 s up to 60 s) for as long as it takes; without a network it waits.
 * - A few files run at once ([DownloadEngine.setSlots], set by the app per route), the rest wait in queue order.
 * - The queue is kept in a file, so a killed app resumes where it stopped; [DownloadService] keeps the process
 *   running (foreground, one progress notification) while anything is left.
 *
 * Rows reported to Dart keep the DownloadManager shape: status 1 queued, 2 running, 4 paused (reason 1 retrying,
 * 2 waiting for network, 3 waiting for Wi-Fi), 8 complete, 16 failed (reason: HTTP code, 1001 rename, 1006 space).
 */
object MediaDownloads {
    private const val CHANNEL = "jellyview/media_downloads"

    fun setUp(messenger: BinaryMessenger, context: Context) {
        val engine = DownloadEngine.get(context)
        MethodChannel(messenger, CHANNEL).setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "enqueue" -> result.success(
                        engine.enqueue(
                            itemId = call.argument<String>("itemId")!!,
                            url = call.argument<String>("url")!!,
                            headers = call.argument<Map<String, String>>("headers") ?: emptyMap(),
                            path = call.argument<String>("path")!!,
                            title = call.argument<String>("title") ?: "",
                            wifiOnly = call.argument<Boolean>("wifiOnly") == true,
                            userId = call.argument<String>("userId") ?: "",
                            estimate = call.argument<Number>("estimate")?.toLong() ?: 0L,
                        )
                    )
                    "setWifiOnly" -> {
                        engine.setWifiOnly(call.argument<Boolean>("wifiOnly") == true)
                        result.success(null)
                    }
                    "query" -> result.success(engine.rows())
                    "remove" -> {
                        engine.remove(call.argument<List<String>>("itemIds")!!)
                        result.success(null)
                    }
                    "rebase" -> result.success(engine.rebase(call.argument<String>("from")!!, call.argument<String>("to")!!))
                    "takeMigrated" -> result.success(takeMigrated(context))
                    "setSlots" -> {
                        engine.setSlots(call.argument<Int>("slots")!!)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            } catch (e: Exception) {
                result.error("download_error", e.toString(), null)
            }
        }
        engine.resume() // continue what a killed app left (the app is visible now, so the service may start)
    }

    /**
     * Once, after switching from Android's DownloadManager: finished files get their real name (they were saved as
     * "<name>.part"); unfinished downloads are stopped (Android deletes their partial file) and their item ids are
     * returned, once, for the app to queue again with this engine.
     */
    private fun takeMigrated(context: Context): List<String> {
        val prefs = context.getSharedPreferences("jellyview_downloads", Context.MODE_PRIVATE)
        if (prefs.getBoolean("migrated", false)) return emptyList()
        val unfinished = mutableListOf<String>()
        try {
            val dm = context.getSystemService(Context.DOWNLOAD_SERVICE) as DownloadManager
            dm.query(DownloadManager.Query()).use { c ->
                while (c.moveToNext()) {
                    val id = c.getLong(c.getColumnIndexOrThrow(DownloadManager.COLUMN_ID))
                    val itemId = c.getString(c.getColumnIndexOrThrow(DownloadManager.COLUMN_DESCRIPTION)) ?: continue
                    val local = c.getString(c.getColumnIndexOrThrow(DownloadManager.COLUMN_LOCAL_URI))
                    when (c.getInt(c.getColumnIndexOrThrow(DownloadManager.COLUMN_STATUS))) {
                        DownloadManager.STATUS_SUCCESSFUL -> local?.let { Uri.parse(it).path }?.let { File(it) }
                            ?.takeIf { it.name.endsWith(".part") && it.exists() }
                            ?.let { it.renameTo(File(it.path.removeSuffix(".part"))) }
                        DownloadManager.STATUS_FAILED -> dm.remove(id)
                        else -> {
                            dm.remove(id)
                            unfinished += itemId
                        }
                    }
                }
            }
        } catch (_: Exception) {
        }
        prefs.edit().putBoolean("migrated", true).apply()
        return unfinished.distinct()
    }
}

class DownloadEngine private constructor(private val context: Context) {
    companion object {
        const val QUEUED = 1
        const val RUNNING = 2
        const val PAUSED = 4
        const val COMPLETE = 8
        const val FAILED = 16
        private val OPEN = setOf(QUEUED, RUNNING, PAUSED)

        @Volatile
        private var instance: DownloadEngine? = null

        fun get(context: Context): DownloadEngine =
            instance ?: synchronized(this) { instance ?: DownloadEngine(context.applicationContext).also { instance = it } }
    }

    class Entry(
        val itemId: String,
        @Volatile var url: String,
        val headers: Map<String, String>,
        val path: String,
        val title: String,
        @Volatile var wifiOnly: Boolean,
        val order: Long,
        /** Expected size of a file the server shrinks while sending (it can't tell the real one); 0 otherwise. */
        val estimate: Long = 0L,
        /** Whose sign-in is in [headers]; empty in queues saved by older versions. */
        val userId: String = "",
    ) {
        /** The file's Last-Modified when its first bytes arrived: only the same file may be continued. */
        @Volatile var modified = ""
        @Volatile var status = QUEUED
        @Volatile var reason = 0
        @Volatile var done = 0L
        @Volatile var total = -1L
        @Volatile var finishedAt = 0L
        val part get() = File("$path.part")
    }

    private inner class Worker(val entry: Entry) : Thread("download-${entry.itemId}") {
        @Volatile var cancelled = false
        @Volatile var retryNow = false
        @Volatile var connection: HttpURLConnection? = null

        fun cancel() {
            cancelled = true
            connection?.disconnect()
            interrupt()
        }

        /** Drops the current connection and reconnects at once (the address changed); bytes are kept. */
        fun reconnect() {
            retryNow = true
            connection?.disconnect()
            interrupt()
        }

        override fun run() {
            try {
                download(this)
            } finally {
                synchronized(lock) { if (workers[entry.itemId] === this) workers.remove(entry.itemId) }
                save()
                schedule()
            }
        }
    }

    private val lock = Any()
    private val entries = LinkedHashMap<String, Entry>()
    private val workers = HashMap<String, Worker>()
    private val stateFile = File(context.filesDir, "media_downloads.json")
    private var slots = 3
    private var nextOrder = 0L

    /** Set when Android stopped the service: nothing new starts until the app is opened again. */
    @Volatile
    private var stopped = false

    init {
        load()
    }

    fun enqueue(
        itemId: String,
        url: String,
        headers: Map<String, String>,
        path: String,
        title: String,
        wifiOnly: Boolean,
        estimate: Long,
        userId: String,
    ): Map<String, Any?> {
        synchronized(lock) {
            val existing = entries[itemId]
            if (existing != null && existing.status in OPEN) return mapOf("kept" to true)
            // New, or failed/finished before: queue it (a partial file left by a failure is resumed, not discarded).
            val entry = Entry(itemId, url, headers, path, title, wifiOnly, nextOrder++, estimate, userId)
            entry.done = entry.part.length()
            if (existing != null && existing.path == path) {
                entry.modified = existing.modified
                entry.total = existing.total
            }
            entries.remove(itemId)
            entries[itemId] = entry
        }
        save()
        resume()
        return mapOf("kept" to false)
    }

    fun remove(itemIds: List<String>) {
        val removed = synchronized(lock) {
            itemIds.mapNotNull { id ->
                workers.remove(id)?.cancel()
                entries.remove(id)
            }
        }
        removed.forEach { it.part.delete() }
        save()
        schedule()
    }

    /** Moves unfinished downloads from the server address [from] to [to]; running ones reconnect and resume. */
    fun rebase(from: String, to: String): Int {
        val base = from.trimEnd('/')
        val target = to.trimEnd('/')
        if (base.isEmpty() || target.isEmpty() || base == target) return 0
        var moved = 0
        synchronized(lock) {
            for (e in entries.values) {
                if (e.status !in OPEN) continue
                if (e.url != base && !e.url.startsWith("$base/") && !e.url.startsWith("$base?")) continue
                e.url = target + e.url.substring(base.length)
                workers[e.itemId]?.reconnect()
                moved++
            }
        }
        if (moved > 0) save()
        return moved
    }

    fun setSlots(n: Int) {
        synchronized(lock) { slots = n.coerceAtLeast(1) }
        schedule()
    }

    /** The "Wi-Fi only" setting changed: it also counts for what is already queued or receiving. */
    fun setWifiOnly(on: Boolean) {
        synchronized(lock) {
            entries.values.filter { it.status in OPEN && it.wifiOnly != on }.forEach {
                it.wifiOnly = on
                workers[it.itemId]?.reconnect()
            }
        }
        save()
    }

    fun rows(): List<Map<String, Any?>> = synchronized(lock) {
        entries.values.map {
            mapOf(
                "itemId" to it.itemId,
                "status" to it.status,
                "reason" to it.reason,
                "done" to it.done,
                "total" to expected(it),
                "localUri" to "file://${it.path}",
                "url" to it.url,
                "userId" to it.userId,
            )
        }
    }

    /** Whether anything is left to download (the service runs while this is true). */
    fun hasWork(): Boolean = !stopped && synchronized(lock) { entries.values.any { it.status in OPEN } }

    /** For the notification: files left, files receiving, bytes done and bytes in total of the unfinished ones. */
    fun progress(): LongArray = synchronized(lock) {
        val open = entries.values.filter { it.status in OPEN }
        longArrayOf(
            open.size.toLong(),
            open.count { it.status == RUNNING }.toLong(),
            open.sumOf { it.done },
            open.sumOf { expected(it).coerceAtLeast(it.done) },
        )
    }

    private fun expected(e: Entry) = if (e.total > 0 || e.estimate <= 0) e.total else maxOf(e.estimate, e.done)

    /** A network came back: downloads waiting for one try again now. */
    fun wake() = synchronized(lock) { workers.values.filter { it.entry.status == PAUSED }.forEach { it.reconnect() } }

    fun resume() {
        stopped = false
        schedule()
    }

    /** Starts queued downloads while a slot is free, in queue order, and keeps the service running while needed. */
    fun schedule() {
        if (stopped) return
        synchronized(lock) {
            val free = slots - workers.size
            if (free > 0) {
                entries.values.filter { it.status == QUEUED && it.itemId !in workers }
                    .sortedBy { it.order }
                    .take(free)
                    .forEach { e -> Worker(e).also { workers[e.itemId] = it }.start() }
            }
        }
        if (hasWork()) DownloadService.start(context)
    }

    /** Android ended the service's time: stop the workers and keep everything queued until the app is opened. */
    fun stopAll() {
        stopped = true
        synchronized(lock) {
            workers.values.forEach { it.cancel() }
            workers.clear()
            entries.values.filter { it.status in OPEN }.forEach { it.status = QUEUED }
        }
        save()
    }

    private fun download(w: Worker) {
        val e = w.entry
        var backoff = 2_000L
        var shortEnd = -1L // where a suspiciously small file of unknown size ended last time
        while (!w.cancelled) {
            val network = networkState(e.wifiOnly)
            if (network != 0) {
                e.status = PAUSED
                e.reason = network
                if (!pause(w, 3_000)) return
                continue
            }
            val part = e.part
            var have = if (part.exists()) part.length() else 0L
            // Nothing known about where these bytes came from: they can't be continued safely.
            if (e.modified.isEmpty() && e.total <= 0) have = 0
            try {
                // Anything but a web address (a damaged or tampered queue) must not be opened.
                val c = URL(e.url).takeIf { it.protocol == "http" || it.protocol == "https" }
                    ?.openConnection() as? HttpURLConnection ?: return fail(e, 0)
                w.connection = c
                c.connectTimeout = 15_000
                c.readTimeout = 30_000
                c.instanceFollowRedirects = true
                e.headers.forEach { (k, v) -> c.setRequestProperty(k, v) }
                c.setRequestProperty("Accept-Encoding", "identity")
                if (have > 0) {
                    c.setRequestProperty("Range", "bytes=$have-")
                    if (e.modified.isNotEmpty()) c.setRequestProperty("If-Range", e.modified)
                }
                val code = c.responseCode
                when {
                    code == 416 -> {
                        // Asked past the end: done if the file is whole, else start over.
                        if (e.total > 0 && have == e.total) return finish(e)
                        part.delete()
                        continue
                    }
                    code == 401 || code == 403 || code == 404 -> return fail(e, code)
                    code != 200 && code != 206 -> throw IOException("HTTP $code")
                    // The sign-in page of a hotel or train Wi-Fi, not the video.
                    c.contentType?.startsWith("text/html", ignoreCase = true) == true -> throw IOException("a web page")
                }
                var append = false
                if (code == 206) {
                    // "bytes <start>-<end>/<total>": it must continue exactly where the file ends.
                    val range = Regex("""bytes (\d+)-\d+/(\d+)""").find(c.getHeaderField("Content-Range") ?: "")
                    val total = range?.groupValues?.get(2)?.toLongOrNull()
                    if (range == null || total == null || range.groupValues[1].toLongOrNull() != have || (e.total > 0 && total != e.total)) {
                        part.delete()
                        e.total = -1L
                        continue
                    }
                    e.total = total
                    append = true
                } else {
                    have = 0 // a full response: write the file from the start
                    // Emptied first: old bytes must never sit next to the new file's date.
                    if (part.exists() && !part.delete()) throw IOException("could not empty the unfinished file")
                    e.total = c.contentLengthLong
                    e.modified = c.getHeaderField("Last-Modified") ?: ""
                    save()
                }
                // An estimate is on the high side, so half of it has to fit.
                val left = if (e.total > 0) e.total - have else e.estimate / 2 - have
                if (freeSpace(part) < left + othersNeed(e)) return fail(e, 1006)
                e.done = have
                e.status = RUNNING // only now: an address that doesn't answer is not a working route
                e.reason = 0
                part.parentFile?.mkdirs()
                FileOutputStream(part, append).use { out ->
                    c.inputStream.use { input ->
                        // One read gives a few KB, however big the buffer: it is filled before it is written.
                        val buffer = ByteArray(256 * 1024)
                        var held = 0
                        try {
                            while (!w.cancelled) {
                                val n = input.read(buffer, held, buffer.size - held)
                                if (n < 0) break
                                held += n
                                have += n
                                e.done = have
                                backoff = 2_000L // data arrived: the next drop retries quickly again
                                if (held == buffer.size) {
                                    held = 0
                                    out.write(buffer)
                                }
                            }
                        } finally {
                            // After a drop too: the next try goes on from what is in the file. Not after a cancel:
                            // another worker may already be continuing it.
                            if (held > 0 && !w.cancelled) out.write(buffer, 0, held)
                        }
                    }
                    out.fd.sync()
                }
                if (w.cancelled) return
                if (e.total > 0 && have < e.total) throw IOException("ended at $have of ${e.total} bytes")
                // A shrunk file has no known size. Far too small: the server's encoder probably stopped, so try again,
                // unless it ends at the same place twice (then the video just compresses very well).
                if (e.total <= 0 && have < e.estimate / 4 && Math.abs(have - shortEnd) > have / 50) {
                    shortEnd = have
                    throw IOException("ended early at $have bytes")
                }
                return finish(e)
            } catch (ex: Exception) {
                if (w.cancelled) return
                if (ex !is IOException && !w.retryNow) return fail(e, 0) // not the network: it would only happen again
                if (freeSpace(e.part) < 8L * 1024 * 1024) return fail(e, 1006)
                if (w.retryNow) {
                    w.retryNow = false
                    Thread.interrupted() // clear the reconnect's interrupt
                    continue
                }
                e.status = PAUSED
                e.reason = 1
                if (!pause(w, backoff + (Math.random() * 1000).toLong())) return
                backoff = (backoff * 2).coerceAtMost(60_000L)
            } finally {
                w.connection?.disconnect()
                w.connection = null
            }
        }
    }

    /** Sleeps [ms]; false if the download was cancelled meanwhile (a reconnect just ends the wait early). */
    private fun pause(w: Worker, ms: Long): Boolean {
        try {
            Thread.sleep(ms)
        } catch (_: InterruptedException) {
            w.retryNow = false
        }
        return !w.cancelled
    }

    private fun finish(e: Entry) {
        val part = e.part
        val target = File(e.path)
        if (target.exists()) target.delete()
        if (!part.renameTo(target)) return fail(e, 1001)
        e.done = target.length()
        if (e.total <= 0) e.total = e.done
        e.status = COMPLETE
        e.finishedAt = System.currentTimeMillis()
        DownloadService.finished(context, e.title)
    }

    private fun fail(e: Entry, reason: Int) {
        e.status = FAILED
        e.reason = reason
        e.finishedAt = System.currentTimeMillis()
    }

    /** Bytes the other running downloads still have to write to the same storage. */
    private fun othersNeed(e: Entry): Long = synchronized(lock) {
        entries.values.filter { it !== e && it.status == RUNNING && it.total > 0 }.sumOf { it.total - it.done }
    }

    private fun freeSpace(file: File): Long = try {
        val dir = file.absoluteFile.parentFile!!
        dir.mkdirs()
        StatFs(dir.path).availableBytes
    } catch (_: Exception) {
        Long.MAX_VALUE
    }

    /** 0 = can download; 2 = no network; 3 = Wi-Fi only and the network is metered. */
    private fun networkState(wifiOnly: Boolean): Int {
        val cm = context.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        val caps = cm.getNetworkCapabilities(cm.activeNetwork ?: return 2) ?: return 2
        if (!caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)) return 2
        if (wifiOnly && !caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED)) return 3
        return 0
    }

    private fun load() {
        try {
            if (!stateFile.exists()) return
            val list = JSONArray(stateFile.readText())
            val weekAgo = System.currentTimeMillis() - 7 * 24 * 3600_000L
            for (i in 0 until list.length()) {
                val o = list.getJSONObject(i)
                val h = o.getJSONObject("headers")
                val e = Entry(
                    o.getString("itemId"), o.getString("url"),
                    h.keys().asSequence().associateWith { h.getString(it) },
                    o.getString("path"), o.getString("title"), o.getBoolean("wifiOnly"), o.getLong("order"),
                    o.optLong("estimate"), o.optString("userId"),
                )
                e.modified = o.optString("modified")
                e.status = o.getInt("status").let { if (it in OPEN) QUEUED else it }
                e.reason = o.optInt("reason")
                e.total = o.optLong("total", -1)
                e.finishedAt = o.optLong("finishedAt")
                e.done = if (e.status == COMPLETE) File(e.path).length() else e.part.length()
                if (e.status !in OPEN && e.finishedAt in 1 until weekAgo) continue // old results: forget them
                entries[e.itemId] = e
                nextOrder = maxOf(nextOrder, e.order + 1)
            }
        } catch (_: Exception) {
        }
    }

    fun save() {
        val json = synchronized(lock) {
            JSONArray().apply {
                entries.values.forEach {
                    put(
                        JSONObject()
                            .put("itemId", it.itemId).put("url", it.url).put("headers", JSONObject(it.headers))
                            .put("path", it.path).put("title", it.title).put("wifiOnly", it.wifiOnly)
                            .put("order", it.order).put("status", it.status).put("reason", it.reason)
                            .put("total", it.total).put("finishedAt", it.finishedAt)
                            .put("modified", it.modified).put("estimate", it.estimate).put("userId", it.userId)
                    )
                }
            }.toString()
        }
        synchronized(stateFile) {
            try {
                val tmp = File(stateFile.path + ".tmp")
                tmp.writeText(json)
                tmp.renameTo(stateFile)
            } catch (_: IOException) {
                // Storage full: the last saved queue stays, and the next save tries again.
            }
        }
    }
}

/**
 * Keeps the app's process running while downloads are left (a foreground service with one progress notification)
 * and holds the CPU and Wi-Fi awake while something is receiving. Stops itself when everything is done.
 */
class DownloadService : Service() {
    companion object {
        private const val CHANNEL = "downloads"
        private const val ONGOING = 4101
        private const val FINISHED = 4102

        @Volatile
        private var running = false
        private val finishedTitles = mutableListOf<String>()

        /** Opens the app; asked from Android once, not for every update of the notification. */
        @Volatile
        private var openApp: PendingIntent? = null

        @Volatile
        private var channelMade = false

        fun start(context: Context) {
            if (running) return
            try {
                val intent = Intent(context, DownloadService::class.java)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) context.startForegroundService(intent)
                else context.startService(intent)
            } catch (_: Exception) {
                // Not allowed from the background: downloads still run while the process lives, and the queue
                // resumes when the app is next opened.
            }
        }

        /** One notification for everything finished in this run, not one per file. */
        fun finished(context: Context, title: String) {
            val titles = synchronized(finishedTitles) { finishedTitles.add(title); finishedTitles.toList() }
            val text = if (titles.size == 1) titles[0] else "${titles.size} downloads finished"
            manager(context).notify(
                FINISHED,
                builder(context).setContentTitle("Download finished").setContentText(text)
                    .setSmallIcon(android.R.drawable.stat_sys_download_done).setAutoCancel(true).build()
            )
        }

        private fun manager(context: Context) =
            context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

        private fun builder(context: Context): Notification.Builder {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && !channelMade) {
                manager(context).createNotificationChannel(
                    NotificationChannel(CHANNEL, "Downloads", NotificationManager.IMPORTANCE_LOW)
                )
                channelMade = true
            }
            val open = openApp ?: context.packageManager.getLaunchIntentForPackage(context.packageName)?.let {
                PendingIntent.getActivity(context, 0, it, PendingIntent.FLAG_IMMUTABLE)
            }?.also { openApp = it }
            @Suppress("DEPRECATION")
            val b = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) Notification.Builder(context, CHANNEL)
            else Notification.Builder(context)
            return b.setContentIntent(open)
        }
    }

    private var ticker: Thread? = null
    private var wakeLock: PowerManager.WakeLock? = null
    private var wifiLock: WifiManager.WifiLock? = null
    private var idle = 0

    /** The timers stand still while the phone sleeps; a network coming back reaches the service even then. */
    private val networkBack = object : ConnectivityManager.NetworkCallback() {
        override fun onAvailable(network: Network) {
            if (!running) return
            receiving(true)
            DownloadEngine.get(this@DownloadService).wake()
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (running) return START_NOT_STICKY
        running = true
        synchronized(finishedTitles) { finishedTitles.clear() }
        val notification = ongoing("Starting", 0, 0)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(ONGOING, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
        } else {
            startForeground(ONGOING, notification)
        }
        wakeLock = (getSystemService(Context.POWER_SERVICE) as PowerManager)
            .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "jellyview:downloads").apply { setReferenceCounted(false); acquire() }
        @Suppress("DEPRECATION")
        wifiLock = (applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager)
            .createWifiLock(WifiManager.WIFI_MODE_FULL_HIGH_PERF, "jellyview:downloads").apply { setReferenceCounted(false); acquire() }
        try {
            (getSystemService(CONNECTIVITY_SERVICE) as ConnectivityManager).registerDefaultNetworkCallback(networkBack)
        } catch (_: RuntimeException) { // some Android 11 phones refuse; the retry timers still run
        }
        ticker = Thread { tick() }.also { it.start() }
        return START_NOT_STICKY
    }

    /** Updates the notification every second (files left, percent, speed) and stops when nothing is left. */
    private fun tick() {
        val engine = DownloadEngine.get(this)
        var lastBytes = -1L
        var seconds = 0
        try {
            while (engine.hasWork()) {
                val p = engine.progress()
                val (left, active, done, total) = p.toList()
                // Waiting for a network or Wi-Fi can take all day: after a minute without data the phone may sleep.
                receiving(active > 0)
                val speed = if (lastBytes in 0..done) done - lastBytes else 0
                lastBytes = done
                val percent = if (total > 0) (done * 100 / total).toInt() else 0
                val state = if (active > 0) "%.1f Mbit/s".format(speed * 8 / 1e6) else "waiting for network"
                manager(this).notify(ONGOING, ongoing("$left left · $percent % · $state", percent, 100))
                if (++seconds % 30 == 0) engine.save()
                Thread.sleep(1_000)
            }
        } catch (_: InterruptedException) {
        }
        stopSelf()
    }

    @Synchronized
    private fun receiving(now: Boolean) {
        idle = if (now) 0 else idle + 1
        if (idle >= 60) keepAwake(false) else if (idle == 0) keepAwake(true)
    }

    @Synchronized
    private fun keepAwake(on: Boolean) {
        if (on && !running) return // a late network callback, after onDestroy
        if (on) {
            if (wakeLock?.isHeld == false) wakeLock?.acquire()
            if (wifiLock?.isHeld == false) wifiLock?.acquire()
        } else {
            if (wakeLock?.isHeld == true) wakeLock?.release()
            if (wifiLock?.isHeld == true) wifiLock?.release()
        }
    }

    private fun ongoing(text: String, progress: Int, max: Int): Notification =
        builder(this).setContentTitle("Downloading").setContentText(text)
            .setSmallIcon(android.R.drawable.stat_sys_download).setOngoing(true).setOnlyAlertOnce(true)
            .setProgress(max, progress, progress == 0 && max == 0).build()

    /** Android 15+: data-sync services get 6 hours a day. Stop cleanly; the queue resumes when the app is opened. */
    override fun onTimeout(startId: Int, fgsType: Int) {
        DownloadEngine.get(this).stopAll()
        stopSelf()
    }

    override fun onDestroy() {
        running = false
        try {
            (getSystemService(CONNECTIVITY_SERVICE) as ConnectivityManager).unregisterNetworkCallback(networkBack)
        } catch (_: IllegalArgumentException) { // never registered
        }
        ticker?.interrupt()
        ticker?.join(500) // so it can't take the locks again
        keepAwake(false)
        @Suppress("DEPRECATION")
        stopForeground(true)
        super.onDestroy()
    }
}
