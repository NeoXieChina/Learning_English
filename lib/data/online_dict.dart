import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'db.dart';

/// 在线词典补全：主源金山词霸（iciba），兜底 uapis、dictionaryapi.dev。
/// 结果转结构化词条写入 dict_json 表，之后所有页面直接本地命中，不再依赖网络。
class OnlineDictionary {
  OnlineDictionary._();
  static final OnlineDictionary instance = OnlineDictionary._();

  static const _icibaBase =
      'https://dict-mobile.iciba.com/interface/index.php';
  static const _apiBase = 'https://uapis.cn/api/v1/dictionary/lookup';
  static const _fallbackBase = 'https://api.dictionaryapi.dev/api/v2/entries/en';
  // uapis 接口限 4 QPS：记录上次请求时间，保证间隔 ≥ 300ms
  DateTime _lastCall = DateTime.now().subtract(const Duration(days: 1));

  /// 查询单词并入库（dict_json），返回纯文本释义（带词性）；未找到返回 null。
  /// 主源 iciba，失败时依次回退 uapis、dictionaryapi.dev。
  Future<String?> lookupAndStore(String term) async {
    final t = term.trim();
    if (t.isEmpty) return null;
    final iciba = await _lookupIciba(t);
    if (iciba != null) {
      await _store(t, iciba.senses, iciba.phonetic);
      return _plain(iciba.senses);
    }
    final uapis = await _lookupUapis(t);
    if (uapis != null) {
      await _store(t, uapis.senses, uapis.phonetic);
      return _plain(uapis.senses);
    }
    final fallback = await _lookupFreeDictionary(t);
    if (fallback != null) {
      await _store(t, fallback, '');
      return _plain(fallback);
    }
    return null;
  }

  /// 主源：金山词霸 getsuggest（中文释义，无限制）。
  /// 优先解析 means 数组（词性+释义分开），means 为空时回退 paraphrase 字段。
  Future<_OnlineEntry?> _lookupIciba(String t) async {
    try {
      final resp = await http.get(Uri.parse(
          '$_icibaBase?c=word&m=getsuggest&nums=10&is_need_mean=1'
          '&word=${Uri.encodeQueryComponent(t)}')).timeout(const Duration(seconds: 10));
      if (resp.statusCode != 200) return null;
      final body = jsonDecode(resp.body) as Map<String, dynamic>;
      if (body['status'] != 1) return null;
      final message = body['message'] as List? ?? const [];
      for (final m in message) {
        if (m is! Map) continue;
        if ((m['key'] as String?)?.toLowerCase().trim() != t.toLowerCase()) {
          continue; // 只接受精确匹配的词条
        }
        final senses = <_Sense>[];
        // 优先：means 数组（结构化，词性与释义分开）
        final means = m['means'] as List? ?? const [];
        for (final g in means) {
          if (g is! Map) continue;
          final pos = ((g['part'] as String?) ?? '').trim();
          final defs = (g['means'] as List? ?? const [])
              .whereType<String>()
              .map((x) => x.trim())
              .where((x) => x.isNotEmpty)
              .join('；');
          if (defs.isEmpty) continue;
          senses.add(_Sense(pos: pos, definition: defs));
        }
        // 回退：paraphrase 字段（扁平字符串，格式如 "n.释义;int.释义"）
        if (senses.isEmpty) {
          final paraphrase = ((m['paraphrase'] as String?) ?? '').trim();
          if (paraphrase.isNotEmpty) {
            for (final segment in paraphrase.split(';')) {
              final seg = segment.trim();
              if (seg.isEmpty) continue;
              // 尝试分离词性前缀（如 "n.释义" 或 "int.释义"）
              final dotIdx = seg.indexOf('.');
              if (dotIdx > 0 && dotIdx < 5) {
                final pos = seg.substring(0, dotIdx + 1).trim();
                final def = seg.substring(dotIdx + 1).trim();
                if (def.isNotEmpty) {
                  senses.add(_Sense(pos: pos, definition: def));
                }
              } else {
                senses.add(_Sense(pos: '', definition: seg));
              }
            }
          }
        }
        if (senses.isNotEmpty) return _OnlineEntry(senses: senses, phonetic: '');
      }
      return null;
    } catch (err) {
      debugPrint('在线词典主源失败($t): $err');
      return null;
    }
  }

  /// uapis：中文释义，限速 4 QPS。
  Future<_OnlineEntry?> _lookupUapis(String t) async {
    try {
      // 简单限速，避免超过 4 QPS
      final since = DateTime.now().difference(_lastCall);
      if (since < const Duration(milliseconds: 300)) {
        await Future.delayed(const Duration(milliseconds: 300) - since);
      }
      _lastCall = DateTime.now();
      final resp = await http
          .get(Uri.parse('$_apiBase?word=${Uri.encodeQueryComponent(t)}'))
          .timeout(const Duration(seconds: 10));
      if (resp.statusCode != 200) return null;
      final body = jsonDecode(resp.body) as Map<String, dynamic>;
      if (body['found'] != true) return null;
      final entry = (body['entry'] as Map<String, dynamic>? ?? const {});
      final senses = <_Sense>[];
      for (final d in entry['definitions'] as List? ?? const []) {
        if (d is! Map) continue;
        final meaning = ((d['meaning'] as String?) ?? '').trim();
        if (meaning.isEmpty) continue;
        senses.add(_Sense(
            pos: ((d['part_of_speech'] as String?) ?? '').trim(),
            definition: meaning));
      }
      if (senses.isEmpty) return null;
      final phonetics = (entry['phonetics'] as Map<String, dynamic>? ?? const {});
      final us = (phonetics['us'] as Map<String, dynamic>? ?? const {});
      return _OnlineEntry(
          senses: senses,
          phonetic: (us['text'] as String?) ?? '');
    } catch (err) {
      debugPrint('在线词典补全失败($t): $err');
      return null;
    }
  }

  /// 兜底源：dictionaryapi.dev 英英释义（免费无 key）。
  Future<List<_Sense>?> _lookupFreeDictionary(String t) async {
    try {
      final resp = await http
          .get(Uri.parse('$_fallbackBase/${Uri.encodeQueryComponent(t)}'))
          .timeout(const Duration(seconds: 10));
      if (resp.statusCode != 200) return null;
      final body = jsonDecode(resp.body);
      if (body is! List || body.isEmpty) return null;
      final first = body.first as Map<String, dynamic>;
      final senses = <_Sense>[];
      for (final m in first['meanings'] as List? ?? const []) {
        if (m is! Map) continue;
        for (final d in m['definitions'] as List? ?? const []) {
          if (d is! Map) continue;
          final def = ((d['definition'] as String?) ?? '').trim();
          if (def.isEmpty) continue;
          senses.add(_Sense(
              pos: ((m['partOfSpeech'] as String?) ?? '').trim(),
              definition: def));
          break; // 每个词性取第一条释义即可
        }
        if (senses.length >= 4) break;
      }
      if (senses.isEmpty) return null;
      return senses;
    } catch (err) {
      debugPrint('在线词典兜底失败($t): $err');
      return null;
    }
  }

  Future<void> _store(String t, List<_Sense> senses, String phonetic) async {
    final json = jsonEncode({
      'term': t,
      'phonetic': phonetic,
      'senses': [
        for (final s in senses)
          {'pos': s.pos, 'definition': s.definition, 'examples': const []}
      ],
    });
    await Db.instance.saveDictJsonEntry(t, json);
  }

  static String _plain(List<_Sense> senses) => senses
      .map((s) => '${s.pos} ${s.definition}'.trim())
      .join(';');
}

class _Sense {
  _Sense({required this.pos, required this.definition});
  final String pos;
  final String definition;
}

class _OnlineEntry {
  _OnlineEntry({required this.senses, required this.phonetic});
  final List<_Sense> senses;
  final String phonetic;
}
