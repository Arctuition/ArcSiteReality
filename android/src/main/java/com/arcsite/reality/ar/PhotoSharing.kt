package com.arcsite.reality.ar

import android.app.Activity
import android.content.ClipData
import android.content.ContentProvider
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.database.Cursor
import android.database.MatrixCursor
import android.net.Uri
import android.os.ParcelFileDescriptor
import android.provider.MediaStore
import android.provider.OpenableColumns
import java.io.File
import java.io.IOException

object PhotoSharing {
    /** Into the gallery: all of [files] or, with false, none. Off the main thread. */
    fun save(context: Context, files: List<File>): Boolean {
        val gallery = context.contentResolver
        val saved = ArrayList<Uri>()
        try {
            for (file in files) {
                val values = ContentValues().apply {
                    put(MediaStore.Images.Media.DISPLAY_NAME, "ar-fence-${System.currentTimeMillis()}.jpg")
                    put(MediaStore.Images.Media.MIME_TYPE, "image/jpeg")
                    put(MediaStore.Images.Media.RELATIVE_PATH, "Pictures/AR Fence")
                }
                val uri = gallery.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values) ?: throw IOException("No gallery")
                saved += uri
                val output = gallery.openOutputStream(uri) ?: throw IOException("No gallery")
                output.use { file.inputStream().use { input -> input.copyTo(it) } }
            }
            return true
        } catch (e: Exception) { // Galleries throw more than IOException, for example when the storage is not there.
            saved.forEach { runCatching { gallery.delete(it, null, null) } }
            return false
        }
    }

    /** Opens the system's sheet with copies of [files]: the other app may still read them when the AR screen is gone. */
    fun share(activity: Activity, files: List<File>) {
        val folder = PhotoProvider.folder(activity)
        folder.listFiles().orEmpty().filter { it.lastModified() < System.currentTimeMillis() - DAY }.forEach { it.delete() }
        val uris = try {
            files.mapIndexed { index, file ->
                val copy = file.copyTo(File(folder, "ARFence_Photo_${index + 1}_${file.name}"), overwrite = true)
                Uri.Builder().scheme("content").authority("${activity.packageName}.arcsite.reality.photos").appendPath(copy.name).build()
            }
        } catch (e: IOException) {
            return // As on iOS: without a copy there is nothing to share.
        }
        val intent = Intent(if (uris.size == 1) Intent.ACTION_SEND else Intent.ACTION_SEND_MULTIPLE)
            .setType(PhotoProvider.TYPE)
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        if (uris.size == 1) intent.putExtra(Intent.EXTRA_STREAM, uris[0])
        else intent.putParcelableArrayListExtra(Intent.EXTRA_STREAM, ArrayList(uris))
        // What the permission is given for.
        intent.clipData = ClipData(null, arrayOf(PhotoProvider.TYPE), ClipData.Item(uris[0])).apply {
            uris.drop(1).forEach { addItem(ClipData.Item(it)) }
        }
        activity.startActivity(Intent.createChooser(intent, null))
    }

    /** In milliseconds; by then the other app has read its copy. */
    private const val DAY = 24 * 60 * 60 * 1000L
}

/** Lets other apps read the photos that were shared with them. The library has no androidx, and so no FileProvider. */
class PhotoProvider : ContentProvider() {
    private fun file(uri: Uri) = File(folder(context!!), File(uri.lastPathSegment.orEmpty()).name)

    override fun onCreate() = true
    override fun getType(uri: Uri) = TYPE
    override fun openFile(uri: Uri, mode: String): ParcelFileDescriptor =
        ParcelFileDescriptor.open(file(uri), ParcelFileDescriptor.MODE_READ_ONLY)

    override fun query(uri: Uri, projection: Array<String>?, selection: String?, args: Array<String>?, order: String?): Cursor {
        val file = file(uri)
        val known = mapOf<String, Any>(OpenableColumns.DISPLAY_NAME to file.name, OpenableColumns.SIZE to file.length())
        val columns = projection?.filter(known::containsKey) ?: known.keys
        return MatrixCursor(columns.toTypedArray()).apply { addRow(columns.map(known::getValue)) }
    }

    override fun insert(uri: Uri, values: ContentValues?) = throw UnsupportedOperationException()
    override fun update(uri: Uri, values: ContentValues?, selection: String?, args: Array<String>?) = throw UnsupportedOperationException()
    override fun delete(uri: Uri, selection: String?, args: Array<String>?) = throw UnsupportedOperationException()

    companion object {
        const val TYPE = "image/jpeg"
        fun folder(context: Context) = File(context.cacheDir, "arcsite_reality_share")
    }
}
