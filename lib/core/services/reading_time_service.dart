import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/book.dart';
import 'book_repository.dart';
import 'tag_weight_repository.dart';

/// 单本书阅读时长累计服务（第 2 轮新增）。
///
/// 阅读页进入时 [start]，退到后台 / 退出阅读页时 [flush]，
/// 阅读过程中每 30 秒用 [checkpoint] 落一次，时长累加到
/// [Book.totalReadMs] 并写盘；每次写盘后顺带重算雷达图权重。
/// 只在本地记录，不上传任何数据。
class ReadingTimeService extends ChangeNotifier {
  ReadingTimeService({
    required BookRepository books,
    required TagWeightRepository tagWeights,
  })  : _books = books,
        _tagWeights = tagWeights;

  final BookRepository _books;
  final TagWeightRepository _tagWeights;

  int? _activeBookNumber;
  DateTime? _startedAt;

  /// 当前正在计时的书（null 表示未计时）。
  int? get activeBookNumber => _activeBookNumber;

  /// 开始为某本书计时；切换到另一本书时会先把上一段时长落盘。
  Future<void> start(int bookNumber) async {
    if (_activeBookNumber == bookNumber && _startedAt != null) {
      return;
    }
    await flush();
    _activeBookNumber = bookNumber;
    _startedAt = DateTime.now();
  }

  /// 把当前这一段时长写进记录，但**保持计时不中断**。
  ///
  /// 阅读页每 30 秒调用一次：排行榜 / 雷达图不用等退出阅读页才刷新，
  /// 也不再依赖「退出流程是否跑完」才能攒到时长。
  Future<void> checkpoint() async {
    final int? bookNumber = _activeBookNumber;
    final DateTime? startedAt = _startedAt;
    if (bookNumber == null || startedAt == null) {
      return;
    }
    final DateTime now = DateTime.now();
    final int elapsedMs = now.difference(startedAt).inMilliseconds;
    // 先把起点推到现在，再写盘：写盘期间继续计时也不会丢时间。
    _startedAt = now;
    if (elapsedMs <= 0) {
      return;
    }
    await _addElapsed(bookNumber, elapsedMs);
  }

  /// 结束计时并把这一段时间写入书籍记录。
  Future<void> flush() async {
    final int? bookNumber = _activeBookNumber;
    final DateTime? startedAt = _startedAt;
    _activeBookNumber = null;
    _startedAt = null;

    if (bookNumber == null || startedAt == null) {
      return;
    }
    final int elapsedMs = DateTime.now().difference(startedAt).inMilliseconds;
    if (elapsedMs <= 0) {
      return;
    }
    await _addElapsed(bookNumber, elapsedMs);
  }

  /// 把 [elapsedMs] 累加到指定书籍，并刷新雷达图权重。
  ///
  /// 走 [BookRepository.update]：读取「此刻磁盘上的最新记录」再加时长，
  /// 因此不会把阅读页同时写入的进度覆盖掉，也不会被进度的写入覆盖掉。
  ///
  /// 顺序上先写时长、**立刻通知**，最后才重算雷达图权重：
  /// 重算要遍历全部书籍，慢的时候能把榜单的刷新拖到几百毫秒之后；
  /// 它万一抛异常，也不能连带把「榜单该刷新了」这个通知一起吞掉。
  Future<void> _addElapsed(int bookNumber, int elapsedMs) async {
    try {
      final Book? updated = await _books.update(
        bookNumber,
        (Book current) =>
            current.copyWith(totalReadMs: current.totalReadMs + elapsedMs),
      );
      if (updated == null) {
        return;
      }
    } catch (error) {
      debugPrint('[NakanoWenku][reading-time] flush failed: $error');
      return;
    }

    // 时长已经落盘：先让排行榜 / 详情页拿到新数据，再去做雷达图重算。
    notifyListeners();

    try {
      await _tagWeights.recompute(_books.loadAll());
    } catch (error) {
      debugPrint('[NakanoWenku][reading-time] tag weight failed: $error');
    }
  }
}
