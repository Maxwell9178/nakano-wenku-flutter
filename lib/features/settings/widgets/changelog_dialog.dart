import 'package:flutter/material.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/glass_dialog.dart';

/// 更新后第一次启动时弹出的「本次更新了什么」卡片。
///
/// 内容来自 `assets/data/changelog.txt` 的第一段（也就是当前版本的条目），
/// 只显示要点，不写长文；用户点一次「知道了」就记下版本号，之后不再打扰。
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
      content: SizedBox(
        width: double.infinity,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 260),
          child: items.isEmpty
              ? Text(
                  '这一版主要是细节优化。',
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.8,
                    color: AppColors.textSecondary(brightness),
                  ),
                )
              : ListView.separated(
                  padding: EdgeInsets.zero,
                  shrinkWrap: true,
                  itemCount: items.length,
                  separatorBuilder: (BuildContext context, int index) =>
                      const SizedBox(height: 10),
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
                              color: AppColors.alpha(
                                AppColors.textPrimary(brightness),
                                0.55,
                              ),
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
                            color: AppColors.textPrimary(brightness),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
        ),
      ),
      actions: <Widget>[
        GlassDialogButton(
          label: '知道了',
          primary: true,
          onTap: () => Navigator.of(context).pop(),
        ),
      ],
    ),
  );
}

/// 取 changelog.txt 里第一段（第一个 `## ` 标题下的条目）。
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
