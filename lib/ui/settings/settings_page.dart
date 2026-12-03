import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart' show kIsWeb;

import '../../audio/tts.dart';
import '../../controllers/app_state.dart';
import '../../data/db.dart';
import '../../io/file_io.dart';
import '../widgets/responsive.dart';
import '../widgets/staggered_item.dart';
import '../widgets/title_view.dart';

/// 设置页：每日上限、发音口音、备份导入导出。
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage>
    with SingleTickerProviderStateMixin {
  final _state = AppState.instance;

  // 错峰入场动画
  late final AnimationController _stagger = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 900));

  @override
  void initState() {
    super.initState();
    _stagger.forward();
  }

  // 可选的界面背景色（默认木白）
  static final _bgChoices = <(Color, String)>[
    (Color(0xFFF5F1E8), '木白'),
    (Color(0xFFFAF3E0), '米黄'),
    (Color(0xFFF2F2F2), '浅灰'),
    (Color(0xFFE8F1F4), '淡蓝'),
    (Color(0xFFEAF3EA), '淡绿'),
    (Color(0xFFFFFFFF), '纯白'),
  ];

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: const Text('设置'),
          backgroundColor: Colors.transparent,
          scrolledUnderElevation: 0,
        ),
        body: ContentBox(child: _body(context)),
      );

  Widget _body(BuildContext context) {
    final theme = Theme.of(context);
    return ListView(
      padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + MediaQuery.of(context).padding.bottom),
      children: [
        StaggeredItem(
          controller: _stagger,
          index: 0,
          child: Column(children: [
            const TitleView(titleTxt: '学习计划'),
            const SizedBox(height: 8),
            Card(
              child: Column(children: [
                _numberTile('每日新学上限', _state.dailyNewLimit, 5, 200, (v) {
                  _state.dailyNewLimit = v;
                  _state.save();
                }),
                _numberTile('每日复习上限', _state.dailyReviewLimit, 10, 1000, (v) {
                  _state.dailyReviewLimit = v;
                  _state.save();
                }),
              ]),
            ),
          ]),
        ),
        StaggeredItem(
          controller: _stagger,
          index: 1,
          child: Column(children: [
            const TitleView(titleTxt: '发音'),
            const SizedBox(height: 8),
            Card(
              child: Column(children: [
                ListTile(
                  title: const Text('口音'),
                  trailing: SegmentedButton<Accent>(
                    segments: const [
                      ButtonSegment(value: Accent.american, label: Text('美式')),
                      ButtonSegment(value: Accent.british, label: Text('英式')),
                    ],
                    selected: {Tts.instance.accent},
                    onSelectionChanged: (s) {
                      setState(() => Tts.instance.setAccent(s.first));
                    },
                  ),
                ),
                ListTile(
                  title: const Text('朗读引擎'),
                  subtitle: const Text('自动=优先系统 TTS，语言不支持时用在线语音'),
                  trailing: SegmentedButton<TtsEngine>(
                    segments: const [
                      ButtonSegment(value: TtsEngine.auto, label: Text('自动')),
                      ButtonSegment(value: TtsEngine.system, label: Text('系统')),
                      ButtonSegment(value: TtsEngine.edge, label: Text('Edge')),
                    ],
                    selected: {Tts.instance.engine},
                    onSelectionChanged: (s) {
                      setState(() => Tts.instance.setEngine(s.first));
                    },
                  ),
                ),
              ]),
            ),
          ]),
        ),
        const SizedBox(height: 16),
        StaggeredItem(
          controller: _stagger,
          index: 2,
          child: Column(children: [
            const TitleView(titleTxt: '界面颜色'),
            const SizedBox(height: 8),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Wrap(
                  spacing: 14,
                  children: [
                    for (final (colorValue, label) in _bgChoices)
                      GestureDetector(
                        onTap: () {
                          setState(() =>
                              _state.bgColorValue = colorValue.toARGB32());
                          _state.save();
                        },
                        child: Container(
                          width: 48,
                          height: 48,
                          decoration: BoxDecoration(
                            color: colorValue,
                            shape: BoxShape.circle,
                            border: Border.all(
                              color:
                                  _state.bgColorValue == colorValue.toARGB32()
                                      ? theme.colorScheme.primary
                                      : theme.colorScheme.outlineVariant,
                              width: _state.bgColorValue ==
                                      colorValue.toARGB32()
                                  ? 3
                                  : 1,
                            ),
                          ),
                          alignment: Alignment.center,
                          child:
                              Text(label, style: const TextStyle(fontSize: 11)),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ]),
        ),
        StaggeredItem(
          controller: _stagger,
          index: 3,
          child: Column(children: [
            const TitleView(titleTxt: '备份'),
            const SizedBox(height: 8),
            Card(
              child: Column(children: [
                ListTile(
                  leading: const Icon(Icons.file_download_outlined),
                  title: const Text('导出备份文件'),
                  onTap: _export,
                ),
                ListTile(
                  leading: const Icon(Icons.file_upload_outlined),
                  title: const Text('导入备份文件'),
                  onTap: _import,
                ),
              ]),
            ),
          ]),
        ),
        const SizedBox(height: 16),
        StaggeredItem(
          controller: _stagger,
          index: 4,
          child: Column(children: [
            const TitleView(titleTxt: '词典'),
            const SizedBox(height: 8),
            Card(
              child: ListTile(
                leading: const Icon(Icons.menu_book_outlined),
                title: const Text('内置词典'),
                subtitle: const Text('已内置「简明英汉词典」，导入功能暂时停用'),
                // 暂时停用离线词典导入（已预置 powerword 词典）
                // onTap: _importDictionary,
              ),
            ),
          ]),
        ),
        StaggeredItem(
          controller: _stagger,
          index: 5,
          child: Column(children: [
            const TitleView(titleTxt: '测试'),
            const SizedBox(height: 8),
            Card(
              child: Column(children: [
                ListTile(
                  leading: const Icon(Icons.delete_sweep_outlined),
                  title: const Text('清空词书与学习记录'),
                  subtitle: const Text('删除全部词书、单词和每日统计，保留词典'),
                  onTap: () => _confirmClear(
                    '清空词书与学习记录',
                    '将删除全部词书、单词和统计，词典保留。此操作不可恢复，确定继续？',
                    () async {
                      await Db.instance.clearStudyData();
                      _toast('词书与学习记录已清空');
                    },
                  ),
                ),
                ListTile(
                  leading: const Icon(Icons.auto_delete_outlined),
                  title: const Text('清空词典'),
                  subtitle: const Text('删除已入库的全部词典条目，需要重新导入'),
                  onTap: () => _confirmClear(
                    '清空词典',
                    '将删除已入库的全部词典条目（原文件不受影响）。确定继续？',
                    () async {
                      await Db.instance.clearDictionary();
                      _toast('词典已清空');
                    },
                  ),
                ),
              ]),
            ),
          ]),
        ),
      ],
    );
  }

  Future<void> _confirmClear(String title, String message, Future<void> Function() action) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('清空'),
          ),
        ],
      ),
    );
    if (ok == true) await action();
  }

  Widget _numberTile(String title, int value, int min, int max, ValueChanged<int> onSet) {
    return ListTile(
      title: Text(title),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            icon: const Icon(Icons.remove_circle_outline),
            onPressed: value <= min
                ? null
                : () => setState(() {
                      onSet(value - (max > 100 ? 10 : 5));
                    }),
          ),
          SizedBox(
            width: 56,
            child: Text('$value', textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
          ),
          IconButton(
            icon: const Icon(Icons.add_circle_outline),
            onPressed: value >= max
                ? null
                : () => setState(() {
                      onSet(value + (max > 100 ? 10 : 5));
                    }),
          ),
        ],
      ),
    );
  }

  Future<void> _export() async {
    if (kIsWeb) {
      _toast('网页版请在桌面/手机端导出');
      return;
    }
    final json = await backupJson();
    final docs = await DefaultFileIO().appSupportDir();
    final ts = DateTime.now().millisecondsSinceEpoch;
    final f = File('${docs.path}/learn_english_backup_$ts.json');
    await f.writeAsString(json);
    _toast('已导出到 ${f.path}');
  }

  Future<void> _import() async {
    if (kIsWeb) {
      _toast('网页版请在桌面/手机端导入');
      return;
    }
    final f = await FilePicker
        .pickFile(type: FileType.custom, allowedExtensions: ['json']);
    if (f == null || f.path == null) return;
    try {
      final text = await DefaultFileIO().readString(f.path!);
      await restoreJson(text);
      _toast('备份已恢复');
    } catch (e) {
      _toast('恢复失败：$e');
    }
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }
}
