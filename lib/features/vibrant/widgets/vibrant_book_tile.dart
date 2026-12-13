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
          // ClipRect 兜底：任何装饰边框都不许画到隔壁书块身上去
          // （三本一排时两块之间只有 12px，溢出一点点就会串味）。
          child: ClipRect(
            child: LayoutBuilder(
              builder: (BuildContext context, BoxConstraints constraints) {
                final double cardWidth = constraints.maxWidth;
                final double cardHeight = constraints.maxHeight;
                final bool tight = cardWidth < 150 || cardHeight < 112;
                // 云瓣画在卡片上边缘之外（见 _paintCloud），
                // 内容不需要为它让位，保持统一内边距即可。
                const double topPadding = 10;
                final double innerHeight = cardHeight - 20;
                final double coverWidth = math.max(28, (cardWidth - 18) * 0.44);
                return CustomPaint(
                  painter: _VibrantFramePainter(shape: shape, accent: accent),
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(10, topPadding, 10, 10),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        Align(
                          alignment: Alignment.centerLeft,
                          child: _VibrantCover(
                            book: book,
                            width: coverWidth,
                            height: innerHeight,
                            accent: accent,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Center(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                Text(
                                  book.title,
                                  maxLines: tight ? 2 : 3,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppTypography.chineseTitle(
                                    brightness,
                                    fontSize: tight ? 12 : 14.5,
                                  ).copyWith(
                                    color: textPrimary,
                                    height: 1.22,
                                    letterSpacing: 0.2,
                                  ),
                                ),
                                const SizedBox(height: 5),
                                Text(
                                  book.author,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: tight ? 9 : 10.5,
                                    color: textSecondary,
                                    letterSpacing: 0.3,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Row(
                                  children: <Widget>[
                                    Container(
                                      width: 3.5,
                                      height: 3.5,
                                      decoration: BoxDecoration(
                                        color: accent,
                                        shape: BoxShape.circle,
                                      ),
                                    ),
                                    const SizedBox(width: 4),
                                    Expanded(
                                      child: Text(
                                        '${book.wordCountLabel} · '
                                        '${book.chapterCount}章',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 8.6,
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
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

/// 只描边不填充的外框：把页面底色透出来，保持「平面」的观感。
/// 封面：有图片就直接用，没有图片时用装饰色染一层渐变，
/// 免得活力版整面书架都是同一块死灰。
class _VibrantCover extends StatelessWidget {
  const _VibrantCover({
    required this.book,
    required this.width,
    required this.height,
    required this.accent,
  });

  final Book book;
  final double width;
  final double height;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final bool hasCover =
        book.coverPath != null && book.coverPath!.trim().isNotEmpty;
    if (hasCover) {
      return BookCoverArt(
        book: book,
        width: width,
        height: height,
        dense: true,
      );
    }
    final Brightness brightness = Theme.of(context).brightness;
    final String title = book.title.trim();
    final String glyph =
        title.isEmpty ? '書' : title.substring(0, 1).toUpperCase();
    return Container(
      width: width,
      height: height,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[
            AppColors.alpha(accent, 0.30),
            AppColors.alpha(accent, 0.10),
          ],
        ),
        border: Border.all(color: AppColors.alpha(accent, 0.45), width: 1),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Text(
            glyph,
            style: TextStyle(
              fontFamily: AppFonts.serif,
              fontFamilyFallback: AppFonts.serifFallback,
              fontSize: math.min(width, height) * 0.4,
              height: 1,
              color: AppColors.alpha(
                AppColors.textPrimary(brightness),
                0.86,
              ),
            ),
          ),
          const SizedBox(height: 6),
          Container(
            width: math.min(width, height) * 0.28,
            height: 1,
            color: AppColors.alpha(accent, 0.7),
          ),
        ],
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

    // 圆形与云朵需要足够宽才成立：三本一排的窄块（约 110px）套上去，
    // 三个云朵会糊成一整个圆，反而像画错了。窄块统一退回双线框。
    final VibrantFrameShape effectiveShape =
        (shape == VibrantFrameShape.capsule ||
                    shape == VibrantFrameShape.cloud) &&
                size.width < 152
            ? VibrantFrameShape.doubleLine
            : shape;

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

    switch (effectiveShape) {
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
        // 用「大圆角」而不是整圆：整圆在接近方形的卡片上会糊成一个球，
        // 还容易压到隔壁书块。这里取短边的三成，像一枚软胶囊。
        final double capsuleRadius = math.min(rect.height, rect.width) * 0.30;
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            rect,
            Radius.circular(capsuleRadius),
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

  /// 云朵轮廓：完整圆角矩形 + 三个「冒」在卡片上边缘的小半圆。
  ///
  /// 早先把云瓣画进卡片内部，云瓣会和封面、书名抢地方，
  /// 小卡片上三瓣还会糊成一个圆。改成向外鼓出几个小包之后，
  /// 卡片内部空间与其它形状完全一致，只是外轮廓多了云朵的辨识度。
  void _paintCloud(Canvas canvas, Rect rect, Paint paint) {
    Path cloud = Path()
      ..addRRect(
        RRect.fromRectAndRadius(rect, const Radius.circular(16)),
      );
    // 云瓣做成横椭圆：窄而高的圆点在三本一排上看不出形状，
    // 宽扁的鼓包才像云；高度卡在 9px 以内，不会被 ClipRect 削平。
    final double bumpHeight = math.min(9.0, rect.height * 0.08);
    final double bumpWidth = math.min(30.0, rect.width * 0.26);
    for (int i = 0; i < 3; i++) {
      final double cx = rect.left + rect.width * (0.24 + 0.26 * i);
      cloud = Path.combine(
        PathOperation.union,
        cloud,
        Path()
          ..addOval(
            Rect.fromCenter(
              center: Offset(cx, rect.top + 1),
              width: bumpWidth,
              height: bumpHeight,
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
