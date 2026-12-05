import 'package:material_ui/material_ui.dart';

import '../../audio/tts.dart';
import '../../data/db.dart';
import '../../data/dict_json.dart';
import '../../data/models.dart';
import '../../data/online_dict.dart';
import '../widgets/title_view.dart';

/// 单词详情页（参考 design_course 课程详情）：
/// 标题行 + 信息盒子 + 词典释义/派生词/附注分区，单词与例句均可朗读。
class WordDetailPage extends StatelessWidget {
  const WordDetailPage({
    super.key,
    required this.word,
    this.showAddToBook = true,
  });

  final Word word;

  /// 是否显示「加入词书」按钮（从词书进入时不显示，避免重复添加）。
  final bool showAddToBook;

  /// 弹出词书列表，把当前单词加入所选词书（只存单词，释义由词典提供）。
  Future<void> _addToBook(BuildContext context) async {
    final books =
        (await Db.instance.books()).where((b) => b.fixed == 0).toList();
    if (!context.mounted) return;
    if (books.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('还没有可加入的词书，请先在「词书」页新建')));
      return;
    }
    final chosen = await showModalBottomSheet<Book>(
      context: context,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text('选择要加入的词书'),
            ),
            for (final b in books)
              ListTile(
                leading: const Icon(Icons.auto_stories_outlined),
                title: Text(b.name),
                onTap: () => Navigator.pop(ctx, b),
              ),
          ],
        ),
      ),
    );
    if (!context.mounted || chosen == null || chosen.id == null) return;
    final ok = await Db.instance.addTermToBook(chosen.id!, word.term);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(ok
            ? '已将「${word.term}」加入「${chosen.name}」'
            : '「${chosen.name}」中已有该单词')));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: const Text('单词详情'),
          backgroundColor: Colors.transparent,
          scrolledUnderElevation: 0,
          actions: [
            if (showAddToBook)
              IconButton(
                icon: const Icon(Icons.playlist_add),
                tooltip: '加入词书',
                onPressed: () => _addToBook(context),
              ),
          ],
        ),
        body: WordDetailView(word: word),
      );
}

/// 单词详情内容（无标题栏）：可全屏使用，也可嵌入宽屏右侧栏。
class WordDetailView extends StatefulWidget {
  const WordDetailView({super.key, required this.word, this.bleed = false});

  final Word word;

  /// 出血模式：内容贴边显示（无水平内边距），供查词页整屏使用。
  final bool bleed;

  @override
  State<WordDetailView> createState() => _WordDetailViewState();
}

class _WordDetailViewState extends State<WordDetailView> {
  DictEntry? _entry;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    var entry = await StructuredDictionary.instance.lookup(widget.word.term);
    // 本地未命中：尝试在线词典补全，成功后重新查本地（已入库）
    if (entry == null) {
      final online =
          await OnlineDictionary.instance.lookupAndStore(widget.word.term);
      if (online != null && online.isNotEmpty) {
        entry = await StructuredDictionary.instance.lookup(widget.word.term);
      }
    }
    if (!mounted) return;
    setState(() {
      _entry = entry;
      _loaded = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final w = widget.word;
    final entry = _entry;
    // 词典查询进行中：先显示加载状态
    if (!_loaded) {
      return const Center(child: CircularProgressIndicator());
    }
    final senses = entry?.senses ?? const [];
    final derivatives = entry?.derivatives ?? const [];
    final extras = entry?.extra ?? const [];
    var exampleCount = 0;
    for (final s in senses) {
      exampleCount += s.examples.length;
    }

    return ListView(
      padding: EdgeInsets.fromLTRB(
          widget.bleed ? 0 : 16,
          8,
          widget.bleed ? 0 : 16,
          16 + MediaQuery.paddingOf(context).bottom),
      children: [
        // 标题行：单词 + 朗读按钮（课程详情标题样式）
        Padding(
          padding: const EdgeInsets.fromLTRB(2, 8, 8, 0),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                // 点击单词直接朗读
                child: GestureDetector(
                  onTap: () => Tts.instance.speak(w.term),
                  child: Text(
                    w.term,
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 28,
                      letterSpacing: 0.27,
                      color: theme.colorScheme.onSurface,
                    ),
                  ),
                ),
              ),
              // 两个喇叭：上下两行排布（美上英下），给单词留出宽度
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                mainAxisSize: MainAxisSize.min,
                children: [
                  _audioButton(context, '美音', Accent.american, w.term),
                  _audioButton(context, '英音', Accent.british, w.term),
                ],
              ),
            ],
          ),
        ),
        // 音标行（课程详情价格行样式）：点击音标朗读单词
        Padding(
          padding: const EdgeInsets.fromLTRB(2, 0, 16, 8),
          child: GestureDetector(
            onTap: () => Tts.instance.speak(w.term),
            child: Text(
              entry == null || entry.phonetic.isEmpty
                  ? '暂无音标'
                  : '/${entry.phonetic}/',
              style: TextStyle(
                fontWeight: FontWeight.w200,
                fontSize: 20,
                letterSpacing: 0.27,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ),
        // 信息盒子：义项 / 例句 / 派生词 数量
        Row(
          children: [
            Expanded(child: _box('${senses.length}', '义项')),
            const SizedBox(width: 8),
            Expanded(child: _box('$exampleCount', '例句')),
            const SizedBox(width: 8),
            Expanded(child: _box('${derivatives.length}', '派生词')),
          ],
        ),
        const SizedBox(height: 16),
        // 词典释义：每条义项一张卡片，词性徽标 + 释义 + 🔊；例句附在义项下
        for (var i = 0; i < senses.length; i++) ...[
          Card(
            margin: EdgeInsets.only(bottom: i == senses.length - 1 ? 0 : 8),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (senses[i].pos.isNotEmpty)
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 2),
                          decoration: BoxDecoration(
                            color: theme.colorScheme.primary
                                .withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            senses[i].pos,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: theme.colorScheme.primary,
                            ),
                          ),
                        ),
                      const SizedBox(width: 8),
                      Expanded(
                        // 点击释义文本直接朗读
                        child: GestureDetector(
                          onTap: () =>
                              Tts.instance.speakCn(senses[i].definition),
                          child: Text(senses[i].definition,
                              style: const TextStyle(fontSize: 16)),
                        ),
                      ),
                      IconButton(
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(
                            minWidth: 32, minHeight: 32),
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.volume_up_outlined, size: 20),
                        tooltip: '朗读释义',
                        onPressed: () =>
                            Tts.instance.speakCn(senses[i].definition),
                      ),
                    ],
                  ),
                  // 该义项的例句（编号 1. 2.，英文下划线标记，中文跟随）
                  for (var j = 0; j < senses[i].examples.length; j++)
                    Padding(
                      padding: const EdgeInsets.only(left: 8, top: 8),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            // 点击例句直接朗读英文
                            child: GestureDetector(
                              onTap: () => Tts.instance
                                  .speak(senses[i].examples[j].en),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text('${j + 1}. ${senses[i].examples[j].en}',
                                      style: TextStyle(
                                          fontSize: 15,
                                          decoration:
                                              TextDecoration.underline,
                                          decorationColor: theme
                                              .colorScheme
                                              .onSurfaceVariant)),
                                  if (senses[i].examples[j].cn.isNotEmpty)
                                    Text(senses[i].examples[j].cn,
                                        style: TextStyle(
                                            fontSize: 13,
                                            color: theme
                                                .colorScheme
                                                .onSurfaceVariant)),
                                ],
                              ),
                            ),
                          ),
                          IconButton(
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(
                                minWidth: 32, minHeight: 32),
                            visualDensity: VisualDensity.compact,
                            icon:
                                const Icon(Icons.volume_up_outlined, size: 20),
                            tooltip: '朗读例句',
                            onPressed: () => Tts.instance
                                .speak(senses[i].examples[j].en),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
        // 派生词分区
        if (derivatives.isNotEmpty) ...[
          const SizedBox(height: 16),
          const TitleView(titleTxt: '派生词', subTxt: '同词条内'),
          for (var i = 0; i < derivatives.length; i++)
            Card(
              margin: EdgeInsets.only(bottom: i == derivatives.length - 1 ? 0 : 8),
              child: ListTile(
                title: Text(
                  derivatives[i].pos.isEmpty
                      ? derivatives[i].term
                      : '${derivatives[i].pos}  ${derivatives[i].term}',
                  style: const TextStyle(
                      fontSize: 15, fontWeight: FontWeight.w600),
                ),
                subtitle: derivatives[i].definition.isEmpty
                    ? null
                    : Text(derivatives[i].definition,
                        maxLines: 1, overflow: TextOverflow.ellipsis),
                trailing: IconButton(
                  icon: const Icon(Icons.volume_up_outlined, size: 20),
                  tooltip: '朗读',
                  onPressed: () => Tts.instance.speak(derivatives[i].term),
                ),
              ),
            ),
        ],
        // 附注分区
        if (extras.isNotEmpty) ...[
          const SizedBox(height: 16),
          const TitleView(titleTxt: '附注', subTxt: '词典其他信息'),
          for (var i = 0; i < extras.length; i++)
            Card(
              margin: EdgeInsets.only(bottom: i == extras.length - 1 ? 0 : 8),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.primary.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        extras[i].tag,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: theme.colorScheme.primary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                        child: Text(extras[i].text,
                            style: TextStyle(fontSize: 14))),
                  ],
                ),
              ),
            ),
        ],
      ],
    );
  }

  /// 喇叭按钮：喇叭图标 + 口音标签，点按切口音并朗读，当前口音高亮。
  Widget _audioButton(BuildContext context, String label, Accent accent, String term) {
    final active = Tts.instance.accent == accent;
    return TextButton.icon(
      onPressed: () {
        Tts.instance.setAccent(accent);
        Tts.instance.speak(term);
      },
      style: TextButton.styleFrom(
        visualDensity: VisualDensity.compact,
        padding: EdgeInsets.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        minimumSize: Size.zero,
        foregroundColor: active
            ? Theme.of(context).colorScheme.primary
            : Theme.of(context).colorScheme.onSurfaceVariant,
      ),
      icon: Icon(Icons.volume_up, size: 18),
      label: Text(
        label,
        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
      ),
    );
  }

  /// 信息盒子（参考 design_course getTimeBoxUI）：
  /// 白色圆角 + 柔和投影，上为数值、下为标签。
  Widget _box(String value, String label) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(value,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontWeight: FontWeight.w600,
                  fontSize: 14,
                  letterSpacing: 0.27,
                  color: Theme.of(context).colorScheme.primary,
                )),
            const SizedBox(height: 2),
            Text(label,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                )),
          ],
        ),
      ),
    );
  }
}
