import 'package:material_ui/material_ui.dart';

import '../../controllers/app_state.dart';
import '../../data/db.dart';
import '../../data/dict_json.dart';
import '../../data/models.dart';

/// 词书详情：查看/搜索/删除词书里的单词。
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

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final words = await Db.instance.wordsOfBook(widget.book.id!);
    if (!mounted) return; // 页面已退出时丢弃结果，避免 setState after dispose
    setState(() {
      _words = words;
      _loaded = true;
    });
  }

  List<Word> get _filtered {
    if (_query.isEmpty) return _words;
    final q = _query.toLowerCase();
    return _words
        .where((w) =>
            w.term.toLowerCase().contains(q) ||
            w.definition.toLowerCase().contains(q))
        .toList();
  }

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

  Future<void> _setCurrent() async {
    AppState.instance.currentBookId = widget.book.id!;
    await AppState.instance.save();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('当前学习词书已切换为「${widget.book.name}」')));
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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isCurrent = AppState.instance.currentBookId == widget.book.id;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.book.name),
        actions: [
          if (!isCurrent)
            TextButton.icon(
              onPressed: _setCurrent,
              icon: const Icon(Icons.check_circle_outline),
              label: const Text('设为当前'),
            )
          else
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 12),
              child: Center(child: Text('学习中')),
            ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _addWordManually,
        icon: const Icon(Icons.add),
        label: const Text('添加单词'),
      ),
      body: Column(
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
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text('共 ${_words.length} 词', style: theme.textTheme.bodySmall),
            ),
          ),
          Expanded(
            child: !_loaded
                ? const Center(child: CircularProgressIndicator())
                : _filtered.isEmpty
                    ? Center(
                        child: Text(_query.isEmpty ? '词书里还没有单词' : '没有匹配的单词',
                            style: theme.textTheme.titleMedium))
                    : ListView.builder(
                        padding: const EdgeInsets.all(16),
                        itemCount: _filtered.length,
                        itemBuilder: (ctx, i) {
                          final w = _filtered[i];
                          return Card(
                            child: ListTile(
                              title: Text(w.term,
                                  style: const TextStyle(
                                      fontSize: 22, fontWeight: FontWeight.w600)),
                              subtitle: w.definition.isEmpty
                                  ? const Text('（无释义）')
                                  : Text(w.definition, maxLines: 3, overflow: TextOverflow.ellipsis),
                              isThreeLine: w.definition.length > 40,
                              trailing: IconButton(
                                icon: const Icon(Icons.delete_outline),
                                tooltip: '删除',
                                onPressed: () => _deleteWord(w),
                              ),
                              onTap: () => _showDetail(w),
                            ),
                          );
                        },
                      ),
          ),
        ],
      ),
    );
  }

  void _showDetail(Word w) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(w.term),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(w.definition),
              if (w.example.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(w.example, style: const TextStyle(fontStyle: FontStyle.italic)),
                if (w.exampleCn.isNotEmpty) Text(w.exampleCn),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('关闭')),
        ],
      ),
    );
  }
}
