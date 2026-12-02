package com.shijuan.shijuan_reader

import android.app.Activity
import android.content.Intent
import android.graphics.Color
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import android.view.View
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.ArrayDeque
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

/**
 * 拾卷 has no third-party plugins. On Android the local document & folder
 * pickers are provided here via Storage Access Framework (SAF).
 *
 * Metadata enumeration and byte copying run on a background [ExecutorService]
 * with paged metadata queries and small staging batches so importing 5,000+
 * books never blocks the UI thread, overflows Binder IPC limits, or duplicates
 * the entire corpus in `cacheDir` at once.
 */
class MainActivity : FlutterActivity() {
    private data class SafCandidate(
        val uri: Uri,
        val name: String,
        val size: Long,
        val relativeDir: String = "",
    )

    private var pendingPicker: MethodChannel.Result? = null
    private var pendingRequestCode: Int = 0
    private val ioExecutor: ExecutorService = Executors.newSingleThreadExecutor()
    private val sessions = ConcurrentHashMap<String, List<SafCandidate>>()
    private val scanCancelled = AtomicBoolean(false)

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        configureFullBleedDisplay()
        preferHighestRefreshRate()
    }

    override fun onResume() {
        super.onResume()
        preferHighestRefreshRate()
    }

    @Suppress("DEPRECATION")
    private fun configureFullBleedDisplay() {
        val attrs = window.attributes
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            window.setDecorFitsSystemWindows(false)
            attrs.layoutInDisplayCutoutMode =
                WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_ALWAYS
        } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            attrs.layoutInDisplayCutoutMode =
                WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
        }
        window.attributes = attrs
        if (Build.VERSION.SDK_INT < 35) {
            window.statusBarColor = Color.TRANSPARENT
            window.navigationBarColor = Color.TRANSPARENT
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            window.isStatusBarContrastEnforced = false
            window.isNavigationBarContrastEnforced = false
        }
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) {
            window.decorView.systemUiVisibility = (
                View.SYSTEM_UI_FLAG_LAYOUT_STABLE or
                    View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN or
                    View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION
                )
        }
    }

    private fun preferHighestRefreshRate() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return
        runCatching {
            val currentDisplay = display ?: return
            val active = currentDisplay.mode ?: return
            val best = currentDisplay.supportedModes
                .filter {
                    it.physicalWidth == active.physicalWidth &&
                        it.physicalHeight == active.physicalHeight
                }
                .maxByOrNull { it.refreshRate } ?: return
            val attrs = window.attributes
            if (attrs.preferredDisplayModeId != best.modeId) {
                attrs.preferredDisplayModeId = best.modeId
                window.attributes = attrs
            }
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "pickTxtFiles", "pickBookFiles" ->
                        openBookPicker(result, REQUEST_PICK_LEGACY)
                    "prepareBookFilesSession" ->
                        openBookPicker(result, REQUEST_PICK_FILES_SESSION)
                    "prepareBookFolderSession" ->
                        openFolderPicker(result)
                    "cancelPrepareSession" -> {
                        scanCancelled.set(true)
                        result.success(null)
                    }
                    "listSessionEntries" -> {
                        val sessionId = call.argument<String>("sessionId") ?: ""
                        val offset = call.argument<Int>("offset") ?: 0
                        val limit = call.argument<Int>("limit") ?: 1000
                        handleListSessionEntries(sessionId, offset, limit, result)
                    }
                    "stageSessionBatch" -> {
                        val sessionId = call.argument<String>("sessionId") ?: ""
                        val rawTokens = call.argument<List<Int>>("tokens") ?: emptyList()
                        handleStageSessionBatch(sessionId, rawTokens, result)
                    }
                    "closeImportSession" -> {
                        val sessionId = call.argument<String>("sessionId") ?: ""
                        handleCloseSession(sessionId, result)
                    }
                    "clearImportCache" -> {
                        ioExecutor.execute { clearImportCache() }
                        result.success(null)
                    }
                    "getFilesDir" -> result.success(filesDir.absolutePath)
                    else -> result.notImplemented()
                }
            }
    }

    override fun onDestroy() {
        sessions.clear()
        ioExecutor.shutdownNow()
        super.onDestroy()
    }

    private fun openBookPicker(result: MethodChannel.Result, requestCode: Int) {
        if (pendingPicker != null) {
            result.error("busy", "文件选择器已经打开", null)
            return
        }
        scanCancelled.set(false)
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "*/*"
            putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        pendingPicker = result
        pendingRequestCode = requestCode
        try {
            startActivityForResult(intent, requestCode)
        } catch (error: Exception) {
            pendingPicker = null
            pendingRequestCode = 0
            result.error("picker", error.message, null)
        }
    }

    private fun openFolderPicker(result: MethodChannel.Result) {
        if (pendingPicker != null) {
            result.error("busy", "文件选择器已经打开", null)
            return
        }
        scanCancelled.set(false)
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        pendingPicker = result
        pendingRequestCode = REQUEST_PICK_FOLDER_SESSION
        try {
            startActivityForResult(intent, REQUEST_PICK_FOLDER_SESSION)
        } catch (error: Exception) {
            pendingPicker = null
            pendingRequestCode = 0
            result.error("picker", error.message, null)
        }
    }

    private fun clearImportCache(sessionId: String? = null) {
        try {
            val rootDir = File(cacheDir, "novel_imports")
            if (sessionId != null && sessionId.isNotEmpty()) {
                File(rootDir, sessionId).deleteRecursively()
            } else {
                rootDir.listFiles()?.forEach { it.deleteRecursively() }
            }
        } catch (_: Exception) {
            // Best-effort cache cleanup.
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != REQUEST_PICK_LEGACY &&
            requestCode != REQUEST_PICK_FILES_SESSION &&
            requestCode != REQUEST_PICK_FOLDER_SESSION
        ) {
            return
        }
        val result = pendingPicker ?: return
        pendingPicker = null
        pendingRequestCode = 0

        if (resultCode != Activity.RESULT_OK || data == null) {
            if (requestCode == REQUEST_PICK_LEGACY) {
                result.success(emptyList<String>())
            } else {
                result.success(null)
            }
            return
        }

        if (requestCode == REQUEST_PICK_FOLDER_SESSION) {
            val treeUri = data.data
            if (treeUri == null) {
                result.success(null)
                return
            }
            createSessionAsync(result) {
                val rootName = queryTreeDisplayName(treeUri)
                val candidates = collectTreeCandidates(treeUri)
                Pair(candidates, rootName)
            }
            return
        }

        val uris = extractSelectedUris(data)
        if (uris.isEmpty()) {
            if (requestCode == REQUEST_PICK_LEGACY) {
                result.success(emptyList<String>())
            } else {
                result.success(null)
            }
            return
        }

        if (requestCode == REQUEST_PICK_FILES_SESSION) {
            createSessionAsync(result) {
                Pair(collectUriCandidates(uris), null)
            }
            return
        }

        // Legacy pickTxtFiles / pickBookFiles offloaded from the UI thread.
        ioExecutor.execute {
            try {
                clearImportCache()
                val targetDir = File(
                    File(cacheDir, "novel_imports"),
                    System.currentTimeMillis().toString(),
                )
                targetDir.mkdirs()

                val paths = mutableListOf<String>()
                for (uri in uris) {
                    val meta = queryUriMetadata(uri)
                    val displayName = meta.first ?: "book_${System.currentTimeMillis()}.txt"
                    if (!isSupportedFileName(displayName)) continue
                    val target = copyUriToCache(uri, displayName, targetDir) ?: continue
                    paths.add(target.absolutePath)
                }
                runOnUiThread { result.success(paths) }
            } catch (error: Exception) {
                runOnUiThread { result.error("copy", error.message, null) }
            }
        }
    }

    private fun createSessionAsync(
        result: MethodChannel.Result,
        collect: () -> Pair<List<SafCandidate>, String?>,
    ) {
        ioExecutor.execute {
            try {
                val (candidates, rootName) = collect()
                if (scanCancelled.get()) {
                    runOnUiThread { result.success(null) }
                    return@execute
                }
                val sessionId = UUID.randomUUID().toString()
                sessions[sessionId] = candidates
                runOnUiThread {
                    val payload = mutableMapOf<String, Any>(
                        "sessionId" to sessionId,
                        "total" to candidates.size,
                    )
                    if (!rootName.isNullOrEmpty()) {
                        payload["rootName"] = rootName
                    }
                    result.success(payload)
                }
            } catch (error: Exception) {
                runOnUiThread { result.error("scan", error.message, null) }
            }
        }
    }

    private fun handleListSessionEntries(
        sessionId: String,
        offset: Int,
        limit: Int,
        result: MethodChannel.Result,
    ) {
        val list = sessions[sessionId]
        if (list == null || offset >= list.size || limit <= 0) {
            result.success(emptyList<Map<String, Any>>())
            return
        }
        val safeOffset = offset.coerceAtLeast(0)
        val end = (safeOffset + limit).coerceAtMost(list.size)
        val page = ArrayList<Map<String, Any>>(end - safeOffset)
        for (i in safeOffset until end) {
            val item = list[i]
            page.add(
                mapOf(
                    "token" to i,
                    "name" to item.name,
                    "size" to item.size,
                    "relativeDir" to item.relativeDir,
                ),
            )
        }
        result.success(page)
    }

    private fun handleStageSessionBatch(
        sessionId: String,
        tokens: List<Int>,
        result: MethodChannel.Result,
    ) {
        val list = sessions[sessionId]
        if (list == null) {
            result.error("session", "导入会话已过期", null)
            return
        }
        ioExecutor.execute {
            val targetDir = File(File(cacheDir, "novel_imports"), sessionId)
            targetDir.mkdirs()
            val staged = ArrayList<Map<String, Any?>>(tokens.size)
            for (token in tokens) {
                if (token < 0 || token >= list.size) continue
                val item = list[token]
                try {
                    val copied = copyUriToCache(item.uri, item.name, targetDir)
                    if (copied == null) {
                        staged.add(
                            mapOf(
                                "token" to token,
                                "name" to item.name,
                                "size" to item.size,
                                "error" to "无法读取文件流",
                            ),
                        )
                    } else {
                        staged.add(
                            mapOf(
                                "token" to token,
                                "name" to item.name,
                                "size" to item.size,
                                "path" to copied.absolutePath,
                            ),
                        )
                    }
                } catch (error: Exception) {
                    staged.add(
                        mapOf(
                            "token" to token,
                            "name" to item.name,
                            "size" to item.size,
                            "error" to (error.message ?: "读取文件失败"),
                        ),
                    )
                }
            }
            runOnUiThread { result.success(staged) }
        }
    }

    private fun handleCloseSession(sessionId: String, result: MethodChannel.Result) {
        sessions.remove(sessionId)
        ioExecutor.execute { clearImportCache(sessionId) }
        result.success(null)
    }

    private fun extractSelectedUris(data: Intent): List<Uri> {
        val uris = mutableListOf<Uri>()
        data.clipData?.let { clip ->
            for (index in 0 until clip.itemCount) {
                uris.add(clip.getItemAt(index).uri)
            }
        }
        if (uris.isEmpty()) {
            data.data?.let { uris.add(it) }
        }
        return uris
    }

    private fun collectUriCandidates(uris: List<Uri>): List<SafCandidate> {
        val out = ArrayList<SafCandidate>(uris.size)
        for (uri in uris) {
            val (displayName, size) = queryUriMetadata(uri)
            val name = displayName ?: "book_${System.currentTimeMillis()}.txt"
            if (!isSupportedFileName(name)) continue
            out.add(SafCandidate(uri = uri, name = name, size = size))
        }
        return out
    }

    private fun queryTreeDisplayName(treeUri: Uri): String? {
        return try {
            val rootDocId = DocumentsContract.getTreeDocumentId(treeUri)
            val rootDocUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, rootDocId)
            queryUriMetadata(rootDocUri).first
        } catch (_: Exception) {
            null
        }
    }

    private fun collectTreeCandidates(treeUri: Uri): List<SafCandidate> {
        val out = mutableListOf<SafCandidate>()
        val queue = ArrayDeque<Pair<String, String>>()
        val visited = HashSet<String>()
        val rootDocId = DocumentsContract.getTreeDocumentId(treeUri)
        queue.add(Pair(rootDocId, ""))
        visited.add(rootDocId)

        val projection = arrayOf(
            DocumentsContract.Document.COLUMN_DOCUMENT_ID,
            DocumentsContract.Document.COLUMN_DISPLAY_NAME,
            DocumentsContract.Document.COLUMN_MIME_TYPE,
            DocumentsContract.Document.COLUMN_SIZE,
        )

        while (queue.isNotEmpty() && !scanCancelled.get()) {
            val (parentDocId, parentRel) = queue.removeFirst()
            val childrenUri =
                DocumentsContract.buildChildDocumentsUriUsingTree(treeUri, parentDocId)
            contentResolver.query(childrenUri, projection, null, null, null)?.use { cursor ->
                val idIdx =
                    cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DOCUMENT_ID)
                val nameIdx =
                    cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DISPLAY_NAME)
                val mimeIdx =
                    cursor.getColumnIndex(DocumentsContract.Document.COLUMN_MIME_TYPE)
                val sizeIdx =
                    cursor.getColumnIndex(DocumentsContract.Document.COLUMN_SIZE)

                while (cursor.moveToNext() && !scanCancelled.get()) {
                    if (idIdx < 0 || nameIdx < 0) continue
                    val docId = cursor.getString(idIdx) ?: continue
                    val name = cursor.getString(nameIdx) ?: continue
                    if (name.isEmpty() || name.startsWith('.')) continue
                    val mime = if (mimeIdx >= 0) cursor.getString(mimeIdx) else null

                    if (mime == DocumentsContract.Document.MIME_TYPE_DIR) {
                        if (visited.add(docId)) {
                            val subRel = if (parentRel.isEmpty()) name else "$parentRel/$name"
                            queue.addLast(Pair(docId, subRel))
                        }
                        continue
                    }

                    if (!isSupportedFileName(name)) continue
                    val size = if (sizeIdx >= 0 && !cursor.isNull(sizeIdx)) {
                        cursor.getLong(sizeIdx).coerceAtLeast(0L)
                    } else {
                        0L
                    }
                    val docUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, docId)
                    out.add(
                        SafCandidate(
                            uri = docUri,
                            name = name,
                            size = size,
                            relativeDir = parentRel,
                        ),
                    )
                }
            }
        }
        return out
    }

    private fun copyUriToCache(uri: Uri, displayName: String, targetDir: File): File? {
        val safeName = displayName.replace(Regex("[\\\\/:*?\"<>|]"), "_")
        val target = uniqueFile(targetDir, safeName)
        contentResolver.openInputStream(uri)?.use { input ->
            target.outputStream().use { output ->
                input.copyTo(output, COPY_BUFFER_BYTES)
            }
        } ?: return null
        return target
    }

    private fun isSupportedFileName(name: String): Boolean {
        val lower = name.lowercase()
        return SUPPORTED_EXTS.any { lower.endsWith(it) }
    }

    /** Keeps the original document name so the reader can use it as the title. */
    private fun uniqueFile(directory: File, name: String): File {
        var candidate = File(directory, name)
        if (!candidate.exists()) return candidate
        val dot = name.lastIndexOf('.')
        val base = if (dot > 0) name.substring(0, dot) else name
        val extension = if (dot > 0) name.substring(dot) else ""
        var index = 2
        while (candidate.exists()) {
            candidate = File(directory, "$base ($index)$extension")
            index++
        }
        return candidate
    }

    private fun queryUriMetadata(uri: Uri): Pair<String?, Long> {
        return contentResolver.query(
            uri,
            arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE),
            null,
            null,
            null,
        )?.use { cursor ->
            if (!cursor.moveToFirst()) return@use Pair(null, 0L)
            val nameIdx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
            val sizeIdx = cursor.getColumnIndex(OpenableColumns.SIZE)
            val name = if (nameIdx >= 0 && !cursor.isNull(nameIdx)) {
                cursor.getString(nameIdx)
            } else {
                null
            }
            val size = if (sizeIdx >= 0 && !cursor.isNull(sizeIdx)) {
                cursor.getLong(sizeIdx).coerceAtLeast(0L)
            } else {
                0L
            }
            Pair(name, size)
        } ?: Pair(null, 0L)
    }

    companion object {
        private const val CHANNEL = "shijuan/native"
        private const val COPY_BUFFER_BYTES = 256 * 1024
        private const val REQUEST_PICK_LEGACY = 0x534A
        private const val REQUEST_PICK_FILES_SESSION = 0x534B
        private const val REQUEST_PICK_FOLDER_SESSION = 0x534C
        private val SUPPORTED_EXTS = listOf(
            ".txt",
            ".epub",
            ".mobi",
            ".azw",
            ".azw3",
            ".prc",
            ".pdf",
            ".docx",
            ".doc",
        )
    }
}
