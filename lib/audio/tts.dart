import 'package:flutter_tts/flutter_tts.dart';

/// 朗读服务：系统原生 TTS。
class Tts {
  Tts._();
  static final Tts instance = Tts._();

  FlutterTts? _systemTts;
  Accent _accent = Accent.american;

  Accent get accent => _accent;

  Future<void> setAccent(Accent a) async {
    _accent = a;
    if (_systemTts != null) {
      await _systemTts!.setLanguage(
          a == Accent.american ? 'en-US' : 'en-GB');
    }
  }

  /// 预绑定系统 TTS 引擎（进入页面时调用），避免首次朗读前需要等待绑定。
  Future<void> warmUp() async {
    try {
      final tts = _systemTts ??= FlutterTts();
      await tts.setLanguage(_accent == Accent.american ? 'en-US' : 'en-GB');
      await tts.setSpeechRate(0.45);
      await tts.setVolume(1.0);
      await tts.awaitSpeakCompletion(true);
    } catch (_) {
      // 预热失败不影响后续使用
    }
  }

  /// 停止当前朗读。
  Future<void> stop() async {
    if (_systemTts != null) await _systemTts!.stop();
  }

  /// 朗读一个英文片段（单词或句子）。
  Future<void> speak(String text) async {
    text = text.trim();
    if (text.isEmpty) return;
    await _speakSystem(text, _accent == Accent.american ? 'en-US' : 'en-GB');
  }

  /// 朗读中文释义（zh-CN）。
  /// 朗读前做口语化预处理：省略号等符号转为可读文本。
  Future<void> speakCn(String text) async {
    text = _spokenText(text);
    if (text.isEmpty) return;
    await _speakSystem(text, 'zh-CN');
  }

  /// 朗读文本预处理：省略号等符号转为口语（"把...译为" → "把什么什么译为"）。
  String _spokenText(String text) => text
      .replaceAll('……', '什么什么')
      .replaceAll('...', '什么什么')
      .replaceAll('…', '什么什么')
      .trim();

  /// 逐字母拼读：a p p l e
  Future<void> spellOut(String word) async {
    final letters = word.split('').map((c) => c.toLowerCase()).join(' ');
    await speak(letters);
  }

  /// 系统离线 TTS：引擎绑定需要时间，未就绪时重试（解决 not bound to TTS engine）。
  Future<void> _speakSystem(String text, String voiceLocale) async {
    try {
      final tts = _systemTts ??= FlutterTts();
      await tts.setLanguage(voiceLocale);
      await tts.setSpeechRate(0.45);
      await tts.setVolume(1.0);
      await tts.awaitSpeakCompletion(true);
      // 首次绑定可能未就绪，最多重试 5 次
      for (var attempt = 0; attempt < 5; attempt++) {
        final res = await tts.speak(text);
        if (res == 1) return;
        await Future<void>.delayed(const Duration(milliseconds: 300));
      }
    } catch (_) {
      // 朗读失败静默忽略
    }
  }
}

enum Accent { american, british }
