import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// 系统相册选图通道：Android 端用 ACTION_PICK 直接调起相册 App。
const MethodChannel _galleryChannel = MethodChannel('nakano_wenku/media');

/// 让用户从**系统相册**里选一张图片，返回一个可长期读取的文件路径。
///
/// 图片类内容一律走相册：Android 走原生 ACTION_PICK（相册 App 本身），
/// 其它平台 / 原生通道不可用时回落到 image_picker。
Future<String?> pickImagePath({String prefix = 'picked_image'}) async {
  final String? native = await _pickFromGalleryApp();
  if (native != null) {
    return native.isEmpty ? null : native;
  }

  final XFile? picked = await ImagePicker().pickImage(
    source: ImageSource.gallery,
    maxWidth: 2400,
    maxHeight: 2400,
    imageQuality: 92,
  );
  if (picked == null) {
    return null;
  }

  final String extension =
      _extensionOf(picked.name.isEmpty ? picked.path : picked.name);
  final Directory directory = await getTemporaryDirectory();
  final String path = p.join(
    directory.path,
    '${prefix}_${DateTime.now().millisecondsSinceEpoch}.$extension',
  );
  await File(picked.path).copy(path);
  if (await File(path).exists()) {
    return path;
  }
  return picked.path;
}

/// 返回 null 表示「原生通道不可用，请走兜底」，
/// 返回空字符串表示「用户取消了」，返回路径表示选中。
Future<String?> _pickFromGalleryApp() async {
  if (kIsWeb) {
    return null;
  }
  try {
    return await _galleryChannel.invokeMethod<String>('pickImage');
  } on MissingPluginException {
    return null;
  } on PlatformException {
    return null;
  }
}

String _extensionOf(String name) {
  final String extension =
      p.extension(name).replaceFirst('.', '').toLowerCase();
  if (extension.isEmpty) {
    return 'jpg';
  }
  if (extension == 'jpeg') {
    return 'jpg';
  }
  return extension;
}
