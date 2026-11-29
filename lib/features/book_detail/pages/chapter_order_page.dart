import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/models/book.dart';
import '../../../core/models/chapter.dart';
import '../../../core/services/book_repository.dart';
import '../../../core/services/chapter_repository.dart';
import '../../../core/services/reading_position_repository.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/utils/feedback.dart';
import '../../../core/widgets/ghost_button.dart';
import '../../../core/widgets/grid_background.dart';
import '../../../core/widgets/pressable_scale.dart';
import '../../../core/widgets/section_header.dart';
import '../../../core/widgets/thin_divider.dart';

/// 调整一本书的章节顺序。
///
/// 直接改写已入库的章节文件：拖动排序后点保存，章节内容按新顺序重写，
/// 同时把「按章记录的阅读位置」一起重排，避免下次续读跳错章。
class ChapterOrderPage extends StatefulWidget {
  const ChapterOrderPage({super.key, required this.book});

  final Book book;

  @override
  State<ChapterOrderPage> createState() => _ChapterOrderPageState();
}

class _ChapterOrderPageState extends State<ChapterOrderPage> {
  final List<Chapter> _chapters = <Chapter>[];
  final List<int> _order = <int>[];
  bool _loading = true;
  bool _saving = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_loading && _chapters.isEmpty) {
      _load();
    }
  }

  Future<void> _load() async {
    final ChapterRepository repository = context.read<ChapterRepository>();
    final List<Chapter> loaded = await repository.load(widget.book.number);
    if (!mounted) {
      return;
    }
    setState(() {
      _chapters
        ..clear()
        ..addAll(loaded);
      _order
        ..clear()
        ..addAll(List<int>.generate(loaded.length, (int index) => index));
      _loading = false;
    });
  }

  void _onReorder(int oldIndex, int newIndex) {
    setState(() {
      if (newIndex > oldIndex) {
        newIndex -= 1;
      }
      final int moved = _order.removeAt(oldIndex);
      _order.insert(newIndex, moved);
    });
  }

  Future<void> _save() async {
    if (_saving || _chapters.isEmpty) {
      return;
    }
    setState(() => _saving = true);
    final ChapterRepository chapters = context.read<ChapterRepository>();
    final BookRepository books = context.read<BookRepository>();
    final ReadingPositionRepository positions =
        context.read<ReadingPositionRepository>();

    final List<Chapter> reordered = <Chapter>[
      for (final int index in _order) _chapters[index],
    ];

    // 旧章号 → 新章号：阅读位置跟着章节本体走。
    final Map<int, int> newIndexByOld = <int, int>{
      for (int i = 0; i < _order.length; i++) _order[i]: i,
    };
    final Map<int, double> oldPositions =
        await positions.loadForBook(widget.book.number);
    final Map<int, double> newPositions = <int, double>{};
    oldPositions.forEach((int oldIndex, double ratio) {
      final int? mapped = newIndexByOld[oldIndex];
      if (mapped != null) {
        newPositions[mapped] = ratio;
      }
    });

    await chapters.save(widget.book.number, reordered);
    await positions.replaceForBook(widget.book.number, newPositions);

    final int wordCount = reordered.fold<int>(
      0,
      (int sum, Chapter chapter) => sum + chapter.wordCount,
    );
    final List<Book> all = books.loadAll();
    final List<Book> next = <Book>[
      for (final Book book in all)
        if (book.number == widget.book.number)
          book.copyWith(
            chapterCount: reordered.length,
            wordCount: wordCount,
            lastChapterTitle: reordered.isEmpty
                ? null
                : reordered[
                        (book.progress.clamp(0.0, 1.0) * (reordered.length - 1))
                            .round()]
                    .title,
          )
        else
          book,
    ];
    await books.saveAll(next);

    if (!mounted) {
      return;
    }
    setState(() => _saving = false);
    showSoftMessage(context, '章节顺序已保存');
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final Brightness brightness = Theme.of(context).brightness;
    final bool changed = !_isOriginalOrder();

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: GridBackground(
        child: SafeArea(
          bottom: false,
          child: Column(
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
                child: Row(
                  children: <Widget>[
                    PressableScale(
                      onTap: () => Navigator.of(context).maybePop(),
                      child: Padding(
                        padding: const EdgeInsets.all(6),
                        child: Icon(
                          Icons.arrow_back_rounded,
                          size: 19,
                          color: AppColors.textPrimary(brightness),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            '调整章节顺序',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                              color: AppColors.textPrimary(brightness),
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            'CHAPTER ORDER',
                            style: TextStyle(
                              fontSize: 7.6,
                              letterSpacing: 2.0,
                              color: AppColors.textTertiary(brightness),
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (changed)
                      GhostButton(
                        label: '保存',
                        english: 'SAVE',
                        expand: false,
                        onTap: _saving ? null : _save,
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: ThinDivider(thickness: 0.7),
              ),
              Expanded(
                child: _loading
                    ? const Center(
                        child: SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 1.6),
                        ),
                      )
                    : _chapters.isEmpty
                        ? _buildEmpty(brightness)
                        : _buildList(brightness),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildEmpty(Brightness brightness) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 40, 24, 40),
      child: Text(
        '这本书还没有章节，先导入正文再来调整顺序。',
        style: TextStyle(
          fontSize: 11.5,
          height: 1.7,
          color: AppColors.textTertiary(brightness),
        ),
      ),
    );
  }

  Widget _buildList(Brightness brightness) {
    final bool changed = !_isOriginalOrder();
    return Column(
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 6),
          child: Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  '按住右侧把手拖动排序，保存后正文按新顺序排列。',
                  style: TextStyle(
                    fontSize: 10,
                    height: 1.6,
                    color: AppColors.textTertiary(brightness),
                  ),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: ReorderableListView.builder(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
            buildDefaultDragHandles: false,
            itemCount: _order.length,
            onReorder: _onReorder,
            proxyDecorator: (Widget child, int index, Animation<double> a) {
              return Material(
                color: Colors.transparent,
                child: Opacity(opacity: 0.92, child: child),
              );
            },
            itemBuilder: (BuildContext context, int index) {
              final Chapter chapter = _chapters[_order[index]];
              return Container(
                key: ValueKey<int>(_order[index]),
                margin: const EdgeInsets.symmetric(vertical: 2),
                padding: const EdgeInsets.fromLTRB(14, 11, 8, 11),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  color: AppColors.alpha(
                    AppColors.textPrimary(brightness),
                    0.03,
                  ),
                  border: Border.all(
                    color: AppColors.divider(brightness),
                    width: 0.8,
                  ),
                ),
                child: Row(
                  children: <Widget>[
                    SizedBox(
                      width: 30,
                      child: Text(
                        '${index + 1}'.padLeft(2, '0'),
                        style: TextStyle(
                          fontSize: 10,
                          letterSpacing: 0.6,
                          color: AppColors.textTertiary(brightness),
                        ),
                      ),
                    ),
                    Expanded(
                      child: Text(
                        chapter.title,
                        maxLines: 2,
                        style: TextStyle(
                          fontSize: 12.5,
                          height: 1.35,
                          color: AppColors.textPrimary(brightness),
                        ),
                      ),
                    ),
                    ReorderableDragStartListener(
                      index: index,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(8, 4, 6, 4),
                        child: Icon(
                          Icons.drag_handle_rounded,
                          size: 18,
                          color: AppColors.textTertiary(brightness),
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
        if (changed)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 14),
            child: GhostButton(
              label: _saving ? '保存中…' : '保存章节顺序',
              english: 'SAVE ORDER',
              expand: true,
              onTap: _saving ? null : _save,
            ),
          ),
      ],
    );
  }

  bool _isOriginalOrder() {
    for (int i = 0; i < _order.length; i++) {
      if (_order[i] != i) {
        return false;
      }
    }
    return true;
  }
}
