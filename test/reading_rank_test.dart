import 'package:flutter_test/flutter_test.dart';
import 'package:nakanowenku/core/models/book.dart';
import 'package:nakanowenku/core/services/book_repository.dart';
import 'package:nakanowenku/core/services/local_storage_service.dart';
import 'package:nakanowenku/core/services/reading_time_service.dart';
import 'package:nakanowenku/core/services/tag_repository.dart';
import 'package:nakanowenku/core/services/tag_weight_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 阅读榜单数据链路测试。
///
/// 目的：确认「阅读页计时 → 累加 totalReadMs → 落盘 → 通知监听者」
/// 这条链真的会动。排行榜不更新时，先看这里挂不挂，再去查 UI。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('checkpoint 把时长累加到书籍并通知监听者', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final LocalStorageService storage = await LocalStorageService.create();
    final BookRepository books = BookRepository(storage);
    final TagWeightRepository weights =
        TagWeightRepository(storage, TagRepository(storage));
    final ReadingTimeService service = ReadingTimeService(
      books: books,
      tagWeights: weights,
    );

    await books.saveAll(<Book>[
      const Book(number: 1, title: '测试书', author: '作者'),
    ]);

    int notified = 0;
    service.addListener(() => notified++);

    await service.start(1);
    await Future<void>.delayed(const Duration(milliseconds: 1200));
    await service.checkpoint();

    // 计时暂停（checkpoint 不打断会话）。
    expect(service.activeBookNumber, 1);

    final int recorded = books.loadAll().first.totalReadMs;
    expect(recorded, greaterThanOrEqualTo(900));
    expect(notified, greaterThan(0));

    // 第二次 checkpoint 必须继续累加，而不是从 0 重算。
    await Future<void>.delayed(const Duration(milliseconds: 1100));
    await service.checkpoint();
    expect(books.loadAll().first.totalReadMs, greaterThan(recorded));

    await service.flush();
    expect(service.activeBookNumber, isNull);
  });

  test('阅读页高频进度写入不会覆盖已累计的时长', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final LocalStorageService storage = await LocalStorageService.create();
    final BookRepository books = BookRepository(storage);
    final TagWeightRepository weights =
        TagWeightRepository(storage, TagRepository(storage));
    final ReadingTimeService service = ReadingTimeService(
      books: books,
      tagWeights: weights,
    );

    await books.saveAll(<Book>[
      const Book(number: 1, title: '测试书', author: '作者'),
    ]);
    await service.start(1);
    await Future<void>.delayed(const Duration(milliseconds: 1100));
    await service.checkpoint();
    final int afterTime = books.loadAll().first.totalReadMs;
    expect(afterTime, greaterThan(0));

    // 模拟阅读页同时写进度。
    await books.update(
      1,
      (Book current) => current.copyWith(progress: 0.5),
    );
    expect(books.loadAll().first.totalReadMs, afterTime);
    expect(books.loadAll().first.progress, 0.5);
  });
}
