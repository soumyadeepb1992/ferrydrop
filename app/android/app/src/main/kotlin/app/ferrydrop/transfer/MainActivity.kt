package app.ferrydrop.transfer

import android.Manifest
import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.content.pm.PackageManager
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.DocumentsContract
import android.provider.Settings
import android.webkit.MimeTypeMap
import androidx.core.content.FileProvider
import com.google.zxing.client.android.Intents
import com.journeyapps.barcodescanner.ScanIntentResult
import com.journeyapps.barcodescanner.ScanOptions
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import java.io.File
import java.io.IOException
import kotlin.concurrent.thread

class MainActivity : FlutterActivity() {
    private var pickResult: MethodChannel.Result? = null
    private var scanResult: MethodChannel.Result? = null
    private var folderResult: MethodChannel.Result? = null
    private var moveResult: MethodChannel.Result? = null
    private var contactsResult: MethodChannel.Result? = null
    private lateinit var files: ContentFiles
    private lateinit var contents: PhoneContents

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        files = ContentFiles(contentResolver)
        contents = PhoneContents(contentResolver, cacheDir)
        MethodChannel(messenger, "ferrydrop/platform").setMethodCallHandler(::onPlatformCall)
        // Reading files must not block the screen.
        MethodChannel(
            messenger,
            "ferrydrop/files",
            StandardMethodCodec.INSTANCE,
            messenger.makeBackgroundTaskQueue(),
        ).setMethodCallHandler(files::onCall)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        // The Dart code stops with the engine, so nothing is left to keep alive.
        SharingService.stop(this)
        files.closeAll()
        super.cleanUpFlutterEngine(flutterEngine)
    }

    private fun onPlatformCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "pickFiles" -> pickFiles(result)
            "scanQrCode" -> scanQrCode(result)
            "deviceName" -> result.success(
                Settings.Global.getString(contentResolver, "device_name") ?: Build.MODEL,
            )
            "downloadsFolder" -> findDownloads(result)
            "startKeepingAwake" -> {
                askForNotifications()
                SharingService.start(this)
                result.success(null)
            }
            "stopKeepingAwake" -> {
                SharingService.stop(this)
                result.success(null)
            }
            "showInGallery" -> {
                val paths = call.arguments<List<String>>().orEmpty().toTypedArray()
                MediaScannerConnection.scanFile(applicationContext, paths, null, null)
                result.success(null)
            }
            "pickFolder" -> pickFolder(call.arguments<String>()!!, result)
            "exportContacts" -> askForContacts(result)
            "openFile" -> result.success(openFile(File(call.arguments<String>()!!)))
            else -> result.notImplemented()
        }
    }

    /** Returns the name of an `OpenResult` in the Dart code. */
    private fun openFile(file: File): String {
        if (!file.exists()) return "missing"
        val extension = file.extension.lowercase()
        // Installing apps that another device sent is not FerryDrop's job.
        if (extension in APP_FILES) return "notAllowed"
        val type = MimeTypeMap.getSingleton().getMimeTypeFromExtension(extension)
        return try {
            val uri = FileProvider.getUriForFile(this, "$packageName.files", file)
            startActivity(
                Intent(Intent.ACTION_VIEW)
                    .setDataAndType(uri, type ?: "*/*")
                    .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    // Its own entry among the recent apps, so that coming back
                    // to FerryDrop is easy.
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            )
            "opened"
        } catch (error: ActivityNotFoundException) {
            "noApp"
        } catch (error: IllegalArgumentException) {
            // Not in a folder from received_files.xml.
            "notAllowed"
        } catch (error: SecurityException) {
            // The only app for it does not accept files from others.
            "noApp"
        }
    }

    private fun pickFiles(result: MethodChannel.Result) {
        if (pickResult != null) {
            result.error("busy", "A file picker is already open", null)
            return
        }
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT)
            .addCategory(Intent.CATEGORY_OPENABLE)
            .setType("*/*")
            .putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
        try {
            pickResult = result
            @Suppress("DEPRECATION")
            startActivityForResult(intent, PICK_FILES)
        } catch (error: ActivityNotFoundException) {
            pickResult = null
            result.error("unavailable", error.message, null)
        }
    }

    /**
     * Lets the user choose a folder to move. Because they choose it themselves,
     * FerryDrop needs no permission for all of their photos.
     */
    private fun pickFolder(start: String, result: MethodChannel.Result) {
        if (moveResult != null) {
            result.error("busy", "A folder picker is already open", null)
            return
        }
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            intent.putExtra(
                DocumentsContract.EXTRA_INITIAL_URI,
                DocumentsContract.buildDocumentUri(PhoneContents.STORAGE, "primary:$start"),
            )
        }
        try {
            moveResult = result
            @Suppress("DEPRECATION")
            startActivityForResult(intent, PICK_FOLDER)
        } catch (error: ActivityNotFoundException) {
            moveResult = null
            result.error("unavailable", error.message, null)
        }
    }

    private fun onFolderPicked(tree: Uri?) {
        val result = moveResult ?: return
        moveResult = null
        when {
            tree == null -> result.success(null)
            tree.authority != PhoneContents.STORAGE ->
                result.error("elsewhere", "Not on this phone", null)
            else -> inBackground(result) { contents.list(tree) }
        }
    }

    private fun askForContacts(result: MethodChannel.Result) {
        if (checkSelfPermission(Manifest.permission.READ_CONTACTS) ==
            PackageManager.PERMISSION_GRANTED
        ) {
            inBackground(result) { contents.exportContacts() }
        } else if (contactsResult != null) {
            result.error("busy", "Already asking for permission", null)
        } else {
            contactsResult = result
            requestPermissions(arrayOf(Manifest.permission.READ_CONTACTS), READ_CONTACTS)
        }
    }

    private fun onContactsAnswer(isGranted: Boolean) {
        val result = contactsResult ?: return
        contactsResult = null
        if (isGranted) {
            inBackground(result) { contents.exportContacts() }
        } else {
            result.error("denied", "Permission to read contacts was denied", null)
        }
    }

    private fun inBackground(result: MethodChannel.Result, work: () -> Any?) {
        thread {
            try {
                val answer = work()
                runOnUiThread { result.success(answer) }
            } catch (error: IOException) {
                runOnUiThread { result.error("unreadable", error.message, null) }
            } catch (error: RuntimeException) {
                // The system's own apps provide this, and differ between phones.
                runOnUiThread { result.error("unreadable", error.message, null) }
            }
        }
    }

    /** Reads the code on this phone. No picture leaves it. */
    private fun scanQrCode(result: MethodChannel.Result) {
        if (scanResult != null) {
            result.error("busy", "The camera is already open", null)
            return
        }
        if (!packageManager.hasSystemFeature(PackageManager.FEATURE_CAMERA_ANY)) {
            result.error("unavailable", "There is no camera", null)
            return
        }
        // The scanner asks for permission to use the camera.
        val intent = ScanOptions()
            .setDesiredBarcodeFormats(ScanOptions.QR_CODE)
            .setPrompt(getString(R.string.scan_hint))
            .setBeepEnabled(false)
            .setOrientationLocked(false)
            .addExtra(Intents.Scan.SHOW_MISSING_CAMERA_PERMISSION_DIALOG, false)
            .createScanIntent(this)
        scanResult = result
        @Suppress("DEPRECATION")
        startActivityForResult(intent, SCAN_QR_CODE)
    }

    private fun onScanned(resultCode: Int, data: Intent?) {
        val result = scanResult ?: return
        scanResult = null
        if (data?.getBooleanExtra(Intents.Scan.MISSING_CAMERA_PERMISSION, false) == true) {
            result.error("denied", "Permission to use the camera was denied", null)
        } else {
            result.success(ScanIntentResult.parseActivityResult(resultCode, data).contents)
        }
    }

    @Deprecated("FlutterActivity does not support the newer activity result API")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == SCAN_QR_CODE) return onScanned(resultCode, data)
        if (requestCode == PICK_FOLDER) {
            return onFolderPicked(data?.data.takeIf { resultCode == Activity.RESULT_OK })
        }
        if (requestCode != PICK_FILES) {
            @Suppress("DEPRECATION")
            super.onActivityResult(requestCode, resultCode, data)
            return
        }
        val result = pickResult ?: return
        pickResult = null
        val clip = data?.clipData
        val uris: List<Uri> = when {
            resultCode != Activity.RESULT_OK -> emptyList()
            clip != null -> (0 until clip.itemCount).map { clip.getItemAt(it).uri }
            else -> listOfNotNull(data?.data)
        }
        // Looking up many files, or files in the cloud, can take a while.
        thread {
            val described = uris.mapNotNull(files::describe)
            runOnUiThread { result.success(described) }
        }
    }

    private fun findDownloads(result: MethodChannel.Result) {
        val needsPermission = Build.VERSION.SDK_INT < Build.VERSION_CODES.R &&
            checkSelfPermission(Manifest.permission.WRITE_EXTERNAL_STORAGE) !=
            PackageManager.PERMISSION_GRANTED
        if (!needsPermission) {
            result.success(downloadsPath())
        } else if (folderResult != null) {
            result.error("busy", "Already asking for permission", null)
        } else {
            folderResult = result
            requestPermissions(
                arrayOf(Manifest.permission.WRITE_EXTERNAL_STORAGE),
                SAVE_FILES,
            )
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == READ_CONTACTS) {
            return onContactsAnswer(
                grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED,
            )
        }
        if (requestCode != SAVE_FILES) return
        val result = folderResult ?: return
        folderResult = null
        if (grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED) {
            result.success(downloadsPath())
        } else {
            result.error("denied", "Permission to save files was denied", null)
        }
    }

    private fun downloadsPath(): String =
        Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS).path

    /** Sharing works without this. Only its notification would be hidden. */
    private fun askForNotifications() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) !=
            PackageManager.PERMISSION_GRANTED
        ) {
            requestPermissions(
                arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                SHOW_NOTIFICATION,
            )
        }
    }

    private companion object {
        const val PICK_FILES = 1
        const val SAVE_FILES = 2
        const val SHOW_NOTIFICATION = 3
        const val SCAN_QR_CODE = 4
        const val PICK_FOLDER = 5
        const val READ_CONTACTS = 6
        val APP_FILES = setOf("apk", "apks", "apkm", "xapk", "aab")
    }
}
