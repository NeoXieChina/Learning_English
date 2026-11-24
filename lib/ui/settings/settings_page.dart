import 'dart:io';

import 'dart:isolate' show Isolate;

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart' show kIsWeb;

import '../../audio/tts.dart';
import '../../controllers/app_state.dart';
import '../../data/db.dart';
import '../../data/importers.dart' show parseDictionaryFile, DictImportResult;
import '../../io/file_io.dart';

/// 设置页：每日上限、发音口音、备份导入导出。
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  final _state = AppState.instance;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListView(
      padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + MediaQuery.of(context).padding.bottom),
      children: [
        Text('学习计划', style: theme.textTheme.titleMedium),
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
        const SizedBox(height: 16),
        Text('发音', style: theme.textTheme.titleMedium),
        const SizedBox(height: 8),
        Card(
          child: ListTile(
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
        ),
        const SizedBox(height: 16),
        Text('备份', style: theme.textTheme.titleMedium),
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
        const SizedBox(height: 16),
        Text('词典', style: theme.textTheme.titleMedium),
        const SizedBox(height: 8),
        Card(
          child: ListTile(
            leading: const Icon(Icons.menu_book_outlined),
            title: const Text('导入离线词典'),
            subtitle: const Text('支持星际词典 tar.bz2/.ifo、dictd .index、ZIM、纯文本'),
            onTap: _importDictionary,
          ),
        ),
        const SizedBox(height: 16),
        Text('测试', style: theme.textTheme.titleMedium),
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

  /// 导入离线词典：解析在后台 isolate，入库后打印样例。
  Future<void> _importDictionary() async {
    if (kIsWeb) {
      _toast('网页版请在桌面/手机端导入文件');
      return;
    }
    final f = await FilePicker.pickFile(type: FileType.any);
    if (f == null || f.path == null) return;
    final path = f.path!;
    final isTarBz = path.endsWith('.tar.bz2') || path.endsWith('.tbz2');
    final extractDir = isTarBz ? await DefaultFileIO().dictsDir() : null;

    // 解析放后台 isolate，弹窗期间 UI 保持可响应
    _showImportDialog();
    DictImportResult res;
    try {
      res = await Isolate.run(() => parseDictionaryFile(path, extractDir));
    } catch (e) {
      if (mounted) Navigator.of(context, rootNavigator: true).pop();
      _toast('导入失败：$e');
      return;
    }
    if (mounted) Navigator.of(context, rootNavigator: true).pop();
    // 入库：批量事务在原生线程执行
    await Db.instance.saveDictEntries(res.entries);
    if (!isTarBz) await DefaultFileIO().copyToDicts(path);
    await _printDictSamples();
    _toast('词典导入成功，共 ${res.count} 条，已入库');
  }

  void _showImportDialog() {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => const AlertDialog(
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(),
            SizedBox(height: 16),
            Text('正在导入词典…'),
          ],
        ),
      ),
    );
  }

  /// 打印几条词典样例，方便检查词条结构。
  Future<void> _printDictSamples() async {
    final samples = await Db.instance.sampleDictEntries(5);
    debugPrint('===== 词典样例（前 5 条）=====');
    for (final s in samples) {
      final def = s['definition']!.replaceAll('\n', ' ⏎ ');
      debugPrint('${s["term"]} => ${def.length > 80 ? "${def.substring(0, 80)}…" : def}');
    }
    debugPrint('===== 共 ${await Db.instance.dictEntryCount()} 条 =====');
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }
}
