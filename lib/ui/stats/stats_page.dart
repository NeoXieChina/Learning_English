import 'package:fl_chart/fl_chart.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/db.dart';
import '../../data/models.dart';

/// 数据统计：每日背词量柱状图、每周趋势折线、正确率曲线、掌握程度环形图。
class StatsPage extends StatefulWidget {
  const StatsPage({super.key});

  @override
  State<StatsPage> createState() => _StatsPageState();
}

class _StatsPageState extends State<StatsPage> {
  List<DayStat> _stats = [];
  List<MasteryBucket> _mastery = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final stats = await Db.instance.dayStats(14);
    final mastery = await Db.instance.masteryDistribution();
    setState(() {
      _stats = stats;
      _mastery = mastery;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (_stats.isEmpty) {
      return Center(
          child: Text('还没有学习记录', style: theme.textTheme.titleMedium));
    }
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _chartCard(theme, '每日背词量（近 14 天）', _dailyBar(theme)),
        _chartCard(theme, '每周趋势（新学+复习折线）', _trendLine(theme)),
        _chartCard(theme, '正确率变化', _accuracyLine(theme)),
        _chartCard(theme, '掌握程度分布', _masteryPie(theme)),
      ],
    );
  }

  Widget _chartCard(ThemeData theme, String title, Widget chart) {
    return Card(
      margin: const EdgeInsets.only(bottom: 16),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: theme.textTheme.titleMedium),
            const SizedBox(height: 16),
            SizedBox(height: 220, child: chart),
          ],
        ),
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
