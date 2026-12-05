import 'package:material_ui/material_ui.dart';

import '../../audio/tts.dart';
import '../../data/daily_sentence.dart';
import '../../data/db.dart';
import '../../data/models.dart';
import 'about_page.dart';
import '../stats/stats_page.dart';
import '../settings/settings_page.dart';

/// 我的：学习数据概览 + 统计/设置等入口。
class MinePage extends StatefulWidget {
  const MinePage({super.key, required this.bottomGap});

  /// 悬浮 tab 栏让出的底部高度（由 HomeShell 计算传入）
  final double bottomGap;

  @override
  State<MinePage> createState() => _MinePageState();
}

class _MinePageState extends State<MinePage> {
  int _totalWords = 0;
  int _streak = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final total = await Db.instance.totalWords();
    final streak = _calcStreak(await Db.instance.dayStats(400));
    if (!mounted) return;
    setState(() {
      _totalWords = total;
      _streak = streak;
    });
  }

  String _fmt(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  /// 连续学习天数：只记录不惩罚——今天还没学不打断，从昨天继续往上数。
  int _calcStreak(List<DayStat> all) {
    final active = all
        .where((s) => s.newCount + s.reviewCount > 0)
        .map((s) => s.date)
        .toSet();
    var day = DateTime.now();
    if (!active.contains(_fmt(day))) {
      day = day.subtract(const Duration(days: 1));
    }
    var streak = 0;
    while (active.contains(_fmt(day))) {
      streak++;
      day = day.subtract(const Duration(days: 1));
    }
    return streak;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('我的'),
        backgroundColor: Colors.transparent,
        scrolledUnderElevation: 0,
      ),
      // extendBody 模式下 MediaQuery.padding.bottom 是导航栏高度，
      // 需先移除再用手动 padding 避让悬浮 tab 栏
      body: MediaQuery.removePadding(
        context: context,
        removeBottom: true,
        child: Column(
          children: [
            // 上半部分：学习数据概览 + 统计/设置/关于入口
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
              child: Column(
                children: [
                  // 学习数据概览
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Row(
                        children: [
                          CircleAvatar(
                            radius: 28,
                            backgroundColor:
                                theme.colorScheme.primary.withValues(alpha: 0.12),
                            child: Icon(
                              Icons.person,
                              size: 32,
                              color: theme.colorScheme.primary,
                            ),
                          ),
                          const SizedBox(width: 16),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '学了么',
                                  style: theme.textTheme.titleLarge?.copyWith(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  '累计 $_totalWords 词 · 连续学习 $_streak 天',
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: theme.colorScheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Card(
                    child: Column(
                      children: [
                        ListTile(
                          leading: const Icon(Icons.insights_outlined),
                          title: const Text('统计'),
                          subtitle: const Text('学习量、趋势与掌握程度'),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () => Navigator.of(context)
                              .push(MaterialPageRoute(builder: (_) => StatsPage())),
                        ),
                        ListTile(
                          leading: const Icon(Icons.settings_outlined),
                          title: const Text('设置'),
                          subtitle: const Text('学习计划、发音与备份'),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () => Navigator.of(context)
                              .push(MaterialPageRoute(builder: (_) => SettingsPage())),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  Card(
                    child: ListTile(
                      leading: const Icon(Icons.info_outline),
                      title: const Text('关于'),
                      subtitle: const Text('学了么 · 背单词助手'),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => Navigator.of(context)
                          .push(MaterialPageRoute(builder: (_) => const AboutPage())),
                    ),
                  ),
                ],
              ),
            ),
            // 撑开剩余空间，将每日一句推到底部
            const Expanded(child: SizedBox()),
            // 每日一句：固定底部，底部距离参考朗读页播放按钮
            ValueListenableBuilder<DailySentence?>(
              valueListenable: DailySentenceService.current,
              builder: (context, s, _) {
                if (s == null) return const SizedBox.shrink();
                return Padding(
                  padding: EdgeInsets.fromLTRB(16, 0, 16, widget.bottomGap + 20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            Icons.format_quote,
                            size: 16,
                            color: theme.colorScheme.primary,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            '每日一句',
                            style: TextStyle(
                              fontSize: 12,
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      GestureDetector(
                        onTap: () => Tts.instance.speak(s.en),
                        child: Text(
                          s.en,
                          style: const TextStyle(fontSize: 15, height: 1.4),
                        ),
                      ),
                      if (s.zh.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Text(
                          s.zh,
                          style: TextStyle(
                            fontSize: 13,
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ],
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}
