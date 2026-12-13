import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nakanowenku/core/models/book.dart';
import 'package:nakanowenku/core/services/book_repository.dart';
import 'package:nakanowenku/core/services/local_storage_service.dart';
import 'package:nakanowenku/core/services/reading_time_service.dart';
import 'package:nakanowenku/core/services/tag_repository.dart';
import 'package:nakanowenku/core/services/tag_weight_repository.dart';
import 'package:nakanowenku/core/settings/app_settings.dart';
import 'package:nakanowenku/features/search/search_page.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 榜单刷新测试。
///
/// 排行榜不动的两个可能断点：计时不落盘（由 reading_rank_test 覆盖）、
/// 或者落盘后界面收不到通知。这里盯第二个：服务一通知，榜面上的数字
/// 必须立刻变，而不是等用户切页或重启应用。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('阅读时长一变，榜单数字立刻刷新', (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final LocalStorageService storage = await LocalStorageService.create();
    final BookRepository books = BookRepository(storage);
    final TagWeightRepository weights =
        TagWeightRepository(storage, TagRepository(storage));
    final ReadingTimeService service = ReadingTimeService(
      books: books,
      tagWeights: weights,
    );
    final AppSettingsController settings = AppSettingsController(storage)
      ..load();

    await books.saveAll(<Book>[
      const Book(
        number: 1,
        title: '测试书',
        author: '作者',
        totalReadMs: 120000,
      ),
    ]);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<BookRepository>.value(value: books),
          ChangeNotifierProvider<ReadingTimeService>.value(value: service),
          ChangeNotifierProvider<AppSettingsController>.value(value: settings),
        ],
        child: const MaterialApp(home: Scaffold(body: SearchPage())),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('2 分钟'), findsOneWidget);

    await books.update(
      1,
      (Book current) => current.copyWith(totalReadMs: 300000),
    );
    // 模拟一次计时落盘后的通知。
    service.notifyListeners();
    await tester.pumpAndSettle();

    expect(find.text('5 分钟'), findsOneWidget);
    expect(find.text('2 分钟'), findsNothing);
  });
}
