import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../widgets/dict_import_banner.dart';
import '../widgets/responsive.dart';
import '../widgets/staggered_item.dart';
import 'book_detail_page.dart';
import '../../data/db.dart';
import '../../data/models.dart';
import '../../data/preset_books.dart';

/// 词书页：书架样式展示词书（含默认艾宾浩斯阶段词书），支持新建/删除/导入 CSV。
class BooksPage extends StatefulWidget {
  const BooksPage({super.key, required this.bottomGap});

  /// 悬浮 tab 栏让出的底部高度（由 HomeShell 计算传入）
  final double bottomGap;

  @override
  State<BooksPage> createState() => _BooksPageState();
}

class _BooksPageState extends State<BooksPage>
    with SingleTickerProviderStateMixin {
  List<Book> _books = [];
  Map<int, int> _counts = {};

  // 错峰入场动画
  late final AnimationController _stagger = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 900));

  @override
  void initState() {
    super.initState();
    _stagger.forward();
    _load();
  }

  @override
  void dispose() {
    _stagger.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    // 书架只放普通词书；艾宾浩斯阶段作为词书内部分组，固定阶段词书不再上架
    final books =
        (await Db.instance.books()).where((b) => b.fixed != 1).toList();
    final counts = <int, int>{};
    for (final b in books) {
      final words = await Db.instance.wordsOfBook(b.id!);
      counts[b.id!] = words.length;
    }
    if (!mounted) return;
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

  /// 导入 CSV 词库：每行「单词,释义」，默认导入到「新词」阶段词书。
  /// 导入入口：选择导入自定义文件（txt/csv）还是预置词书。
  Future<void> _importMenu() async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text('选择导入方式'),
            ),
            ListTile(
              leading: const Icon(Icons.file_upload_outlined),
              title: const Text('导入自定义文件'),
              subtitle: const Text('txt/csv 词库，导入「新词」词书'),
              onTap: () => Navigator.pop(ctx, 'custom'),
            ),
            ListTile(
              leading: const Icon(Icons.auto_stories_outlined),
              title: const Text('导入预置词书'),
              subtitle: const Text('初中/高中/四级/六级/考研/托福/SAT'),
              onTap: () => Navigator.pop(ctx, 'preset'),
            ),
          ],
        ),
      ),
    );
    if (choice == 'custom') {
      await _importCsv();
    } else if (choice == 'preset') {
      await _importPreset();
    }
  }

  /// 导入预置词书：列出内置词库，点选导入（只存单词，释义查默认词典）。
  Future<void> _importPreset() async {
    final chosen = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text('选择预置词书'),
            ),
            for (final e in PresetBooks.manifest.entries)
              ListTile(
                title: Text(e.value),
                onTap: () => Navigator.pop(ctx, e.value),
              ),
          ],
        ),
      ),
    );
    if (chosen == null) return;
    final asset =
        PresetBooks.manifest.entries.firstWhere((e) => e.value == chosen).key;
    // 导入进度由页面顶部横幅展示，导入按钮同时置灰
    final ok = await PresetBooks.import(asset, chosen);
    if (!mounted) return;
    await _load();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(ok ? '已导入「$chosen」' : '「$chosen」已存在，无需重复导入')));
  }

  Future<void> _importCsv() async {
    final f = await FilePicker.pickFile(
        type: FileType.custom, allowedExtensions: ['csv', 'txt']);
    final path = f?.path;
    if (path == null) return;
    final newBookId = await Db.instance.stageBookIdByBox(0);
    if (newBookId == null) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    var count = 0;
    for (final line in File(path).readAsLinesSync()) {
      final l = line.trim();
      if (l.isEmpty) continue;
      final parts = l.split(',');
      final term = parts.first.trim();
      if (term.isEmpty) continue;
      final def = parts.length > 1 ? parts.sublist(1).join('，').trim() : '';
      await Db.instance.addWord(Word(
        bookId: newBookId,
        term: term,
        definition: def,
        createdAt: now,
      ));
      count++;
    }
    await _load();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已导入 $count 个单词到「新词」词书')));
  }

  Future<void> _deleteBook(Book b) async {
    if (b.fixed == 1) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('默认艾宾浩斯词书不可删除')));
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('删除「${b.name}」？'),
        content: const Text('词书内的单词将一并删除。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('删除')),
        ],
      ),
    );
    if (ok != true) return;
    await Db.instance.deleteBook(b.id!);
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('词书'),
        backgroundColor: Colors.transparent,
        scrolledUnderElevation: 0,
        actions: [
          // 词书导入期间置灰，避免重复操作
          ValueListenableBuilder<String?>(
            valueListenable: BookImport.current,
            builder: (context, importing, _) => IconButton(
              icon: const Icon(Icons.upload_file_outlined),
              tooltip: importing != null ? '导入进行中，请稍候' : '导入',
              onPressed: importing != null ? null : _importMenu,
            ),
          ),
        ],
      ),
      body: ContentBox(
        child: Column(
          children: [
            // 词典导入进度横幅（空闲时自动隐藏）
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: DictImportBanner(),
            ),
            Expanded(
              child: _books.isEmpty
                  ? Center(
                      child: Text('书架空空如也，点右上角导入或新建',
                          style: theme.textTheme.titleMedium))
                  : MediaQuery.removePadding(
                      context: context,
                      removeBottom: true,
                      child: SingleChildScrollView(
                        physics: const ClampingScrollPhysics(),
                        padding: EdgeInsets.fromLTRB(
                            16, 16, 16, widget.bottomGap + 16),
                        child: _shelf(theme),
                      ),
                    ),
            ),
          ],
        ),
      ),
      floatingActionButton: Padding(
        // extendBody 下页面内拿不到系统底部内边距，用 HomeShell 传入的高度避让
        padding: EdgeInsets.only(bottom: widget.bottomGap + 12),
        child: FloatingActionButton(
          onPressed: _addBook,
          child: const Icon(Icons.add),
        ),
      ),
    );
  }

  /// 书架：每层放两本"书"，层与层之间是木质搁板。
  Widget _shelf(ThemeData theme) {
    const palette = [
      Color(0xFFB5651D), // 赤陶棕
      Color(0xFF8D6E63),
      Color(0xFFA1887F),
      Color(0xFF6D4C41),
      Color(0xFFBCAAA4),
    ];
    // 折叠屏/平板宽屏放更多本，保持封面不至于过大
    final columns = Responsive.isWide(context) ? 6 : 3;
    final rows = <List<Book>>[];
    for (var i = 0; i < _books.length; i += columns) {
      rows.add(_books.sublist(i, (i + columns).clamp(0, _books.length)));
    }
    return Column(
      children: [
        for (var r = 0; r < rows.length; r++) ...[
          StaggeredItem(
            controller: _stagger,
            index: r.clamp(0, 5),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (var c = 0; c < columns; c++) ...[
                  Expanded(
                    child: c < rows[r].length
                        ? _bookCover(
                            theme, rows[r][c], palette[r % palette.length])
                        : const SizedBox(),
                  ),
                  if (c < columns - 1) const SizedBox(width: 10),
                ],
              ],
            ),
          ),
          // 木质搁板：拟物突出——顶面高光 + 前立面厚度 + 底部投影
          Container(
            margin: const EdgeInsets.fromLTRB(0, 10, 0, 24),
            child: Column(
              children: [
                // 板面（顶面）：浅木色高光
                Container(
                  height: 5,
                  margin: const EdgeInsets.symmetric(horizontal: 2),
                  decoration: const BoxDecoration(
                    borderRadius:
                        BorderRadius.vertical(top: Radius.circular(4)),
                    gradient: LinearGradient(colors: [
                      Color(0xFFB79B8E),
                      Color(0xFFA1887F),
                      Color(0xFFB79B8E),
                    ]),
                  ),
                ),
                // 板缘（前立面）：深木色厚度
                Container(
                  height: 10,
                  decoration: BoxDecoration(
                    borderRadius: const BorderRadius.vertical(
                        bottom: Radius.circular(6)),
                    gradient: const LinearGradient(colors: [
                      Color(0xFF8D6E63),
                      Color(0xFF5D4037),
                      Color(0xFF8D6E63),
                    ]),
                    boxShadow: [
                      BoxShadow(
                          color: Colors.black.withValues(alpha: 0.35),
                          offset: const Offset(0, 5),
                          blurRadius: 8),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  /// 单本"书"的封面：暖色封面 + 左侧书脊 + 词数角标。
  Widget _bookCover(ThemeData theme, Book b, Color color) {
    final isFixed = b.fixed == 1;
    return GestureDetector(
      onTap: () async {
        await Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => BookDetailPage(book: b),
        ));
        await _load();
      },
      onLongPress: () => _deleteBook(b),
      child: AspectRatio(
        // 封面比例 A4（210:297 ≈ 1:1.414），随书架宽度自适应
        aspectRatio: 210 / 297,
        child: Container(
          decoration: BoxDecoration(
            color: color,
            borderRadius: const BorderRadius.only(
              topLeft: Radius.circular(4),
              topRight: Radius.circular(14),
              bottomRight: Radius.circular(14),
              bottomLeft: Radius.circular(4),
            ),
            border: Border(
              left: BorderSide(
                  color: Colors.black.withValues(alpha: 0.25), width: 6),
            ),
            boxShadow: [
              BoxShadow(
                  color: Colors.black.withValues(alpha: 0.18),
                  offset: const Offset(3, 4),
                  blurRadius: 8),
            ],
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 16, 12, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (isFixed)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Text('内置 · 艾宾浩斯',
                        style: TextStyle(
                            fontSize: 10,
                            color: Colors.white.withValues(alpha: 0.8))),
                  ),
                Expanded(
                  child: Center(
                    child: Text(
                      b.name,
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w600,
                          fontSize: 17,
                          height: 1.3),
                    ),
                  ),
                ),
                Align(
                  alignment: Alignment.bottomRight,
                  child: Text('${_counts[b.id] ?? 0} 词',
                      style: TextStyle(
                          fontSize: 12,
                          color: Colors.white.withValues(alpha: 0.85))),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
