import 'dart:async';
import 'dart:io';
import 'dart:typed_data' show BytesBuilder;

import 'package:edge_tts_dart/edge_tts_dart.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:just_audio/just_audio.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 朗读引擎选择。
enum TtsEngine { auto, system, edge }

/// 朗读服务：按引擎选择系统原生 TTS 或 Edge 在线神经语音。
/// 自动模式：检测系统 TTS 是否支持对应语言，支持则用系统，否则走 Edge。
class Tts {
  Tts._();
  static final Tts instance = Tts._();

  FlutterTts? _systemTts;
  final AudioPlayer _player = AudioPlayer();
  Accent _accent = Accent.american;
  TtsEngine _engine = TtsEngine.auto;

  // 停止代际：stop() 时自增，使进行中的播放等待立即结束
  int _gen = 0;
  // 系统引擎绑定彻底失败后置 true，避免 auto 模式每次都白等
  bool _systemBroken = false;

  /// 切换朗读引擎（同步生效），并持久化。
  void setEngine(TtsEngine engine) {
    _engine = engine;
    _systemBroken = false;
    unawaited(SharedPreferences.getInstance()
        .then((sp) => sp.setInt('ttsEngine', engine.index)));
  }

  Accent get accent => _accent;
  TtsEngine get engine => _engine;

  static String _edgeVoice(Accent a) =>
      a == Accent.american ? 'en-US-AriaNeural' : 'en-GB-SoniaNeural';

  static const _cnEdgeVoice = 'zh-CN-XiaoxiaoNeural';

  Future<void> setAccent(Accent a) async {
    _accent = a;
    if (_systemTts != null) {
      await _systemTts!.setLanguage(
          a == Accent.american ? 'en-US' : 'en-GB');
    }
  }

  Future<void> loadEnginePreference() async {
    final sp = await SharedPreferences.getInstance();
    final saved = sp.getInt('ttsEngine') ?? TtsEngine.auto.index;
    _engine = TtsEngine.values[saved.clamp(0, TtsEngine.values.length - 1)];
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
      // 预热失败不影响后续使用，真正失败时由系统/Edge 兜底
    }
  }

  /// 停止当前播放（连续朗读切卡/停止时调用）。
  Future<void> stop() async {
    _gen++;
    await _player.stop();
    if (_systemTts != null) await _systemTts!.stop();
  }

  /// 朗读一个英文片段（单词或句子）。返回是否成功。
  Future<bool> speak(String text) async {
    text = text.trim();
    if (text.isEmpty) return true;
    return _speak(text, _accent == Accent.american ? 'en-US' : 'en-GB',
        _edgeVoice(_accent));
  }

  /// 朗读中文释义（zh-CN）。
  /// 朗读前做口语化预处理：省略号等符号转为可读文本。
  Future<bool> speakCn(String text) async {
    text = _spokenText(text);
    if (text.isEmpty) return true;
    return _speak(text, 'zh-CN', _cnEdgeVoice);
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

  Future<bool> _speak(String text, String locale, String edgeVoice) async {
    // 引擎选择：edge 强制在线；system 强制本地；auto 优先系统、失败回退 Edge
    if (_engine == TtsEngine.system) {
      return _speakSystem(text, locale);
    }
    if (_engine == TtsEngine.auto) {
      // 系统引擎绑定彻底失败过，本次会话直接走 Edge
      if (_systemBroken) return _speakEdge(text, edgeVoice);
      if (await _speakSystem(text, locale)) return true;
      _systemBroken = true;
      return _speakEdge(text, edgeVoice);
    }
    return _speakEdge(text, edgeVoice);
  }

  /// 系统离线 TTS：引擎绑定需要时间，未就绪时重试（解决 not bound to TTS engine）。
  Future<bool> _speakSystem(String text, String voiceLocale) async {
    try {
      final tts = _systemTts ??= FlutterTts();
      await tts.setLanguage(voiceLocale);
      await tts.setSpeechRate(0.45);
      await tts.setVolume(1.0);
      await tts.awaitSpeakCompletion(true);
      // 首次绑定可能未就绪，最多重试 5 次
      for (var attempt = 0; attempt < 5; attempt++) {
        final res = await tts.speak(text);
        if (res == 1) return true;
        await Future<void>.delayed(const Duration(milliseconds: 300));
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  /// Edge 在线合成：完整接收 MP3 后交给播放器；失败返回 false。
  Future<bool> _speakEdge(String text, String voice) async {
    final gen = _gen;
    try {
      final communicate = Communicate(
        text: text,
        voice: voice,
        boundary: 'SentenceBoundary',
      );
      final bytes = BytesBuilder();
      await for (final chunk in communicate.stream()) {
        if (chunk.type == 'audio' && chunk.audioData != null) {
          bytes.add(chunk.audioData!);
        }
      }
      if (bytes.isEmpty) return false;

      final dir = await getTemporaryDirectory();
      final f = File('${dir.path}/edge_tts_$gen.mp3');
      await f.writeAsBytes(bytes.takeBytes());
      await _player.stop();
      await _player.setFilePath(f.path);
      await _player.play();
      return await _waitPlayback(gen);
    } catch (_) {
      return false;
    }
  }

  /// 等待播放完成或被 stop() 取代。
  Future<bool> _waitPlayback(int gen) async {
    await for (final state in _player.playerStateStream) {
      if (gen != _gen) return false;
      if (state.processingState == ProcessingState.completed) return true;
      if (!_player.playing &&
          (state.processingState == ProcessingState.idle ||
              state.processingState == ProcessingState.ready)) {
        return true; // 被外部 stop() 打断
      }
    }
    return true;
  }
}

enum Accent { american, british }
