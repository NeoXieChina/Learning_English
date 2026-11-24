import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart' show kIsWeb;

import 'book_detail_page.dart';
import '../../data/db.dart';
import '../../data/importers.dart';
import '../../data/models.dart';
import '../../io/file_io.dart';

/// 词书页：分组管理词书、导入 CSV/TXT 词库、导入离线词典。
class BooksPage extends StatefulWidget {
  const BooksPage({super.key});

  @override
  State<BooksPage> createState() => _BooksPageState();
}

class _BooksPageState extends State<BooksPage> {
  List<Book> _books = [];
  Map<int, int> _counts = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final books = await Db.instance.books();
    final counts = <int, int>{};
    for (final b in books) {
      final words = await Db.instance.wordsOfBook(b.id!);
      counts[b.id!] = words.length;
    }
    setState(() {
      _books = books;
      _counts = counts;
    });
  }

  Future<void> _addBook() async {
    final name = await _askName('词书名称');
    if (name == null || name.trim().isEmpty) return;
    await Db.instance.addBook(name.trim());
    await _load();
  }

  Future<String?> _askName(String title, {String initial = ''}) async {
    final ctrl = TextEditingController(text: initial);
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

  Future<void> _importWords(Book book) async {
    if (kIsWeb) {
      _toast('网页版请在桌面/手机端导入文件');
      return;
    }
    final f = await FilePicker
        .pickFile(type: FileType.custom, allowedExtensions: ['csv', 'txt']);
    if (f == null || f.path == null) return;
    final text = await DefaultFileIO()
        .readString(f.path!);
    final result = ImportResult();
    final words = parseWordList(text, book.id!, nowMs: DateTime.now().millisecondsSinceEpoch);
    final dicts = await _loadDictionaries();
    fillDefinitions(words, dicts, result);
    for (final w in words) {
      await Db.instance.addWord(w);
      result.added++;
    }
    _toast('导入 ${result.added} 个词，词典补全 ${result.filledFromDict} 条释义');
    await _load();
  }

  Future<DictionaryStore> _loadDictionaries() async {
    // 词典条目已入库，直接从 SQLite 读（term 有索引，启动即用）
    final store = DictionaryStore();
    if (kIsWeb) return store;
    try {
      // 老版本导入的原始带标记释义先清洗一遍（只需一次，之后秒过）
      await Db.instance.cleanDictEntriesIfNeeded();
      final count = await Db.instance.dictEntryCount();
      if (count == 0) return store;
      // 分页读入内存索引，避免一次性大查询
      const pageSize = 5000;
      for (var offset = 0; offset < count; offset += pageSize) {
        final rows = await (await Db.instance.database)
            .query('dict_entries', limit: pageSize, offset: offset);
        for (final r in rows) {
          store.add(r['term'] as String, r['definition'] as String);
        }
      }
    } catch (_) {}
    return store;
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: _books.isEmpty
          ? Center(child: Text('还没有词书，点右上角新建', style: theme.textTheme.titleMedium))
          : ListView(
              padding: EdgeInsets.fromLTRB(
                  16, 16, 16, 16 + MediaQuery.of(context).padding.bottom),
              children: [
                for (final b in _books)
                  Card(
                    child: ListTile(
                      title: Text(b.name, style: const TextStyle(fontSize: 20)),
                      subtitle: Text('${_counts[b.id] ?? 0} 词'),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            icon: const Icon(Icons.file_upload_outlined),
                            tooltip: '导入词库',
                            onPressed: () => _importWords(b),
                          ),
                          IconButton(
                            icon: const Icon(Icons.delete_outline),
                            onPressed: () async {
                              await Db.instance.deleteBook(b.id!);
                              await _load();
                            },
                          ),
                        ],
                      ),
                      onTap: () async {
                        // 进入词书详情：查看/搜索/删除单词
                        await Navigator.of(context).push(MaterialPageRoute(
                          builder: (_) => BookDetailPage(book: b),
                        ));
                        await _load();
                      },
                    ),
                  ),
              ],
            ),
      floatingActionButton: Padding(
        // extendBody 后内层页面延伸到导航栏后面，FAB 需要额外抬升
        padding: EdgeInsets.only(bottom: MediaQuery.of(context).padding.bottom),
        child: FloatingActionButton.extended(
          onPressed: _addBook,
          icon: const Icon(Icons.add),
          label: const Text('新建词书'),
        ),
      ),
    );
  }
}
