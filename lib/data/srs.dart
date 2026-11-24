/// 免费间隔重复算法（SM-2 改良）。
///
/// 特性：
/// - 5 级自评（0=完全忘了 ... 4=很熟）映射到 SM-2 质量；
/// - 断签不惩罚：间隔按「今天 → 下次到期」计算，不因漏天补做多次复习而堆积，
///   落下多少天都不影响进度，回来从当前进度继续。
library;

/// 对一个单词应用一次复习结果。
/// [quality] 0-4（翻卡自评 / 选择题对错映射）。
/// 返回新的 SRS 字段。today 为毫秒时间戳。
class SrsResult {
  final int box;
  final double easiness;
  final int intervalDays;
  final int dueAt;
  SrsResult(this.box, this.easiness, this.intervalDays, this.dueAt);
}

SrsResult applyReview({
  required int box,
  required double easiness,
  required int intervalDays,
  required int quality,
  required int nowMs,
}) {
  double ef = easiness;
  int box0 = box;

  if (quality < 3) {
    // 答错：退回第 1 档重新排队，EF 小幅下降，但不做额外惩罚
    ef = (ef - 0.15).clamp(1.3, 3.0).toDouble();
    box0 = 1;
    intervalDays = 0;
  } else {
    ef = (ef + (0.1 - (4 - quality) * (0.08 + (4 - quality) * 0.02)))
        .clamp(1.3, 3.0)
        .toDouble();
    box0 = box + 1;
    // 每档间隔（天）：1, 2, 4, 8, 16, 32 ... 封顶 365
    intervalDays = box0 <= 5 ? (1 << (box0 - 1)) : (1 << 4) * (1 << (box0 - 5));
    intervalDays = intervalDays.clamp(1, 365);
  }

  final due = nowMs + intervalDays * 24 * 3600 * 1000;
  return SrsResult(box0, ef, intervalDays, due);
}

/// 选择题对错映射的 quality。
int qualityFromBool(bool correct) => correct ? 4 : 0;
