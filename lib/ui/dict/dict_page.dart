import 'package:material_ui/material_ui.dart';

import '../../data/dict_json.dart';
import '../../data/models.dart';
import '../books/word_detail_page.dart';

/// 查词：输入单词查询内置词典的全量释义。
class DictPage extends StatefulWidget {
  const DictPage({super.key});

  @override
  State<DictPage> createState() => _DictPageState();
}

class _DictPageState extends State<DictPage> {
  final _ctrl = TextEditingController();
  String _term = '';

  Future<void> _lookup() async {
    final q = _ctrl.text.trim();
    if (q.isEmpty) return;
    await StructuredDictionary.instance.ensureLoaded();
    if (!mounted) return;
    setState(() => _term = q);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('查词'),
        backgroundColor: Colors.transparent,
        scrolledUnderElevation: 0,
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: TextField(
              controller: _ctrl,
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => _lookup(),
              decoration: InputDecoration(
                hintText: '输入单词，回车查询',
                prefixIcon: const Icon(Icons.search),
                isDense: true,
                border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12)),
              ),
            ),
          ),
          Expanded(
            child: _term.isEmpty
                ? Center(
                    child: Text('输入单词查询词典释义',
                        style: theme.textTheme.titleMedium))
                : WordDetailView(
                    key: ValueKey(_term),
                    word: Word(
                        bookId: -1,
                        term: _term,
                        definition: '',
                        createdAt: 0),
                  ),
          ),
        ],
      ),
    );
  }
}
