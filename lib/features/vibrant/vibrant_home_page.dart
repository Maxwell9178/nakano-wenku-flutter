import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/models/book.dart';
import '../../core/routing/app_routes.dart';
import '../../core/services/book_repository.dart';
import '../../core/services/reading_stats_repository.dart';
import '../../core/services/reading_time_service.dart';
import '../../core/services/tag_weight_repository.dart';
import '../../core/services/user_profile_controller.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../../core/constants/app_constants.dart';
import '../profile/profile_controller.dart';
import 'widgets/vibrant_book_tile.dart';
import 'widgets/vibrant_stats_panel.dart';

/// 活力版首页：把「书架 / 搜索 / 我的」三块合成一页。
///
/// 版式（自上而下）：
/// 1. 顶部：装饰色的软件名，右上角设置小按钮 + 搜索入口；
/// 2. 「我的」区块：左侧三态图表，右侧今日时长与入驻天数，最右竖排昵称；
/// 3. 平面散落书架：一排 1/2/3 个、含 L 形组合，外框为装饰色；
/// 4. 底部：版本更新、设置、关于等次要入口。
class VibrantHomePage extends StatefulWidget {
  const VibrantHomePage({super.key});

  @override
  State<VibrantHomePage> createState() => _VibrantHomePageState();
}

class _VibrantHomePageState extends State<VibrantHomePage> {
  ProfileController? _controller;
  ReadingTimeService? _readingTime;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_controller != null) {
      return;
    }
    _controller = ProfileController(
      books: context.read<BookRepository>(),
      stats: context.read<ReadingStatsRepository>(),
      profile: context.read<UserProfileController>(),
      tagWeights: context.read<TagWeightRepository>(),
    )..load();
    _readingTime = context.read<ReadingTimeService>()
      ..addListener(_handleReadingChanged);
  }

  void _handleReadingChanged() {
    _controller?.load();
  }

  @override
  void dispose() {
    _readingTime?.removeListener(_handleReadingChanged);
    super.dispose();
  }

  Future<void> _openBook(Book book) async {
    await Navigator.of(context)
        .pushNamed(AppRoutes.bookDetail, arguments: book);
    _controller?.load();
  }

  Future<void> _openRoute(String route) async {
    await Navigator.of(context).pushNamed(route);
    _controller?.load();
  }

  @override
  Widget build(BuildContext context) {
    final ProfileController? controller = _controller;
    if (controller == null) {
      return const SizedBox.shrink();
    }

    return ListenableBuilder(
      listenable: controller,
      builder: (BuildContext context, Widget? child) {
        final Brightness brightness = Theme.of(context).brightness;
        final Color accent = AppColors.accent(brightness);
        final List<Book> books = controller.books;
        final Size screen = MediaQuery.sizeOf(context);

        return Scaffold(
          backgroundColor: AppColors.background(brightness),
          body: Stack(
            children: <Widget>[
              _buildAccentWash(accent),
              SafeArea(
                bottom: false,
                child: CustomScrollView(
                  physics: const BouncingScrollPhysics(
                    parent: AlwaysScrollableScrollPhysics(),
                  ),
                  slivers: <Widget>[
                    SliverToBoxAdapter(child: _buildHeader(accent, brightness)),
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
                        child: _buildProfileBlock(
                          controller: controller,
                          accent: accent,
                          brightness: brightness,
                          screen: screen,
                        ),
                      ),
                    ),
                    SliverToBoxAdapter(
                      child: _buildShelfTitle(books.length, accent, brightness),
                    ),
                    if (books.isEmpty)
                      SliverToBoxAdapter(
                        child: _buildEmptyShelf(accent, brightness),
                      )
                    else
                      SliverPadding(
                        padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
                        sliver: SliverList(
                          delegate: SliverChildListDelegate(
                            _buildShelfRows(books, accent),
                          ),
                        ),
                      ),
                    SliverToBoxAdapter(
                      child: _buildFooter(accent, brightness),
                    ),
                    const SliverToBoxAdapter(child: SizedBox(height: 36)),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  // ---------------- 背景 ----------------

  /// 顶部一层很淡的装饰色晕染，下面保持干净的底色，不放灰色格子。
  Widget _buildAccentWash(Color accent) {
    return Positioned.fill(
      child: IgnorePointer(
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: <Color>[
                AppColors.alpha(accent, 0.10),
                AppColors.alpha(accent, 0.02),
                Colors.transparent,
              ],
              stops: const <double>[0, 0.24, 0.5],
            ),
          ),
        ),
      ),
    );
  }

  // ---------------- 顶部 ----------------

  Widget _buildHeader(Color accent, Brightness brightness) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 10, 16, 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  AppConstants.appName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: AppFonts.serif,
                    fontFamilyFallback: AppFonts.serifFallback,
                    fontSize: 21,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 2.6,
                    color: AppColors.alpha(accent, 0.98),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  AppConstants.signature.toUpperCase(),
                  style: TextStyle(
                    fontSize: 8,
                    letterSpacing: 2.2,
                    color: AppColors.alpha(accent, 0.55),
                  ),
                ),
              ],
            ),
          ),
          _MiniRoundButton(
            icon: Icons.tune_rounded,
            accent: accent,
            tooltip: '设置',
            onTap: () => _openRoute(AppRoutes.settings),
          ),
          const SizedBox(width: 8),
          _SearchEntry(
            accent: accent,
            onTap: () => _openRoute(AppRoutes.search),
          ),
        ],
      ),
    );
  }

  // ---------------- 我的区块 ----------------

  Widget _buildProfileBlock({
    required ProfileController controller,
    required Color accent,
    required Brightness brightness,
    required Size screen,
  }) {
    final double height = (screen.height * 0.28).clamp(186.0, 264.0);
    final int todayMinutes = controller.stats.todaySeconds ~/ 60;

    // 整块可点：活力版把「我的」收成一块面板，但阅读数据、数据包导出、
    // 账号删除这些入口不能丢，点进去复用经典版那一整页。
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _openRoute(AppRoutes.profile),
      child: Stack(
        children: <Widget>[
          Container(
            height: height,
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: AppColors.alpha(accent, 0.30),
                width: 1,
              ),
              color: AppColors.alpha(
                Theme.of(context).brightness == Brightness.dark
                    ? AppColors.darkSurface
                    : AppColors.lightSurface,
                0.72,
              ),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Expanded(
                  flex: 58,
                  child: VibrantStatsPanel(
                    stats: controller.stats,
                    bookCount: controller.books.length,
                    accent: accent,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  flex: 42,
                  // 需求：今日已读 / 已入驻上下排，外面用一个小方块围起来。
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(vertical: 8, horizontal: 10),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(14),
                      color: AppColors.alpha(accent, 0.07),
                      border: Border.all(color: AppColors.alpha(accent, 0.22)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        Expanded(
                          child: _StatBox(
                            label: '今日已读',
                            value: '$todayMinutes',
                            unit: '分钟',
                            accent: accent,
                            brightness: brightness,
                          ),
                        ),
                        Container(
                          height: 1,
                          margin: const EdgeInsets.symmetric(vertical: 4),
                          color: AppColors.alpha(accent, 0.18),
                        ),
                        Expanded(
                          child: _StatBox(
                            label: '已入驻',
                            value: '${controller.joinedDays}',
                            unit: '天',
                            accent: accent,
                            brightness: brightness,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                SizedBox(
                  width: 22,
                  child: Center(
                    child: RotatedBox(
                      quarterTurns: 1,
                      child: Text(
                        controller.displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          letterSpacing: 2,
                          color: AppColors.alpha(accent, 0.85),
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          Positioned(
            top: 6,
            right: 6,
            child: Icon(
              Icons.chevron_right_rounded,
              size: 15,
              color: AppColors.alpha(accent, 0.55),
            ),
          ),
        ],
      ),
    );
  }

  // ---------------- 书架 ----------------

  Widget _buildShelfTitle(int count, Color accent, Brightness brightness) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 22, 20, 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: <Widget>[
          Text(
            '书架',
            style:
                AppTypography.chineseTitle(brightness, fontSize: 16).copyWith(
              color: AppColors.textPrimary(brightness),
              fontWeight: FontWeight.w600,
              letterSpacing: 1,
            ),
          ),
          const SizedBox(width: 8),
          Padding(
            padding: const EdgeInsets.only(bottom: 2),
            child: Text(
              '$count 本',
              style: TextStyle(
                fontSize: 9.5,
                letterSpacing: 1.2,
                color: AppColors.textTertiary(brightness),
              ),
            ),
          ),
          const Spacer(),
          GestureDetector(
            onTap: () => _openRoute(AppRoutes.importFiles),
            child: Row(
              children: <Widget>[
                Icon(
                  Icons.add_rounded,
                  size: 14,
                  color: AppColors.alpha(accent, 0.9),
                ),
                const SizedBox(width: 3),
                Text(
                  '导入',
                  style: TextStyle(
                    fontSize: 10.5,
                    letterSpacing: 1,
                    color: AppColors.alpha(accent, 0.9),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// 按「一排 1/2/3 个 + 偶发 L 形」的节奏切分书籍。
  ///
  /// 姿态只看书籍编号，保证同一本书每次进页面都落在同一格，
  /// 不会因为滚动重建而跳动。
  List<Widget> _buildShelfRows(List<Book> books, Color accent) {
    final List<Widget> rows = <Widget>[];
    const List<int> countPattern = <int>[3, 2, 1, 3, 2, 3, 2];
    int index = 0;
    int rowIndex = 0;

    while (index < books.length) {
      // 每四排来一次 L 形（左边一本高块 + 右边两本上下叠），
      // 比原来「第五排才出现」更容易被看到，也不至于太密。
      final bool lShape = rowIndex % 4 == 3 && books.length - index >= 3;
      if (lShape) {
        final Book tall = books[index];
        final Book top = books[index + 1];
        final Book bottom = books[index + 2];
        rows.add(
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Expanded(
                  child: _tile(tall, 176, accent, index),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    children: <Widget>[
                      Expanded(child: _tile(top, 82, accent, index + 1)),
                      const SizedBox(height: 12),
                      Expanded(child: _tile(bottom, 82, accent, index + 2)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
        index += 3;
      } else {
        final int count = math.min(
          countPattern[rowIndex % countPattern.length],
          books.length - index,
        );
        final double height = count >= 3 ? 132 : (count == 2 ? 152 : 164);
        if (count == 1) {
          // 单本一排：不要拉满整行，缩到六成宽并左右交错，
          // 这样「散落感」才成立，也不会出现一张空荡荡的大白卡。
          rows.add(
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Align(
                alignment: rowIndex.isEven
                    ? Alignment.centerLeft
                    : Alignment.centerRight,
                child: FractionallySizedBox(
                  widthFactor: 0.62,
                  child: SizedBox(
                    height: height,
                    child: _tile(books[index], height, accent, index),
                  ),
                ),
              ),
            ),
          );
          index += 1;
          rowIndex++;
          continue;
        }
        // 同一排里的书块高度也故意参差一点，配合角度差做出「散落」的层次；
        // 差值只有几像素，不会破坏阅读，但能明显抹平「九宫格」的感觉。
        const List<double> heightJitter = <double>[0, -9, 7];
        final List<Widget> children = <Widget>[];
        for (int i = 0; i < count; i++) {
          if (i > 0) {
            children.add(const SizedBox(width: 12));
          }
          final double tileHeight =
              height + heightJitter[(rowIndex + i) % heightJitter.length];
          children.add(Expanded(
            child: Center(
              child: SizedBox(
                height: tileHeight,
                child: _tile(books[index + i], tileHeight, accent, index + i),
              ),
            ),
          ));
        }
        rows.add(
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: SizedBox(
              height: height + 7,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: children,
              ),
            ),
          ),
        );
        index += count;
      }
      rowIndex++;
    }
    return rows;
  }

  Widget _tile(Book book, double height, Color accent, int seed) {
    const List<double> angles = <double>[-0.016, 0.012, -0.006, 0.018];
    return VibrantBookTile(
      book: book,
      height: height,
      accent: accent,
      shape: VibrantFrameShape
          .values[(book.number + seed) % VibrantFrameShape.values.length],
      angle: angles[seed % angles.length],
      onTap: () => _openBook(book),
    );
  }

  Widget _buildEmptyShelf(Color accent, Brightness brightness) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 8),
      child: GestureDetector(
        onTap: () => _openRoute(AppRoutes.importFiles),
        child: Container(
          height: 140,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: AppColors.alpha(accent, 0.34),
              width: 1,
            ),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              Icon(
                Icons.library_add_outlined,
                size: 22,
                color: AppColors.alpha(accent, 0.8),
              ),
              const SizedBox(height: 10),
              Text(
                '书架还是空的，点这里导入第一本书',
                style: TextStyle(
                  fontSize: 11.5,
                  letterSpacing: 0.4,
                  color: AppColors.textSecondary(brightness),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ---------------- 底部入口 ----------------

  Widget _buildFooter(Color accent, Brightness brightness) {
    final List<(String, String)> entries = <(String, String)>[
      ('版本更新', AppRoutes.version),
      ('设置', AppRoutes.settings),
      ('关于', AppRoutes.aboutAuthor),
      ('安全声明', AppRoutes.safetyNotice),
    ];

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Container(
            height: 1,
            color: AppColors.alpha(AppColors.divider(brightness), 0.7),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 18,
            runSpacing: 10,
            children: <Widget>[
              for (final (String label, String route) in entries)
                GestureDetector(
                  onTap: () => _openRoute(route),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Container(
                        width: 3,
                        height: 3,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: AppColors.alpha(accent, 0.65),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        label,
                        style: TextStyle(
                          fontSize: 10.5,
                          letterSpacing: 0.8,
                          color: AppColors.textTertiary(brightness),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 右上角的小圆形按钮（设置等）。
class _MiniRoundButton extends StatelessWidget {
  const _MiniRoundButton({
    required this.icon,
    required this.accent,
    required this.onTap,
    this.tooltip,
  });

  final IconData icon;
  final Color accent;
  final VoidCallback onTap;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final Widget button = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        width: 32,
        height: 32,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(
            color: AppColors.alpha(accent, 0.34),
            width: 1,
          ),
        ),
        child: Icon(icon, size: 15, color: AppColors.alpha(accent, 0.9)),
      ),
    );
    if (tooltip == null) {
      return button;
    }
    return Tooltip(message: tooltip!, child: button);
  }
}

/// 搜索入口：比设置按钮更宽的一小块，点击进入独立搜索页。
class _SearchEntry extends StatelessWidget {
  const _SearchEntry({required this.accent, required this.onTap});

  final Color accent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        height: 32,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: AppColors.alpha(accent, 0.34),
            width: 1,
          ),
          color: AppColors.alpha(accent, 0.06),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(
              Icons.search_rounded,
              size: 15,
              color: AppColors.alpha(accent, 0.9),
            ),
            const SizedBox(width: 5),
            Text(
              '搜索',
              style: TextStyle(
                fontSize: 10.5,
                letterSpacing: 1,
                color: AppColors.alpha(accent, 0.9),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 「我的」区块右侧的小数据框。
class _StatBox extends StatelessWidget {
  const _StatBox({
    required this.label,
    required this.value,
    required this.unit,
    required this.accent,
    required this.brightness,
  });

  final String label;
  final String value;
  final String unit;
  final Color accent;
  final Brightness brightness;

  @override
  Widget build(BuildContext context) {
    return Container(
      // 外框由父级统一包一层，这里只排内容，避免「框中框」。
      padding: const EdgeInsets.symmetric(vertical: 2, horizontal: 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: <Widget>[
          Text(
            label,
            style: TextStyle(
              fontSize: 8.5,
              letterSpacing: 1,
              color: AppColors.textTertiary(brightness),
            ),
          ),
          const SizedBox(height: 2),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: <Widget>[
              Flexible(
                child: Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 19,
                    height: 1,
                    fontWeight: FontWeight.w600,
                    color: AppColors.alpha(accent, 0.98),
                  ),
                ),
              ),
              const SizedBox(width: 2),
              Text(
                unit,
                style: TextStyle(
                  fontSize: 8.5,
                  color: AppColors.textSecondary(brightness),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
