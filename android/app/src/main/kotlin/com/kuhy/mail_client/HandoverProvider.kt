package com.kuhy.mail_client

import android.content.ContentProvider
import android.content.ContentValues
import android.database.Cursor
import android.net.Uri
import android.os.ParcelFileDescriptor
import java.io.File

/**
 * Takes accounts from the PC: `mail-client setup --phone` pipes them in with
 * `adb shell content write` and says with `content update` that all of it has
 * arrived. The app then reads and deletes the file (lib/core/handover.dart).
 *
 * The manifest lets only holders of android.permission.DUMP in. adb has it,
 * and no app gets it unless it is granted over adb. Nothing can be read back.
 */
class HandoverProvider : ContentProvider() {
    // Dart's Directory.systemTemp is the same private directory.
    private fun file(name: String) = File(requireContext().codeCacheDir, name)

    override fun onCreate() = true

    override fun openFile(uri: Uri, mode: String): ParcelFileDescriptor {
        require(mode.startsWith("w")) { "Accounts only go in." }
        return ParcelFileDescriptor.open(
            file("handover.part"),
            ParcelFileDescriptor.MODE_WRITE_ONLY or
                ParcelFileDescriptor.MODE_CREATE or
                ParcelFileDescriptor.MODE_TRUNCATE,
        )
    }

    override fun update(
        uri: Uri,
        values: ContentValues?,
        selection: String?,
        selectionArgs: Array<out String>?,
    ): Int {
        check(file("handover.part").renameTo(file("handover.json"))) {
            "Nothing was written before."
        }
        return 1
    }

    override fun getType(uri: Uri): String? = null

    override fun query(
        uri: Uri,
        projection: Array<out String>?,
        selection: String?,
        selectionArgs: Array<out String>?,
        sortOrder: String?,
    ): Cursor? = null

    override fun insert(uri: Uri, values: ContentValues?): Uri? = null

    override fun delete(
        uri: Uri,
        selection: String?,
        selectionArgs: Array<out String>?,
    ) = 0
}
