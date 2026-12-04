import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/db.dart';
import '../data/models.dart';
import '../data/srs.dart';

/// 全局应用状态：设置 + 每日学习队列。
/// 全部数据实时写 SQLite / SharedPreferences，闪退不丢。
class AppState extends ChangeNotifier {
  AppState._();
  static final AppState instance = AppState._();

  // ---- 设置 ----
  int dailyNewLimit = 20; // 每日新学上限
  int dailyReviewLimit = 100; // 每日复习上限
  int studyModeIndex = 0; // 0 翻卡 1 选择题 2 拼写
  int currentBookId = -1;
  int bgColorValue = 0xFFF5F1E8; // 界面背景色，默认木白

  Future<void> load() async {
    final sp = await SharedPreferences.getInstance();
    dailyNewLimit = sp.getInt('dailyNewLimit') ?? 20;
    dailyReviewLimit = sp.getInt('dailyReviewLimit') ?? 100;
    studyModeIndex = sp.getInt('studyModeIndex') ?? 0;
    currentBookId = sp.getInt('currentBookId') ?? -1;
    bgColorValue = sp.getInt('bgColorValue') ?? 0xFFF5F1E8;
  }

  Future<void> save() async {
    final sp = await SharedPreferences.getInstance();
    await sp.setInt('dailyNewLimit', dailyNewLimit);
    await sp.setInt('dailyReviewLimit', dailyReviewLimit);
    await sp.setInt('studyModeIndex', studyModeIndex);
    await sp.setInt('currentBookId', currentBookId);
    await sp.setInt('bgColorValue', bgColorValue);
  }

  static String todayKey() {
    final n = DateTime.now();
    return '${n.year}-${n.month.toString().padLeft(2, '0')}-${n.day.toString().padLeft(2, '0')}';
  }

  /// 今日已学数量（新学+复习），按 daystats 与上限取 min。
  Future<(int, int)> todayProgress() async {
    final stats = await Db.instance.dayStats(1);
    final today = stats.where((s) => s.date == todayKey()).toList();
    if (today.isEmpty) return (0, 0);
    return (today.first.newCount, today.first.reviewCount);
  }

  int endOfTodayMs() {
    final n = DateTime.now();
    final end = DateTime(n.year, n.month, n.day).add(const Duration(days: 1));
    return end.millisecondsSinceEpoch;
  }
}

/// 一次学习会话：由新词队列 + 复习队列组成。
class StudySession {
  StudySession(this.words, this.isNewWord);

  final List<Word> words;
  final List<bool> isNewWord; // 与 words 对齐
  int index = 0;
  int get total => words.length;
  bool get done => index >= total;

  Word get current => words[index];
  bool get currentIsNew => isNewWord[index];

  void advance() {
    index++;
  }
}

/// 提交一次复习结果并落库。
Future<int> submitReview(Word w, {required bool isNew, required int quality}) async {
  final now = DateTime.now().millisecondsSinceEpoch;
  final r = applyReview(
    box: w.box,
    easiness: w.easiness,
    intervalDays: w.intervalDays,
    quality: quality,
    nowMs: now,
  );
  final updated = w.copyWith(
    box: r.box,
    easiness: r.easiness,
    intervalDays: r.intervalDays,
    dueAt: r.dueAt,
    correct: w.correct + (quality >= 3 ? 1 : 0),
    wrong: w.wrong + (quality >= 3 ? 0 : 1),
    lastReviewAt: now,
  );
  await Db.instance.updateWordSrs(updated);
  await Db.instance.bumpDayStat(isNew: isNew, correct: quality >= 3);
  return r.box;
}

/// 将单词移动到其 SRS 阶段对应的艾宾浩斯词书（已是目标词书则不动）。
Future<void> moveWordToStage(Word w, int newBox) async {
  final stageId = await Db.instance.stageBookIdByBox(newBox);
  if (stageId == null || stageId == w.bookId) return;
  final db = await Db.instance.database;
  await db.update('words', {'bookId': stageId}, where: 'id=?', whereArgs: [w.id]);
}

/// 组建学习会话：先选词书（null = 全部词书），再选学习部分（null = 全部阶段）。
/// stage 0 = 新词；1-5 = 各复习阶段；6 = 长期记忆（box>=6）。
/// ignoreLimits = true 时不限每日上限与到期时间（用于完成后重开本轮）。
Future<StudySession?> buildSession({int? bookId, int? stage, bool ignoreLimits = false}) async {
  final state = AppState.instance;
  final end = state.endOfTodayMs();
  final (newDone, reviewDone) = await state.todayProgress();
  final words = <Word>[];
  final isNew = <bool>[];

  bool inScope(Word w) => bookId == null || w.bookId == bookId;
  bool inStage(Word w) => stage == null || w.box.clamp(0, 6) == stage;

  if (ignoreLimits) {
    // 重开本轮：范围内全部单词，不按每日上限与到期时间筛选
    final all = (await Db.instance.allWords()).where(inScope).where(inStage).toList();
    for (final w in all) {
      words.add(w);
      isNew.add(w.box == 0);
    }
    if (words.isEmpty) return null;
    return StudySession(words, isNew);
  }

  // 复习部分：到期词（阶段=全部时也包含在内，排在前面）
  if (stage == null || stage >= 1) {
    final due =
        (await Db.instance.dueWordsAll(end)).where(inScope).where(inStage).toList();
    final reviewQuota = (state.dailyReviewLimit - reviewDone).clamp(0, due.length);
    for (final w in due.take(reviewQuota)) {
      words.add(w);
      isNew.add(false);
    }
  }
  // 新词部分
  if (stage == null || stage == 0) {
    final newWords =
        (await Db.instance.newWordsAll()).where(inScope).where(inStage).toList();
    final newQuota = (state.dailyNewLimit - newDone).clamp(0, newWords.length);
    for (final w in newWords.take(newQuota)) {
      words.add(w);
      isNew.add(true);
    }
  }
  if (words.isEmpty) return null;
  return StudySession(words, isNew);
}

/// 备份导出 / 导入（JSON 文件）。
Future<String> backupJson() => Db.instance.exportJson();

Future<void> restoreJson(String content) => Db.instance.importJson(content);

/// JSON 编码辅助（备份用）。
String encodeMap(Map<String, Object?> m) => jsonEncode(m);
