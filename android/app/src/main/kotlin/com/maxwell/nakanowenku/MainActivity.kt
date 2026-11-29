package com.maxwell.nakanowenku

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.MediaStore
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * NakanoWenku 主 Activity。
 *
 * 只额外提供两项原生能力，其余业务全部在 Flutter 侧完成：
 * 1. 把缓存目录里的 APK 通过 FileProvider 交给系统安装器（应用内更新）；
 * 2. 直接用系统相册（相册 App）选图片，而不是系统文件选择器。
 */
class MainActivity : FlutterActivity() {

    private val installChannelName = "nakano_wenku/install"
    private val mediaChannelName = "nakano_wenku/media"
    private val pickRequestCode = 4811

    private var pendingPickResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            installChannelName,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "canInstall" -> result.success(canInstallPackages())
                "install" -> {
                    val path = call.argument<String>("path")
                    if (path.isNullOrBlank()) {
                        result.error("bad_argument", "缺少安装包路径", null)
                        return@setMethodCallHandler
                    }
                    val file = File(path)
                    if (!file.exists()) {
                        result.error("missing_file", "安装包不存在：$path", null)
                        return@setMethodCallHandler
                    }
                    try {
                        installApk(file)
                        result.success(true)
                    } catch (error: Exception) {
                        result.error("install_failed", error.message, null)
                    }
                }
                "openInstallSettings" -> {
                    try {
                        openInstallSettings()
                        result.success(true)
                    } catch (error: Exception) {
                        result.error("settings_failed", error.message, null)
                    }
                }
                else -> result.notImplemented()
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            mediaChannelName,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "pickImage" -> openGallery(result)
                else -> result.notImplemented()
            }
        }
    }

    /** 用 ACTION_PICK 直接调起相册 App（不是文件管理器）。 */
    private fun openGallery(result: MethodChannel.Result) {
        if (pendingPickResult != null) {
            result.error("busy", "上一次选图还没结束", null)
            return
        }
        pendingPickResult = result
        val intent = Intent(Intent.ACTION_PICK, MediaStore.Images.Media.EXTERNAL_CONTENT_URI)
        intent.type = "image/*"
        try {
            startActivityForResult(intent, pickRequestCode)
        } catch (error: Exception) {
            pendingPickResult = null
            result.error("no_gallery", error.message ?: "设备上没有可用的相册", null)
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode != pickRequestCode) {
            super.onActivityResult(requestCode, resultCode, data)
            return
        }
        val pending = pendingPickResult
        pendingPickResult = null
        val uri: Uri? = if (resultCode == Activity.RESULT_OK) data?.data else null
        if (uri == null) {
            // 空字符串表示「用户取消了选择」，Dart 侧据此不再兜底弹第二个选择器。
            pending?.success("")
            return
        }
        try {
            pending?.success(copyToCache(uri))
        } catch (error: Exception) {
            pending?.error("copy_failed", error.message, null)
        }
    }

    /** 把相册返回的 content:// 拷到缓存目录，交给 Dart 侧当普通文件用。 */
    private fun copyToCache(uri: Uri): String {
        val mime = contentResolver.getType(uri) ?: "image/jpeg"
        val rawExt = mime.substringAfterLast('/', "jpg").lowercase()
        val ext = when (rawExt) {
            "jpeg" -> "jpg"
            "jpg", "png", "webp", "gif", "bmp", "heic", "heif" -> rawExt
            else -> "jpg"
        }
        val dir = File(cacheDir, "nw_pick")
        if (!dir.exists()) dir.mkdirs()
        val out = File(dir, "pick_${System.currentTimeMillis()}.$ext")
        val input = contentResolver.openInputStream(uri)
            ?: throw IllegalStateException("无法读取这张图片")
        input.use { source ->
            out.outputStream().use { target -> source.copyTo(target) }
        }
        return out.absolutePath
    }

    private fun canInstallPackages(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return true
        return packageManager.canRequestPackageInstalls()
    }

    private fun installApk(file: File) {
        val uri: Uri = FileProvider.getUriForFile(
            this,
            "$packageName.fileprovider",
            file,
        )
        val intent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, "application/vnd.android.package-archive")
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        startActivity(intent)
    }

    private fun openInstallSettings() {
        val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Intent(
                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                Uri.parse("package:$packageName"),
            ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        } else {
            Intent(Settings.ACTION_SECURITY_SETTINGS)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        startActivity(intent)
    }
}
