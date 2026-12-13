import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/services/reading_stats_repository.dart';
import '../../../core/theme/app_colors.dart';

/// 活力版「我的」区块左侧的三态图表。
///
/// 点一下切换：阅读日柱状图 → 本月打卡方格 → 阅读能力雷达；
/// 只用 [ReadingStatsRepository] 里已有的本地数据，不额外落盘。
class VibrantStatsPanel extends StatefulWidget {
  const VibrantStatsPanel({
    super.key,
    required this.stats,
    required this.bookCount,
    required this.accent,
  });

  final ReadingStatsRepository stats;
  final int bookCount;
  final Color accent;

  @override
  State<VibrantStatsPanel> createState() => _VibrantStatsPanelState();
}

class _VibrantStatsPanelState extends State<VibrantStatsPanel> {
  int _mode = 0;

  static const List<String> _titles = <String>[
    '阅读日',
    '本月打卡',
    '阅读能力',
  ];

  void _cycle() {
    setState(() => _mode = (_mode + 1) % 3);
  }

  /// 柱状图只画「真的有阅读记录」的日子。
  ///
  /// 需求原话是「只显示你阅读的天数，没有登录阅读的天数不显示出来」，
  /// 所以这里从最近 28 天里挑出有记录的日期（最多 14 根柱），
  /// 没读的日子整根跳过，而不是留一根 0 高度的空柱。
  List<int> _readingDays() {
    final Map<String, int> daily = widget.stats.dailySeconds;
    final DateTime now = DateTime.now();
    final List<int> values = <int>[];
    for (int i = 27; i >= 0; i--) {
      final DateTime day = now.subtract(Duration(days: i));
      final String key = _dateKey(day);
      final int seconds = daily[key] ?? 0;
      if (seconds > 0) {
        values.add(seconds);
      }
    }
    if (values.length > 14) {
      values.removeRange(0, values.length - 14);
    }
    return values;
  }

  List<int> _monthDays() {
    final Map<String, int> daily = widget.stats.dailySeconds;
    final DateTime now = DateTime.now();
    final int days = DateTime(now.year, now.month + 1, 0).day;
    final List<int> values = <int>[];
    for (int d = 1; d <= days; d++) {
      final String key = '${now.year.toString().padLeft(4, '0')}-'
          '${now.month.toString().padLeft(2, '0')}-'
          '${d.toString().padLeft(2, '0')}';
      values.add(daily[key] ?? 0);
    }
    return values;
  }

  /// 五个维度都归一化到 0~1：
  /// 今日时长 / 本月打卡 / 连续天数 / 入驻时长 / 藏书量。
  List<double> _radarValues() {
    final ReadingStatsRepository stats = widget.stats;
    final double todayMinutes = stats.todaySeconds / 60;
    return <double>[
      (todayMinutes / 90).clamp(0, 1).toDouble(),
      (stats.totalCheckInDays / 30).clamp(0, 1).toDouble(),
      (stats.currentStreakDays / 21).clamp(0, 1).toDouble(),
      (stats.dailySeconds.length / 90).clamp(0, 1).toDouble(),
      (widget.bookCount / 40).clamp(0, 1).toDouble(),
    ];
  }

  static String _dateKey(DateTime day) =>
      '${day.year.toString().padLeft(4, '0')}-'
      '${day.month.toString().padLeft(2, '0')}-'
      '${day.day.toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final Brightness brightness = Theme.of(context).brightness;
    final Color accent = widget.accent;
    final List<int> readingDays = _readingDays();

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _cycle,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Text(
                _titles[_mode],
                style: TextStyle(
                  fontSize: 10,
                  letterSpacing: 1.4,
                  color: AppColors.alpha(accent, 0.95),
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(width: 6),
              Text(
                '点击切换',
                style: TextStyle(
                  fontSize: 8.5,
                  letterSpacing: 0.6,
                  color: AppColors.textTertiary(brightness),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Expanded(
            child: _mode == 0 && readingDays.isEmpty
                ? Center(
                    child: Text(
                      '还没有阅读记录',
                      style: TextStyle(
                        fontSize: 9.5,
                        letterSpacing: 0.6,
                        color: AppColors.textTertiary(brightness),
                      ),
                    ),
                  )
                : AnimatedSwitcher(
                    duration: const Duration(milliseconds: 260),
                    child: CustomPaint(
                      key: ValueKey<int>(_mode),
                      painter: _StatsPainter(
                        mode: _mode,
                        accent: accent,
                        brightness: brightness,
                        readingDays: readingDays,
                        monthDays: _monthDays(),
                        radar: _radarValues(),
                      ),
                      size: Size.infinite,
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

class _StatsPainter extends CustomPainter {
  _StatsPainter({
    required this.mode,
    required this.accent,
    required this.brightness,
    required this.readingDays,
    required this.monthDays,
    required this.radar,
  });

  final int mode;
  final Color accent;
  final Brightness brightness;
  final List<int> readingDays;
  final List<int> monthDays;
  final List<double> radar;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width < 12 || size.height < 12) {
      return;
    }
    switch (mode) {
      case 1:
        _paintGrid(canvas, size);
      case 2:
        _paintRadar(canvas, size);
      default:
        _paintBars(canvas, size);
    }
  }

  /// 阅读日柱状图：只画有记录的日子，以本组最高值为基准，柱高下限 2px。
  void _paintBars(Canvas canvas, Size size) {
    final int count = readingDays.length;
    if (count == 0) {
      return;
    }
    final double maxSeconds =
        readingDays.fold<int>(1, (int a, int b) => math.max(a, b)).toDouble();
    final double slot = size.width / count;
    final double barWidth = (slot * 0.52).clamp(3.0, 14.0);
    final Paint paint = Paint()..style = PaintingStyle.fill;

    for (int i = 0; i < count; i++) {
      final double ratio = (readingDays[i] / maxSeconds).clamp(0, 1);
      final double h = math.max(2, size.height * 0.86 * ratio);
      final double left = i * slot + (slot - barWidth) / 2;
      final Rect rect = Rect.fromLTWH(
        left,
        size.height - h,
        barWidth,
        h,
      );
      final bool today = i == count - 1;
      paint.color =
          today ? AppColors.alpha(accent, 0.95) : AppColors.alpha(accent, 0.30);
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, Radius.circular(barWidth / 2)),
        paint,
      );
    }

    final Paint baseline = Paint()
      ..color = AppColors.alpha(AppColors.divider(brightness), 0.8)
      ..strokeWidth = 1;
    canvas.drawLine(
      Offset(0, size.height - 0.5),
      Offset(size.width, size.height - 0.5),
      baseline,
    );
  }

  /// 本月打卡方格：7 列网格，阅读满阈值（60 秒）的日期填装饰色。
  void _paintGrid(Canvas canvas, Size size) {
    const int columns = 7;
    final int rows = (monthDays.length / columns).ceil();
    final double cellW = size.width / columns;
    final double cellH = size.height / rows;
    final double side = math.min(cellW, cellH) * 0.66;
    final Paint paint = Paint()..style = PaintingStyle.fill;

    for (int i = 0; i < monthDays.length; i++) {
      final int col = i % columns;
      final int row = i ~/ columns;
      final Rect rect = Rect.fromCenter(
        center: Offset(
          col * cellW + cellW / 2,
          row * cellH + cellH / 2,
        ),
        width: side,
        height: side,
      );
      final bool checked =
          monthDays[i] >= ReadingStatsRepository.checkInThresholdSeconds;
      paint.color = checked
          ? AppColors.alpha(accent, 0.85)
          : AppColors.alpha(AppColors.textTertiary(brightness), 0.18);
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, Radius.circular(side * 0.28)),
        paint,
      );
    }
  }

  /// 五维雷达：阅读时长 / 打卡 / 连续 / 活跃天数 / 藏书。
  void _paintRadar(Canvas canvas, Size size) {
    final Offset center = Offset(size.width / 2, size.height / 2);
    final double radius = math.min(size.width, size.height) * 0.46;
    const int axes = 5;
    const double start = -math.pi / 2;

    final Paint ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8
      ..color = AppColors.alpha(AppColors.textTertiary(brightness), 0.24);

    for (int ringIndex = 1; ringIndex <= 3; ringIndex++) {
      final double r = radius * ringIndex / 3;
      final Path path = Path();
      for (int i = 0; i < axes; i++) {
        final double angle = start + i * 2 * math.pi / axes;
        final Offset point =
            center + Offset(math.cos(angle) * r, math.sin(angle) * r);
        if (i == 0) {
          path.moveTo(point.dx, point.dy);
        } else {
          path.lineTo(point.dx, point.dy);
        }
      }
      path.close();
      canvas.drawPath(path, ring);
    }

    final Path shape = Path();
    for (int i = 0; i < axes; i++) {
      final double angle = start + i * 2 * math.pi / axes;
      final double value = i < radar.length ? radar[i] : 0;
      final Offset point = center +
          Offset(
            math.cos(angle) * radius * value,
            math.sin(angle) * radius * value,
          );
      if (i == 0) {
        shape.moveTo(point.dx, point.dy);
      } else {
        shape.lineTo(point.dx, point.dy);
      }
    }
    shape.close();

    canvas.drawPath(
      shape,
      Paint()..color = AppColors.alpha(accent, 0.22),
    );
    canvas.drawPath(
      shape,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..color = AppColors.alpha(accent, 0.95),
    );
    for (int i = 0; i < axes; i++) {
      final double angle = start + i * 2 * math.pi / axes;
      final double value = i < radar.length ? radar[i] : 0;
      final Offset point = center +
          Offset(
            math.cos(angle) * radius * value,
            math.sin(angle) * radius * value,
          );
      canvas.drawCircle(
        point,
        1.9,
        Paint()..color = AppColors.alpha(accent, 1),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _StatsPainter oldDelegate) =>
      oldDelegate.mode != mode ||
      oldDelegate.accent != accent ||
      oldDelegate.monthDays != monthDays ||
      oldDelegate.readingDays != readingDays;
}
