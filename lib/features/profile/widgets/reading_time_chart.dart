import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/liquid_glass.dart';

/// 最近 N 天每日阅读时长的竖条统计图。
///
/// 数据源是打卡仓库的每日表（`yyyy-MM-dd` → 秒），由「我的」页在
/// 每次加载时传入；标题区同时给出今日与最长单日的时长。
class ReadingTimeChart extends StatelessWidget {
  const ReadingTimeChart({
    super.key,
    required this.dailySeconds,
    this.days = 14,
  });

  final Map<String, int> dailySeconds;
  final int days;

  static String _labelOf(int seconds) {
    if (seconds <= 0) {
      return '0 分钟';
    }
    if (seconds < 60) {
      return '$seconds 秒';
    }
    if (seconds < 3600) {
      return '${seconds ~/ 60} 分钟';
    }
    final int hours = seconds ~/ 3600;
    final int minutes = (seconds % 3600) ~/ 60;
    return minutes == 0 ? '$hours 小时' : '$hours 小时 $minutes 分';
  }

  List<_DayBar> _bars() {
    final DateTime today = DateTime.now();
    final List<_DayBar> bars = <_DayBar>[];
    for (int offset = days - 1; offset >= 0; offset--) {
      final DateTime day = today.subtract(Duration(days: offset));
      final String key = '${day.year}-'
          '${day.month.toString().padLeft(2, '0')}-'
          '${day.day.toString().padLeft(2, '0')}';
      bars.add(
        _DayBar(
          day: day.day,
          seconds: dailySeconds[key] ?? 0,
          isToday: offset == 0,
        ),
      );
    }
    return bars;
  }

  @override
  Widget build(BuildContext context) {
    final Brightness brightness = Theme.of(context).brightness;
    final Color accent = AppColors.accent(brightness);
    final Color subColor = AppColors.textSecondary(brightness);
    final List<_DayBar> bars = _bars();

    int maxSeconds = 0;
    int todaySeconds = 0;
    for (final _DayBar bar in bars) {
      if (bar.seconds > maxSeconds) {
        maxSeconds = bar.seconds;
      }
      if (bar.isToday) {
        todaySeconds = bar.seconds;
      }
    }
    final Color dimColor = AppColors.textTertiary(brightness);

    return LiquidGlass(
      borderRadius: 22,
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              _headerText('今日', _labelOf(todaySeconds), accent),
              const SizedBox(width: 16),
              _headerText('最长单日', _labelOf(maxSeconds), accent),
              const Spacer(),
              Text(
                '近 $days 天',
                style: TextStyle(
                  fontSize: 9.5,
                  letterSpacing: 1.2,
                  color: AppColors.textTertiary(brightness),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          SizedBox(
            height: 108,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: <Widget>[
                for (int i = 0; i < bars.length; i++)
                  Expanded(
                    child: _buildBar(
                      bars[i],
                      maxSeconds,
                      accent,
                      subColor,
                      dimColor,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _headerText(String name, String value, Color accent) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          name,
          style: TextStyle(
            fontSize: 10,
            letterSpacing: 0.8,
            color: AppColors.alpha(accent, 0.75),
          ),
        ),
        const SizedBox(height: 3),
        Text(
          value,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: accent,
          ),
        ),
      ],
    );
  }

  Widget _buildBar(
    _DayBar bar,
    int maxSeconds,
    Color accent,
    Color subColor,
    Color dimColor,
  ) {
    final double fraction =
        maxSeconds <= 0 ? 0 : (bar.seconds / maxSeconds).clamp(0.0, 1.0);
    final double barHeight = bar.seconds <= 0 ? 2 : 6 + 64 * fraction;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2.5),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.end,
        children: <Widget>[
          Container(
            height: barHeight,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: bar.seconds <= 0
                    ? <Color>[
                        AppColors.alpha(subColor, 0.22),
                        AppColors.alpha(subColor, 0.14),
                      ]
                    : <Color>[
                        AppColors.alpha(accent, bar.isToday ? 0.95 : 0.62),
                        AppColors.alpha(accent, bar.isToday ? 0.5 : 0.28),
                      ],
              ),
              borderRadius: BorderRadius.circular(4.5),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            '${bar.day}',
            style: TextStyle(
              fontSize: 8.6,
              letterSpacing: 0.2,
              color: bar.isToday ? AppColors.alpha(accent, 0.85) : dimColor,
            ),
          ),
        ],
      ),
    );
  }
}

class _DayBar {
  const _DayBar({
    required this.day,
    required this.seconds,
    required this.isToday,
  });

  final int day;
  final int seconds;
  final bool isToday;
}
