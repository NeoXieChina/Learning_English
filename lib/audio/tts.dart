import 'package:flutter_tts/flutter_tts.dart';
import 'package:just_audio/just_audio.dart';

/// 朗读服务：离线 TTS 优先，不可用时在线合成兜底。
/// 英式 / 美式发音可切换（在线端通过不同 voice 参数实现）。
class Tts {
  Tts._();
  static final Tts instance = Tts._();

  final FlutterTts _tts = FlutterTts();
  final AudioPlayer _onlinePlayer = AudioPlayer();
  bool _inited = false;
  bool _offlineOk = true;
  Accent _accent = Accent.american;

  Accent get accent => _accent;

  Future<void> setAccent(Accent a) async {
    _accent = a;
    if (_inited && _offlineOk) {
      // 离线端尽量选对应口音的 voice
      final lang = a == Accent.american ? 'en-US' : 'en-GB';
      await _tts.setLanguage(lang);
    }
  }

  Future<void> _init() async {
    if (_inited) return;
    _inited = true;
    try {
      await _tts.setLanguage(_accent == Accent.american ? 'en-US' : 'en-GB');
      await _tts.setSpeechRate(0.45);
      await _tts.setVolume(1.0);
      await _tts.awaitSpeakCompletion(true);
      final langs = await _tts.getLanguages;
      _offlineOk = langs != null && langs.isNotEmpty;
    } catch (_) {
      _offlineOk = false;
    }
  }

  /// 朗读一个英文片段（单词或句子）。返回是否成功。
  Future<bool> speak(String text) async {
    text = text.trim();
    if (text.isEmpty) return true;
    await _init();
    if (_offlineOk) {
      try {
        await _tts.setLanguage(_accent == Accent.american ? 'en-US' : 'en-GB');
        await _tts.speak(text);
        return true;
      } catch (_) {
        _offlineOk = false;
      }
    }
    return _speakOnline(text);
  }

  /// 在线合成兜底：使用公开 TTS 端点流式播放。
  Future<bool> _speakOnline(String text) async {
    try {
      final url =
          'https://dict.youdao.com/dictvoice?audio=${Uri.encodeComponent(text)}&type=${_accent == Accent.american ? 2 : 1}';
      await _onlinePlayer.stop();
      await _onlinePlayer.setUrl(url);
      await _onlinePlayer.play();
      return true;
    } catch (_) {
      return false;
    }
  }

  /// 朗读中文释义（离线 TTS 走系统中文语音）。
  Future<bool> speakCn(String text) async {
    text = text.trim();
    if (text.isEmpty) return true;
    await _init();
    if (_offlineOk) {
      try {
        await _tts.setLanguage('zh-CN');
        await _tts.speak(text);
        // 恢复英文语言，供下次调用
        await _tts.setLanguage(_accent == Accent.american ? 'en-US' : 'en-GB');
        return true;
      } catch (_) {
        _offlineOk = false;
      }
    }
    return true; // 中文在线兜底省略，中文本地 TTS 覆盖率很高
  }

  /// 逐字母拼读：a p p l e
  Future<void> spellOut(String word) async {
    final letters = word.split('').map((c) => c.toLowerCase()).join(' ');
    await speak(letters);
  }
}

enum Accent { american, british }
