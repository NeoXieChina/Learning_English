import 'package:material_ui/material_ui.dart';

/// 参考 fitness_app 模板的 TitleView：
/// 左侧分区标题 + 右侧说明文字，可选淡入上滑入场动画。
class TitleView extends StatelessWidget {
  const TitleView({
    super.key,
    required this.titleTxt,
    this.subTxt = '',
    this.animation,
  });

  final String titleTxt;
  final String subTxt;
  final Animation<double>? animation;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Widget content = Padding(
      padding: const EdgeInsets.only(left: 4, right: 4, bottom: 8),
      child: Row(
        children: [
          Expanded(
            child: Text(
              titleTxt,
              textAlign: TextAlign.left,
              style: TextStyle(
                fontWeight: FontWeight.w500,
                fontSize: 18,
                letterSpacing: 0.5,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          if (subTxt.isNotEmpty)
            Text(
              subTxt,
              textAlign: TextAlign.left,
              style: TextStyle(
                fontWeight: FontWeight.normal,
                fontSize: 14,
                letterSpacing: 0.5,
                color: theme.colorScheme.primary,
              ),
            ),
        ],
      ),
    );
    final anim = animation;
    if (anim == null) return content;
    return AnimatedBuilder(
      animation: anim,
      builder: (context, _) => Opacity(
        opacity: anim.value.clamp(0, 1),
        child: Transform.translate(
          offset: Offset(0, 30 * (1 - anim.value)),
          child: content,
        ),
      ),
    );
  }
}
