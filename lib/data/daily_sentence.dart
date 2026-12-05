import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// 每日英语句子：每次启动从金山词霸获取一次，会话内不再变化。
class DailySentence {
  DailySentence({required this.en, required this.zh, required this.source});
  final String en; // 英文句子
  final String zh; // 中文翻译
  final String source; // 来源标识
}

class DailySentenceService {
  DailySentenceService._();
  static final DailySentenceService instance = DailySentenceService._();

  /// 当前句子（加载完成后赋值；失败时保持 null）
  static final ValueNotifier<DailySentence?> current =
      ValueNotifier<DailySentence?>(null);

  bool _loaded = false;

  /// 每次启动获取一次（幂等）；随机先试一个源，失败自动换另一个。
  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    final sources = ['iciba', 'timelessq']..shuffle();
    for (final source in sources) {
      DailySentence? s;
      try {
        s = source == 'iciba' ? await _fromIciba() : await _fromTimelessq();
      } catch (err) {
        debugPrint('每日句子获取失败($source): $err');
      }
      if (s != null) {
        current.value = s;
        return;
      }
    }
  }

  /// timelessq 随机句子：data.content 英文 + data.note 中文。
  static Future<DailySentence?> _fromTimelessq() async {
    final resp = await http
        .get(Uri.parse('https://api.timelessq.com/english-sentence/random'))
        .timeout(const Duration(seconds: 8));
    if (resp.statusCode != 200) return null;
    final body = jsonDecode(resp.body) as Map<String, dynamic>;
    final data = body['data'] as Map<String, dynamic>?;
    final en = (data?['content'] as String?)?.trim() ?? '';
    final zh = (data?['note'] as String?)?.trim() ?? '';
    if (en.isEmpty) return null;
    return DailySentence(en: en, zh: zh, source: 'timelessq');
  }

  /// 金山词霸每日一句：content 英文 + translation 中文。
  static Future<DailySentence?> _fromIciba() async {
    final now = DateTime.now();
    final title =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    final resp = await http.get(Uri.parse(
        'http://sentence.iciba.com/index.php?c=dailysentence&m=getdetail&title=$title'));
    if (resp.statusCode != 200) return null;
    final body = jsonDecode(resp.body) as Map<String, dynamic>;
    final en = (body['content'] as String?)?.trim() ?? '';
    final zh = (body['note'] as String?)?.trim() ?? '';
    if (en.isEmpty) return null;
    return DailySentence(en: en, zh: zh, source: 'iciba');
  }
}
