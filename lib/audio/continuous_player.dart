import 'dart:async';

import '../audio/tts.dart';
import '../data/dict_json.dart';
import '../data/models.dart';

/// 连续朗读模式（参考金山词霸）。
///
/// 朗读顺序：例句 → 例句中文释义 → 单词 → 逐字母拼读 → 单词。
/// 三种模式：纯英文 / 中文+英文 / 中文+英文+拼读。
/// 每词重复次数、词间间隔可调；可按时长或条数自动停止。
class ContinuousPlayer {
  ContinuousPlayer._();
  static final ContinuousPlayer instance = ContinuousPlayer._();

  final _progress = StreamController<int>.broadcast();
  Stream<int> get progress => _progress.stream; // 当前下标，-1 表示停止

  List<Word> _words = [];
  int _index = 0;
  bool _playing = false;
  // 默认词典释义缓存（term 小写 -> 内容，null 表示词典未收录）
  final Map<String, String?> _dictCache = {};
  Timer? _gapTimer;

  // 可调参数
  int mode = 0; // 0 纯英文 1 中+英 2 中+英+拼读
  int repeatsPerWord = 2;
  int gapSeconds = 3;
  int? stopAfterMinutes; // 设定时长停止
  int? stopAfterCount; // 设定条数停止
  bool loop = false; // 循环播放；false = 播完暂停
  DateTime? _startedAt;

  bool get isPlaying => _playing;
  int get index => _index;
  Word? get currentWord => _index < _words.length ? _words[_index] : null;

  Future<void> start(List<Word> words, {int fromIndex = 0}) async {
    await stop();
    _words = words;
    _index = fromIndex.clamp(0, words.isEmpty ? 0 : words.length - 1);
    _playing = true;
    _startedAt = DateTime.now();
    _progress.add(_index);
    unawaited(_run());
  }

  Future<void> stop() async {
    _playing = false;
    _gapTimer?.cancel();
    _gapTimer = null;
    _progress.add(-1); // 立即通知 UI 停止，不等 TTS 引擎响应
    unawaited(Tts.instance.stop());
  }

  Future<void> jumpTo(int i) async {
    if (!_playing) return;
    _index = i.clamp(0, _words.length - 1);
    _progress.add(_index);
  }

  Future<void> _run() async {
    while (_playing && _index < _words.length) {
      // 自动停止条件
      if (stopAfterCount != null && _index >= stopAfterCount!) break;
      if (stopAfterMinutes != null && _startedAt != null &&
          DateTime.now().difference(_startedAt!).inMinutes >= stopAfterMinutes!) {
        break;
      }

      final w = _words[_index];
      for (var r = 0; r < repeatsPerWord && _playing; r++) {
        await _speakWord(w);
        if (!_playing) break;
        if (r < repeatsPerWord - 1) {
          await _sleep(1);
        }
      }

      if (!_playing) break;
      _index++;
      if (_index >= _words.length) {
        // 到达末尾：循环则从头继续，否则停止（不发出越界进度，避免显示 3/2）
        if (loop) {
          _index = 0;
        } else {
          break;
        }
      }
      _progress.add(_index);
      if (gapSeconds > 0) {
        await _sleep(gapSeconds);
      }
    }
    _playing = false;
    _progress.add(-1);
  }

  Future<void> _speakWord(Word w) async {
    // 顺序：英文单词 → 拼读（仅中+英+拼读模式）→ 中文释义（含词性）
    await Tts.instance.speak(w.term);
    if (mode >= 2) {
      await _sleep(1);
      await Tts.instance.spellOut(w.term);
      await _sleep(1);
    }
    if (mode >= 1) {
      // 结构化词典释义优先，查不到时回退词库自带释义
      final key = w.term.toLowerCase();
      if (!_dictCache.containsKey(key)) {
        final entry = await StructuredDictionary.instance.lookup(w.term);
        final d = entry?.senses
            .map((s) => s.definition)
            .where((t) => t.isNotEmpty)
            .join(';');
        _dictCache[key] = (d != null && d.isNotEmpty) ? d : null;
      }
      await Tts.instance.speakCn(_dictCache[key] ?? _cnTextToRead(w));
    }
  }

  /// 词性缩写 → 中文名
  static const _posNames = {
    'n': '名词',
    'v': '动词',
    'vt': '及物动词',
    'vi': '不及物动词',
    'adj': '形容词',
    'adv': '副词',
    'prep': '介词',
    'conj': '连词',
    'pron': '代词',
    'art': '冠词',
    'num': '数词',
    'int': '感叹词',
    'abbr': '缩写',
    'aux': '助动词',
  };

  /// 中文释义朗读文本：词性缩写转为中文名（如 n → 名词），多义项按句连接。
  String _cnTextToRead(Word w) => w.definition
      .split('\n')
      .map((line) {
        final m = RegExp(r'^([a-zA-Z]{1,4}(?:\s*&\s*[a-zA-Z]{1,4})*)\.\s*')
            .firstMatch(line.trim());
        if (m == null) return line.trim();
        final posNames = m
            .group(1)!
            .split(RegExp(r'&|\s'))
            .map((p) => _posNames[p.trim().toLowerCase()] ?? p)
            .where((p) => p.isNotEmpty)
            .join('、');
        return '$posNames，${line.trim().substring(m.end).trim()}';
      })
      .where((t) => t.trim().isNotEmpty)
      .join('。');

  Future<void> _sleep(int seconds) async {
    final c = Completer<void>();
    _gapTimer = Timer(Duration(seconds: seconds), c.complete);
    await c.future;
  }
}
