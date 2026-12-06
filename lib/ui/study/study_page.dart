import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../audio/tts.dart';
import '../../controllers/app_state.dart';
import '../../data/db.dart';
import '../../data/dict_json.dart';
import '../../data/models.dart';
import '../../data/online_dict.dart';
import '../../data/srs.dart' show qualityFromBool;
import '../widgets/responsive.dart';

/// 学习页：启动即进入。三种模式自由切换：翻卡 / 四选一 / 拼写。
class StudyPage extends StatefulWidget {
  const StudyPage({super.key, required this.bottomGap});

  /// 悬浮 tab 栏让出的底部高度（由 HomeShell 计算传入）
  final double bottomGap;

  @override
  State<StudyPage> createState() => _StudyPageState();
}

class _StudyPageState extends State<StudyPage> with TickerProviderStateMixin {
  StudySession? _session;
  int _forwardCount = 0; // 向前（记得）次数：进度条只统计向前
  int? _bookScopeId; // null = 全部词书
  int? _stage; // null = 全部阶段；0-6 对应艾宾浩斯阶段
  String? _startError; // 启动失败原因，非空时页面显示错误而不是空白
  // 默认词典释义缓存（term 小写 -> 内容），查不到时回退词库自带释义
  final Map<String, String> _dictDefs = {};
  bool _loading = true;
  int _mode = 0;
  int _bookId = -1;
  String _bookName = '';

  // 翻卡状态
  bool _flipped = false;
  // 翻转动画：一张卡连续转 180°，90° 处切换正反面
  late final AnimationController _flipCtrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 500),
  );
  // 滑动飞出动画：左/右滑切卡时卡片飞出屏幕
  late final AnimationController _slideCtrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 250),
  );
  // 手指拖拽的横向偏移（跟手），正=右滑，负=左滑
  double _dragX = 0;
  // 飞出方向：1 右滑记得，-1 左滑忘了
  int _slideDir = 1;
  // 防重入：上一次提交/切卡未完成前忽略新的滑动与自评
  bool _advancing = false;
  // 选择题状态
  List<_QuizQ?> _quizQs = [];
  // 选择题出题方向：false 根据释义选单词 / true 根据单词选释义
  bool _quizTermFirst = false;
  // 听写模式是否显示释义提示（可通过卡片上的开关切换）
  bool _spellShowDef = true;
  int? _picked;
  // 拼写状态
  final _spellCtrl = TextEditingController();
  bool _spellRevealed = false;

  @override
  void initState() {
    super.initState();
    _mode = AppState.instance.studyModeIndex;
    _start();
  }

  Future<void> _start({bool ignoreLimits = false}) async {
    setState(() {
      _loading = true;
      _startError = null;
    });
    try {
      final books = await Db.instance.books();
      if (books.isEmpty) {
        setState(() => _loading = false);
        return;
      }
      var bookId = AppState.instance.currentBookId;
      if (books.every((b) => b.id != bookId)) {
        bookId = books.first.id!;
      }
      _bookId = bookId;
      _bookName = books.firstWhere((b) => b.id == bookId).name;
      var session =
          await buildSession(bookId: _bookScopeId, stage: _stage, ignoreLimits: ignoreLimits);
      // 所选部分没有内容时，询问是否跳到最近的未学完部分
      if (session == null && !ignoreLimits) {
        final alt = await _nearestUnfinishedStage();
        if (alt != null && alt != _stage) {
          if (!mounted) return;
          final go = await showDialog<bool>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: const Text('所选部分已完成'),
              content: Text('是否切换到「${_stageNames[alt]}」继续学习？'),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(ctx, false),
                    child: const Text('留在当前')),
                FilledButton(
                    onPressed: () => Navigator.pop(ctx, true),
                    child: const Text('切换过去')),
              ],
            ),
          );
          if (go == true) {
            setState(() => _stage = alt);
            session = await buildSession(bookId: _bookScopeId, stage: alt, ignoreLimits: ignoreLimits);
          }
        }
      }
      // 默认词典释义：批量按需查询（词典已合并进详解，直接用结构化词典）
      final terms = session?.words.map((w) => w.term).toList() ?? const <String>[];
      for (final t in terms) {
        if (_dictDefs.containsKey(t.toLowerCase())) continue;
        final entry = await StructuredDictionary.instance.lookup(t);
        // 释义带词性：显示时「vt. 放弃; n. 放任」
        var d = entry?.senses
            .map((s) =>
                s.pos.isNotEmpty ? '${s.pos} ${s.definition}' : s.definition)
            .where((x) => x.trim().isNotEmpty)
            .join(';');
        // 本地词典无释义：在线补全并入库，之后本地直接命中
        if (d == null || d.isEmpty) {
          d = await OnlineDictionary.instance.lookupAndStore(t);
        }
        if (d != null && d.isNotEmpty) _dictDefs[t.toLowerCase()] = d;
      }
      // 释义加载完成后再出题，避免词条因缺释义而被判为“暂无选择题数据”
      _quizQs = session == null ? [] : await _buildQuiz(session);
      // 复位翻转动画，避免停在背面状态
      _flipCtrl
        ..stop()
        ..value = 0;
      setState(() {
        _session = session;
        _forwardCount = 0;
        _loading = false;
        _flipped = false;
        _picked = null;
        _spellRevealed = false;
        _spellCtrl.clear();
      });
    } catch (e) {
      debugPrint('study _start error: $e');
      if (!mounted) return;
      setState(() {
        _loading = false;
        _startError = '$e';
      });
    }
  }

  /// 点词书名：弹出词书列表切换学习词书。
  Future<void> _pickBook() async {
    final books = await Db.instance.books();
    if (!mounted) return;
    final chosen = await showModalBottomSheet<Book>(
      context: context,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const Padding(padding: EdgeInsets.all(16), child: Text('选择词书')),
            for (final b in books)
              ListTile(
                title: Text(b.name),
                trailing: b.id == _bookId ? const Icon(Icons.check) : null,
                onTap: () => Navigator.pop(ctx, b),
              ),
          ],
        ),
      ),
    );
    if (chosen == null || chosen.id == null) return;
    if (chosen.id == -1) {
      _bookScopeId = null;
      _bookName = '全部词书';
    } else {
      _bookScopeId = chosen.id;
      AppState.instance.currentBookId = chosen.id!;
      await AppState.instance.save();
      _bookName = chosen.name;
    }
    await _start();
  }

  /// 点学习部分：弹出阶段列表（含「全部」）。
  Future<void> _pickStage() async {
    final chosen = await showModalBottomSheet<int>(
      context: context,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text('选择学习部分'),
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
    await _start();
  }

  /// 找距离当前阶段最近的、还有未学完内容的阶段（环形搜索）。
  Future<int?> _nearestUnfinishedStage() async {
    final end = AppState.instance.endOfTodayMs();
    final due = await Db.instance.dueWordsAll(end);
    final newWords = await Db.instance.newWordsAll();
    bool inScope(Word w) => _bookScopeId == null || w.bookId == _bookScopeId;
    int count(int stage) {
      if (stage == 0) {
        return newWords.where(inScope).where((w) => w.box == 0).length;
      }
      return due
          .where(inScope)
          .where((w) => w.box.clamp(0, 6) == stage)
          .length;
    }

    final cur = _stage ?? 0;
    for (var off = 1; off <= _stageNames.length; off++) {
      final s = (cur + off) % _stageNames.length;
      if (count(s) > 0) return s;
    }
    return null;
  }

  /// 艾宾浩斯阶段名（下标与单词 box 对应，6 = 长期记忆）。
  static const _stageNames = [
    '新词',
    '1天复习',
    '2天复习',
    '4天复习',
    '8天复习',
    '16天复习',
    '长期记忆',
  ];

  /// 切换出题方向后重新生成选择题（保持当前单词序号不变）
  Future<void> _rebuildQuiz() async {
    final s = _session;
    if (s == null) return;
    setState(() => _quizTermFirst = !_quizTermFirst);
    _quizQs = await _buildQuiz(s);
    setState(() {});
  }

  /// 词条释义：优先默认词典内容，回退词库自带释义
  String _defOf(Word w) => _dictDefs[w.term.toLowerCase()] ?? w.definition;

  /// 生成选择题：根据释义选单词 / 根据单词选释义，两种方向随机；
  /// 干扰项取词典中同首字母的相似词，不足时回退词书内其它词。
  /// 无释义数据的词条返回 null 占位，页面上提供跳过，保证序号对齐。
  Future<List<_QuizQ?>> _buildQuiz(StudySession s) async {
    final qs = <_QuizQ?>[];
    final skipped = <String>[];
    final pool = s.words.map((w) => w.term).toSet().toList();
    for (final w in s.words) {
      final def = _defOf(w);
      if (def.isEmpty) {
        skipped.add(w.term);
        qs.add(null);
        continue;
      }
      final dirTermFirst = _quizTermFirst; // 出题方向由页签切换控制
      final correct = dirTermFirst ? def : w.term;
      // 干扰项：优先取词典中同首字母的相似词，不足时回退词书内其它词
      final distract = <String>[];
      for (final (t, d) in await Db.instance.similarDictEntries(w.term, count: 12)) {
        final opt = dirTermFirst ? d : t;
        if (opt.isEmpty || opt == correct || distract.contains(opt)) continue;
        distract.add(opt);
        if (distract.length >= 3) break;
      }
      if (distract.length < 3) {
        final fallback = pool.where((t) => t != w.term).toList()..shuffle();
        for (final t in fallback) {
          final opt = dirTermFirst
              ? _defOf(s.words.firstWhere((x) => x.term == t))
              : t;
          if (opt.isEmpty || opt == correct || distract.contains(opt)) continue;
          distract.add(opt);
          if (distract.length >= 3) break;
        }
      }
      final opts = <String>[correct];
      for (final t in distract) {
        if (t != correct && opts.length < 4) opts.add(t);
      }
      while (opts.length < 4) {
        opts.add('—');
      }
      opts.shuffle();
      qs.add(_QuizQ(
          dirTermFirst ? w.term : def, opts, opts.indexOf(correct), dirTermFirst));
    }
    if (skipped.isNotEmpty) {
      debugPrint('[study] quiz 跳过无释义词条 ${skipped.length} 个: ${skipped.join(', ')}');
    }
    return qs;
  }

  Future<void> _grade(bool correct) async {
    final s = _session!;
    if (!correct) _forwardCount++;
    await submitReview(
      s.current,
      isNew: s.currentIsNew,
      quality: qualityFromBool(correct),
    );
  }

  Future<void> _nextCard(int quality) async {
    if (_advancing) return; // 防重入：避免连续滑动跳过多张卡
    _advancing = true;
    final s = _session!;
    try {
      await submitReview(s.current, isNew: s.currentIsNew, quality: quality);
      // 忘了（quality<3）= 卡片从左边出去，计入进度；记得不计
      if (quality < 3) _forwardCount++;
      s.advance();
      // 复位翻转动画，让下一张从正面开始
      _flipCtrl
        ..stop()
        ..value = 0;
      setState(() {
        _flipped = false;
        _picked = null;
        _spellRevealed = false;
        _spellCtrl.clear();
      });
      if (s.done) await _start();
    } finally {
      _advancing = false;
    }
  }

  void _switchMode(int m) {
    setState(() => _mode = m);
    AppState.instance.studyModeIndex = m;
    AppState.instance.save();
  }

  /// 翻面：整卡 3D 旋转 180°，在 90° 处切换正反面内容
  void _flip() {
    if (_flipCtrl.isAnimating) return;
    if (_flipped) {
      // 翻回正面：角度从 180° 转回 0°
      setState(() => _flipped = false);
      _flipCtrl.reverse();
    } else {
      setState(() => _flipped = true);
      _flipCtrl.forward(from: 0);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('学习'),
      backgroundColor: Colors.transparent,
      scrolledUnderElevation: 0,
    ),
    body: _body(context),
  );

  Widget _body(BuildContext context) {
    final theme = Theme.of(context);
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_startError != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('启动出错：$_startError',
                textAlign: TextAlign.center,
                style: TextStyle(color: theme.colorScheme.error)),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: () => _start(ignoreLimits: _stage != null || _bookScopeId != null),
              child: const Text('重试'),
            ),
          ],
        ),
      );
    }
    if (_bookId == -1) {
      return Center(
        child: Text('还没有词书，去「词书」页导入一个吧', style: theme.textTheme.titleMedium),
      );
    }
    final s = _session;
    if (s == null || s.done) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.emoji_events_outlined,
              size: 64,
              color: theme.colorScheme.primary,
            ),
            const SizedBox(height: 12),
            const Text('今日已完成，休息一下', style: TextStyle(fontSize: 22)),
            const SizedBox(height: 8),
            Text('新词与复习都安排完了，明天见', style: theme.textTheme.bodyMedium),
            const SizedBox(height: 24),
            // 学完后仍可切换词书，或重开本轮（不限每日上限）继续练习
            FilledButton.icon(
              onPressed: _pickBook,
              icon: const Icon(Icons.swap_horiz),
              label: const Text('切换词书'),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: () => _start(ignoreLimits: true),
              icon: const Icon(Icons.restart_alt),
              label: const Text('重开本轮（不限上限）'),
            ),
          ],
        ),
      );
    }

    // 底部避让毛玻璃导航栏（高度由 HomeShell 计算传入）
    return Padding(
      padding: EdgeInsets.only(bottom: widget.bottomGap),
      child: Column(
      children: [
        // 浏览器式进度条：贴顶通栏细条
        LinearProgressIndicator(
            value: s.total == 0 ? 0 : _forwardCount / s.total,
            minHeight: 3,
            backgroundColor: theme.colorScheme.surfaceContainerHighest
                .withValues(alpha: 0.5),
          ),
          // 词书与进度信息，右侧为模式图标（翻卡/选择/拼写）+ 学习/复习切换
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
            child: Row(
              children: [
                // 点词书名弹出词书列表切换
                GestureDetector(
                  onTap: _pickBook,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(_bookName, style: theme.textTheme.bodySmall),
                      const Icon(Icons.keyboard_arrow_down, size: 16),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '${s.index + 1}/${s.total}  ${_stage == null ? "全部" : _stageNames[_stage!]}',
                    style: theme.textTheme.bodySmall,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                // 学习部分（阶段）选择
                GestureDetector(
                  onTap: _pickStage,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.filter_list,
                          size: 16, color: theme.colorScheme.primary),
                      const SizedBox(width: 2),
                      Text(_stage == null ? '全部' : _stageNames[_stage!],
                          style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: theme.colorScheme.primary)),
                      Icon(Icons.keyboard_arrow_down,
                          size: 16, color: theme.colorScheme.primary),
                    ],
                  ),
                ),
                _modeIcon(0, Icons.style_outlined, Icons.style, '翻卡'),
                _modeIcon(1, Icons.rule_outlined, Icons.rule, '选择'),
                _modeIcon(2, Icons.edit_note, Icons.edit_note, '拼写'),
              ],
            ),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: ContentBox(child: _buildBody(theme, s)),
            ),
          ),
        ],
      ),
    );
  }

  /// 模式图标：选中为主题色实底图标
  Widget _modeIcon(int value, IconData outline, IconData filled, String tip) {
    final selected = _mode == value;
    return IconButton(
      icon: Icon(selected ? filled : outline, size: 20),
      tooltip: tip,
      color: selected
          ? Theme.of(context).colorScheme.primary
          : Theme.of(context).colorScheme.onSurfaceVariant,
      onPressed: () => _switchMode(value),
    );
  }

  Widget _buildBody(ThemeData theme, StudySession s) {
    switch (_mode) {
      case 0:
        return _flipCard(theme, s);
      case 1:
        return _quiz(theme, s);
      default:
        return _spelling(theme, s);
    }
  }

  // ---------- 翻卡 ----------
  Widget _flipCard(ThemeData theme, StudySession s) {
    final w = s.current;
    debugPrint('[study] _flipCard: term=${w.term} box=${w.box}');
    return GestureDetector(
      onTap: _flip,
      // 跟手拖拽 + 松手判定：右滑=记得，左滑=忘了
      onHorizontalDragUpdate: (d) => setState(() => _dragX += d.delta.dx),
      onHorizontalDragEnd: (d) {
        final v = d.primaryVelocity ?? 0;
        if (v > 120 || _dragX > 80) {
          _slideOut(1, 3); // 右滑：记得
        } else if (v < -120 || _dragX < -80) {
          _slideOut(-1, 0); // 左滑：忘了
        } else {
          setState(() => _dragX = 0); // 回弹
        }
      },
      // 整卡连续旋转 180°：前 90° 显示正面并转走，后 90° 显示背面（镜像矫正）转正
      child: AnimatedBuilder(
        animation: Listenable.merge([_flipCtrl, _slideCtrl]),
        builder: (context, _) {
          final t = Curves.easeInOut.transform(_flipCtrl.value);
          final angle = t * math.pi;
          // 90° 前是正面，90° 后是背面
          final showBack = _flipCtrl.value >= 0.5;
          // 滑动飞出：位移 + 轻微旋转
          final slideT = Curves.easeIn.transform(_slideCtrl.value);
          final dx = _dragX + _slideDir * slideT * 480;
          final rot = _dragX / 480 + _slideDir * slideT * 0.3;
          return Transform.translate(
            offset: Offset(dx, 0),
            child: Transform.rotate(
              angle: rot,
              child: Transform(
                alignment: Alignment.center,
                transform: Matrix4.identity()
                  ..setEntry(3, 2, 0.001)
                  ..rotateY(angle),
                child: showBack
                    ? Transform(
                        // 背面已旋转超过 90°，镜像翻回让文字正向可读
                        alignment: Alignment.center,
                        transform: Matrix4.identity()..rotateY(math.pi),
                        child: _buildCard(theme, w, flipped: true),
                      )
                    : _buildCard(theme, w, flipped: false),
              ),
            ),
          );
        },
      ),
    );
  }

  /// 滑动飞出：方向 dir（1 右/-1 左），quality 为对应自评分，飞出后进下一张
  Future<void> _slideOut(int dir, int quality) async {
    if (_slideCtrl.isAnimating) return;
    setState(() => _slideDir = dir);
    await _slideCtrl.forward(from: 0);
    _dragX = 0;
    await _nextCard(quality);
    // 归零飞出动画，让新卡从原位显示
    setState(() => _slideCtrl.value = 0);
  }

  Widget _buildCard(ThemeData theme, Word w, {required bool flipped}) {
    debugPrint('[study] _buildCard: term=${w.term} flipped=$flipped');
    return Card(
      // 撑满 Expanded 剩余空间：屏幕高度去掉进度条、导航栏等固定部分
      child: SizedBox.expand(
        child: Container(
          padding: const EdgeInsets.all(24),
          // 释义区滚动 + 自评按钮固定底部
          child: Column(
            children: [
              Expanded(child: _flipFace(theme, w, flipped: flipped)),
              // 自评按钮：固定在背面底部，不随内容滚动
              if (flipped)
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    // 四档自评（SM-2 quality：忘了0 模糊1 记得3 简单4）
                    TextButton(
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 8,
                        ),
                        minimumSize: const Size(0, 40),
                      ),
                      onPressed: () => _nextCard(0),
                      child: const Text('忘了', style: TextStyle(fontSize: 15)),
                    ),
                    FilledButton.tonal(
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 8,
                        ),
                        minimumSize: const Size(0, 40),
                      ),
                      onPressed: () => _nextCard(1),
                      child: const Text('模糊', style: TextStyle(fontSize: 15)),
                    ),
                    FilledButton(
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 8,
                        ),
                        minimumSize: const Size(0, 40),
                      ),
                      onPressed: () => _nextCard(3),
                      child: const Text('记得', style: TextStyle(fontSize: 15)),
                    ),
                    FilledButton(
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 8,
                        ),
                        minimumSize: const Size(0, 40),
                      ),
                      onPressed: () => _nextCard(4),
                      child: const Text('简单', style: TextStyle(fontSize: 15)),
                    ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// 翻卡内容：正面单词居中；背面单词固定顶部、释义区滚动、自评按钮固定底部。
  /// 背面在卡片转到 90°（内容不可见）时才显示，因此无需位置动画也不会跳变。
  Widget _flipFace(ThemeData theme, Word w, {required bool flipped}) {
    // 单词与发音按钮：正面居中占满，背面固定在顶部
    final wordBlock = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          w.term,
          style: theme.textTheme.displayMedium,
          textAlign: TextAlign.center,
        ),
        IconButton(
          icon: const Icon(Icons.volume_up),
          onPressed: () => Tts.instance.speak(w.term),
        ),
      ],
    );
    return Column(
      children: [
        flipped ? wordBlock : Expanded(child: Center(child: wordBlock)),
        if (flipped) ...[
          const Divider(height: 32),
          // 释义/例句：占满剩余空间，超长时可滚动，短内容时居中
          Expanded(
            child: Center(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      _defOf(w),
                      style: theme.textTheme.bodyLarge,
                      textAlign: TextAlign.left,
                    ),
                    if (w.example.isNotEmpty) ...[
                      const SizedBox(height: 20),
                      // 例句独立分块，与释义区分开
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 12,
                        ),
                        decoration: BoxDecoration(
                          color: theme.colorScheme.surfaceContainerHighest
                              .withValues(alpha: 0.4),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Column(
                          children: [
                            Text(
                              w.example,
                              style: theme.textTheme.bodyMedium!.copyWith(
                                fontSize: 16,
                                color: theme.colorScheme.onSurface,
                              ),
                              textAlign: TextAlign.left,
                            ),
                            if (w.exampleCn.isNotEmpty) ...[
                              const SizedBox(height: 6),
                              Text(
                                w.exampleCn,
                                style: theme.textTheme.bodySmall!.copyWith(
                                  fontSize: 14,
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                                textAlign: TextAlign.left,
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }

  // ---------- 四选一 ----------
  Widget _quiz(ThemeData theme, StudySession s) {
    final w = s.current;
    debugPrint('[study] _quiz: term=${w.term} picked=$_picked');
    // 该词条无释义数据时题目为 null：显示跳过按钮，保证序号对齐
    final _QuizQ? q =
        s.index < _quizQs.length ? _quizQs[s.index] : null;
    if (q == null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('该单词暂无选择题数据'),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: () {
                s.advance();
                if (s.done) {
                  _start();
                } else {
                  setState(() {});
                }
              },
              child: const Text('跳过该单词'),
            ),
          ],
        ),
      );
    }
    return Card(
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(24),
        child: Column(
          children: [
            // 提示语：固定在卡片头部；右侧按钮切换出题方向
            Row(
              children: [
                Text(q.isTermFirst ? '根据单词选释义' : '根据释义选单词',
                    style: theme.textTheme.bodySmall),
                const Spacer(),
                IconButton(
                  icon: const Icon(Icons.swap_horiz),
                  tooltip: '切换出题方向',
                  onPressed: _rebuildQuiz,
                ),
              ],
            ),
            // 题干：单词或释义，占满剩余空间，超长时可滚动
            Expanded(
              child: SingleChildScrollView(
                child: Text(
                  q.prompt,
                  style: theme.textTheme.bodyLarge,
                  textAlign: TextAlign.left,
                ),
              ),
            ),
            const SizedBox(height: 16),
            // 四个选项：固定在卡片底部
            for (var i = 0; i < q.options.length; i++) ...[
              SizedBox(
                width: double.infinity,
                child: FilledButton.tonal(
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 16,
                    ),
                    textStyle: const TextStyle(
                      fontSize: 16,
                      fontFamily: 'SourceHanSerifCN',
                    ),
                    backgroundColor: _picked == null
                        ? null
                        : (i == q.correct
                              ? Colors.green.withValues(alpha: 0.25)
                              : (_picked == i
                                    ? Colors.red.withValues(alpha: 0.2)
                                    : null)),
                  ),
                  onPressed: _picked == null
                      ? () async {
                          setState(() => _picked = i);
                          final ok = i == q.correct;
                          await Tts.instance.speak(w.term);
                          await Future.delayed(
                            const Duration(milliseconds: 900),
                          );
                          await _grade(ok);
                          s.advance();
                          if (s.done) {
                            await _start();
                          } else {
                            setState(() => _picked = null);
                          }
                        }
                      : null,
                  child: Text(q.options[i]),
                ),
              ),
              const SizedBox(height: 10),
            ],
          ],
        ),
      ),
    );
  }

  // ---------- 拼写 ----------
  Widget _spelling(ThemeData theme, StudySession s) {
    final w = s.current;
    debugPrint('[study] _spelling: term=${w.term}');
    return Card(
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(24),
        child: Column(
          children: [
            // 题目释义：可通过开关控制是否显示（听写练习）
            Expanded(
              child: Center(
                child: SingleChildScrollView(
                  child: _spellShowDef
                      ? Text(
                          _defOf(w),
                          style: theme.textTheme.bodyLarge,
                          textAlign: TextAlign.left,
                        )
                      : Text(
                          '🔇 听发音，输入单词',
                          style: theme.textTheme.bodyLarge?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant),
                        ),
                ),
              ),
            ),
            const SizedBox(height: 24),
            TextField(
              controller: _spellCtrl,
              autofocus: true,
              autocorrect: false,
              enableSuggestions: false,
              style: const TextStyle(fontSize: 24, letterSpacing: 2),
              textAlign: TextAlign.center,
              decoration: const InputDecoration(
                hintText: '输入单词',
                border: OutlineInputBorder(),
              ),
              onSubmitted: (_) => _checkSpell(w),
            ),
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                FilledButton(
                  onPressed: () => _checkSpell(w),
                  child: const Text('确认', style: TextStyle(fontSize: 18)),
                ),
                const SizedBox(width: 12),
                TextButton(
                  onPressed: () => setState(() => _spellRevealed = true),
                  child: const Text('看答案'),
                ),
                IconButton(
                  icon: Icon(_spellShowDef
                      ? Icons.visibility
                      : Icons.visibility_off),
                  tooltip: _spellShowDef ? '隐藏释义' : '显示释义',
                  onPressed: () =>
                      setState(() => _spellShowDef = !_spellShowDef),
                ),
                IconButton(
                  icon: const Icon(Icons.volume_up),
                  onPressed: () => Tts.instance.speak(w.term),
                ),
              ],
            ),
            const SizedBox(height: 16),
            if (_spellRevealed)
              Text(
                w.term,
                style: const TextStyle(
                  fontSize: 28,
                  fontWeight: FontWeight.bold,
                ),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _checkSpell(Word w) async {
    final ok = _spellCtrl.text.trim().toLowerCase() == w.term.toLowerCase();
    await Tts.instance.speak(w.term);
    await _grade(ok);
    await _nextCard(ok ? 4 : 0);
  }
}

/// 选择题的一道题：题干 + 选项 + 正确项下标。
/// isTermFirst = true 时题干为单词（根据单词选释义），否则为释义。
class _QuizQ {
  const _QuizQ(this.prompt, this.options, this.correct, this.isTermFirst);
  final String prompt;
  final List<String> options;
  final int correct;
  final bool isTermFirst;
}
