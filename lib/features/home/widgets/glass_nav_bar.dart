import 'package:flutter/material.dart';

import '../../../core/settings/app_settings.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/frosted_glass.dart';
import '../../../core/widgets/liquid_glass.dart';
import '../../../core/widgets/pressable_scale.dart';

/// 底部导航项的数据描述。
class GlassNavItem {
  const GlassNavItem({
    required this.label,
    required this.icon,
    required this.activeIcon,
  });

  final String label;
  final IconData icon;
  final IconData activeIcon;
}

/// 底部毛玻璃液态导航栏。
///
/// 设计说明：
/// - 整体是一块悬浮的毛玻璃，保证内容可以从它下方透出；
/// - 选中态是一枚会「游走」的液态玻璃胶囊：切页时它从上一个标签平滑
///   滑到当前标签，而不是整块灭掉再在别处亮起；
/// - 点击采用内缩回弹（PressableScale），不使用 Material 水波纹。
class GlassNavBar extends StatelessWidget {
  const GlassNavBar({
    super.key,
    required this.items,
    required this.currentIndex,
    required this.onChanged,
  });

  final List<GlassNavItem> items;
  final int currentIndex;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final Brightness brightness = Theme.of(context).brightness;
    final Color accent = AppColors.accent(brightness);

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
      child: FrostedGlass(
        borderRadius: 26,
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
        shadows: true,
        child: LayoutBuilder(
          builder: (BuildContext context, BoxConstraints constraints) {
            final double itemWidth =
                items.isEmpty ? 0 : constraints.maxWidth / items.length;

            return SizedBox(
              height: 50,
              child: Stack(
                children: <Widget>[
                  // 游走的选中胶囊：位置与宽度都做成动画，
                  // 换页时是「滑过去」而不是硬切。
                  AnimatedPositioned(
                    duration: AppSettingsController.motion(280),
                    curve: Curves.easeOutCubic,
                    left: itemWidth * currentIndex + 2,
                    width: (itemWidth - 4).clamp(0.0, double.infinity),
                    top: 0,
                    bottom: 0,
                    child: LiquidGlass(
                      borderRadius: 20,
                      padding: EdgeInsets.zero,
                      shadows: false,
                      tint: accent,
                      opacity: 0.16,
                      child: const SizedBox.expand(),
                    ),
                  ),
                  Row(
                    children: <Widget>[
                      for (int i = 0; i < items.length; i++)
                        Expanded(
                          child: _NavItem(
                            item: items[i],
                            selected: i == currentIndex,
                            brightness: brightness,
                            onTap: () => onChanged(i),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  const _NavItem({
    required this.item,
    required this.selected,
    required this.brightness,
    required this.onTap,
  });

  final GlassNavItem item;
  final bool selected;
  final Brightness brightness;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final Color accent = AppColors.accent(brightness);
    final Color idle = AppColors.textTertiary(brightness);

    final Widget content = AnimatedContainer(
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
      height: 50,
      alignment: Alignment.center,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          // 图标上下的位移：选中时轻轻抬起 1px，配合胶囊的滑动更有「活物」感。
          AnimatedSlide(
            duration: AppSettingsController.motion(240),
            curve: Curves.easeOutCubic,
            offset: Offset(0, selected ? -0.04 : 0),
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 200),
              child: Icon(
                selected ? item.activeIcon : item.icon,
                key: ValueKey<bool>(selected),
                size: 21,
                color: selected ? accent : idle,
              ),
            ),
          ),
          const SizedBox(height: 3),
          Text(
            item.label,
            style: TextStyle(
              fontSize: 10.5,
              letterSpacing: 1.4,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
              color: selected ? accent : idle,
            ),
          ),
        ],
      ),
    );

    return PressableScale(
      onTap: onTap,
      pressedScale: 0.94,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2),
        child: content,
      ),
    );
  }
}
