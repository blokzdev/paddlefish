package app.paddlefish

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import android.system.ErrnoException
import android.system.OsConstants
import java.io.File
import java.io.FileNotFoundException
import java.io.IOException
import java.io.OutputStream
import java.security.MessageDigest

/** Copies documents between other apps and our private storage. */
class DocumentStore(private val context: Context) {
    private val resolver get() = context.contentResolver
    private val privateRoots by lazy { listOf(context.filesDir, context.cacheDir).map { it.canonicalPath + File.separator } }

    /** Asks the system to remember that the user let us open this document. False if the sender doesn't allow that. */
    fun keepAccess(uri: Uri): Boolean {
        val read = Intent.FLAG_GRANT_READ_URI_PERMISSION
        val write = Intent.FLAG_GRANT_WRITE_URI_PERMISSION
        return runCatching { resolver.takePersistableUriPermission(uri, read or write) }.isSuccess ||
            runCatching { resolver.takePersistableUriPermission(uri, read) }.isSuccess
    }

    fun describe(uri: Uri, writable: Boolean): Map<String, Any?> {
        var name: String? = null
        var canWrite = false
        runCatching {
            resolver.query(uri, null, null, null, null)?.use { c ->
                if (c.moveToFirst()) {
                    fun words(column: String) =
                        c.getColumnIndex(column).takeIf { it >= 0 }?.let(c::getString)?.ifBlank { null }
                    // Up to Android 9 the system's own list of files knows only where a PDF lies, not what it is called.
                    name = words(OpenableColumns.DISPLAY_NAME) ?: words("_data")
                    c.getColumnIndex(DocumentsContract.Document.COLUMN_FLAGS).takeIf { it >= 0 }?.let {
                        canWrite = c.getInt(it) and DocumentsContract.Document.FLAG_SUPPORTS_WRITE != 0
                    }
                }
            }
        }
        return mapOf(
            "uri" to uri.toString(),
            // A number is no name.
            "name" to safeName(name ?: uri.lastPathSegment?.takeUnless { it.all(Char::isDigit) }),
            "write" to (writable && canWrite),
        )
    }

    /**
     * Takes in a document another app sent us. If we may only see it once, we keep a private copy, so it still opens
     * from the library tomorrow.
     */
    fun receive(uri: Uri, writable: Boolean): Map<String, Any?> {
        val about = describe(uri, writable)
        if (uri.scheme == "content" && keepAccess(uri)) return about
        val name = about["name"] as String
        val hash = MessageDigest.getInstance("SHA-256").digest(uri.toString().toByteArray())
            .joinToString("") { "%02x".format(it) }.take(24)
        val folder = File(context.filesDir, "received/$hash").apply { mkdirs() }
        val copy = File(folder, name)
        // It only takes its name once it is whole.
        val arriving = File(folder, "arriving")
        try {
            input(uri).use { from -> arriving.outputStream().use { from.copyTo(it) } }
            if (!arriving.renameTo(copy)) throw IOException("This document could not be kept.")
        } catch (e: Exception) {
            arriving.delete()
            // Started again from the list of recent apps, Android hands over the same document, but not the permission.
            if (!copy.exists()) throw e
        }
        return mapOf("uri" to copy.path, "name" to name, "write" to false)
    }

    /**
     * Moves a page from Google's scanner to [target]. The scanner's part in our own app leaves pages in our cache, for us
     * to clean up. [input] would refuse them, as it does whenever we are pointed at files of our own.
     */
    fun takeScan(page: Uri, target: File) {
        val made = page.path?.takeIf { page.scheme == "file" }?.let(::File)
        if (made?.renameTo(target) == true) return
        val from = resolver.openInputStream(page) ?: throw FileNotFoundException(page.toString())
        from.use { target.outputStream().use { to -> it.copyTo(to) } }
        made?.delete()
    }

    fun copyIn(source: String, path: String) {
        val target = owned(path)
        try {
            input(source.toUri()).use { from -> target.outputStream().use { from.copyTo(it) } }
        } catch (e: IOException) {
            // Half a file only takes up room, which may be what there was too little of.
            target.delete()
            throw e
        }
    }

    fun copyOut(path: String, target: String) {
        val source = owned(path)
        writer(target.toUri()).use { to -> source.inputStream().use { it.copyTo(to) } }
    }

    /** Fills a document that was just made. If that fails halfway, nothing stays behind that looks like the real thing. */
    fun fillNew(path: String, target: Uri) {
        val source = owned(path)
        val out = writer(target)
        try {
            out.use { to -> source.inputStream().use { it.copyTo(to) } }
        } catch (e: IOException) {
            runCatching { DocumentsContract.deleteDocument(resolver, target) }
            throw e
        }
    }

    private fun writer(target: Uri): OutputStream {
        // "wt" cuts off what is left of a longer original. Some providers only know "rwt" or "w".
        var cause: Throwable? = null
        for (mode in listOf("wt", "rwt", "w")) {
            runCatching { resolver.openOutputStream(target, mode) }
                .onSuccess { if (it != null) return it }
                .onFailure { if (cause == null) cause = it }
        }
        throw IOException("This place doesn't accept changes. Try Save a copy.", cause)
    }

    /** Gives a document another name. Some places call it something else afterwards, so the way to it can change too. */
    fun rename(source: String, name: String): Map<String, Any?> {
        val uri = source.toUri()
        val renamed = runCatching { DocumentsContract.renameDocument(resolver, uri, safeName(name)) }.getOrElse {
            if (it is FileNotFoundException) throw it
            throw IOException("Files in this place can't be renamed. Save a copy under another name.", it)
        } ?: uri
        if (renamed != uri) keepAccess(renamed)
        return describe(renamed, writable = true)
    }

    /** Writes [files], given as names and paths, into a [folder] the user picked. Returns what the folder is called. */
    fun fill(folder: Uri, files: List<Pair<String, String>>, mime: String): String {
        val parent = DocumentsContract.buildDocumentUriUsingTree(folder, DocumentsContract.getTreeDocumentId(folder))
        for ((name, path) in files) {
            // Where the name is taken, the system finds another.
            val made = DocumentsContract.createDocument(resolver, parent, mime, safeName(name))
                ?: throw IOException("Nothing can be saved in that folder. Choose another.")
            fillNew(path, made)
        }
        return describe(parent, writable = false)["name"] as String
    }

    /** Removes what the scanner and the share sheet left in our cache. An app that was sent something may still read it. */
    fun tidy() {
        val yesterday = System.currentTimeMillis() - 24 * 60 * 60 * 1000L
        for (folder in listOf("mlkit_docscan_ui_client", "share_plus")) {
            File(context.cacheDir, folder).listFiles()?.forEach { if (it.lastModified() < yesterday) it.delete() }
        }
    }

    fun explain(error: Throwable): String = when (error) {
        is FileNotFoundException ->
            // Old apps hand over only the place of a file, where Android doesn't let us look.
            if (error.comesFrom(OsConstants.EACCES)) "Android doesn't let Paddlefish see that file. Choose it with Open PDF."
            else "That file has been moved or deleted."
        is SecurityException -> "Paddlefish no longer has permission to open that file. Open it again to continue."
        is IOException -> when {
            error.comesFrom(OsConstants.ENOSPC) -> "There is not enough space left on this device."
            else -> error.message?.takeIf { it.endsWith(".") } ?: "That file could not be read or written."
        }
        else -> "That file could not be reached."
    }

    private fun Throwable.comesFrom(number: Int) =
        generateSequence(this) { it.cause }.any { it is ErrnoException && it.errno == number }

    private fun String.toUri(): Uri = if (startsWith("/")) Uri.fromFile(File(this)) else Uri.parse(this)

    private fun input(uri: Uri) = if (uri.scheme == "file") {
        val file = File(uri.path!!)
        // Another app must not be able to point us at our own private files.
        if (isPrivate(file) && !file.canonicalPath.startsWith(File(context.filesDir, "received").canonicalPath)) {
            throw SecurityException("private")
        }
        file.inputStream()
    } else {
        resolver.openInputStream(uri) ?: throw FileNotFoundException(uri.toString())
    }

    private fun isPrivate(file: File) = privateRoots.any { file.canonicalPath.startsWith(it) }
    private fun owned(path: String) = File(path).also { require(isPrivate(it)) { "Not a private file" } }

    private fun safeName(raw: String?): String {
        val name = (raw ?: "Document").substringAfterLast('/').replace(Regex("[\\\\/:*?\"<>|\\p{Cntrl}]"), " ").trim()
            .trimStart('.').ifEmpty { "Document.pdf" }
        // Android takes 255 bytes, which are few letters in many scripts. The end says what kind of file it is.
        val kind = name.substringAfterLast('.', "").takeIf { it.length in 1..5 }?.let { ".$it" }.orEmpty()
        var title = name.removeSuffix(kind)
        while (title.toByteArray().size > 200) title = title.dropLast(if (title.last().isLowSurrogate()) 2 else 1)
        return title.trimEnd() + kind
    }
}
