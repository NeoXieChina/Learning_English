import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_slidable/flutter_slidable.dart';
import 'package:material_ui/material_ui.dart';

import '../../audio/tts.dart';
import '../../controllers/app_state.dart';
import '../../data/db.dart';
import '../../data/dict_json.dart';
import '../../data/models.dart';
import '../../io/file_io.dart';
import '../widgets/responsive.dart';
import 'word_detail_page.dart';

/// 词书详情：查看/搜索单词；左滑编辑/删除；多选批量操作；排序与导出。
class BookDetailPage extends StatefulWidget {
  const BookDetailPage({super.key, required this.book});

  final Book book;

  @override
  State<BookDetailPage> createState() => _BookDetailPageState();
}

class _BookDetailPageState extends State<BookDetailPage> {
  List<Word> _words = [];
  String _query = '';
  bool _loaded = false;
  // 默认词典释义（term 小写 -> 内容），批量异步加载
  final Map<String, String> _dictDefs = {};

  // 懒加载扁平条目（字母头, 单词）与各字母的估算滚动偏移
  List<(String?, Word?)> _flatItems = [];
  final Map<String, double> _letterOffsets = {};

  // 排序：0 a-z正序 / 1 a-z逆序 / 2 添加时间正序 / 3 添加时间逆序 / 4 乱序
  int _sortMode = 0;
  int _shuffleSeed = 0;
  // 显示方式：0 词义 / 1 单词 / 2 单词+词义
  int _displayMode = 2;
  // 多选批量操作
  bool _selectMode = false;
  final Set<int> _selectedIds = {};
  Word? _detailWord; // 宽屏右侧栏当前展示的单词

  // 音标缓存（来自内置词典）：term → 音标
  final Map<String, String> _phonetics = {};

  int _stageTab = 0; // 当前阶段页签：对应 _stageNames 下标
  final ScrollController _listCtrl = ScrollController();
  final Map<String, GlobalKey> _letterKeys = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _listCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final words = await Db.instance.wordsOfBook(widget.book.id!);
    if (!mounted) return; // 页面已退出时丢弃结果，避免 setState after dispose
    setState(() {
      _words = words;
      _loaded = true;
    });
    // 从内置结构化词典批量补全音标与释义（一次批量查询）
    final entries =
        await StructuredDictionary.instance.lookupMany(words.map((w) => w.term));
    final missing = <String>[];
    for (final w in words) {
      final e = entries[w.term.toLowerCase()];
      if (e == null) {
        missing.add(w.term);
        continue;
      }
      final p = e.phonetic;
      if (p.isNotEmpty) _phonetics[w.term] = p;
      // 释义带词性：显示时「vt. 放弃; n. 放任」
      final d = e.senses
          .map((s) =>
              s.pos.isNotEmpty ? '${s.pos} ${s.definition}' : s.definition)
          .where((t) => t.trim().isNotEmpty)
          .join(';');
      if (d.isNotEmpty) _dictDefs[w.term.toLowerCase()] = d;
    }
    if (!mounted) return;
    // 输出词典中查不到释义的单词，便于排查数据覆盖
    if (missing.isNotEmpty) {
      debugPrint('词典未收录 ${missing.length} 个: ${missing.join(', ')}');
    }
    setState(() {});
  }

  // 过滤+排序结果缓存：仅在查询/排序/数据变化时重算（7500 词排序每次约 150ms）
  List<Word> _filteredCache = const [];
  Object? _filteredCacheKey;

  List<Word> get _filtered {
    final key = Object.hash(_query, _sortMode, _shuffleSeed, identityHashCode(_words));
    if (_filteredCacheKey == key) return _filteredCache;
    var list = _query.isEmpty
        ? List<Word>.from(_words)
        : _words
            .where((w) =>
                w.term.toLowerCase().contains(_query.toLowerCase()) ||
                w.definition.toLowerCase().contains(_query.toLowerCase()))
            .toList();
    switch (_sortMode) {
      case 0:
        list.sort((a, b) => a.term.compareTo(b.term));
      case 1:
        list.sort((a, b) => b.term.compareTo(a.term));
      case 2:
        list.sort((a, b) => a.createdAt.compareTo(b.createdAt));
      case 3:
        list.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      case 4:
        list.shuffle(Random(_shuffleSeed));
    }
    _filteredCacheKey = key;
    return _filteredCache = list;
  }

  // 排序方式的名称（与 _sortMode 索引对应）
  static const _sortTips = [
    'a-z 正序',
    'a-z 逆序',
    '添加时间正序',
    '添加时间逆序',
    '乱序',
  ];

  // 显示按钮的提示（随当前显示方式变化）
  String get _displayTip =>
      const ['词义', '单词', '单词+词义'][_displayMode];

  // 显示按钮的图标（随当前显示方式变化）
  IconData get _displayIcon => const [
    Icons.subject,
    Icons.text_fields,
    Icons.notes,
  ][_displayMode];

  Future<void> _deleteWord(Word w) async {
    final db = await Db.instance.database;
    await db.delete('words', where: 'id=?', whereArgs: [w.id]);
    await _load();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('已删除「${w.term}」'),
        action: SnackBarAction(
          label: '撤销',
          onPressed: () async {
            await Db.instance.addWord(w);
            if (context.mounted) await _load();
          },
        ),
      ),
    );
  }

  /// 手动添加单词到当前词书：释义由内置结构化词典自动补全。
  Future<void> _addWordManually() async {
    final term = await _askName('输入单词');
    if (term == null || term.trim().isEmpty) return;
    final word = term.trim().toLowerCase();

    final entry = await StructuredDictionary.instance.lookup(word);
    if (entry == null || entry.senses.isEmpty) {
      _toast('内置词典中查不到「$word」');
      return;
    }
    final sense = entry.senses.first;
    final ex = sense.examples.isEmpty ? null : sense.examples.first;
    await Db.instance.addWord(Word(
      bookId: widget.book.id!,
      term: word,
      definition: entry.plainDefinition,
      example: ex?.en ?? '',
      exampleCn: ex?.cn ?? '',
      createdAt: DateTime.now().millisecondsSinceEpoch,
    ));
    _toast('已添加「$word」并补全释义');
    await _load();
  }

  Future<String?> _askName(String title) async {
    final ctrl = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(controller: ctrl, autofocus: true),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, ctrl.text), child: const Text('确定')),
        ],
      ),
    );
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  /// 编辑单词：可改单词本身与释义。
  Future<void> _editWord(Word w) async {
    final termCtrl = TextEditingController(text: w.term);
    final defCtrl = TextEditingController(text: w.definition);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('编辑单词'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: termCtrl, decoration: const InputDecoration(labelText: '单词')),
          TextField(controller: defCtrl, decoration: const InputDecoration(labelText: '释义')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('保存')),
        ],
      ),
    );
    if (ok != true) return;
    final db = await Db.instance.database;
    await db.update('words',
        {'term': termCtrl.text.trim(), 'definition': defCtrl.text.trim()},
        where: 'id=?', whereArgs: [w.id]);
    await _load();
  }

  /// 多选删除/移动/复制到其他词书。
  Future<void> _batchAction(String action) async {
    if (_selectedIds.isEmpty) return;
    final books = await Db.instance.books();
    if (!mounted) return;
    Book? target;
    if (action != 'delete') {
      target = await showDialog<Book>(
        context: context,
        builder: (ctx) => SimpleDialog(
          title: Text(action == 'move' ? '移动到词书' : '复制到词书'),
          children: [
            for (final b in books.where((b) => b.id != widget.book.id))
              SimpleDialogOption(
                onPressed: () => Navigator.pop(ctx, b),
                child: Text(b.name),
              ),
          ],
        ),
      );
      if (target == null) return;
    }

    final selected = _words.where((w) => _selectedIds.contains(w.id)).toList();
    final db = await Db.instance.database;
    if (action == 'delete') {
      await db.delete('words',
          where: 'id IN (${List.filled(selected.length, '?').join(',')})',
          whereArgs: [for (final w in selected) w.id]);
    } else if (action == 'move') {
      await db.update('words', {'bookId': target!.id},
          where: 'id IN (${List.filled(selected.length, '?').join(',')})',
          whereArgs: [for (final w in selected) w.id]);
    } else {
      for (final w in selected) {
        await Db.instance.addWord(Word(
          bookId: target!.id!,
          term: w.term,
          definition: w.definition,
          example: w.example,
          exampleCn: w.exampleCn,
          createdAt: DateTime.now().millisecondsSinceEpoch,
        ));
      }
    }
    setState(() {
      _selectMode = false;
      _selectedIds.clear();
    });
    await _load();
    _toast('${action == 'delete' ? '已删除' : action == 'move' ? '已移动' : '已复制'} ${selected.length} 个单词');
  }

  /// 导出词书为 JSON 文件。
  Future<void> _exportBook() async {
    final json = const JsonEncoder.withIndent('  ').convert({
      'book': widget.book.name,
      'words': [
        for (final w in _words) {'term': w.term, 'definition': w.definition}
      ],
    });
    final docs = await DefaultFileIO().appSupportDir();
    final f = File('${docs.path}/${widget.book.name}_words.json');
    await f.writeAsString(json);
    _toast('已导出到 ${f.path}');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isCurrent = AppState.instance.currentBookId == widget.book.id;
    return Scaffold(
      appBar: AppBar(
        title: Text.rich(
          TextSpan(
            children: [
              TextSpan(text: widget.book.name),
              // 词数用小一号的字，避免标题过长显示不全
              if (!_selectMode)
                TextSpan(
                  text: '（共 ${_words.length} 词）',
                  style: const TextStyle(fontSize: 13),
                ),
            ],
          ),
          style: TextStyle(
            color: isCurrent && !_selectMode
                ? theme.colorScheme.primary
                : null,
          ),
        ),
        actions: _selectMode
            ? [
                IconButton(
                  icon: const Icon(Icons.select_all),
                  tooltip: '全选',
                  onPressed: () => setState(() =>
                      _selectedIds.addAll(_words.where((w) => w.id != null).map((w) => w.id!))),
                ),
                IconButton(
                  icon: const Icon(Icons.delete_outline),
                  tooltip: '删除所选',
                  onPressed: _selectedIds.isEmpty ? null : () => _batchAction('delete'),
                ),
                IconButton(
                  icon: const Icon(Icons.drive_file_move_outlined),
                  tooltip: '移动所选',
                  onPressed: _selectedIds.isEmpty ? null : () => _batchAction('move'),
                ),
                IconButton(
                  icon: const Icon(Icons.copy_outlined),
                  tooltip: '复制所选',
                  onPressed: _selectedIds.isEmpty ? null : () => _batchAction('copy'),
                ),
                IconButton(
                  icon: const Icon(Icons.close),
                  tooltip: '退出多选',
                  onPressed: () => setState(() {
                    _selectMode = false;
                    _selectedIds.clear();
                  }),
                ),
              ]
            : [
                PopupMenuButton<String>(
                  tooltip: '排序',
                  icon: const Icon(Icons.sort_by_alpha),
                  onSelected: (v) {
                    if (v == 'shuffle') {
                      _shuffleSeed = Random().nextInt(1 << 30);
                    }
                    setState(() => _sortMode = const [
                          'sort_asc',
                          'sort_desc',
                          'time_asc',
                          'time_desc',
                          'shuffle'
                        ].indexOf(v));
                  },
                  itemBuilder: (ctx) => [
                    for (var i = 0; i < _sortTips.length; i++)
                      CheckedPopupMenuItem(
                        value: const [
                          'sort_asc',
                          'sort_desc',
                          'time_asc',
                          'time_desc',
                          'shuffle'
                        ][i],
                        checked: _sortMode == i,
                        child: Text(_sortTips[i]),
                      ),
                  ],
                ),
                IconButton(
                  icon: const Icon(Icons.file_upload_outlined),
                  tooltip: '导出词书',
                  onPressed: _exportBook,
                ),
                IconButton(
                  icon: Icon(_displayIcon),
                  tooltip: '显示：$_displayTip',
                  onPressed: () =>
                      setState(() => _displayMode = (_displayMode + 1) % 3),
                ),
              ],
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: _addWordManually,
        child: const Icon(Icons.add),
      ),
      body: _bodyContent(context),
    );
  }

  /// 宽屏（≥840）：左侧单词列表 + 右侧单词详情；窄屏仅列表，点击跳转详情页。
  Widget _bodyContent(BuildContext context) {
    final theme = Theme.of(context);
    if (!Responsive.isWide(context)) return _listPane(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(width: 400, child: _listPane(context)),
        const VerticalDivider(width: 1),
        Expanded(
          child: _detailWord == null
              ? Center(
                  child: Text('点击左侧单词查看详情',
                      style: theme.textTheme.titleMedium))
              : WordDetailView(
                  key: ValueKey(_detailWord!.id ?? _detailWord!.term),
                  word: _detailWord!,
                ),
        ),
      ],
    );
  }

  Widget _listPane(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: TextField(
              onChanged: (v) => setState(() => _query = v),
              decoration: InputDecoration(
                hintText: '搜索单词或释义',
                prefixIcon: const Icon(Icons.search),
                isDense: true,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
              ),
            ),
          ),
          Expanded(
            child: !_loaded
                ? const Center(child: CircularProgressIndicator())
                : _filtered.isEmpty
                    ? Center(
                        child: Text(_query.isEmpty ? '词书里还没有单词' : '没有匹配的单词',
                            style: theme.textTheme.titleMedium))
                    : _buildTabbedList(theme),
          ),
        ],
      );
  }

  static const _stageNames = [
    '新词',
    '1天复习',
    '2天复习',
    '4天复习',
    '8天复习',
    '16天复习',
    '长期记忆',
  ];

  int _stageOf(Word w) => w.box.clamp(0, _stageNames.length - 1);

  String _letterOf(Word w) {
    final t = w.term.toUpperCase();
    if (t.isEmpty) return '#';
    final c = t[0];
    return RegExp(r'[A-Z]').hasMatch(c) ? c : '#';
  }

  /// 阶段页签 + 按首字母分节的单词列表 + 右侧跳转条。
  Widget _buildTabbedList(ThemeData theme) {
    _letterKeys.clear();
    final words = [for (final w in _filtered) if (_stageOf(w) == _stageTab) w];
    // 按首字母分节（保持当前排序）
    final sections = <String, List<Word>>{};
    for (final w in words) {
      sections.putIfAbsent(_letterOf(w), () => []).add(w);
    }
    final letters = sections.keys.toList();

    // 扁平化条目（字母头 + 单词），并估算各字母条目的滚动偏移（懒加载跳转用）
    _flatItems = [
      for (final letter in letters) ...[
        (letter, null),
        ...[for (final w in sections[letter]!) (null, w)],
      ],
    ];
    var acc = 0.0;
    _letterOffsets.clear();
    for (final (letter, _) in _flatItems) {
      if (letter != null) _letterOffsets[letter] = acc;
      acc += letter != null ? 34.0 : 80.0;
    }

    return Column(
      children: [
        // 阶段页签
        SizedBox(
          height: 44,
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              for (var i = 0; i < _stageNames.length; i++)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text(_stageNames[i]),
                    selected: _stageTab == i,
                    onSelected: (_) => setState(() => _stageTab = i),
                  ),
                ),
            ],
          ),
        ),
        Expanded(
          child: words.isEmpty
              ? Center(
                  child: Text('该阶段暂无单词',
                      style: theme.textTheme.titleMedium))
              : Stack(
                  children: [
                    ListView.builder(
                      controller: _listCtrl,
                      padding: EdgeInsets.fromLTRB(
                          16,
                          8,
                          16,
                          16 + MediaQuery.paddingOf(context).bottom + 56),
                      itemCount: _flatItems.length,
                      // 大列表优化：关闭自动保活，减少子项开销
                      addAutomaticKeepAlives: false,
                      itemBuilder: (context, i) {
                        final (letter, w) = _flatItems[i];
                        if (letter != null) {
                          return Padding(
                            key: _letterKeys[letter] ??= GlobalKey(),
                            padding: const EdgeInsets.fromLTRB(4, 8, 4, 4),
                            child: Text(letter,
                                style: TextStyle(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 14,
                                    color: theme.colorScheme.primary)),
                          );
                        }
                        // 重绘边界：单词卡片重绘时不影响列表其他部分
                        return RepaintBoundary(
                          child: _wordTile(theme, w!),
                        );
                      },
                    ),
                    // 右侧首字母固定跳转条
                    Positioned(
                      right: 0,
                      top: 0,
                      bottom: 0,
                      child: _indexBar(letters),
                    ),
                  ],
                ),
        ),
      ],
    );
  }

  /// 右侧字母跳转条：点按字母滚动到对应分组。
  Widget _indexBar(List<String> letters) {
    return Padding(
      padding: const EdgeInsets.only(right: 2),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          for (final l in letters)
            GestureDetector(
              onTap: () {
                final ctx = _letterKeys[l]?.currentContext;
                if (ctx != null) {
                  Scrollable.ensureVisible(ctx,
                      duration: const Duration(milliseconds: 250));
                  return;
                }
                // 懒加载未构建该分组：先按估算偏移跳过去，目标构建后再精确校正
                final off = _letterOffsets[l];
                if (off != null && _listCtrl.hasClients) {
                  _listCtrl.jumpTo(
                      off.clamp(0.0, _listCtrl.position.maxScrollExtent));
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    final c = _letterKeys[l]?.currentContext;
                    if (c != null) {
                      Scrollable.ensureVisible(c,
                          duration: const Duration(milliseconds: 250));
                    }
                  });
                }
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                child: Text(l,
                    style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                        color: Theme.of(context).colorScheme.primary)),
              ),
            ),
        ],
      ),
    );
  }

  Widget _wordTile(ThemeData theme, Word w) {
    final ph = _phonetics[w.term];
    return Slidable(
      key: ValueKey(w.id ?? w.term),
      // 向左滑出编辑/删除按钮
      endActionPane: ActionPane(
        motion: const BehindMotion(),
        children: [
          SlidableAction(
            onPressed: (_) => _editWord(w),
            icon: Icons.edit_outlined,
            label: '编辑',
            backgroundColor: Colors.blue,
          ),
          SlidableAction(
            onPressed: (_) => _deleteWord(w),
            icon: Icons.delete_outline,
            label: '删除',
            backgroundColor: Colors.red,
          ),
        ],
      ),
      child: Card(
        child: ListTile(
          leading: _selectMode
              ? Checkbox(
                  value: _selectedIds.contains(w.id),
                  onChanged: (v) => setState(() => v == true
                      ? _selectedIds.add(w.id!)
                      : _selectedIds.remove(w.id!)),
                )
              : null,
          title: _displayMode == 0
              ? Text(() {
                  final d = _dictDefs[w.term.toLowerCase()] ?? w.definition;
                  return d.isEmpty ? '（无释义）' : d;
                }(),
                  maxLines: 2, overflow: TextOverflow.ellipsis)
              : _displayMode == 2
                  ? Row(
                      crossAxisAlignment: CrossAxisAlignment.baseline,
                      textBaseline: TextBaseline.alphabetic,
                      children: [
                        Expanded(
                          child: Text(w.term,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontSize: 22,
                                  fontWeight: FontWeight.w600)),
                        ),
                        if (ph != null) ...[
                          const SizedBox(width: 8),
                          Text('/$ph/',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  fontSize: 13,
                                  fontStyle: FontStyle.italic,
                                  color: theme.colorScheme.onSurfaceVariant)),
                        ],
                      ],
                    )
                  : Text(w.term,
                      style: const TextStyle(
                          fontSize: 22, fontWeight: FontWeight.w600)),
          subtitle: _displayMode == 0
              ? null
              : _displayMode == 2
                  ? (() {
                      final d =
                          _dictDefs[w.term.toLowerCase()] ?? w.definition;
                      return d.isEmpty
                          ? null
                          : Text(d,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  fontSize: 14,
                                  color:
                                      theme.colorScheme.onSurfaceVariant));
                    })()
                  : (ph == null
                      ? null
                      : Text('/$ph/',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontStyle: FontStyle.italic))),
          trailing: IconButton(
            icon: const Icon(Icons.volume_up_outlined),
            tooltip: '朗读',
            onPressed: () => Tts.instance.speak(w.term),
          ),
          onTap: () {
            if (Responsive.isWide(context)) {
              setState(() => _detailWord = w);
              return;
            }
            Navigator.of(context)
                .push(MaterialPageRoute(
              builder: (_) => WordDetailPage(word: w, showAddToBook: false),
            ))
                .then((_) => _load());
          },
          // 长按单词进入多选模式，并选中该词
          onLongPress: () => setState(() {
            _selectMode = true;
            if (w.id != null) _selectedIds.add(w.id!);
          }),
        ),
      ),
    );
  }
}
