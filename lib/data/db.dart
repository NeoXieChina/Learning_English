import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'models.dart';

/// 本地 SQLite 数据库。移动端用 sqflite，桌面端自动切 ffi，
/// 全部数据实时写入，闪退不丢。
class Db {
  Db._();
  static final Db instance = Db._();

  Database? _db;
  bool _ffiInited = false;

  Future<Database> get database async {
    if (_db != null) return _db!;
    if (!kIsWeb && !_ffiInited && (Platform.isWindows || Platform.isLinux || Platform.isMacOS)) {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      _ffiInited = true;
    }
    if (kIsWeb) {
      _db = await openDatabase('learn_english.db', version: 1, onCreate: _onCreate);
      return _db!;
    }
    final isDesktop =
        Platform.isWindows || Platform.isLinux || Platform.isMacOS;
    late final String dbPath;
    if (isDesktop) {
      final docs = await getApplicationDocumentsDirectory();
      dbPath = p.join(docs.path, 'learn_english', 'learn_english.db');
    } else {
      dbPath = p.join(await getDatabasesPath(), 'learn_english.db');
    }
    _db = await openDatabase(
      dbPath,
      version: 5,
      onCreate: _onCreate,
      onUpgrade: (db, oldV, newV) async {
        await _ensureDictTable(db);
        if (oldV < 4) await _ensureFixedBooks(db);
      },
    );
    return _db!;
  }

  Future<void> _onCreate(Database db, int version) async {
    await db.execute('''
      CREATE TABLE books(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL UNIQUE,
        createdAt INTEGER NOT NULL,
        fixed INTEGER NOT NULL DEFAULT 0
      )''');
    await db.execute('''
      CREATE TABLE words(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        bookId INTEGER NOT NULL,
        term TEXT NOT NULL,
        definition TEXT NOT NULL DEFAULT '',
        example TEXT NOT NULL DEFAULT '',
        exampleCn TEXT NOT NULL DEFAULT '',
        createdAt INTEGER NOT NULL,
        box INTEGER NOT NULL DEFAULT 0,
        easiness REAL NOT NULL DEFAULT 2.5,
        intervalDays INTEGER NOT NULL DEFAULT 0,
        dueAt INTEGER NOT NULL DEFAULT 0,
        correct INTEGER NOT NULL DEFAULT 0,
        wrong INTEGER NOT NULL DEFAULT 0,
        lastReviewAt INTEGER NOT NULL DEFAULT 0,
        UNIQUE(bookId, term)
      )''');
    await db.execute('CREATE INDEX idx_words_book ON words(bookId)');
    await db.execute('CREATE INDEX idx_words_due ON words(dueAt)');
    await db.execute('''
      CREATE TABLE daystats(
        date TEXT PRIMARY KEY,
        newCount INTEGER NOT NULL DEFAULT 0,
        reviewCount INTEGER NOT NULL DEFAULT 0,
        correctCount INTEGER NOT NULL DEFAULT 0,
        wrongCount INTEGER NOT NULL DEFAULT 0
      )''');
    await db.execute('''
      CREATE TABLE dictionaries(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        format TEXT NOT NULL,
        entryCount INTEGER NOT NULL DEFAULT 0,
        createdAt INTEGER NOT NULL
      )''');
    await _ensureDictTable(db);
    await _ensureFixedBooks(db);
  }

  /// 艾宾浩斯记忆法阶段词书（默认内置，不可删除）。
  static const _stageNames = [
    '新词',
    '1天复习',
    '2天复习',
    '4天复习',
    '8天复习',
    '16天复习',
    '长期记忆',
  ];

  /// 确保默认艾宾浩斯阶段词书存在（fixed=1，不可删除）。
  Future<void> _ensureFixedBooks(Database db) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    // 旧版（v3 及更早）的 books 表没有 fixed 列，先补齐再写入
    final cols = await db.rawQuery('PRAGMA table_info(books)');
    final hasFixed = cols.any((c) => c['name'] == 'fixed');
    if (!hasFixed) {
      await db.execute(
          'ALTER TABLE books ADD COLUMN fixed INTEGER NOT NULL DEFAULT 0');
    }
    for (final name in _stageNames) {
      await db.execute(
          'INSERT OR IGNORE INTO books(name, createdAt, fixed) VALUES(?, ?, 1)',
          [name, now]);
      // 用户之前手工建过同名词书的，也标记为固定
      await db.update('books', {'fixed': 1}, where: 'name=?', whereArgs: [name]);
    }
  }

  Future<void> _ensureDictTable(Database db) async {
    // 旧版纯文本词典表已废弃，由 dict_json（结构化 JSON）替代
    await db.execute('DROP TABLE IF EXISTS dict_entries');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS dict_json(
        term TEXT PRIMARY KEY,
        data TEXT NOT NULL
      )''');
  }

  // ---------- 词书 ----------

  /// 把单词加入词书（只存单词，释义由词典提供；重复添加返回 false）。
  Future<bool> addTermToBook(int bookId, String term) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final n = await (await database).insert(
        'words',
        {
          'bookId': bookId,
          'term': term,
          'definition': '',
          'createdAt': now,
          'box': 0,
          'dueAt': now,
        },
        conflictAlgorithm: ConflictAlgorithm.ignore);
    return n > 0;
  }

  Future<List<Book>> books() async {
    final rows = await (await database).query('books', orderBy: 'id');
    return rows.map(Book.fromMap).toList();
  }

  Future<int> addBook(String name) async {
    final db = await database;
    final existing = await db.query('books', where: 'name=?', whereArgs: [name]);
    if (existing.isNotEmpty) return existing.first['id'] as int;
    return db.insert('books', {'name': name, 'createdAt': DateTime.now().millisecondsSinceEpoch});
  }

  Future<void> deleteBook(int id) async {
    final db = await database;
    // 默认艾宾浩斯阶段词书不可删除
    final rows = await db.query('books', where: 'id=?', whereArgs: [id]);
    if (rows.isEmpty || ((rows.first['fixed'] as int?) ?? 0) == 1) return;
    await db.delete('words', where: 'bookId=?', whereArgs: [id]);
    await db.delete('books', where: 'id=?', whereArgs: [id]);
  }

  // ---------- 单词 ----------

  Future<int> addWord(Word w) async =>
      (await database).insert('words', w.toMap(), conflictAlgorithm: ConflictAlgorithm.ignore);

  /// 同名词书是否已存在（预置词书导入幂等用）。
  Future<bool> hasBook(String name) async {
    final r = await (await database)
        .query('books', where: 'name=?', whereArgs: [name], limit: 1);
    return r.isNotEmpty;
  }

  /// 创建词书并批量写入单词。
  /// 词书只存单词不存释义，释义在运行时由默认词典提供。
  /// 分批事务入库，onProgress 上报进度 0~1。
  Future<void> createBookWithTerms(String name, List<String> terms,
      {void Function(double)? onProgress}) async {
    final db = await database;
    final now = DateTime.now().millisecondsSinceEpoch;
    final bookId = await db
        .insert('books', {'name': name, 'createdAt': now, 'fixed': 0});
    const chunk = 500;
    for (var i = 0; i < terms.length; i += chunk) {
      final end = (i + chunk).clamp(0, terms.length);
      await db.transaction((txn) async {
        final batch = txn.batch();
        for (final t in terms.sublist(i, end)) {
          batch.insert('words', {
            'bookId': bookId,
            'term': t,
            'definition': '',
            'createdAt': now,
            'box': 0,
            'dueAt': now,
          }, conflictAlgorithm: ConflictAlgorithm.ignore);
        }
        await batch.commit(noResult: true);
      });
      onProgress?.call(end / terms.length);
    }
  }

  /// 更新释义（词典补全用）。
  Future<void> updateDefinition(int id, String definition) async {
    final db = await database;
    await db.update('words', {'definition': definition}, where: 'id=?', whereArgs: [id]);
  }

  Future<void> updateWordSrs(Word w) async {
    final db = await database;
    await db.update(
      'words',
      {
        'box': w.box,
        'easiness': w.easiness,
        'intervalDays': w.intervalDays,
        'dueAt': w.dueAt,
        'correct': w.correct,
        'wrong': w.wrong,
        'lastReviewAt': w.lastReviewAt,
      },
      where: 'id=?',
      whereArgs: [w.id],
    );
  }

  Future<List<Word>> wordsOfBook(int bookId) async {
    final rows = await (await database)
        .query('words', where: 'bookId=?', orderBy: 'createdAt, id', whereArgs: [bookId]);
    return rows.map(Word.fromMap).toList();
  }

  /// 到期复习队列（dueAt <= 今天结束；box>0 已学过）。
  Future<List<Word>> dueWords(int bookId, int endOfTodayMs) async {
    final rows = await (await database).query('words',
        where: 'bookId=? AND box>0 AND dueAt<=?',
        whereArgs: [bookId, endOfTodayMs],
        orderBy: 'dueAt');
    return rows.map(Word.fromMap).toList();
  }

  /// 根据单词的 box（0-6+）返回对应的艾宾浩斯阶段词书 id。
  Future<int?> stageBookIdByBox(int box) async {
    final stage = box.clamp(0, _stageNames.length - 1);
    final rows = await (await database).query('books',
        where: 'fixed=1 AND name=?', whereArgs: [_stageNames[stage]]);
    return rows.isEmpty ? null : rows.first['id'] as int?;
  }

  /// 全库未学新词（box==0）。
  Future<List<Word>> newWordsAll() async {
    final rows =
        await (await database).query('words', where: 'box=0', orderBy: 'createdAt');
    return rows.map(Word.fromMap).toList();
  }

  /// 全库单词（跨词书）。
  Future<List<Word>> allWords() async {
    final rows = await (await database).query('words', orderBy: 'createdAt');
    return rows.map(Word.fromMap).toList();
  }

  /// 全库到期复习词（box>=1 且 dueAt<=endOfTodayMs）。
  Future<List<Word>> dueWordsAll(int endOfTodayMs) async {
    final rows = await (await database).query('words',
        where: 'box>0 AND dueAt<=?',
        whereArgs: [endOfTodayMs],
        orderBy: 'dueAt');
    return rows.map(Word.fromMap).toList();
  }

  Future<int> countNewLearned(int bookId) async {
    final r = await (await database)
        .rawQuery('SELECT COUNT(*) c FROM words WHERE bookId=? AND box>0', [bookId]);
    return (r.first['c'] as int?) ?? 0;
  }

  Future<int> totalWords() async {
    final r = await (await database).rawQuery('SELECT COUNT(*) c FROM words');
    return (r.first['c'] as int?) ?? 0;
  }

  // ---------- 每日统计 ----------

  Future<void> bumpDayStat({required bool isNew, required bool correct}) async {
    final db = await database;
    final date = DateTime.now().toIso8601String().substring(0, 10);
    await db.execute('''
      INSERT INTO daystats(date, newCount, reviewCount, correctCount, wrongCount)
      VALUES(?, ?, ?, ?, ?)
      ON CONFLICT(date) DO UPDATE SET
        newCount = newCount + ?,
        reviewCount = reviewCount + ?,
        correctCount = correctCount + ?,
        wrongCount = wrongCount + ?
    ''', [
      date,
      isNew ? 1 : 0, correct ? 1 : 0, correct ? 1 : 0, correct ? 0 : 1,
      isNew ? 1 : 0, correct ? 1 : 0, correct ? 1 : 0, correct ? 0 : 1,
    ]);
  }

  Future<List<DayStat>> dayStats(int days) async {
    final db = await database;
    final from = DateTime.now()
        .subtract(Duration(days: days - 1))
        .toIso8601String()
        .substring(0, 10);
    final rows = await db
        .query('daystats', where: 'date>=?', whereArgs: [from], orderBy: 'date');
    return rows.map(DayStat.fromMap).toList();
  }

  /// 掌握程度分布：新词 / 初记(box 1-2) / 熟悉(3-4) / 已掌握(>=5)。
  Future<List<MasteryBucket>> masteryDistribution() async {
    final db = await database;
    final rows = await db.rawQuery('''
      SELECT
        SUM(CASE WHEN box=0 THEN 1 ELSE 0 END) a,
        SUM(CASE WHEN box BETWEEN 1 AND 2 THEN 1 ELSE 0 END) b,
        SUM(CASE WHEN box BETWEEN 3 AND 4 THEN 1 ELSE 0 END) c,
        SUM(CASE WHEN box>=5 THEN 1 ELSE 0 END) d
      FROM words
    ''');
    final m = rows.first;
    int v(String k) => (m[k] as int?) ?? 0;
    return [
      MasteryBucket('新词', v('a')),
      MasteryBucket('初记', v('b')),
      MasteryBucket('熟悉', v('c')),
      MasteryBucket('已掌握', v('d')),
    ];
  }

  /// 清空词书、单词与学习统计（保留词典），测试用。
  Future<void> clearStudyData() async {
    final db = await database;
    await db.delete('words');
    await db.delete('books');
    await db.delete('daystats');
  }

  /// 清空结构化词典条目，测试用。
  Future<void> clearDictionary() async {
    final db = await database;
    await db.delete('dict_json');
  }

  // ---------- 结构化词典（JSON，词性/释义/例句分开） ----------

  /// 批量写入结构化词典（每行一个词条 JSON），一次性入库。
  Future<void> saveDictJsonLines(List<String> lines) async {
    final db = await database;
    await db.delete('dict_json'); // 重新导入时清空
    await db.transaction((txn) async {
      final batch = txn.batch();
      for (final line in lines) {
        if (line.isEmpty) continue;
        final j = jsonDecode(line) as Map<String, dynamic>;
        batch.insert(
          'dict_json',
          {'term': (j['term'] as String).toLowerCase(), 'data': line},
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      await batch.commit(noResult: true);
    });
  }

  Future<int> dictJsonCount() async {
    final r = await (await database).rawQuery('SELECT COUNT(*) c FROM dict_json');
    return (r.first['c'] as int?) ?? 0;
  }

  /// 写入/更新单条结构化词典（在线补全用）。
  Future<void> saveDictJsonEntry(String term, String data) async {
    final db = await database;
    await db.insert(
      'dict_json',
      {'term': term.toLowerCase().trim(), 'data': data},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// 相似词干扰项：与 term 同首字母的随机词典词（含中文释义）。
  /// 返回 (word, 中文释义) 列表。
  Future<List<(String, String)>> similarDictEntries(String term,
      {int count = 12}) async {
    final db = await database;
    final t = term.toLowerCase().trim();
    final like = t.isEmpty ? '%' : '${t[0]}%';
    final rows = await db.rawQuery(
        'SELECT term, data FROM dict_json WHERE term LIKE ? AND term != ? '
        'ORDER BY RANDOM() LIMIT ?',
        [like, t, count]);
    final out = <(String, String)>[];
    for (final r in rows) {
      final o = jsonDecode(r['data'] as String) as Map<String, dynamic>;
      final senses = (o['senses'] as List? ?? []);
      final def = senses.isEmpty
          ? ''
          : ((senses.first as Map)['definition'] as String?) ?? '';
      if (def.isNotEmpty) out.add((r['term'] as String, def));
    }
    return out;
  }

  /// 查词：返回该词的结构化 JSON 字符串（词性/释义/例句已分开），无则 null。
  Future<String?> lookupDictJson(String term) async {
    final rows = await (await database).query('dict_json',
        columns: ['data'],
        where: 'term=?',
        whereArgs: [term.toLowerCase().trim()],
        limit: 1);
    if (rows.isEmpty) return null;
    return rows.first['data'] as String?;
  }

  /// 批量查词典条目：分批 IN 查询，返回 [{'term':..., 'data':...}]。
  Future<List<Map<String, Object?>>> lookupDictJsonMany(
      List<String> terms) async {
    const chunk = 500;
    final out = <Map<String, Object?>>[];
    final db = await database;
    for (var i = 0; i < terms.length; i += chunk) {
      final part = terms.sublist(i, (i + chunk).clamp(0, terms.length));
      final rows = await db.query('dict_json',
          columns: ['term', 'data'],
          where: 'term IN (${List.filled(part.length, '?').join(",")})',
          whereArgs: part);
      out.addAll(rows);
    }
    return out;
  }

  /// 前缀联想：按 term 前缀匹配词典词条，最多返回 20 条（小写）。
  Future<List<String>> suggestDictJson(String prefix) async {
    final rows = await (await database).query('dict_json',
        columns: ['term'],
        where: 'term LIKE ?',
        whereArgs: ['${prefix.toLowerCase().trim()}%'],
        orderBy: 'term',
        limit: 20);
    return rows.map((r) => r['term'] as String).toList();
  }

  // ---------- 备份 ----------

  Future<String> exportJson() async {
    final db = await database;
    final out = {
      'version': 1,
      'books': await db.query('books'),
      'words': await db.query('words'),
      'daystats': await db.query('daystats'),
    };
    return const JsonEncoder.withIndent('  ').convert(out);
  }

  Future<void> importJson(String content) async {
    final db = await database;
    final data = jsonDecode(content) as Map<String, dynamic>;
    await db.transaction((txn) async {
      for (final b in (data['books'] as List? ?? [])) {
        await txn.insert('books', Map<String, Object?>.from(b as Map),
            conflictAlgorithm: ConflictAlgorithm.replace);
      }
      for (final w in (data['words'] as List? ?? [])) {
        await txn.insert('words', Map<String, Object?>.from(w as Map),
            conflictAlgorithm: ConflictAlgorithm.replace);
      }
      for (final s in (data['daystats'] as List? ?? [])) {
        await txn.insert('daystats', Map<String, Object?>.from(s as Map),
            conflictAlgorithm: ConflictAlgorithm.replace);
      }
    });
  }
}

