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
    return ListView(
      padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + MediaQuery.of(context).padding.bottom),
      children: [
        _staggered(0, Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _overviewCard(theme, '累计词数', '$_totalWords'),
            const SizedBox(width: 8),
            _overviewCard(theme, '今日', '新$_todayNew 复$_todayReview'),
            const SizedBox(width: 8),
            _overviewCard(theme, '连续学习', '$_streak 天'),
          ],
        )),
        _staggered(1, Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const TitleView(titleTxt: '每日背词量', subTxt: '近 30 天'),
            _chartCard(theme, _dailyBar(theme)),
          ],
        )),
        _staggered(2, Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const TitleView(titleTxt: '每周趋势', subTxt: '新学 + 复习折线'),
            _chartCard(theme, _trendLine(theme)),
          ],
        )),
        _staggered(3, Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const TitleView(titleTxt: '正确率变化', subTxt: '近 30 天'),
            _chartCard(theme, _accuracyLine(theme)),
          ],
        )),
        _staggered(4, Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const TitleView(titleTxt: '掌握程度分布', subTxt: '按熟练度分组'),
            _chartCard(theme, _masteryPie(theme)),
          ],
        )),
      ],
    );
  }

  /// 错峰入场：淡入 + 上滑（fastOutSlowIn 曲线）。
  Widget _staggered(int index, Widget child) =>
      StaggeredItem(controller: _stagger, index: index, child: child);

  Widget _overviewCard(ThemeData theme, String title, String value) {
    return Expanded(
      child: Card(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 4),
          child: Column(
            children: [
              Text(value, style: theme.textTheme.titleLarge, textAlign: TextAlign.center),
              const SizedBox(height: 4),
              Text(title, style: theme.textTheme.bodySmall),
            ],
          ),
        ),
      ),
    );
  }

  Widget _chartCard(ThemeData theme, Widget chart) {
    return Card(
      margin: const EdgeInsets.only(bottom: 16),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: SizedBox(height: 220, child: chart),
      ),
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
                width: 14,
                borderRadius: BorderRadius.circular(4),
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
          color: theme.colorScheme.primary,
          barWidth: 3,
        ),
        LineChartBarData(
          spots: [
            for (var i = 0; i < _stats.length; i++)
              FlSpot(i.toDouble(), _stats[i].reviewCount.toDouble()),
          ],
          isCurved: true,
          color: theme.colorScheme.tertiary,
          barWidth: 3,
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
          color: theme.colorScheme.secondary,
          barWidth: 3,
        ),
      ],
    ));
  }

  Widget _masteryPie(ThemeData theme) {
    final colors = [
      theme.colorScheme.outlineVariant,
      theme.colorScheme.primary,
      theme.colorScheme.secondary,
      theme.colorScheme.tertiary,
    ];
    return Row(
      children: [
        Expanded(
          flex: 2,
          child: PieChart(PieChartData(
            sections: [
              for (var i = 0; i < _mastery.length; i++)
                if (_mastery[i].count > 0)
                  PieChartSectionData(
                    value: _mastery[i].count.toDouble(),
                    title: '${_mastery[i].count}',
                    color: colors[i],
                    radius: 60,
                  ),
            ],
          )),
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var i = 0; i < _mastery.length; i++)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(children: [
                    CircleAvatar(backgroundColor: colors[i], radius: 6),
                    const SizedBox(width: 8),
                    Text('${_mastery[i].label} ${_mastery[i].count}'),
                  ]),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
