package app.ferrydrop.transfer

import android.content.ContentResolver
import android.net.Uri
import android.provider.ContactsContract.Contacts
import android.provider.DocumentsContract
import android.provider.DocumentsContract.Document
import java.io.File
import java.io.IOException

/** Finds what can move to a new phone. Slow, so not for the main thread. */
class PhoneContents(private val resolver: ContentResolver, cache: File) {
    private val contactsFile = File(cache, "Contacts.vcf")

    init {
        // From an earlier move. Nothing can be sending it when the app starts.
        contactsFile.delete()
    }

    /**
     * Every file in the folder that the user chose, with its path from the start
     * of the phone's storage. Hidden files are left out, because most of them
     * are caches.
     */
    fun list(tree: Uri): Map<String, Any> {
        val root = DocumentsContract.getTreeDocumentId(tree)
        val files = ArrayList<Map<String, Any>>()
        val folders = ArrayDeque(listOf(root to root.substringAfter(':')))
        while (folders.isNotEmpty()) {
            val (id, path) = folders.removeFirst()
            val children = DocumentsContract.buildChildDocumentsUriUsingTree(tree, id)
            resolver.query(children, COLUMNS, null, null, null)?.use {
                while (it.moveToNext()) {
                    val name = it.getString(1) ?: continue
                    if (name.startsWith('.')) continue
                    val childPath = if (path.isEmpty()) name else "$path/$name"
                    if (it.getString(2) == Document.MIME_TYPE_DIR) {
                        folders.addLast(it.getString(0) to childPath)
                    } else if (!it.isNull(3)) {
                        files += mapOf(
                            "uri" to DocumentsContract
                                .buildDocumentUriUsingTree(tree, it.getString(0))
                                .toString(),
                            "path" to childPath,
                            "size" to it.getLong(3),
                            "modified" to it.getLong(4),
                        )
                    }
                }
            }
        }
        return mapOf("path" to root.substringAfter(':'), "files" to files)
    }

    /**
     * Writes all contacts to one file, in the format that every contacts app can
     * read. Null if there are none.
     */
    fun exportContacts(): Map<String, Any>? {
        val keys = LinkedHashSet<String>()
        resolver.query(Contacts.CONTENT_URI, arrayOf(Contacts.LOOKUP_KEY), null, null, null)
            ?.use { while (it.moveToNext()) it.getString(0)?.let(keys::add) }
        if (keys.isEmpty()) return null
        contactsFile.outputStream().use { output ->
            // Android limits how long an address can be.
            keys.chunked(50).forEach { some ->
                val uri = Uri.withAppendedPath(
                    Contacts.CONTENT_MULTI_VCARD_URI,
                    Uri.encode(some.joinToString(":")),
                )
                val input = resolver.openAssetFileDescriptor(uri, "r")
                    ?: throw IOException("The contacts could not be read")
                input.use { it.createInputStream().use { cards -> cards.copyTo(output) } }
            }
        }
        return mapOf(
            "uri" to Uri.fromFile(contactsFile).toString(),
            "path" to contactsFile.name,
            "size" to contactsFile.length(),
            "count" to keys.size,
        )
    }

    companion object {
        const val STORAGE = "com.android.externalstorage.documents"
        private val COLUMNS = arrayOf(
            Document.COLUMN_DOCUMENT_ID,
            Document.COLUMN_DISPLAY_NAME,
            Document.COLUMN_MIME_TYPE,
            Document.COLUMN_SIZE,
            Document.COLUMN_LAST_MODIFIED,
        )
    }
}
