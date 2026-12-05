import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'platform_store.dart';

/// 跨平台图片：既能显示原生文件路径，也能显示 `nwstore://` 存储 token。
///
/// 网页版没有文件系统，`Image.file` 无法使用，所以统一走「读字节 → Image.memory」。
///
/// 快速滑动书架时同一个封面会被反复创建：这里加了一层进程内缓存，
/// 命中缓存直接同步拿到字节，不会出现「先空白一帧再补图」的闪烁，
/// 也不会因为并发读取把封面变成灰色方块。
class PlatformImage extends StatefulWidget {
  const PlatformImage({
    super.key,
    required this.path,
    this.fit = BoxFit.cover,
    this.alignment = Alignment.center,
    this.filterQuality = FilterQuality.medium,
    this.errorBuilder,
    this.frameBuilder,
  });

  final String? path;
  final BoxFit fit;
  final Alignment alignment;
  final FilterQuality filterQuality;
  final ImageErrorWidgetBuilder? errorBuilder;
  final ImageFrameBuilder? frameBuilder;

  /// 想显示封面之前先把字节读进缓存（书架一次性预热，滑动时零等待）。
  static Future<void> preload(String? path) async {
    final String? key = _normalize(path);
    if (key == null || _cache.containsKey(key) || _missing.contains(key)) {
      return;
    }
    final Uint8List? bytes = await PlatformStore.readBytes(path!);
    if (bytes == null || bytes.isEmpty) {
      _missing.add(key);
      return;
    }
    _put(key, bytes);
  }

  static String? _normalize(String? path) {
    if (path == null || path.isEmpty) {
      return null;
    }
    return path;
  }

  static const int _cacheLimit = 64;
  static final Map<String, Uint8List> _cache = <String, Uint8List>{};
  static final Set<String> _missing = <String>{};

  static void _put(String key, Uint8List bytes) {
    _cache.remove(key);
    _cache[key] = bytes;
    while (_cache.length > _cacheLimit) {
      _cache.remove(_cache.keys.first);
    }
  }

  @override
  State<PlatformImage> createState() => _PlatformImageState();
}

class _PlatformImageState extends State<PlatformImage> {
  Uint8List? _bytes;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    final String? key = PlatformImage._normalize(widget.path);
    if (key != null) {
      _bytes = PlatformImage._cache[key];
      _loading = _bytes == null;
    }
    if (_bytes == null) {
      _load();
    }
  }

  @override
  void didUpdateWidget(PlatformImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.path == widget.path) {
      return;
    }
    final String? key = PlatformImage._normalize(widget.path);
    final Uint8List? cached = key == null ? null : PlatformImage._cache[key];
    setState(() {
      _bytes = cached;
      _loading = cached == null;
    });
    if (cached == null) {
      _load();
    }
  }

  Future<void> _load() async {
    final String? path = widget.path;
    if (path == null || path.isEmpty) {
      if (!mounted) {
        return;
      }
      setState(() {
        _bytes = null;
        _loading = false;
      });
      return;
    }
    final String key = path;
    if (PlatformImage._missing.contains(key)) {
      if (!mounted) {
        return;
      }
      setState(() {
        _bytes = null;
        _loading = false;
      });
      return;
    }
    final Uint8List? bytes = await PlatformStore.readBytes(path);
    if (!mounted) {
      return;
    }
    if (bytes == null || bytes.isEmpty) {
      PlatformImage._missing.add(key);
    } else {
      PlatformImage._put(key, bytes);
    }
    setState(() {
      _bytes = (bytes == null || bytes.isEmpty) ? null : bytes;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final Uint8List? bytes = _bytes;
    if (bytes != null) {
      return Image.memory(
        bytes,
        fit: widget.fit,
        alignment: widget.alignment,
        filterQuality: widget.filterQuality,
        gaplessPlayback: true,
        errorBuilder: widget.errorBuilder,
        frameBuilder: widget.frameBuilder,
      );
    }
    if (_loading) {
      return const SizedBox.shrink();
    }
    return _fallback(context);
  }

  Widget _fallback(BuildContext context) {
    final ImageErrorWidgetBuilder? builder = widget.errorBuilder;
    if (builder != null) {
      return builder(
        context,
        StateError('image not found'),
        StackTrace.current,
      );
    }
    return const SizedBox.shrink();
  }
}
