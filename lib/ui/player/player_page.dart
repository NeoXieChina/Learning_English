import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../audio/continuous_player.dart';
import '../../audio/tts.dart';
import '../../data/db.dart';
import '../../data/models.dart';

/// 连续朗读页面：超大字号显示当前单词、进度显示。
/// 支持左右滑动/上一首下一首切换单词（仅定位，不自动播放），
/// 菜单可切换词书、选择起始单词。界面颜色跟随全局设置。
class PlayerPage extends StatefulWidget {
  const PlayerPage({super.key});

  @override
  State<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends State<PlayerPage> {
  List<Word> _words = [];
  int _index = 0;
  bool _playing = false;
  StreamSubscription<int>? _sub;
  List<Book> _books = [];
  int _bookId = -1;
  // 播放顺序：0 顺序循环 / 1 乱序循环 / 2 单次
  int _orderMode = 0;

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
    _books = await Db.instance.books();
    if (_books.isEmpty) {
      setState(() {
        _words = [];
        _bookId = -1;
      });
      return;
    }
    // 恢复上次朗读的词书；无效则用第一本
    var bookId = sp.getInt('playerBookId') ?? -1;
    if (_books.every((b) => b.id != bookId)) bookId = _books.first.id!;
    await _loadBook(bookId);
    // 预绑定系统 TTS 引擎，避免首次点播放时等待绑定
    unawaited(Tts.instance.warmUp());
  }

  Future<void> _loadBook(int bookId) async {
    final words = await Db.instance.wordsOfBook(bookId);
    setState(() {
      _bookId = bookId;
      _words = words;
      _index = 0;
    });
    final sp = await SharedPreferences.getInstance();
    await sp.setInt('playerBookId', bookId);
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
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(64, 44),
          padding: EdgeInsets.zero,
          // 黑底白字
          backgroundColor: const Color(0xFF213333),
          foregroundColor: Colors.white,
          side: BorderSide.none,
          textStyle: const TextStyle(
              fontSize: 15, fontWeight: FontWeight.w600, letterSpacing: 0),
        ),
        child: Text(label),
      );
    }

    return Row(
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
        quickButton('间隔${p.gapSeconds}秒',
            () => _setQuick(() => p.gapSeconds = (p.gapSeconds + 1) % 11)),
      ],
    );
  }

  /// 菜单：切换词书、选择起始单词
  Future<void> _showWordMenu() async {
    await showModalBottomSheet(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => SizedBox(
          height: MediaQuery.of(ctx).size.height * 0.65,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 12, 16, 4),
                child: Text('切换词书'),
              ),
              for (final b in _books)
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.menu_book_outlined),
                  title: Text(b.name),
                  trailing: _bookId == b.id ? const Icon(Icons.check) : null,
                  onTap: () async {
                    await _loadBook(b.id!);
                    setSheet(() {});
                  },
                ),
              const Divider(height: 1),
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 8, 16, 4),
                child: Text('选择起始单词'),
              ),
              Expanded(
                child: _words.isEmpty
                    ? const Center(child: Text('该词书暂无单词'))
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
            // 单词与释义：占满剩余空间，超长时可上下滚动
            Expanded(
              child: Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      // 占满整行宽度再居中，避免被长释义带偏成左对齐
                      SizedBox(
                        width: double.infinity,
                        child: Text(
                          w?.term ?? '暂无词库',
                          style: TextStyle(
                            fontSize: 64,
                            fontWeight: FontWeight.bold,
                            color: scheme.onSurface,
                          ),
                          textAlign: TextAlign.center,
                        ),
                      ),
                      const SizedBox(height: 16),
                      SizedBox(
                        width: double.infinity,
                        child: Text(
                          w?.definition ?? '',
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
              // 避开底部悬浮 tab 栏（60 高 + 12 间距）+ 系统手势条
              padding: EdgeInsets.only(
                  bottom: MediaQuery.paddingOf(context).bottom + 88),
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
                  // 菜单：切换词书、选择起始单词
                  IconButton(
                    icon: const Icon(Icons.menu_book_outlined, size: 28),
                    tooltip: '切换词书 / 选择起始单词',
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
              ]),
              SwitchListTile(
                title: const Text('循环播放'),
                subtitle: const Text('关闭时播完整个词表后暂停'),
                value: p.loop,
                onChanged: (v) {
                  p.loop = v;
                  setSheet(() {});
                },
              ),
              SwitchListTile(
                title: const Text('30 分钟后自动停止'),
                value: p.stopAfterMinutes == 30,
                onChanged: (v) {
                  p.stopAfterMinutes = v ? 30 : null;
                  setSheet(() {});
                },
              ),
              SwitchListTile(
                title: const Text('读完 50 词后自动停止'),
                value: p.stopAfterCount == 50,
                onChanged: (v) {
                  p.stopAfterCount = v ? 50 : null;
                  setSheet(() {});
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}
