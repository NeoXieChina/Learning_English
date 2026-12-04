import 'package:fl_chart/fl_chart.dart';
import 'package:material_ui/material_ui.dart';

import '../../controllers/app_state.dart';
import '../../data/db.dart';
import '../../data/models.dart';
import '../widgets/responsive.dart';
import '../widgets/staggered_item.dart';
import '../widgets/title_view.dart';

/// 数据统计：总览卡片、每日背词量柱状图、每周趋势折线、正确率曲线、掌握程度环形图。
class StatsPage extends StatefulWidget {
  const StatsPage({super.key});

  @override
  State<StatsPage> createState() => _StatsPageState();
}

class _StatsPageState extends State<StatsPage>
    with SingleTickerProviderStateMixin {
  List<DayStat> _stats = [];
  List<MasteryBucket> _mastery = [];
  int _totalWords = 0;
  int _todayNew = 0;
  int _todayReview = 0;
  int _streak = 0;

  // 错峰入场动画（参考 fitness_app 模板）
  late final AnimationController _stagger = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 900));

  @override
  void initState() {
    super.initState();
    _stagger.forward();
    _load();
  }

  @override
  void dispose() {
    _stagger.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final stats = await Db.instance.dayStats(30);
    final mastery = await Db.instance.masteryDistribution();
    final total = await Db.instance.totalWords();
    final (todayNew, todayReview) = await AppState.instance.todayProgress();
    final streak = _calcStreak(await Db.instance.dayStats(400));
    if (!mounted) return;
    setState(() {
      _stats = stats;
      _mastery = mastery;
      _totalWords = total;
      _todayNew = todayNew;
      _todayReview = todayReview;
      _streak = streak;
    });
    _stagger.forward(from: 0);
  }

  String _fmt(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  /// 连续学习天数：只记录不惩罚——今天还没学不打断，从昨天继续往上数。
  int _calcStreak(List<DayStat> all) {
    final active =
        all.where((s) => s.newCount + s.reviewCount > 0).map((s) => s.date).toSet();
    var day = DateTime.now();
    if (!active.contains(_fmt(day))) day = day.subtract(const Duration(days: 1));
    var streak = 0;
    while (active.contains(_fmt(day))) {
      streak++;
      day = day.subtract(const Duration(days: 1));
    }
    return streak;
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: const Text('统计'),
          backgroundColor: Colors.transparent,
          scrolledUnderElevation: 0,
        ),
        body: ContentBox(child: _body(context)),
      );

  Widget _body(BuildContext context) {
    final theme = Theme.of(context);
    if (_stats.isEmpty && _totalWords == 0) {
      return Center(
          child: Text('还没有学习记录', style: theme.textTheme.titleMedium));
    }
    final hasMastery = _mastery.any((m) => m.count > 0);
    final hasAccuracy = _stats.any((s) => s.correctCount + s.wrongCount > 0);
    // 有实际学习量才渲染柱状/趋势图（全为 0 的天数记录不算）
    final hasDaily = _stats.any((s) => s.newCount + s.reviewCount > 0);
    return ListView(
      padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + MediaQuery.of(context).padding.bottom),
      children: [
        _staggered(0, Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _overviewCard(context, '累计词数', '$_totalWords'),
            const SizedBox(width: 8),
            _overviewCard(context, '今日', '新$_todayNew 复$_todayReview'),
            const SizedBox(width: 8),
            _overviewCard(context, '连续学习', '$_streak 天'),
          ],
        )),
        _staggered(1, Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const TitleView(titleTxt: '每日背词量', subTxt: '近 30 天'),
            _chartCard(context, hasDaily ? _dailyBar(theme) : _emptyChart()),
          ],
        )),
        _staggered(2, Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const TitleView(titleTxt: '每周趋势', subTxt: '新学 + 复习折线'),
            _chartCard(context, hasDaily ? _trendLine(theme) : _emptyChart()),
          ],
        )),
        _staggered(3, Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const TitleView(titleTxt: '正确率变化', subTxt: '近 30 天'),
            _chartCard(context, hasAccuracy ? _accuracyLine(theme) : _emptyChart()),
          ],
        )),
        _staggered(4, Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const TitleView(titleTxt: '掌握程度分布', subTxt: '按熟练度分组'),
            _chartCard(context, hasMastery ? _masteryBars(theme) : _emptyChart(),
                height: null),
          ],
        )),
      ],
    );
  }

  /// 无数据时的占位提示，替代空图表。
  Widget _emptyChart() {
    return Center(
      child: Text('暂无数据',
          style: TextStyle(
              fontSize: 14,
              color: Theme.of(context).colorScheme.onSurfaceVariant)),
    );
  }

  /// 错峰入场：淡入 + 上滑（fastOutSlowIn 曲线）。
  Widget _staggered(int index, Widget child) =>
      StaggeredItem(controller: _stagger, index: index, child: child);

  /// 拟态（Neumorphism）容器装饰：与背景同色系底 + 左上高光/右下暗影的双向光影。
  BoxDecoration _neuDecoration(BuildContext context, {double radius = 20}) {
    final isLight = Theme.of(context).brightness == Brightness.light;
    final bg = Theme.of(context).scaffoldBackgroundColor;
    return BoxDecoration(
      color: bg,
      borderRadius: BorderRadius.circular(radius),
      boxShadow: isLight
          ? const [
              BoxShadow(
                  color: Colors.white,
                  offset: Offset(-6, -6),
                  blurRadius: 14),
              BoxShadow(
                  color: Color(0xFFD9D2C4),
                  offset: Offset(6, 6),
                  blurRadius: 14),
            ]
          : [
              BoxShadow(
                  color: Colors.white.withValues(alpha: 0.06),
                  offset: const Offset(-6, -6),
                  blurRadius: 14),
              BoxShadow(
                  color: Colors.black.withValues(alpha: 0.5),
                  offset: const Offset(6, 6),
                  blurRadius: 14),
            ],
    );
  }

  Widget _overviewCard(BuildContext context, String title, String value) {
    return Expanded(
      child: Container(
        decoration: _neuDecoration(context),
        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 4),
        child: Column(
          children: [
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(value,
                  style: TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 24,
                      color: Theme.of(context).colorScheme.primary),
                  textAlign: TextAlign.center),
            ),
            const SizedBox(height: 4),
            Text(title, style: Theme.of(context).textTheme.bodySmall),
          ],
        ),
      ),
    );
  }

  Widget _chartCard(BuildContext context, Widget chart, {double? height = 220}) {
    return Container(
      decoration: _neuDecoration(context),
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(16),
      child: SizedBox(height: height, child: chart),
    );
  }

  Widget _dailyBar(ThemeData theme) {
    final color = theme.colorScheme.primary;
    return BarChart(BarChartData(
      alignment: BarChartAlignment.spaceAround,
      barTouchData: BarTouchData(enabled: false),
      titlesData: const FlTitlesData(
        leftTitles: AxisTitles(),
        rightTitles: AxisTitles(),
        topTitles: AxisTitles(),
      ),
      gridData: const FlGridData(show: false),
      borderData: FlBorderData(show: false),
      barGroups: [
        for (var i = 0; i < _stats.length; i++)
          BarChartGroupData(
            x: i,
            barRods: [
              BarChartRodData(
                toY: (_stats[i].newCount + _stats[i].reviewCount).toDouble(),
                color: color,
                width: 22,
                borderRadius: BorderRadius.circular(8),
              ),
            ],
          ),
      ],
    ));
  }

  Widget _trendLine(ThemeData theme) {
    return LineChart(LineChartData(
      titlesData: const FlTitlesData(
        rightTitles: AxisTitles(),
        topTitles: AxisTitles(),
      ),
      gridData: const FlGridData(show: false),
      borderData: FlBorderData(show: false),
      lineBarsData: [
        LineChartBarData(
          spots: [
            for (var i = 0; i < _stats.length; i++)
              FlSpot(i.toDouble(), _stats[i].newCount.toDouble()),
          ],
          isCurved: true,
          isStrokeCapRound: true,
          color: theme.colorScheme.primary,
          barWidth: 2,
          dotData: const FlDotData(show: false),
          belowBarData: BarAreaData(
            show: true,
            gradient: LinearGradient(
              colors: [
                theme.colorScheme.primary.withValues(alpha: 0.3),
                theme.colorScheme.primary.withValues(alpha: 0.02),
              ],
            ),
          ),
        ),
        LineChartBarData(
          spots: [
            for (var i = 0; i < _stats.length; i++)
              FlSpot(i.toDouble(), _stats[i].reviewCount.toDouble()),
          ],
          isCurved: true,
          isStrokeCapRound: true,
          color: theme.colorScheme.tertiary,
          barWidth: 2,
          dotData: const FlDotData(show: false),
          belowBarData: BarAreaData(
            show: true,
            gradient: LinearGradient(
              colors: [
                theme.colorScheme.tertiary.withValues(alpha: 0.3),
                theme.colorScheme.tertiary.withValues(alpha: 0.02),
              ],
            ),
          ),
        ),
      ],
    ));
  }

  Widget _accuracyLine(ThemeData theme) {
    return LineChart(LineChartData(
      minY: 0,
      maxY: 1,
      titlesData: const FlTitlesData(
        rightTitles: AxisTitles(),
        topTitles: AxisTitles(),
      ),
      gridData: const FlGridData(show: false),
      borderData: FlBorderData(show: false),
      lineBarsData: [
        LineChartBarData(
          spots: [
            for (var i = 0; i < _stats.length; i++)
              if (_stats[i].correctCount + _stats[i].wrongCount > 0)
                FlSpot(i.toDouble(), _stats[i].accuracy),
          ],
          isCurved: true,
          isStrokeCapRound: true,
          color: theme.colorScheme.secondary,
          barWidth: 2,
          dotData: const FlDotData(show: false),
          belowBarData: BarAreaData(
            show: true,
            gradient: LinearGradient(
              colors: [
                theme.colorScheme.secondary.withValues(alpha: 0.3),
                theme.colorScheme.secondary.withValues(alpha: 0.02),
              ],
            ),
          ),
        ),
      ],
    ));
  }

  /// 掌握程度：按 body_measurement 的进度条行展示（拟态凹陷轨道 + 彩色填充）。
  Widget _masteryBars(ThemeData theme) {
    final colors = [
      theme.colorScheme.outlineVariant,
      theme.colorScheme.primary,
      theme.colorScheme.secondary,
      theme.colorScheme.tertiary,
    ];
    final total = _mastery.fold<int>(0, (sum, m) => sum + m.count);
    final isLight = Theme.of(context).brightness == Brightness.light;
    final bg = Theme.of(context).scaffoldBackgroundColor;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < _mastery.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(_mastery[i].label,
                        style: TextStyle(
                            fontWeight: FontWeight.w500,
                            fontSize: 16,
                            color: theme.colorScheme.onSurface)),
                    Text('${_mastery[i].count} 词',
                        style: TextStyle(
                            fontSize: 13,
                            color: theme.colorScheme.onSurfaceVariant)),
                  ],
                ),
                const SizedBox(height: 6),
                // 拟态凹陷轨道：暗影在上/高光在下
                Container(
                  height: 16,
                  alignment: Alignment.centerLeft,
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  decoration: BoxDecoration(
                    color: bg,
                    borderRadius: BorderRadius.circular(10),
                    boxShadow: isLight
                        ? [
                            BoxShadow(
                                color: const Color(0xFFD9D2C4)
                                    .withValues(alpha: 0.8),
                                offset: const Offset(2, 2),
                                blurRadius: 6),
                            const BoxShadow(
                                color: Colors.white,
                                offset: Offset(-2, -2),
                                blurRadius: 6),
                          ]
                        : [
                            BoxShadow(
                                color: Colors.black.withValues(alpha: 0.4),
                                offset: const Offset(2, 2),
                                blurRadius: 6),
                            BoxShadow(
                                color: Colors.white.withValues(alpha: 0.05),
                                offset: const Offset(-2, -2),
                                blurRadius: 6),
                          ],
                  ),
                  child: FractionallySizedBox(
                    widthFactor: total == 0
                        ? 0
                        : (_mastery[i].count / total).clamp(0, 1),
                    child: Container(
                      height: 10,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(6),
                        gradient: LinearGradient(colors: [
                          colors[i.clamp(0, colors.length - 1)],
                          colors[i.clamp(0, colors.length - 1)]
                              .withValues(alpha: 0.7),
                        ]),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
