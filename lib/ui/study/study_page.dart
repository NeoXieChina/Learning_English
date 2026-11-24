import 'package:material_ui/material_ui.dart';

import '../../audio/tts.dart';
import '../../controllers/app_state.dart';
import '../../data/db.dart';
import '../../data/models.dart';
import '../../data/srs.dart' show qualityFromBool;

/// 学习页：启动即进入。三种模式自由切换：翻卡 / 四选一 / 拼写。
class StudyPage extends StatefulWidget {
  const StudyPage({super.key});

  @override
  State<StudyPage> createState() => _StudyPageState();
}

class _StudyPageState extends State<StudyPage> {
  StudySession? _session;
  bool _loading = true;
  int _mode = 0;
  int _bookId = -1;
  String _bookName = '';

  // 翻卡状态
  bool _flipped = false;
  // 选择题状态
  List<List<String>> _quizOptions = [];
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

  Future<void> _start() async {
    setState(() => _loading = true);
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
    final session = await buildSession(bookId);
    _quizOptions = session == null ? [] : _buildQuiz(session);
    setState(() {
      _session = session;
      _loading = false;
      _flipped = false;
      _picked = null;
      _spellRevealed = false;
      _spellCtrl.clear();
    });
  }

  List<List<String>> _buildQuiz(StudySession s) {
    // 为每个词条生成 4 个选项（同一词书其它词做干扰项）
    final all = _session?.words ?? s.words;
    final pool = all.map((w) => w.term).toSet().toList();
    return List.generate(s.words.length, (i) {
      final correct = s.words[i].term;
      final distractors =
          pool.where((t) => t != correct).toList()..shuffle();
      final opts = [correct, ...distractors.take(3)];
      while (opts.length < 4) {
        opts.add('—');
      }
      opts.shuffle();
      return opts;
    });
  }

  Future<void> _grade(bool correct) async {
    final s = _session!;
    await submitReview(s.current, isNew: s.currentIsNew, quality: qualityFromBool(correct));
  }

  Future<void> _nextCard(int quality) async {
    final s = _session!;
    await submitReview(s.current, isNew: s.currentIsNew, quality: quality);
    s.advance();
    setState(() {
      _flipped = false;
      _picked = null;
      _spellRevealed = false;
      _spellCtrl.clear();
    });
    if (s.done) await _start();
  }

  void _switchMode(int m) {
    setState(() => _mode = m);
    AppState.instance.studyModeIndex = m;
    AppState.instance.save();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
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
            Icon(Icons.emoji_events_outlined, size: 64, color: theme.colorScheme.primary),
            const SizedBox(height: 12),
            const Text('今日已完成，休息一下', style: TextStyle(fontSize: 22)),
            const SizedBox(height: 8),
            Text('新词与复习都安排完了，明天见', style: theme.textTheme.bodyMedium),
          ],
        ),
      );
    }

    // 底部避让毛玻璃导航栏（extendBody 时高度由 Scaffold 注入）
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).padding.bottom),
      child: Column(
      children: [
        // 进度条 + 模式切换
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Row(
            children: [
              Expanded(
                child: LinearProgressIndicator(value: s.index / s.total),
              ),
              const SizedBox(width: 12),
              SegmentedButton<int>(
                segments: const [
                  ButtonSegment(value: 0, label: Text('翻卡')),
                  ButtonSegment(value: 1, label: Text('选择')),
                  ButtonSegment(value: 2, label: Text('拼写')),
                ],
                selected: {_mode},
                onSelectionChanged: (m) => _switchMode(m.first),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text('$_bookName · ${s.index + 1}/${s.total} '
                '${s.currentIsNew ? "新词" : "复习"}',
                style: theme.textTheme.bodySmall),
          ),
        ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: _buildBody(theme, s),
          ),
        ),
      ],
      ),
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
    return GestureDetector(
      onTap: () => setState(() => _flipped = !_flipped),
      child: Card(
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.all(24),
          child: Column(
            children: [
              // 单词与释义：占满剩余空间，超长时可滚动，短内容时居中
              Expanded(
                child: Center(
                  child: SingleChildScrollView(
                    child: Column(
                      children: [
                        Text(w.term,
                            style: theme.textTheme.displayMedium, textAlign: TextAlign.center),
                        IconButton(
                          icon: const Icon(Icons.volume_up),
                          onPressed: () => Tts.instance.speak(w.term),
                        ),
                        if (_flipped) ...[
                          const Divider(height: 32),
                          Text(w.definition,
                              style: theme.textTheme.titleLarge, textAlign: TextAlign.center),
                          if (w.example.isNotEmpty) ...[
                            const SizedBox(height: 16),
                            Text(w.example,
                                style: theme.textTheme.bodyMedium, textAlign: TextAlign.center),
                            if (w.exampleCn.isNotEmpty)
                              Text(w.exampleCn,
                                  style: theme.textTheme.bodySmall, textAlign: TextAlign.center),
                          ],
                        ] else
                          Text('点按翻面', style: theme.textTheme.bodySmall),
                      ],
                    ),
                  ),
                ),
              ),
              // 自评按钮：固定在卡片底部
              if (_flipped)
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    // 四档自评（SM-2 quality：忘了0 模糊1 记得3 简单4）
                    TextButton(
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                        minimumSize: const Size(0, 40),
                      ),
                      onPressed: () => _nextCard(0),
                      child: const Text('忘了', style: TextStyle(fontSize: 15)),
                    ),
                    FilledButton.tonal(
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                        minimumSize: const Size(0, 40),
                      ),
                      onPressed: () => _nextCard(1),
                      child: const Text('模糊', style: TextStyle(fontSize: 15)),
                    ),
                    FilledButton(
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                        minimumSize: const Size(0, 40),
                      ),
                      onPressed: () => _nextCard(3),
                      child: const Text('记得', style: TextStyle(fontSize: 15)),
                    ),
                    FilledButton(
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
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

  // ---------- 四选一 ----------
  Widget _quiz(ThemeData theme, StudySession s) {
    final w = s.current;
    final options = _quizOptions[s.index];
    return Card(
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(24),
        child: Column(
          children: [
            // 题目释义：占满剩余空间，超长时可滚动
            Expanded(
              child: Center(
                child: SingleChildScrollView(
                  child: Column(
                    children: [
                      Text(w.definition,
                          style: theme.textTheme.titleLarge, textAlign: TextAlign.center),
                      const SizedBox(height: 8),
                      Text('选出对应的单词', style: theme.textTheme.bodySmall),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 16),
            // 四个选项：固定在卡片底部
            for (var i = 0; i < options.length; i++) ...[
              SizedBox(
                width: double.infinity,
                child: FilledButton.tonal(
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    textStyle: const TextStyle(fontSize: 20),
                    backgroundColor: _picked == null
                        ? null
                        : (options[i] == w.term
                            ? Colors.green.withValues(alpha: 0.25)
                            : (_picked == i ? Colors.red.withValues(alpha: 0.2) : null)),
                  ),
                  onPressed: _picked == null
                      ? () async {
                          setState(() => _picked = i);
                          final ok = options[i] == w.term;
                          await Tts.instance.speak(w.term);
                          await Future.delayed(const Duration(milliseconds: 900));
                          await _grade(ok);
                          s.advance();
                          if (s.done) {
                            await _start();
                          } else {
                            setState(() => _picked = null);
                          }
                        }
                      : null,
                  child: Text(options[i]),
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
    return Card(
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(24),
        child: Column(
          children: [
            // 题目释义：占满剩余空间，超长时可滚动
            Expanded(
              child: Center(
                child: SingleChildScrollView(
                  child: Text(w.definition,
                      style: theme.textTheme.titleLarge, textAlign: TextAlign.center),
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
                  icon: const Icon(Icons.volume_up),
                  onPressed: () => Tts.instance.speak(w.term),
                ),
              ],
            ),
            const SizedBox(height: 16),
            if (_spellRevealed)
              Text(w.term, style: const TextStyle(fontSize: 28, fontWeight: FontWeight.bold)),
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
