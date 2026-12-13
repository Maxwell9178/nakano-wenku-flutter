import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/models/book.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_typography.dart';
import '../../bookshelf/widgets/book_cover_art.dart';

/// 活力版书块的「装饰色外框」形状。
///
/// 需求：模块外框统一使用装饰色，形状包含双线、波浪、圆形、矩形、云朵。
/// 这里只是「框」不同，内部排布保持一致（左封面右信息），
/// 这样一排 1/2/3 个、L 形组合时都不会错位。
enum VibrantFrameShape { rectangle, doubleLine, wave, capsule, cloud }

/// 活力版书架里的单个书块。
///
/// 与经典书架的 3D 书脊不同，这里是平面卡片：
/// 左侧封面约占一半宽度，右侧依次是书名、作者、总字数与章节数。
class VibrantBookTile extends StatelessWidget {
  const VibrantBookTile({
    super.key,
    required this.book,
    required this.shape,
    required this.accent,
    required this.angle,
    required this.height,
    required this.onTap,
  });

  final Book book;
  final VibrantFrameShape shape;
  final Color accent;
  final double angle;
  final double height;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final Brightness brightness = Theme.of(context).brightness;
    final Color textPrimary = AppColors.textPrimary(brightness);
    final Color textSecondary = AppColors.textSecondary(brightness);
    final Color textTertiary = AppColors.textTertiary(brightness);

    return SizedBox(
      height: height,
      child: Transform.rotate(
        angle: angle,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: CustomPaint(
            painter: _VibrantFramePainter(shape: shape, accent: accent),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 14, 14),
              child: LayoutBuilder(
                builder: (BuildContext context, BoxConstraints constraints) {
                  final double innerHeight = constraints.maxHeight - 6;
                  final double coverWidth = (constraints.maxWidth - 10) * 0.42;
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      Align(
                        alignment: Alignment.centerLeft,
                        child: BookCoverArt(
                          book: book,
                          width: coverWidth,
                          height: innerHeight,
                          dense: true,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: <Widget>[
                            Text(
                              book.title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: AppTypography.chineseTitle(
                                brightness,
                                fontSize: 14,
                              ).copyWith(
                                color: textPrimary,
                                height: 1.3,
                                letterSpacing: 0.2,
                              ),
                            ),
                            Text(
                              book.author,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 10.5,
                                color: textSecondary,
                                letterSpacing: 0.3,
                              ),
                            ),
                            Row(
                              children: <Widget>[
                                Container(
                                  width: 4,
                                  height: 4,
                                  decoration: BoxDecoration(
                                    color: accent,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                                const SizedBox(width: 5),
                                Expanded(
                                  child: Text(
                                    '${book.wordCountLabel} · '
                                    '${book.chapterCount}章',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 9.5,
                                      color: textTertiary,
                                      letterSpacing: 0.2,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 只描边不填充的外框：把页面底色透出来，保持「平面」的观感。
class _VibrantFramePainter extends CustomPainter {
  const _VibrantFramePainter({required this.shape, required this.accent});

  final VibrantFrameShape shape;
  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    final Rect rect = Rect.fromLTWH(
      5,
      5,
      size.width - 10,
      size.height - 10,
    );

    final Paint stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..color = AppColors.alpha(accent, 0.92);

    final Paint soft = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = AppColors.alpha(accent, 0.34);

    switch (shape) {
      case VibrantFrameShape.rectangle:
        canvas.drawRRect(
          RRect.fromRectAndRadius(rect, const Radius.circular(14)),
          stroke,
        );
      case VibrantFrameShape.doubleLine:
        canvas.drawRRect(
          RRect.fromRectAndRadius(rect, const Radius.circular(14)),
          stroke,
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(rect.deflate(4.5), const Radius.circular(10)),
          soft,
        );
      case VibrantFrameShape.wave:
        _paintWave(canvas, rect, stroke);
      case VibrantFrameShape.capsule:
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            rect,
            Radius.circular(size.height / 2),
          ),
          stroke,
        );
      case VibrantFrameShape.cloud:
        _paintCloud(canvas, rect, stroke);
    }
  }

  /// 上下两条正弦波，左右两端用短竖线收口。
  void _paintWave(Canvas canvas, Rect rect, Paint paint) {
    const int steps = 26;
    final Path path = Path();
    final double wave = 4.2;

    for (int i = 0; i <= steps; i++) {
      final double t = i / steps;
      final double x = rect.left + rect.width * t;
      final double y = rect.top + math.sin(t * math.pi * 3.2) * wave;
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    canvas.drawPath(path, paint);

    final Path bottom = Path();
    for (int i = 0; i <= steps; i++) {
      final double t = i / steps;
      final double x = rect.left + rect.width * t;
      final double y = rect.bottom - math.sin(t * math.pi * 3.2 + 1.1) * wave;
      if (i == 0) {
        bottom.moveTo(x, y);
      } else {
        bottom.lineTo(x, y);
      }
    }
    canvas.drawPath(bottom, paint);
    canvas.drawLine(
      Offset(rect.left + 2, rect.top + wave),
      Offset(rect.left + 2, rect.bottom - wave),
      paint,
    );
    canvas.drawLine(
      Offset(rect.right - 2, rect.top + wave),
      Offset(rect.right - 2, rect.bottom - wave),
      paint,
    );
  }

  /// 三个圆与一个圆角底座做并集，得到云朵轮廓。
  void _paintCloud(Canvas canvas, Rect rect, Paint paint) {
    Path cloud = Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTRB(
            rect.left,
            rect.top + rect.height * 0.32,
            rect.right,
            rect.bottom,
          ),
          const Radius.circular(16),
        ),
      );
    final double radius = math.min(rect.width, rect.height) * 0.19;
    for (int i = 0; i < 3; i++) {
      final double cx = rect.left + rect.width * (0.22 + 0.28 * i);
      cloud = Path.combine(
        PathOperation.union,
        cloud,
        Path()
          ..addOval(
            Rect.fromCircle(
              center: Offset(cx, rect.top + radius * 0.82),
              radius: radius,
            ),
          ),
      );
    }
    canvas.drawPath(cloud, paint);
  }

  @override
  bool shouldRepaint(covariant _VibrantFramePainter oldDelegate) =>
      oldDelegate.shape != shape || oldDelegate.accent != accent;
}
