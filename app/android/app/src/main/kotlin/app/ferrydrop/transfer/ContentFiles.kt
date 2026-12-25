package app.ferrydrop.transfer

import android.content.ContentResolver
import android.net.Uri
import android.os.ParcelFileDescriptor
import android.os.StatFs
import android.provider.DocumentsContract.Document
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.EOFException
import java.io.FileNotFoundException
import java.io.IOException
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicInteger

/**
 * Lets Dart read the files that the user picked, piece by piece. Copying them
 * into the app first would need twice the space for a large video.
 */
class ContentFiles(private val resolver: ContentResolver) {
    private val open = ConcurrentHashMap<Int, ParcelFileDescriptor.AutoCloseInputStream>()
    private val nextHandle = AtomicInteger()

    fun onCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "open" -> result.success(
                    open(
                        Uri.parse(call.argument<String>("uri")),
                        call.argument<Number>("start")!!.toLong(),
                    ),
                )
                "read" -> result.success(read(call.arguments<Int>()!!))
                "close" -> {
                    open.remove(call.arguments<Int>()!!)?.close()
                    result.success(null)
                }
                "freeSpace" -> result.success(StatFs(call.arguments<String>()!!).availableBytes)
                else -> result.notImplemented()
            }
        } catch (error: IOException) {
            result.error("unreadable", error.message, null)
        } catch (error: SecurityException) {
            result.error("unreadable", error.message, null)
        } catch (error: IllegalArgumentException) {
            result.error("unreadable", error.message, null)
        }
    }

    /** Describes a picked file. Null if it has no fixed size. */
    fun describe(uri: Uri): Map<String, Any>? = try {
        var name: String? = null
        // Zero if the app that has the file does not know.
        var modified = 0L
        val columns = arrayOf(Document.COLUMN_DISPLAY_NAME, Document.COLUMN_LAST_MODIFIED)
        resolver.query(uri, columns, null, null, null)?.use {
            if (it.moveToFirst()) {
                name = it.getString(0)
                modified = it.getLong(1)
            }
        }
        // Asks the file itself, because the size that an app reports can be wrong.
        val size = resolver.openFileDescriptor(uri, "r")?.use { it.statSize } ?: -1
        if (size < 0) {
            null
        } else {
            mapOf(
                "uri" to uri.toString(),
                "name" to (name ?: uri.lastPathSegment ?: "file"),
                "size" to size,
                "modified" to modified,
            )
        }
    } catch (error: IOException) {
        null
    } catch (error: RuntimeException) {
        // Other apps provide these files, and can fail in any way they like.
        null
    }

    private fun open(uri: Uri, start: Long): Int {
        val descriptor = resolver.openFileDescriptor(uri, "r")
            ?: throw FileNotFoundException(uri.toString())
        val stream = ParcelFileDescriptor.AutoCloseInputStream(descriptor)
        try {
            if (start > 0) stream.channel.position(start)
        } catch (error: IOException) {
            // Some apps provide a stream that can only be read from its beginning.
            try {
                skip(stream, start)
            } catch (error: IOException) {
                stream.close()
                throw error
            }
        }
        val handle = nextHandle.incrementAndGet()
        open[handle] = stream
        return handle
    }

    private fun skip(stream: ParcelFileDescriptor.AutoCloseInputStream, count: Long) {
        val buffer = ByteArray(PIECE)
        var left = count
        while (left > 0) {
            val read = stream.read(buffer, 0, minOf(left, PIECE.toLong()).toInt())
            if (read < 0) throw EOFException()
            left -= read
        }
    }

    private fun read(handle: Int): ByteArray? {
        val stream = open[handle] ?: throw IOException("The file is closed")
        val buffer = ByteArray(PIECE)
        val count = stream.read(buffer)
        return when {
            count < 0 -> null
            count == buffer.size -> buffer
            else -> buffer.copyOf(count)
        }
    }

    fun closeAll() {
        open.values.forEach { it.close() }
        open.clear()
    }

    private companion object {
        const val PIECE = 256 * 1024
    }
}
