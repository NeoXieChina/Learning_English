/// 数据模型：词书、单词、词典、统计。
library;

class Book {
  final int? id;
  final String name;
  final int createdAt;
  final int fixed; // 1 = 默认艾宾浩斯词书，不可删除

  Book({this.id, required this.name, required this.createdAt, this.fixed = 0});

  Map<String, Object?> toMap() =>
      {'id': id, 'name': name, 'createdAt': createdAt, 'fixed': fixed};

  static Book fromMap(Map<String, Object?> m) => Book(
        id: m['id'] as int?,
        name: m['name'] as String,
        createdAt: m['createdAt'] as int,
        fixed: (m['fixed'] as int?) ?? 0,
      );
}

/// 学习状态（SRS 字段直接挂在单词上，避免多表 join）。
class Word {
  final int? id;
  final int bookId;
  final String term; // 单词
  final String definition; // 中文释义
  final String example; // 例句（可空）
  final String exampleCn; // 例句中文释义
  final int createdAt;
  // SRS 状态
  final int box; // 0 = 新词，>=1 已进入复习队列
  final double easiness; // SM-2 因子
  final int intervalDays;
  final int dueAt; // 毫秒时间戳，到期应复习
  final int correct; // 累计答对次数
  final int wrong; // 累计答错次数
  final int lastReviewAt; // 上次复习时间（毫秒），0 表示从未

  Word({
    this.id,
    required this.bookId,
    required this.term,
    required this.definition,
    this.example = '',
    this.exampleCn = '',
    required this.createdAt,
    this.box = 0,
    this.easiness = 2.5,
    this.intervalDays = 0,
    this.dueAt = 0,
    this.correct = 0,
    this.wrong = 0,
    this.lastReviewAt = 0,
  });

  Word copyWith({
    int? box,
    double? easiness,
    int? intervalDays,
    int? dueAt,
    int? correct,
    int? wrong,
    int? lastReviewAt,
    String? definition,
  }) =>
      Word(
        id: id,
        bookId: bookId,
        term: term,
        definition: definition ?? this.definition,
        example: example,
        exampleCn: exampleCn,
        createdAt: createdAt,
        box: box ?? this.box,
        easiness: easiness ?? this.easiness,
        intervalDays: intervalDays ?? this.intervalDays,
        dueAt: dueAt ?? this.dueAt,
        correct: correct ?? this.correct,
        wrong: wrong ?? this.wrong,
        lastReviewAt: lastReviewAt ?? this.lastReviewAt,
      );

  Map<String, Object?> toMap() => {
        'id': id,
        'bookId': bookId,
        'term': term,
        'definition': definition,
        'example': example,
        'exampleCn': exampleCn,
        'createdAt': createdAt,
        'box': box,
        'easiness': easiness,
        'intervalDays': intervalDays,
        'dueAt': dueAt,
        'correct': correct,
        'wrong': wrong,
        'lastReviewAt': lastReviewAt,
      };

  static Word fromMap(Map<String, Object?> m) => Word(
        id: m['id'] as int?,
        bookId: m['bookId'] as int,
        term: m['term'] as String,
        definition: (m['definition'] as String?) ?? '',
        example: (m['example'] as String?) ?? '',
        exampleCn: (m['exampleCn'] as String?) ?? '',
        createdAt: (m['createdAt'] as int?) ?? 0,
        box: (m['box'] as int?) ?? 0,
        easiness: ((m['easiness'] as num?) ?? 2.5).toDouble(),
        intervalDays: (m['intervalDays'] as int?) ?? 0,
        dueAt: (m['dueAt'] as int?) ?? 0,
        correct: (m['correct'] as int?) ?? 0,
        wrong: (m['wrong'] as int?) ?? 0,
        lastReviewAt: (m['lastReviewAt'] as int?) ?? 0,
      );
}

/// 单日学习记录（用于统计图表）。
class DayStat {
  final String date; // yyyy-MM-dd
  final int newCount; // 当日新学
  final int reviewCount; // 当日复习
  final int correctCount;
  final int wrongCount;

  DayStat({
    required this.date,
    this.newCount = 0,
    this.reviewCount = 0,
    this.correctCount = 0,
    this.wrongCount = 0,
  });

  Map<String, Object?> toMap() => {
        'date': date,
        'newCount': newCount,
        'reviewCount': reviewCount,
        'correctCount': correctCount,
        'wrongCount': wrongCount,
      };

  static DayStat fromMap(Map<String, Object?> m) => DayStat(
        date: m['date'] as String,
        newCount: (m['newCount'] as int?) ?? 0,
        reviewCount: (m['reviewCount'] as int?) ?? 0,
        correctCount: (m['correctCount'] as int?) ?? 0,
        wrongCount: (m['wrongCount'] as int?) ?? 0,
      );

  double get accuracy =>
      (correctCount + wrongCount) == 0 ? 0 : correctCount / (correctCount + wrongCount);
}

/// 掌握程度分布。
class MasteryBucket {
  final String label;
  final int count;
  MasteryBucket(this.label, this.count);
}
