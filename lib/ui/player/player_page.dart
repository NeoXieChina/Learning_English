import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../audio/continuous_player.dart';
import '../../audio/tts.dart';
import '../../data/db.dart';
import '../../data/dict_json.dart';
import '../../data/models.dart';

/// 连续朗读页面：超大字号显示当前单词、进度显示。
/// 支持左右滑动/上一首下一首切换单词（仅定位，不自动播放），
/// 菜单可切换词书、选择起始单词。界面颜色跟随全局设置。
class PlayerPage extends StatefulWidget {
  const PlayerPage({super.key, required this.bottomGap});

  /// 悬浮 tab 栏让出的底部高度（由 HomeShell 计算传入）
  final double bottomGap;

  @override
  State<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends State<PlayerPage> {
  List<Word> _words = [];
  // 结构化词典补全：音标与带词性的中文释义（term 小写 -> 内容）
  final Map<String, String> _dictDefs = {};
  final Map<String, String> _phonetics = {};
  int _index = 0;
  bool _playing = false;
  StreamSubscription<int>? _sub;
  List<Book> _books = [];
  // 播放顺序：0 顺序循环 / 1 乱序循环 / 2 单次
  int _orderMode = 0;
  // 朗读范围：词书（null = 全部词书）+ 阶段（null = 全部阶段）
  int? _bookScopeId;
  int? _stage;
  // 朗读排序：0 字母升序 / 1 字母降序 / 2 乱序
  int _readSort = 0;

  /// 阶段名（下标与单词 box 对应，6 = 长期记忆）。
  static const _stageNames = [
    '新词',
    '1天复习',
    '2天复习',
    '4天复习',
    '8天复习',
    '16天复习',
    '长期记忆',
  ];

  @override
  void initState() {
    super.initState();
    _load();
    _sub = ContinuousPlayer.instance.progress.listen((i) {
      if (!mounted) return;
      setState(() {
        _playing = i >= 0;
        if (i >= 0) _index = i;
      });
    });
  }

  Future<void> _load() async {
    final sp = await SharedPreferences.getInstance();
    _orderMode = sp.getInt('playerOrderMode') ?? 0;
    final p = ContinuousPlayer.instance;
    p.mode = sp.getInt('playerMode') ?? p.mode;
    p.repeatsPerWord = sp.getInt('playerRepeats') ?? p.repeatsPerWord;
    p.gapSeconds = sp.getInt('playerGap') ?? p.gapSeconds;
    p.loop = sp.getBool('playerLoop') ?? p.loop;
    _books = (await Db.instance.books()).where((b) => b.fixed != 1).toList();
    await _reload();
    // 预绑定系统 TTS 引擎，避免首次点播放时等待绑定
    unawaited(Tts.instance.warmUp());
  }

  /// 按当前范围（词书/阶段）与朗读排序重载词表。
  /// [startIndex] 为起始位置下标，默认 0 = 范围内第一个。
  Future<void> _reload({int startIndex = 0}) async {
    final all = await Db.instance.allWords();
    var words = all
        .where((w) =>
            (_bookScopeId == null || w.bookId == _bookScopeId) &&
            (_stage == null || w.box.clamp(0, 6) == _stage))
        .toList();
    switch (_readSort) {
      case 0:
        words.sort((a, b) => a.term.compareTo(b.term));
      case 1:
        words.sort((a, b) => b.term.compareTo(a.term));
      case 2:
        words.shuffle();
    }
    if (!mounted) return;
    setState(() {
      _words = words;
      _index = words.isEmpty ? 0 : startIndex.clamp(0, words.length - 1);
    });
    // 结构化词典批量补全音标与带词性释义
    final entries =
        await StructuredDictionary.instance.lookupMany(words.map((w) => w.term));
    if (!mounted) return;
    for (final w in words) {
      final e = entries[w.term.toLowerCase()];
      if (e == null) continue;
      if (e.phonetic.isNotEmpty) _phonetics[w.term] = e.phonetic;
      final d = e.senses
          .map((s) =>
              s.pos.isNotEmpty ? '${s.pos} ${s.definition}' : s.definition)
          .where((t) => t.trim().isNotEmpty)
          .join(';');
      if (d.isNotEmpty) _dictDefs[w.term.toLowerCase()] = d;
    }
    if (!mounted) return;
    setState(() {});
  }

  @override
  void dispose() {
    _sub?.cancel();
    ContinuousPlayer.instance.stop();
    super.dispose();
  }

  /// 手动切换单词：正在播放时先停止，仅定位不自动播放
  void _switchTo(int index) {
    if (_words.isEmpty || index < 0 || index >= _words.length) return;
    if (_playing) ContinuousPlayer.instance.stop();
    setState(() => _index = index);
  }

  Future<void> _toggle() async {
    if (_playing) {
      // 不等待：立即置为停止状态，避免按钮连续点击时无响应
      ContinuousPlayer.instance.stop();
      return;
    }
    if (_words.isEmpty) return;
    // 播放列表：乱序模式下打乱副本，当前词放到队首
    final playWords = List<Word>.from(_words);
    var fromIndex = _index;
    if (_orderMode == 1) {
      playWords.shuffle();
      final current = playWords.removeAt(_index);
      playWords.insert(0, current);
      fromIndex = 0;
    }
    ContinuousPlayer.instance.loop = _orderMode != 2; // 单次不循环
    await ContinuousPlayer.instance.start(playWords, fromIndex: fromIndex);
  }

  /// 切换播放顺序：顺序循环 → 乱序循环 → 单次
  Future<void> _cycleOrder() async {
    setState(() => _orderMode = (_orderMode + 1) % 3);
    final sp = await SharedPreferences.getInstance();
    await sp.setInt('playerOrderMode', _orderMode);
    if (_playing) ContinuousPlayer.instance.stop();
  }

  /// 快捷设置：模式 / 每词重复 / 词间间隔 / 循环，点击即改并持久化。
  void _setQuick(VoidCallback update) {
    setState(update);
    final p = ContinuousPlayer.instance;
    unawaited(SharedPreferences.getInstance().then((sp) {
      sp.setInt('playerMode', p.mode);
      sp.setInt('playerRepeats', p.repeatsPerWord);
      sp.setInt('playerGap', p.gapSeconds);
      sp.setBool('playerLoop', p.loop);
    }));
  }

  Widget _quickSettings() {
    final p = ContinuousPlayer.instance;
    // 模式名统一三字宽（两字用加号补足），按钮大小不变
    const modeLabels = ['纯英文', '中+英', '英拼中'];
    const gap = SizedBox(width: 12);
    OutlinedButton quickButton(String label, VoidCallback onPressed) {
      return OutlinedButton(
        onPressed: onPressed,
        // 深色半透明底白字
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(64, 44),
          padding: EdgeInsets.zero,
          backgroundColor: Colors.black.withValues(alpha: 0.55),
          foregroundColor: Colors.white,
          side: BorderSide.none,
          textStyle: const TextStyle(
              fontSize: 15, fontWeight: FontWeight.w600, letterSpacing: 0),
        ),
        child: Text(label),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          quickButton(
              modeLabels[p.mode], () => _setQuick(() => p.mode = (p.mode + 1) % 3)),
          gap,
          quickButton(
              '×${p.repeatsPerWord}',
              () =>
                  _setQuick(() => p.repeatsPerWord = p.repeatsPerWord % 5 + 1)),
          gap,
          quickButton('隔${p.gapSeconds}秒',
              () => _setQuick(() => p.gapSeconds = (p.gapSeconds + 1) % 11)),
        ],
      ),
    );
  }

  /// 顶部选择菜单：词书 / 部分 / 朗读排序。
  Widget _scopeBar(ThemeData theme) {
    final bookName = _bookScopeId == null
        ? '全部词书'
        : (_books.where((b) => b.id == _bookScopeId).firstOrNull?.name ??
            '全部词书');
    final sortLabel = _readSort == 0
        ? '字母升序'
        : _readSort == 1
            ? '字母降序'
            : '乱序';
    Widget chip(IconData icon, String label, String value, VoidCallback onTap) {
      return Expanded(
        child: GestureDetector(
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerHighest
                  .withValues(alpha: 0.4),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Column(
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(icon, size: 13, color: theme.colorScheme.primary),
                    const SizedBox(width: 4),
                    Text(label,
                        style: TextStyle(
                            fontSize: 10,
                            color: theme.colorScheme.onSurfaceVariant)),
                  ],
                ),
                const SizedBox(height: 2),
                Text(value,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: theme.colorScheme.onSurface)),
              ],
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Row(
        children: [
          chip(Icons.menu_book_outlined, '词书', bookName, _pickBookScope),
          const SizedBox(width: 8),
          chip(Icons.filter_list, '部分',
              _stage == null ? '全部' : _stageNames[_stage!], _pickStage),
          const SizedBox(width: 8),
          chip(Icons.sort_by_alpha, '排序', sortLabel, _cycleReadSort),
        ],
      ),
    );
  }

  /// 循环切换朗读排序：字母升序 → 字母降序 → 乱序。
  Future<void> _cycleReadSort() async {
    setState(() => _readSort = (_readSort + 1) % 3);
    await _reload();
  }

  /// 菜单：选择开始位置。
  Future<void> _showWordMenu() async {
    await showModalBottomSheet(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => SizedBox(
          height: MediaQuery.of(ctx).size.height * 0.55,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 8, 16, 4),
                child: Text('选择开始位置（不选则从第一个开始）'),
              ),
              Expanded(
                child: _words.isEmpty
                    ? const Center(child: Text('暂无单词'))
                    : ListView.builder(
                        itemCount: _words.length,
                        itemBuilder: (ctx, i) => ListTile(
                          dense: true,
                          title: Text(_words[i].term),
                          subtitle: _words[i].definition.isEmpty
                              ? null
                              : Text(_words[i].definition,
                                  maxLines: 1, overflow: TextOverflow.ellipsis),
                          trailing: _index == i ? const Icon(Icons.check) : null,
                          onTap: () {
                            _switchTo(i);
                            setSheet(() {});
                          },
                        ),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 选择词书范围：全部词书或单个词书。
  Future<void> _pickBookScope() async {
    if (!mounted) return;
    final chosenId = await showModalBottomSheet<int>(
      context: context,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text('选择词书'),
            ),
            ListTile(
              leading: const Icon(Icons.all_inclusive),
              title: const Text('全部词书'),
              trailing: _bookScopeId == null ? const Icon(Icons.check) : null,
              onTap: () => Navigator.pop(ctx, -1),
            ),
            for (final b in _books)
              ListTile(
                title: Text(b.name),
                trailing: b.id == _bookScopeId ? const Icon(Icons.check) : null,
                onTap: () => Navigator.pop(ctx, b.id),
              ),
          ],
        ),
      ),
    );
    if (chosenId == null) return;
    setState(() => _bookScopeId = chosenId == -1 ? null : chosenId);
    await _reload();
  }

  /// 选择朗读部分：全部或某个艾宾浩斯阶段。
  Future<void> _pickStage() async {
    if (!mounted) return;
    final chosen = await showModalBottomSheet<int>(
      context: context,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text('选择朗读部分'),
            ),
            for (var i = -1; i < _stageNames.length; i++)
              ListTile(
                title: Text(i == -1 ? '全部' : _stageNames[i]),
                trailing: (_stage ?? -1) == i ? const Icon(Icons.check) : null,
                onTap: () => Navigator.pop(ctx, i),
              ),
          ],
        ),
      ),
    );
    if (chosen == null) return;
    setState(() => _stage = chosen == -1 ? null : chosen);
    await _reload();
  }

  @override
  Widget build(BuildContext context) {
    final w = _index < _words.length ? _words[_index] : null;
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('连续朗读'),
        // 背景与其他页面统一：透明标题栏，直接透出主题背景色
        backgroundColor: Colors.transparent,
        scrolledUnderElevation: 0,
        actions: [
          IconButton(
            icon: const Icon(Icons.settings_outlined),
            tooltip: '朗读设置',
            onPressed: () => _showSettings(context),
          ),
        ],
      ),
      body: GestureDetector(
        // 整个界面都可左右滑动切换单词（不限于文字区域）
        behavior: HitTestBehavior.opaque,
        onHorizontalDragEnd: (d) {
          final v = d.primaryVelocity ?? 0;
          if (v < -120) {
            _switchTo(_index + 1); // 左滑：下一个
          } else if (v > 120) {
            _switchTo(_index - 1); // 右滑：上一个
          }
        },
        child: Column(
          children: [
            // 顶部选择菜单：词书 / 部分 / 朗读排序
            _scopeBar(Theme.of(context)),
            // 单词与释义：占满剩余空间，超长时可上下滚动
            Expanded(
              child: Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      // 单词与音标、释义在所有朗读模式下都显示
                      // 单词一行显示：过长时自动缩小字号，不折行
                      SizedBox(
                        width: double.infinity,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            w?.term ?? '暂无词库',
                            maxLines: 1,
                            style: TextStyle(
                              fontSize: 64,
                              fontWeight: FontWeight.bold,
                              color: scheme.onSurface,
                            ),
                          ),
                        ),
                      ),
                      if (w != null && (_phonetics[w.term] ?? '').isNotEmpty) ...[
                        const SizedBox(height: 12),
                        Text(
                          '/${_phonetics[w.term]}/',
                          style: TextStyle(
                            fontSize: 18,
                            color: scheme.onSurfaceVariant,
                          ),
                          textAlign: TextAlign.center,
                        ),
                      ],
                      const SizedBox(height: 16),
                      // 纯英文模式不显示中文；中+英/拼读显示带词性释义
                      if (ContinuousPlayer.instance.mode != 0)
                        SizedBox(
                          width: double.infinity,
                          child: Text(
                            (w != null
                                    ? _dictDefs[w.term.toLowerCase()]
                                    : null) ??
                                w?.definition ??
                                '',
                            style: TextStyle(
                              fontSize: 16,
                              color: scheme.onSurface.withValues(alpha: 0.9),
                            ),
                            textAlign: TextAlign.left,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            // 进度与播放控制：固定在底部
            Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: Text(
                _words.isEmpty ? '' : '${_index + 1} / ${_words.length}',
                style: TextStyle(fontSize: 18, color: scheme.onSurfaceVariant),
              ),
            ),
            // 快捷设置：模式 / 每词重复 / 词间间隔 / 循环，点一下就改
            _quickSettings(),
            Padding(
              // 避开底部悬浮 tab 栏（高度由 HomeShell 按手势条计算传入）
              padding: EdgeInsets.only(bottom: widget.bottomGap + 20),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  // 播放顺序：顺序循环 / 乱序循环 / 单次
                  IconButton(
                    icon: Icon(
                      _orderMode == 1
                          ? Icons.shuffle
                          : _orderMode == 2
                              ? Icons.looks_one_outlined
                              : Icons.repeat,
                      size: 28,
                    ),
                    tooltip: _orderMode == 1
                        ? '乱序循环'
                        : _orderMode == 2
                            ? '单次'
                            : '顺序循环',
                    onPressed: _cycleOrder,
                  ),
                  IconButton(
                    icon: const Icon(Icons.skip_previous, size: 40),
                    onPressed: () => _switchTo(_index - 1),
                  ),
                  const SizedBox(width: 24),
                  FloatingActionButton.large(
                    onPressed: _toggle,
                    child: Icon(_playing ? Icons.pause : Icons.play_arrow, size: 48),
                  ),
                  const SizedBox(width: 24),
                  IconButton(
                    icon: const Icon(Icons.skip_next, size: 40),
                    onPressed: () => _switchTo(_index + 1),
                  ),
                  const SizedBox(width: 8),
                  // 选择开始位置
                  IconButton(
                    icon: const Icon(Icons.menu_book_outlined, size: 28),
                    tooltip: '选择开始位置',
                    onPressed: _showWordMenu,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 时长显示：X小时Y分钟。
  String _fmtDuration(int minutes) {
    final h = minutes ~/ 60;
    final m = minutes % 60;
    if (h > 0 && m > 0) return '$h小时$m分钟';
    if (h > 0) return '$h小时';
    return '$m分钟';
  }

  /// 手动输入数字（用于超出滑条范围的值）。
  Future<void> _askNumber(String title, int current, ValueChanged<int> onSet) async {
    final ctrl = TextEditingController(text: '$current');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(border: OutlineInputBorder()),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('确定')),
        ],
      ),
    );
    if (ok != true) return;
    final v = int.tryParse(ctrl.text) ?? current;
    onSet(v);
  }

  Future<void> _showSettings(BuildContext context) async {
    final p = ContinuousPlayer.instance;
    await showModalBottomSheet(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => Padding(
          // 底部留出安全区距离，避免内容贴到手势条
          padding: EdgeInsets.fromLTRB(
              16, 16, 16, 16 + MediaQuery.of(ctx).padding.bottom),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('朗读模式'),
              SegmentedButton<int>(
                segments: const [
                  ButtonSegment(value: 0, label: Text('纯英文')),
                  ButtonSegment(value: 1, label: Text('中+英')),
                  ButtonSegment(value: 2, label: Text('中+英+拼读')),
                ],
                selected: {p.mode},
                onSelectionChanged: (m) {
                  p.mode = m.first;
                  setSheet(() {});
                },
              ),
              const SizedBox(height: 12),
              Row(children: [
                const Text('每词重复'),
                Expanded(
                  child: Slider(
                    value: p.repeatsPerWord.toDouble(),
                    min: 1,
                    max: 5,
                    divisions: 4,
                    label: '${p.repeatsPerWord}',
                    onChanged: (v) {
                      p.repeatsPerWord = v.toInt();
                      setSheet(() {});
                    },
                  ),
                ),
              ]),
              Row(children: [
                const Text('词间间隔'),
                Expanded(
                  child: Slider(
                    value: p.gapSeconds.toDouble(),
                    min: 0,
                    max: 10,
                    divisions: 10,
                    label: '${p.gapSeconds}秒',
                    onChanged: (v) {
                      p.gapSeconds = v.toInt();
                      setSheet(() {});
                    },
                  ),
                ),
                // 手动输入更大的间隔
                IconButton(
                  icon: const Icon(Icons.edit_outlined, size: 20),
                  tooltip: '手动输入',
                  onPressed: () => _askNumber('词间间隔（秒）', p.gapSeconds,
                      (v) {
                    p.gapSeconds = v;
                    setSheet(() {});
                  }),
                ),
              ]),
              // 时长停止：时间选择器（0:00 = 不启用）
              Row(children: [
                const Text('时长停止'),
                const Spacer(),
                TextButton.icon(
                  onPressed: () async {
                    final cur = p.stopAfterMinutes ?? 0;
                    final t = await showTimePicker(
                      context: context,
                      initialTime: TimeOfDay(hour: cur ~/ 60, minute: cur % 60),
                    );
                    if (t == null) return;
                    final minutes = t.hour * 60 + t.minute;
                    p.stopAfterMinutes = minutes == 0 ? null : minutes;
                    setSheet(() {});
                  },
                  icon: const Icon(Icons.timer_outlined),
                  label: Text(p.stopAfterMinutes == null
                      ? '不启用'
                      : _fmtDuration(p.stopAfterMinutes!)),
                ),
              ]),
              // 词数停止：滑条快速调 0-200，编辑图标可手动输入更多
              Row(children: [
                const Text('词数停止'),
                Expanded(
                  child: Slider(
                    value: (p.stopAfterCount ?? 0).toDouble(),
                    min: 0,
                    max: 200,
                    divisions: 20,
                    label: p.stopAfterCount == null
                        ? '不启用'
                        : '${p.stopAfterCount}词',
                    onChanged: (v) {
                      p.stopAfterCount = v.toInt() == 0 ? null : v.toInt();
                      setSheet(() {});
                    },
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.edit_outlined, size: 20),
                  tooltip: '手动输入',
                  onPressed: () => _askNumber('停止词数', p.stopAfterCount ?? 0,
                      (v) {
                    p.stopAfterCount = v == 0 ? null : v;
                    setSheet(() {});
                  }),
                ),
              ]),
            ],
          ),
        ),
      ),
    );
  }
}
