package app.paddlefish

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import java.io.File
import java.io.FileNotFoundException
import java.io.IOException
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
                    c.getColumnIndex(OpenableColumns.DISPLAY_NAME).takeIf { it >= 0 }?.let { name = c.getString(it) }
                    c.getColumnIndex(DocumentsContract.Document.COLUMN_FLAGS).takeIf { it >= 0 }?.let {
                        canWrite = c.getInt(it) and DocumentsContract.Document.FLAG_SUPPORTS_WRITE != 0
                    }
                }
            }
        }
        return mapOf(
            "uri" to uri.toString(),
            "name" to safeName(name ?: uri.lastPathSegment),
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
        val copy = File(File(context.filesDir, "received/$hash").apply { mkdirs() }, name)
        input(uri).use { from -> copy.outputStream().use { from.copyTo(it) } }
        return mapOf("uri" to copy.path, "name" to name, "write" to false)
    }

    fun copyIn(source: String, path: String) {
        val target = owned(path)
        input(source.toUri()).use { from -> target.outputStream().use { from.copyTo(it) } }
    }

    fun copyOut(path: String, target: String) {
        val source = owned(path)
        // "wt" cuts off what is left of a longer original. Some providers only know "rwt" or "w".
        val out = listOf("wt", "rwt", "w").firstNotNullOfOrNull { mode ->
            runCatching { resolver.openOutputStream(target.toUri(), mode) }.getOrNull()
        } ?: throw IOException("This place doesn't accept changes. Try Save a copy.")
        out.use { to -> source.inputStream().use { it.copyTo(to) } }
    }

    /** Gives a document another name. Some places call it something else afterwards, so the way to it can change too. */
    fun rename(source: String, name: String): Map<String, Any?> {
        val uri = source.toUri()
        val renamed = runCatching { DocumentsContract.renameDocument(resolver, uri, safeName(name)) }.getOrElse {
            if (it is FileNotFoundException) throw it
            throw IOException("Files in this place can't be renamed. Save a copy under another name.")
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
            copyOut(path, made.toString())
        }
        return describe(parent, writable = false)["name"] as String
    }

    fun explain(error: Throwable): String = when (error) {
        is FileNotFoundException -> "That file has been moved or deleted."
        is SecurityException -> "Paddlefish no longer has permission to open that file. Open it again to continue."
        is IOException -> error.message?.takeIf { it.endsWith(".") } ?: "That file could not be read or written."
        else -> "That file could not be reached."
    }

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
        return name.trimStart('.').take(120).ifEmpty { "Document.pdf" }
    }
}
