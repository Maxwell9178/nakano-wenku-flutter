import 'package:flutter/material.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/glass_dialog.dart';
import '../../../core/widgets/liquid_glass.dart';
import '../../../core/widgets/pressable_scale.dart';

/// 更新后第一次启动时弹出的「本次更新了什么」卡片。
///
/// 内容来自 `assets/data/changelog.txt` 里当前版本的条目，按每页 4 条
/// 分页展示：一页一页翻到最后，最后一页出现「知道啦！」；点完才记录
/// 版本号，之后不再出现。没有任何自动消失逻辑。
Future<void> showChangelogDialog(BuildContext context) async {
  final Brightness brightness = Theme.of(context).brightness;
  String raw = '';
  try {
    raw = await DefaultAssetBundle.of(context)
        .loadString('assets/data/changelog.txt');
  } catch (_) {
    raw = '';
  }
  final List<String> items = _firstSection(raw);
  if (!context.mounted) {
    return;
  }
  await showGlassDialog<void>(
    context: context,
    builder: (BuildContext context) => GlassDialogCard(
      title: '本次更新',
      english: "WHAT'S NEW",
      message: '${AppConstants.versionLabel} 已经装好了，下面是这一版的新内容。',
      content: _ChangelogPager(items: items, brightness: brightness),
    ),
  );
}

/// 取 changelog.txt 里当前版本的条目（第一个匹配 `## <version>` 的段落）。
List<String> _firstSection(String raw) {
  const String version = AppConstants.versionName;
  final List<String> lines = raw.split(RegExp(r'\r?\n'));
  final List<String> items = <String>[];
  bool inside = false;
  bool matched = false;
  for (final String line in lines) {
    final String text = line.trim();
    if (text.startsWith('## ')) {
      final String title = text.substring(3).trim();
      if (matched) {
        break;
      }
      inside = title == version;
      matched = inside;
      continue;
    }
    if (!inside) {
      continue;
    }
    if (text.isEmpty) {
      continue;
    }
    items.add(text.startsWith('- ') ? text.substring(2).trim() : text);
  }
  return items;
}

/// 分页卡片本体：条目按每页 [kPerPage] 条排页，翻到最后一页才给「知道啦！」。
class _ChangelogPager extends StatefulWidget {
  const _ChangelogPager({required this.items, required this.brightness});

  final List<String> items;
  final Brightness brightness;

  @override
  State<_ChangelogPager> createState() => _ChangelogPagerState();
}

class _ChangelogPagerState extends State<_ChangelogPager> {
  static const int kPerPage = 4;

  late final PageController _controller;
  int _page = 0;

  int get _pageCount {
    if (widget.items.isEmpty) {
      return 1;
    }
    return (widget.items.length + kPerPage - 1) ~/ kPerPage;
  }

  bool get _isLastPage => _page >= _pageCount - 1;

  @override
  void initState() {
    super.initState();
    _controller = PageController();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  List<String> _itemsOf(int page) {
    final int start = page * kPerPage;
    if (start >= widget.items.length) {
      return <String>[];
    }
    return widget.items.sublist(
      start,
      (start + kPerPage).clamp(0, widget.items.length),
    );
  }

  @override
  Widget build(BuildContext context) {
    final Color primary = AppColors.textPrimary(widget.brightness);
    final Color secondary = AppColors.textSecondary(widget.brightness);

    return SizedBox(
      width: double.infinity,
      height: 296,
      child: Column(
        children: <Widget>[
          Expanded(
            child: PageView.builder(
              controller: _controller,
              itemCount: _pageCount,
              onPageChanged: (int page) => setState(() => _page = page),
              itemBuilder: (BuildContext context, int page) {
                final List<String> items = _itemsOf(page);
                if (items.isEmpty) {
                  return Center(
                    child: Text(
                      '这一版主要是细节优化。',
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1.8,
                        color: secondary,
                      ),
                    ),
                  );
                }
                return ListView.separated(
                  padding: EdgeInsets.zero,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: items.length,
                  separatorBuilder: (BuildContext context, int index) =>
                      const SizedBox(height: 12),
                  itemBuilder: (BuildContext context, int index) => Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Padding(
                        padding: const EdgeInsets.only(top: 7, right: 8),
                        child: SizedBox(
                          width: 4,
                          height: 4,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: AppColors.alpha(primary, 0.55),
                            ),
                          ),
                        ),
                      ),
                      Expanded(
                        child: Text(
                          items[index],
                          style: TextStyle(
                            fontSize: 12.8,
                            height: 1.72,
                            color: primary,
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: <Widget>[
              // 页码指示点：当前页高亮。
              Row(
                children: <Widget>[
                  for (int i = 0; i < _pageCount; i++)
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 220),
                      curve: Curves.easeOut,
                      margin: const EdgeInsets.only(right: 6),
                      width: i == _page ? 16 : 5,
                      height: 5,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(3),
                        color: i == _page
                            ? AppColors.accent(widget.brightness)
                            : AppColors.alpha(primary, 0.18),
                      ),
                    ),
                ],
              ),
              const Spacer(),
              if (_isLastPage)
                PressableScale(
                  onTap: () => Navigator.of(context).pop(),
                  child: LiquidGlass(
                    borderRadius: 14,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 22,
                      vertical: 10,
                    ),
                    child: Text(
                      '知道啦！',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 1.2,
                        color: AppColors.accent(widget.brightness),
                      ),
                    ),
                  ),
                )
              else
                PressableScale(
                  onTap: () {
                    if (_controller.hasClients) {
                      _controller.nextPage(
                        duration: const Duration(milliseconds: 300),
                        curve: Curves.easeOutCubic,
                      );
                    }
                  },
                  child: LiquidGlass(
                    borderRadius: 14,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 22,
                      vertical: 10,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Text(
                          '下一页',
                          style: TextStyle(
                            fontSize: 13,
                            letterSpacing: 1,
                            color: primary,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Icon(
                          Icons.arrow_forward_rounded,
                          size: 15,
                          color: AppColors.textSecondary(widget.brightness),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
