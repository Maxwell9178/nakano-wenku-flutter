import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../constants/storage_keys.dart';
import 'local_storage_service.dart';

/// 按「书 + 章节」记录章内阅读比例。
///
/// 书籍记录里只有一个整本书的 progress，退出后再进来只能回到章节开头；
/// 长章节用户要重新翻很久。这里单独存一份细粒度位置：
/// `{ "书的编号": { "章节序号": 0.42 } }`，与整体进度互不干扰。
/// 精确续读锚点：某一章的某个字符偏移。
///
/// 只存比例不够用：同一比例在不同字号/边距下对应的文字完全不同，
/// 续读会跳到别的段落。存字符偏移后可以按排版精确还原到那一行。
class ReadingAnchor {
  const ReadingAnchor({required this.chapter, required this.chars});

  final int chapter;
  final int chars;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'chapter': chapter,
        'chars': chars,
      };

  static ReadingAnchor? fromJson(dynamic raw) {
    if (raw is! Map) {
      return null;
    }
    final int? chapter = int.tryParse('${raw['chapter']}');
    final int? chars = int.tryParse('${raw['chars']}');
    if (chapter == null || chars == null || chapter < 0 || chars < 0) {
      return null;
    }
    return ReadingAnchor(chapter: chapter, chars: chars);
  }
}

class ReadingPositionRepository {
  const ReadingPositionRepository(this._storage);

  final LocalStorageService _storage;

  Future<Map<String, Map<int, double>>> _loadRaw() async {
    final String? raw = _storage.getString(StorageKeys.chapterPositions);
    if (raw == null || raw.isEmpty) {
      return <String, Map<int, double>>{};
    }
    try {
      final dynamic decoded = jsonDecode(raw);
      if (decoded is! Map) {
        return <String, Map<int, double>>{};
      }
      final Map<String, Map<int, double>> result = <String, Map<int, double>>{};
      decoded.forEach((dynamic key, dynamic value) {
        if (value is! Map) {
          return;
        }
        final Map<int, double> chapters = <int, double>{};
        value.forEach((dynamic ck, dynamic cv) {
          final int? index = int.tryParse('$ck');
          final double? ratio =
              cv is num ? cv.toDouble() : double.tryParse('$cv');
          if (index != null && ratio != null) {
            chapters[index] = ratio.clamp(0.0, 1.0).toDouble();
          }
        });
        if (chapters.isNotEmpty) {
          result['$key'] = chapters;
        }
      });
      return result;
    } catch (error) {
      debugPrint('[NakanoWenku][positions] 读取失败：$error');
      return <String, Map<int, double>>{};
    }
  }

  /// 某本书的全部章节位置。
  Future<Map<int, double>> loadForBook(int bookNumber) async {
    final Map<String, Map<int, double>> all = await _loadRaw();
    return all['$bookNumber'] ?? <int, double>{};
  }

  /// 记录一章读到的位置（比例 0~1）。
  Future<void> save(int bookNumber, int chapter, double ratio) async {
    if (chapter < 0) {
      return;
    }
    final double safe = ratio.clamp(0.0, 1.0).toDouble();
    final Map<String, Map<int, double>> all = await _loadRaw();
    final Map<int, double> chapters = all['$bookNumber'] ?? <int, double>{};
    // 只有明显移动才写盘，减少滚动时的 IO。
    final double? previous = chapters[chapter];
    if (previous != null && (previous - safe).abs() < 0.01) {
      return;
    }
    chapters[chapter] = safe;
    all['$bookNumber'] = chapters;
    final Map<String, Map<String, double>> encoded =
        <String, Map<String, double>>{};
    all.forEach((String key, Map<int, double> value) {
      encoded[key] = value.map(
        (int k, double v) => MapEntry<String, double>('$k', v),
      );
    });
    try {
      await _storage.setString(
        StorageKeys.chapterPositions,
        jsonEncode(encoded),
      );
    } catch (error) {
      debugPrint('[NakanoWenku][positions] 写入失败：$error');
    }
  }

  /// 整本替换某本书的位置表（章节顺序调整后重排用）。
  Future<void> replaceForBook(
      int bookNumber, Map<int, double> positions) async {
    final Map<String, Map<int, double>> all = await _loadRaw();
    if (positions.isEmpty) {
      all.remove('$bookNumber');
    } else {
      all['$bookNumber'] = <int, double>{
        for (final MapEntry<int, double> entry in positions.entries)
          entry.key: entry.value.clamp(0.0, 1.0).toDouble(),
      };
    }
    final Map<String, Map<String, double>> encoded =
        <String, Map<String, double>>{};
    all.forEach((String key, Map<int, double> value) {
      encoded[key] = value.map(
        (int k, double v) => MapEntry<String, double>('$k', v),
      );
    });
    try {
      await _storage.setString(
        StorageKeys.chapterPositions,
        jsonEncode(encoded),
      );
    } catch (error) {
      debugPrint('[NakanoWenku][positions] 重排失败：$error');
    }
  }

  /// 读取某本书的精确续读锚点。
  Future<ReadingAnchor?> loadAnchor(int bookNumber) async {
    final String? raw = _storage.getString(StorageKeys.readingAnchor);
    if (raw == null || raw.isEmpty) {
      return null;
    }
    try {
      final dynamic decoded = jsonDecode(raw);
      if (decoded is! Map) {
        return null;
      }
      return ReadingAnchor.fromJson(decoded['$bookNumber']);
    } catch (error) {
      debugPrint('[NakanoWenku][anchor] 读取失败：$error');
      return null;
    }
  }

  /// 写入某本书的精确续读锚点。
  Future<void> saveAnchor(int bookNumber, ReadingAnchor anchor) async {
    Map<String, dynamic> all = <String, dynamic>{};
    final String? raw = _storage.getString(StorageKeys.readingAnchor);
    if (raw != null && raw.isNotEmpty) {
      try {
        final dynamic decoded = jsonDecode(raw);
        if (decoded is Map) {
          all = Map<String, dynamic>.from(decoded);
        }
      } catch (error) {
        debugPrint('[NakanoWenku][anchor] 旧数据损坏，已重置：$error');
      }
    }
    all['$bookNumber'] = anchor.toJson();
    try {
      await _storage.setString(
        StorageKeys.readingAnchor,
        jsonEncode(all),
      );
    } catch (error) {
      debugPrint('[NakanoWenku][anchor] 写入失败：$error');
    }
  }

  /// 删除某本书的锚点（删除书籍时调用）。
  Future<void> clearAnchor(int bookNumber) async {
    final String? raw = _storage.getString(StorageKeys.readingAnchor);
    if (raw == null || raw.isEmpty) {
      return;
    }
    try {
      final dynamic decoded = jsonDecode(raw);
      if (decoded is! Map) {
        return;
      }
      final Map<String, dynamic> all = Map<String, dynamic>.from(decoded);
      if (all.remove('$bookNumber') != null) {
        await _storage.setString(
          StorageKeys.readingAnchor,
          jsonEncode(all),
        );
      }
    } catch (error) {
      debugPrint('[NakanoWenku][anchor] 删除失败：$error');
    }
  }

  /// 导出全部阅读位置

  /// 导出全部阅读位置，供 `.wkarchive` 打包（键为字符串，便于 JSON 序列化）。
  Map<String, Map<String, double>> exportAll() {
    final String? raw = _storage.getString(StorageKeys.chapterPositions);
    if (raw == null || raw.isEmpty) {
      return const <String, Map<String, double>>{};
    }
    try {
      final dynamic decoded = jsonDecode(raw);
      if (decoded is! Map) {
        return const <String, Map<String, double>>{};
      }
      final Map<String, Map<String, double>> result =
          <String, Map<String, double>>{};
      decoded.forEach((dynamic key, dynamic value) {
        if (value is! Map) {
          return;
        }
        final Map<String, double> chapters = <String, double>{};
        value.forEach((dynamic ck, dynamic cv) {
          final double? ratio =
              cv is num ? cv.toDouble() : double.tryParse('$cv');
          if (ratio != null) {
            chapters['$ck'] = ratio.clamp(0.0, 1.0).toDouble();
          }
        });
        if (chapters.isNotEmpty) {
          result['$key'] = chapters;
        }
      });
      return result;
    } catch (error) {
      debugPrint('[NakanoWenku][positions] 导出失败：$error');
      return const <String, Map<String, double>>{};
    }
  }

  /// 用备份包里的位置覆盖本机位置。
  Future<void> importAll(Map<String, Map<String, double>> positions) async {
    if (positions.isEmpty) {
      return;
    }
    try {
      await _storage.setString(
        StorageKeys.chapterPositions,
        jsonEncode(positions),
      );
    } catch (error) {
      debugPrint('[NakanoWenku][positions] 导入失败：$error');
    }
  }

  Future<void> clear() async {
    await _storage.remove(StorageKeys.chapterPositions);
  }
}
