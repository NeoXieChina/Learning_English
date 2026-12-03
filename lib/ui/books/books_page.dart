import 'package:material_ui/material_ui.dart';

import '../widgets/responsive.dart';
import '../widgets/staggered_item.dart';
import 'book_detail_page.dart';
import '../../data/db.dart';
import '../../data/models.dart';

/// 词书页：分组管理词书、导入 CSV/TXT 词库、导入离线词典。
class BooksPage extends StatefulWidget {
  const BooksPage({super.key});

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

  // 导入词库入口暂时停用（已预置默认词书），原导入逻辑已随旧词典表一并移除

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('词书'),
        backgroundColor: Colors.transparent,
        scrolledUnderElevation: 0,
      ),
      body: ContentBox(
        child: _books.isEmpty
          ? Center(child: Text('还没有词书，点右上角新建', style: theme.textTheme.titleMedium))
          : ListView(
              padding: EdgeInsets.fromLTRB(
                  16, 16, 16, 16 + MediaQuery.of(context).padding.bottom),
              children: [
                for (var i = 0; i < _books.length; i++)
                  StaggeredItem(
                    controller: _stagger,
                    index: i.clamp(0, 5),
                    child: Card(
                      child: ListTile(
                        title: Text(_books[i].name,
                            style: const TextStyle(fontSize: 20)),
                        subtitle: Text('${_counts[_books[i].id] ?? 0} 词'),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            // 导入词库入口暂时停用（已预置默认词书）
                            IconButton(
                              icon: const Icon(Icons.file_upload_outlined),
                              tooltip: '导入词库（暂时停用）',
                              onPressed: null,
                            ),
                            IconButton(
                              icon: const Icon(Icons.delete_outline),
                              onPressed: () async {
                                await Db.instance.deleteBook(_books[i].id!);
                                await _load();
                              },
                            ),
                          ],
                        ),
                        onTap: () async {
                          // 进入词书详情：查看/搜索/删除单词
                          await Navigator.of(context).push(MaterialPageRoute(
                            builder: (_) => BookDetailPage(book: _books[i]),
                          ));
                          await _load();
                        },
                      ),
                    ),
                  ),
              ],
            ),
      ),
      floatingActionButton: Padding(
        // extendBody 后内层页面延伸到导航栏后面，FAB 需要额外抬升
        padding: EdgeInsets.only(bottom: MediaQuery.of(context).padding.bottom),
        child: FloatingActionButton(
          onPressed: _addBook,
          child: const Icon(Icons.add),
        ),
      ),
    );
  }
}
