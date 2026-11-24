import 'dart:isolate' show Isolate;

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart' show kIsWeb;

import 'book_detail_page.dart';
import '../../controllers/app_state.dart';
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

  /// 手动添加单词：前提是已导入离线词典，释义自动从词典补全。
  Future<void> _addWordManually() async {
    if (kIsWeb) {
      _toast('网页版请在桌面/手机端添加');
      return;
    }
    if (_books.isEmpty) {
      _toast('请先新建词书');
      return;
    }
    final term = await _askName('输入单词');
    if (term == null || term.trim().isEmpty) return;
    final word = term.trim().toLowerCase();

    // 词典条目已入库，直接查 SQLite（term 有索引）
    final dictCount = await Db.instance.dictEntryCount();
    if (dictCount == 0) {
      _toast('请先导入离线词典，手动添加的词会用词典补全释义');
      return;
    }
    final def = await Db.instance.lookupDict(word);
    if (def == null || def.isEmpty) {
      _toast('词典中查不到「$word」，无法补全释义');
      return;
    }
    var bookId = AppState.instance.currentBookId;
    if (_books.every((b) => b.id != bookId)) {
      bookId = _books.first.id!;
    }
    await Db.instance.addWord(Word(
      bookId: bookId,
      term: word,
      definition: def,
      createdAt: DateTime.now().millisecondsSinceEpoch,
    ));
    _toast('已添加「$word」并补全释义');
    await _load();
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
              padding: const EdgeInsets.all(16),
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
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _addBook,
        icon: const Icon(Icons.add),
        label: const Text('新建词书'),
      ),
      persistentFooterButtons: [
        TextButton.icon(
          onPressed: _addWordManually,
          icon: const Icon(Icons.add_circle_outline),
          label: const Text('手动添加单词'),
        ),
        TextButton.icon(
          onPressed: _importDictionary,
          icon: const Icon(Icons.menu_book_outlined),
          label: const Text('导入离线词典'),
        ),
      ],
    );
  }
}
