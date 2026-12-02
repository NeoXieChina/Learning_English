import 'package:material_ui/material_ui.dart';

/// 参考 fitness_app 的错峰入场：淡入 + 上滑（fastOutSlowIn 曲线）。
/// 用法：外层页面持有 AnimationController，index 决定出现顺序。
class StaggeredItem extends StatelessWidget {
  const StaggeredItem({
    super.key,
    required this.controller,
    required this.index,
    required this.child,
  });

  final AnimationController controller;
  final int index;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final anim = CurvedAnimation(
        parent: controller,
        curve: Interval(0.12 * index, 1.0, curve: Curves.fastOutSlowIn));
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) => Opacity(
        opacity: anim.value.clamp(0, 1),
        child: Transform.translate(
          offset: Offset(0, 28 * (1 - anim.value)),
          child: child,
        ),
      ),
    );
  }
}
