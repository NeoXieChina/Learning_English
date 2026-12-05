import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;
import 'package:shared_preferences/shared_preferences.dart';

import '../controllers/app_state.dart';
import 'db.dart';
import 'models.dart';

/// 结构化词典条目：词性/释义/例句已分开，来自 powerword 词典 JSONL。
class DictEntry {
  DictEntry({
    required this.term,
    this.phonetic = '',
    required this.senses,
    this.derivatives = const [],
    this.extra = const [],
    this.definition = '',
    this.collins = 0,
    this.oxford = 0,
    this.tag = '',
    this.bnc = 0,
    this.frq = 0,
    this.exchange = '',
  });

  final String term;
  final String phonetic;
  final List<DictSense> senses;
  final List<DictDerivative> derivatives; // 同词条内的派生词
  final List<DictExtra> extra; // 冷门标记（YD/DC/CK 等），按 tag 结构化留存
  final String definition; // 英文释义（每行一个）
  final int collins; // 柯林斯星级（0-5）
  final int oxford; // 牛津三千核心词汇
  final String tag; // 标签（zk/gk/cet4/cet6/ky/toefl/gre，空格分割）
  final int bnc; // 英国国家语料库词频顺序
  final int frq; // 当代语料库词频顺序
  final String exchange; // 时态复数等变换，"/"分割

  /// 纯文本释义（按义项拼接），用于 words 表的 definition 字段。
  String get plainDefinition =>
      senses.map((s) => '${s.pos} ${s.definition}'.trim()).join('\n');

  factory DictEntry.fromJson(Map<String, dynamic> j) => DictEntry(
        term: j['term'] as String,
        phonetic: (j['phonetic'] as String?) ?? '',
        senses: (j['senses'] as List? ?? [])
            .map((s) => DictSense.fromJson(s as Map<String, dynamic>))
            .toList(),
        derivatives: (j['derivatives'] as List? ?? [])
            .map((d) => DictDerivative.fromJson(d as Map<String, dynamic>))
            .toList(),
        extra: (j['extra'] as List? ?? [])
            .map((e) => DictExtra.fromJson(e as Map<String, dynamic>))
            .toList(),
        definition: (j['definition'] as String?) ?? '',
        collins: (j['collins'] as int?) ?? 0,
        oxford: (j['oxford'] as int?) ?? 0,
        tag: (j['tag'] as String?) ?? '',
        bnc: (j['bnc'] as int?) ?? 0,
        frq: (j['frq'] as int?) ?? 0,
        exchange: (j['exchange'] as String?) ?? '',
      );
}

class DictDerivative {
  DictDerivative({
    required this.term,
    this.pos = '',
    this.definition = '',
  });

  final String term;
  final String pos;
  final String definition;

  factory DictDerivative.fromJson(Map<String, dynamic> j) => DictDerivative(
        term: (j['term'] as String?) ?? '',
        pos: (j['pos'] as String?) ?? '',
        definition: (j['definition'] as String?) ?? '',
      );
}

class DictExtra {
  DictExtra({required this.tag, required this.text});

  final String tag; // 原始标记名，如 YD / DC / CK
  final String text;

  factory DictExtra.fromJson(Map<String, dynamic> j) => DictExtra(
        tag: (j['tag'] as String?) ?? '',
        text: (j['text'] as String?) ?? '',
      );
}

class DictSense {
  DictSense({
    required this.pos,
    required this.definition,
    required this.examples,
  });

  final String pos; // 词性，如 n. / vt.
  final String definition; // 释义
  final List<DictExample> examples;

  factory DictSense.fromJson(Map<String, dynamic> j) => DictSense(
        pos: (j['pos'] as String?) ?? '',
        definition: (j['definition'] as String?) ?? '',
        examples: (j['examples'] as List? ?? [])
            .map((e) => DictExample.fromJson(e as Map<String, dynamic>))
            .toList(),
      );
}

class DictExample {
  DictExample({required this.en, required this.cn});

  final String en;
  final String cn;

  factory DictExample.fromJson(Map<String, dynamic> j) => DictExample(
        en: (j['en'] as String?) ?? '',
        cn: (j['cn'] as String?) ?? '',
      );
}

/// 内置结构化词典：首次启动把 assets/dict/dict.jsonl 一次性导入 dict_json 表。
class StructuredDictionary {
  StructuredDictionary._();
  static final StructuredDictionary instance = StructuredDictionary._();

  static const _assetPath = 'assets/dict/dict.jsonl';
  static const _loadedFlag = 'dictJsonLoaded';

  bool _loaded = false;

  Future<void> ensureLoaded() async {
    if (_loaded) return;
    final sp = await SharedPreferences.getInstance();
    if (sp.getBool(_loadedFlag) == true && await Db.instance.dictJsonCount() > 0) {
      _loaded = true;
      return;
    }
    final text = await rootBundle.loadString(_assetPath);
    await Db.instance.saveDictJsonLines(
        const LineSplitter().convert(text));
    await sp.setBool(_loadedFlag, true);
    _loaded = true;
  }

  /// 查词（不区分大小写），返回结构化条目；无则 null。
  Future<DictEntry?> lookup(String term) async {
    final jsonStr = await Db.instance.lookupDictJson(term);
    if (jsonStr == null) return null;
    return DictEntry.fromJson(jsonDecode(jsonStr) as Map<String, dynamic>);
  }

  /// 批量查词（不区分大小写）：分批 IN 查询，词书列表页用。
  /// 返回映射键为小写单词。
  Future<Map<String, DictEntry>> lookupMany(Iterable<String> terms) async {
    final out = <String, DictEntry>{};
    final lowered =
        terms.map((t) => t.toLowerCase().trim()).toSet().toList();
    if (lowered.isEmpty) return out;
    const chunk = 500;
    for (var i = 0; i < lowered.length; i += chunk) {
      final part = lowered.sublist(i, (i + chunk).clamp(0, lowered.length));
      final rows = await Db.instance.lookupDictJsonMany(part);
      for (final r in rows) {
        final o = jsonDecode(r['data'] as String) as Map<String, dynamic>;
        final entry = DictEntry.fromJson(o);
        out[(r['term'] as String).toLowerCase()] = entry;
      }
    }
    return out;
  }
}

/// 预置数据：默认词书 + 一批常用词（释义从内置词典补全）。
class Seed {
  Seed._();
  static const _presetBookName = '默认词书';
  static const _presetWords = [
    'abandon', 'ability', 'absorb', 'abstract', 'academic',
    'accept', 'access', 'achieve', 'acquire', 'adapt',
    'adjust', 'admire', 'admit', 'adopt', 'advance',
    'advantage', 'adventure', 'advice', 'afford', 'against',
  ];

  static Future<void> ensureSeeded() async {
    await StructuredDictionary.instance.ensureLoaded();

    final db = Db.instance;
    final books = await db.books();
    if (books.isNotEmpty) return; // 已有词书，不重复预置

    final bookId = await db.addBook(_presetBookName);
    for (final term in _presetWords) {
      final entry = await StructuredDictionary.instance.lookup(term);
      final sense = (entry?.senses.isEmpty ?? true) ? null : entry!.senses.first;
      final ex = (sense?.examples.isEmpty ?? true) ? null : sense!.examples.first;
      await db.addWord(Word(
        bookId: bookId,
        term: term,
        definition: entry?.plainDefinition ?? '',
        example: ex?.en ?? '',
        exampleCn: ex?.cn ?? '',
        createdAt: DateTime.now().millisecondsSinceEpoch,
      ));
    }
    if (AppState.instance.currentBookId == -1) {
      AppState.instance.currentBookId = bookId;
      await AppState.instance.save();
    }
  }
}
