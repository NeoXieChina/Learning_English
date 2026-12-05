import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../data/db.dart';
import '../../data/dict_json.dart';
import '../../data/models.dart';
import '../../data/online_dict.dart';
import '../books/word_detail_page.dart';

/// 查词：输入即联想（类似搜索引擎推荐），
/// 点建议或回车进入单词详情页；查不到时提示未查询到。
class DictPage extends StatefulWidget {
  const DictPage({super.key});

  @override
  State<DictPage> createState() => _DictPageState();
}

class _DictPageState extends State<DictPage> {
  final _ctrl = TextEditingController();
  Timer? _debounce;
  List<String> _suggestions = [];
  Map<String, String> _previews = {};
  bool _notFound = false;
  List<String> _history = [];

  @override
  void initState() {
    super.initState();
    _loadHistory();
  }

  /// 读取查词历史（新查的在前，最多保留 50 条）。
  Future<void> _loadHistory() async {
    final sp = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() => _history = sp.getStringList('dictHistory') ?? []);
  }

  Future<void> _addHistory(String term) async {
    _history
      ..remove(term)
      ..insert(0, term);
    if (_history.length > 50) _history.removeRange(50, _history.length);
    final sp = await SharedPreferences.getInstance();
    await sp.setStringList('dictHistory', _history);
    if (mounted) setState(() {});
  }

  /// 历史记录弹窗：点词条进详情，右上角可清空。
  Future<void> _showHistory() async {
    await showModalBottomSheet(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 12, 8, 4),
                  child: Text('查词历史'),
                ),
                const Spacer(),
                TextButton(
                  onPressed: () async {
                    setState(() => _history = []);
                    final sp = await SharedPreferences.getInstance();
                    await sp.remove('dictHistory');
                    if (ctx.mounted) Navigator.pop(ctx);
                  },
                  child: const Text('清空'),
                ),
              ],
            ),
            if (_history.isEmpty)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: Text('暂无查词记录')),
              )
            else
              for (final t in _history)
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.history, size: 20),
                  title: Text(t),
                  onTap: () {
                    Navigator.pop(ctx);
                    _openDetail(t);
                  },
                ),
          ],
        ),
      ),
    );
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _ctrl.dispose();
    super.dispose();
  }

  /// 输入变化：200ms 防抖后拉取前缀联想词。
  void _onChanged(String text) {
    _debounce?.cancel();
    final q = text.trim();
    if (q.isEmpty) {
      setState(() {
        _suggestions = [];
        _notFound = false;
      });
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 200), () async {
      final list = await Db.instance.suggestDictJson(q);
      final previews = <String, String>{};
      for (final t in list) {
        final entry = await StructuredDictionary.instance.lookup(t);
        previews[t] = entry?.plainDefinition.split('\n').first ?? '';
      }
      if (!mounted) return;
      setState(() {
        _suggestions = list;
        _previews = previews;
        _notFound = false;
      });
    });
  }

  /// 打开单词详情页。
  Future<void> _openDetail(String term) async {
    _debounce?.cancel();
    setState(() {
      _suggestions = [];
      _notFound = false;
    });
    await StructuredDictionary.instance.ensureLoaded();
    unawaited(_addHistory(term));
    if (!mounted) return;
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => WordDetailPage(
        word: Word(bookId: -1, term: term, definition: '', createdAt: 0),
      ),
    ));
  }

  /// 回车提交：本地词典命中则进详情页；未命中时尝试在线查询补全，
  /// 在线查到则入库并进详情页，仍查不到才提示未查询到。
  Future<void> _submit(String text) async {
    final q = text.trim();
    if (q.isEmpty) return;
    await StructuredDictionary.instance.ensureLoaded();
    var entry = await StructuredDictionary.instance.lookup(q);
    if (!mounted) return;
    if (entry != null) {
      await _openDetail(q);
      return;
    }
    // 本地未命中：尝试在线词典补全
    final online = await OnlineDictionary.instance.lookupAndStore(q);
    if (!mounted) return;
    if (online != null && online.isNotEmpty) {
      await _openDetail(q);
      return;
    }
    setState(() {
      _notFound = true;
      _suggestions = [];
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('查词'),
        backgroundColor: Colors.transparent,
        scrolledUnderElevation: 0,
        actions: [
          IconButton(
            icon: const Icon(Icons.history),
            tooltip: '查词历史',
            onPressed: _showHistory,
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: TextField(
              controller: _ctrl,
              textInputAction: TextInputAction.search,
              onChanged: _onChanged,
              onSubmitted: _submit,
              decoration: InputDecoration(
                hintText: '输入单词，回车查询',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: _ctrl.text.isEmpty
                    ? null
                    : IconButton(
                        icon: const Icon(Icons.clear, size: 18),
                        tooltip: '清空',
                        onPressed: () {
                          _ctrl.clear();
                          _onChanged('');
                        },
                      ),
                isDense: true,
                border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12)),
              ),
            ),
          ),
          Expanded(
            child: _buildBody(theme),
          ),
        ],
      ),
    );
  }

  /// 建议标题：加粗高亮匹配的输入前缀。
  Widget _highlightTerm(String term) {
    final q = _ctrl.text.trim().toLowerCase();
    final t = term.toLowerCase();
    final i = t.indexOf(q);
    if (q.isEmpty || i < 0) {
      return Text(term, style: const TextStyle(fontSize: 15));
    }
    return Text.rich(
      TextSpan(
        style: const TextStyle(fontSize: 15),
        children: [
          TextSpan(text: term.substring(0, i)),
          TextSpan(
              text: term.substring(i, i + q.length),
              style: TextStyle(
                  fontWeight: FontWeight.w700,
                  color: Theme.of(context).colorScheme.primary)),
          TextSpan(text: term.substring(i + q.length)),
        ],
      ),
    );
  }

  Widget _buildBody(ThemeData theme) {
    // 未查询到提示
    if (_notFound) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.search_off,
                size: 48, color: theme.colorScheme.onSurfaceVariant),
            const SizedBox(height: 12),
            const Text('未查询到该单词'),
          ],
        ),
      );
    }
    // 联想建议列表
    if (_suggestions.isNotEmpty) {
      return ListView.builder(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: _suggestions.length,
        itemBuilder: (ctx, i) {
          final term = _suggestions[i];
          return ListTile(
            dense: true,
            leading: const Icon(Icons.text_fields, size: 18),
            title: _highlightTerm(term),
            subtitle: (_previews[term] ?? '').isEmpty
                ? null
                : Text(_previews[term]!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: 12,
                        color: theme.colorScheme.onSurfaceVariant)),
            trailing: const Icon(Icons.chevron_right, size: 18),
            onTap: () => _openDetail(term),
          );
        },
      );
    }
    // 初始提示
    return Center(
      child: Text('输入单词查询词典释义', style: theme.textTheme.titleMedium),
    );
  }
}
