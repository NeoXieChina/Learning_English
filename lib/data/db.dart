import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'models.dart';
import 'importers.dart' show cleanDictText;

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
      version: 2,
      onCreate: _onCreate,
      onUpgrade: (db, oldV, newV) async => _ensureDictTable(db),
    );
    return _db!;
  }

  Future<void> _onCreate(Database db, int version) async {
    await db.execute('''
      CREATE TABLE books(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL UNIQUE,
        createdAt INTEGER NOT NULL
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
  }

  Future<void> _ensureDictTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS dict_entries(
        term TEXT NOT NULL,
        definition TEXT NOT NULL
      )''');
    await db.execute(
        'CREATE INDEX IF NOT EXISTS idx_dict_term ON dict_entries(term)');
  }

  // ---------- 词书 ----------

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
    await db.delete('words', where: 'bookId=?', whereArgs: [id]);
    await db.delete('books', where: 'id=?', whereArgs: [id]);
  }

  // ---------- 单词 ----------

  Future<int> addWord(Word w) async =>
      (await database).insert('words', w.toMap(), conflictAlgorithm: ConflictAlgorithm.ignore);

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

  // ---------- 词典（入库，查询走索引） ----------

  /// 批量写入词典条目（导入完成后一次性入库）。
  Future<void> saveDictEntries(Map<String, String> entries) async {
    final db = await database;
    await db.delete('dict_entries'); // 重新导入时清空旧词典
    await db.transaction((txn) async {
      final batch = txn.batch();
      for (final e in entries.entries) {
        batch.insert('dict_entries', {'term': e.key, 'definition': e.value});
      }
      await batch.commit(noResult: true);
    });
  }

  Future<int> dictEntryCount() async {
    final r = await (await database).rawQuery('SELECT COUNT(*) c FROM dict_entries');
    return (r.first['c'] as int?) ?? 0;
  }

  /// 查词：term 上有索引，单次查询毫秒级。
  Future<String?> lookupDict(String term) async {
    final rows = await (await database).query('dict_entries',
        where: 'term=?', whereArgs: [term.toLowerCase().trim()], limit: 1);
    if (rows.isEmpty) return null;
    return rows.first['definition'] as String?;
  }

  /// 取前 [limit] 条样例，方便检查词典结构。
  Future<List<Map<String, String>>> sampleDictEntries(int limit) async {
    final rows = await (await database)
        .query('dict_entries', limit: limit, orderBy: 'rowid');
    return rows
        .map((m) => {'term': m['term'] as String, 'definition': m['definition'] as String})
        .toList();
  }

  /// 清洗已入库的带标记释义（老版本导入的原始 XML/HTML 文本）。
  /// 返回清洗的条数；没有需要清洗的返回 0，开销极小。
  Future<int> cleanDictEntriesIfNeeded() async {
    final db = await database;
    final rows = await db.query('dict_entries',
        columns: ['rowid', 'definition'],
        where: 'definition LIKE ? OR definition LIKE ?',
        whereArgs: ['%<%', '%&x{%']);
    var cleaned = 0;
    for (final r in rows) {
      final cleanedDef = cleanDictText(r['definition'] as String);
      if (cleanedDef != r['definition']) {
        await db.update('dict_entries', {'definition': cleanedDef},
            where: 'rowid=?', whereArgs: [r['rowid']]);
        cleaned++;
      }
    }
    return cleaned;
  }

  /// 清空词书、单词与学习统计（保留词典），测试用。
  Future<void> clearStudyData() async {
    final db = await database;
    await db.delete('words');
    await db.delete('books');
    await db.delete('daystats');
  }

  /// 清空词典条目，测试用。
  Future<void> clearDictionary() async {
    final db = await database;
    await db.delete('dict_entries');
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

