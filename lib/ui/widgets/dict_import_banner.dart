import 'package:material_ui/material_ui.dart';

import '../../data/preset_books.dart';

/// 预置词书导入进度横幅：导入中显示名称 + 进度条 + 百分比，空闲时自动隐藏。
class DictImportBanner extends StatelessWidget {
  const DictImportBanner({super.key});

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([BookImport.current, BookImport.progress]),
      builder: (context, _) {
        final name = BookImport.current.value;
        if (name == null) return const SizedBox.shrink();
        final percent =
            (BookImport.progress.value * 100).clamp(0, 100).round();
        final theme = Theme.of(context);
        return Card(
          margin: const EdgeInsets.fromLTRB(0, 8, 0, 8),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        '正在导入词书：$name',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: theme.colorScheme.onSurface,
                        ),
                      ),
                    ),
                    Text(
                      '$percent%',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: theme.colorScheme.primary,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: BookImport.progress.value,
                    minHeight: 6,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
