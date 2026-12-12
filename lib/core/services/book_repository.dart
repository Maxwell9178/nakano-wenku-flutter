import 'dart:convert';

import '../constants/app_constants.dart';
import '../constants/storage_keys.dart';
import '../models/book.dart';
import 'local_storage_service.dart';

/// 书籍数据的本地读写。
///
/// 纯本地优先：全部书籍记录以 JSON 数组字符串的形式存在
/// SharedPreferences 里，导入轮次再补上章节正文的落盘方式。
/// 读写都做异常兜底，任何一条脏数据都不允许让书架白屏。
class BookRepository {
  const BookRepository(this._storage);

  final LocalStorageService _storage;

  /// 读取全部书籍，按 NW 编号升序返回。
  List<Book> loadAll() {
    final String? raw = _storage.getString(StorageKeys.books);
    if (raw == null || raw.isEmpty) {
      return <Book>[];
    }

    try {
      final dynamic decoded = jsonDecode(raw);
      if (decoded is! List) {
        return <Book>[];
      }

      final List<Book> books = <Book>[];
      for (final dynamic item in decoded) {
        if (item is Map<String, dynamic>) {
          books.add(Book.fromJson(item));
        } else if (item is Map) {
          books.add(Book.fromJson(Map<String, dynamic>.from(item)));
        }
      }
      books.sort((Book a, Book b) => a.number.compareTo(b.number));
      return books;
    } catch (_) {
      // 数据损坏时返回空书架，而不是让应用启动失败。
      return <Book>[];
    }
  }

  /// 覆盖写入全部书籍。
  Future<void> saveAll(List<Book> books) async {
    final List<Map<String, dynamic>> payload =
        books.map((Book book) => book.toJson()).toList();
    await _storage.setString(StorageKeys.books, jsonEncode(payload));
  }

  /// 串行化所有「读 → 改 → 写」操作。
  ///
  /// 阅读时长、阅读进度、详情页编辑之前各自把整张书表读出来再写回去，
  /// 两个协程交错执行时会互相覆盖（表现为「读了 2 分钟只记 12 秒」
  /// 「进度被写回旧值」）。这里用一条 Future 链把写操作排队。
  static Future<void> _queue = Future<void>.value();

  Future<T> _serialized<T>(Future<T> Function() action) {
    final Future<T> result = _queue.then((_) => action());
    _queue = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  /// 只改指定书，其它书原样保留；书不存在时返回 null。
  ///
  /// [mutate] 拿到的是**刚刚从存储读出**的最新记录，因此不会覆盖
  /// 其它页面同时写入的字段。
  Future<Book?> update(
    int number,
    Book Function(Book current) mutate, {
    bool notifyTagWeights = false,
  }) {
    return _serialized<Book?>(() async {
      final List<Book> books = loadAll();
      final int index = books.indexWhere((Book b) => b.number == number);
      if (index < 0) {
        return null;
      }
      final Book updated = mutate(books[index]);
      books[index] = updated;
      await saveAll(books);
      return updated;
    });
  }

  /// 分配下一个可用编号（0001 → 9999）。
  ///
  /// 规则：从 0001 开始找**最小的空号**。
  /// 之前用「最大号 + 1」，删掉中间的书以后新书会越爬越高（几十本书也会
  /// 跳到 0800+），这里改成补空位，序号始终紧凑、连续。
  int nextNumber(List<Book> books) {
    final Set<int> used = <int>{
      for (final Book book in books) book.number,
    };
    for (int candidate = AppConstants.bookIdMin;
        candidate <= AppConstants.bookIdMax;
        candidate++) {
      if (!used.contains(candidate)) {
        return candidate;
      }
    }
    // 0001–9999 全部被占用：返回最大编号，由调用方决定如何提示。
    return AppConstants.bookIdMax;
  }
}
