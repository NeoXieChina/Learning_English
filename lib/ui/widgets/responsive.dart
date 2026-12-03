import 'package:material_ui/material_ui.dart';

/// 折叠屏/平板适配断点（Material 3）：
/// compact < 600 ≤ medium < 840 ≤ expanded
class Responsive {
  Responsive._();

  static bool isCompact(BuildContext c) => MediaQuery.sizeOf(c).width < 600;

  /// 宽屏（平板展开/折叠屏展开态）
  static bool isWide(BuildContext c) => MediaQuery.sizeOf(c).width >= 840;
}

/// 宽屏下限制内容最大宽度并水平居中；窄屏不限制。
class ContentBox extends StatelessWidget {
  const ContentBox({super.key, required this.child, this.maxWidth = 720});

  final Widget child;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(
            maxWidth: Responsive.isWide(context) ? maxWidth : double.infinity),
        child: child,
      ),
    );
  }
}
