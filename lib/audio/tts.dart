import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_edge_tts/flutter_edge_tts.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:just_audio/just_audio.dart';
import 'package:kittentts/kittentts_flutter.dart' hide AudioPlayer;
import 'package:path_provider/path_provider.dart';

/// 朗读服务：Kitten 离线合成（英文首选），Edge 在线神经语音次选，
/// 系统离线 TTS 兜底。英式 / 美式发音可切换（Edge 端通过不同 voice 实现）。
class Tts {
  Tts._();
  static final Tts instance = Tts._();

  FlutterTts? _systemTts;
  final AudioPlayer _player = AudioPlayer();
  bool _systemOk = true;
  Accent _accent = Accent.american;
  FlutterEdgeTts? _edge;
  // Kitten 离线合成（仅英文）：模型 25MB，首次调用会下载一次
  KittenTTS? _kitten;
  bool _kittenOk = true;
  // 停止代际：stop() 时自增，使进行中的播放等待立即结束
  int _gen = 0;
  // 当前正在喂音频的流式数据源（stop 时通知结束）
  _GrowingAudioSource? _activeSource;

  Accent get accent => _accent;

  static String _edgeVoice(Accent a) =>
      a == Accent.american ? 'en-US-AriaNeural' : 'en-GB-SoniaNeural';

  static const _cnVoice = 'zh-CN-XiaoxiaoNeural';

  // GitHub/HF 资源加速代理
  static const _ghProxy = 'https://gh-proxy.org/';

  Future<void> setAccent(Accent a) async {
    _accent = a;
    // Edge 端切换口音：直接更新 voice
    final e = _edge;
    if (e != null) {
      e.updateConfig(e.config.copyWith(voice: _edgeVoice(a)));
    }
    if (_systemTts != null && _systemOk) {
      await _systemTts!.setLanguage(a == Accent.american ? 'en-US' : 'en-GB');
    }
  }

  /// 停止当前播放（连续朗读切卡/停止时调用）。
  Future<void> stop() async {
    _gen++;
    _activeSource?.finish();
    await _player.stop();
    if (_systemTts != null) await _systemTts!.stop();
  }

  Future<FlutterEdgeTts> _edgeTts() async {
    _edge ??= FlutterEdgeTts(
      voice: _edgeVoice(_accent),
      outputFormat: EdgeTtsOutputFormat.audio24Khz96KbitrateMonoMp3,
    );
    return _edge!;
  }

  /// Kitten 离线合成实例（仅英文）；模型 25MB，首次调用会下载一次。
  Future<KittenTTS?> _kittenTts() async {
    if (!_kittenOk) return null;
    try {
      _kitten ??= await KittenTTS.create(
        config: KittenTTSConfig(
          model: 'nano-int8',
          // 国内加速：模型走 hf-mirror（路径结构与 HF 一致）
          modelBaseUrl:
              'https://hf-mirror.com/KittenML/kitten-tts-nano-0.8-int8/resolve/main',
          // 国内加速：phonemizer 词库走 gh-proxy
          phonemizer: CEPhonemizer(
            rulesUrl: '$_ghProxy${CEPhonemizer.defaultRulesUrl}',
            listUrl: '$_ghProxy${CEPhonemizer.defaultListUrl}',
          ),
        ),
        onProgress: _onModelProgress,
      );
      return _kitten;
    } catch (e) {
      debugPrint('KittenTTS 初始化失败，将回退在线 TTS：$e');
      _kittenOk = false;
      return null;
    }
  }

  /// 申请通知权限（Android 13+）。返回是否已允许；非 Android 平台视为已允许。
  Future<bool> requestNotificationPermission() async {
    if (!Platform.isAndroid) return true;
    try {
      await _initNotif();
      final granted = await _notifs
          .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin>()
          ?.requestNotificationsPermission();
      return granted ?? true;
    } catch (_) {
      return true;
    }
  }

  /// 预下载模型；showNotifications=false 时静默进行，仅写日志。
  Future<void> preloadKitten({required bool showNotifications}) async {
    _showNotifications = showNotifications;
    debugPrint('KittenTTS：开始检查/下载模型…');
    final k = await _kittenTts();
    debugPrint('KittenTTS：模型就绪（${k != null ? "已可用" : "不可用"}）');
    await _notifyDone(k != null);
  }

  void _onModelProgress(double progress, [DownloadProgressInfo? info]) {
    final pct = (progress * 100).round().clamp(0, 100);
    debugPrint('KittenTTS 模型下载 $pct%（${info?.message ?? info?.stage ?? ''}）');
    _showProgress(pct);
  }

  // ---------- 模型下载通知栏 ----------

  final FlutterLocalNotificationsPlugin _notifs = FlutterLocalNotificationsPlugin();
  bool _notifInited = false;
  bool _notifFailed = false;
  // 用户允许通知权限后才显示通知栏提示
  bool _showNotifications = true;

  static const _notifId = 10001;
  static const _notifChannel = 'kitten_tts_model';

  Future<void> _initNotif() async {
    if (_notifInited || _notifFailed) return;
    _notifInited = true;
    try {
      const settings = InitializationSettings(
          android: AndroidInitializationSettings('@mipmap/ic_launcher'));
      await _notifs.initialize(settings: settings);
      // Android 13+ 需要运行时申请通知权限
      await _notifs
          .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin>()
          ?.requestNotificationsPermission();
    } catch (e) {
      debugPrint('通知初始化失败（不影响下载）：$e');
      _notifFailed = true;
    }
  }

  /// 进度条通知（常驻，随进度更新）。
  Future<void> _showProgress(int pct) async {
    if (!_showNotifications) return;
    await _initNotif();
    if (_notifFailed) return;
    try {
      await _notifs.show(
        id: _notifId,
        title: 'KittenTTS 模型下载',
        body: '已完成 $pct%',
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails(
            _notifChannel,
            '离线语音模型下载',
            channelDescription: 'KittenTTS 离线模型下载进度',
            importance: Importance.low,
            priority: Priority.low,
            onlyAlertOnce: true,
            ongoing: true,
            indeterminate: pct <= 0,
            showProgress: true,
            maxProgress: 100,
            progress: pct,
          ),
        ),
      );
    } catch (_) {
      _notifFailed = true;
    }
  }

  /// 结果通知：模型就绪或失败，非常驻。
  Future<void> _notifyDone(bool ok) async {
    if (!_showNotifications || _notifFailed) return;
    try {
      await _initNotif();
      await _notifs.show(
        id: _notifId,
        title: ok ? '离线语音模型就绪' : '离线语音模型下载失败',
        body: ok ? 'KittenTTS 离线朗读已可用' : '将回退在线朗读，可稍后重试',
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails(
            _notifChannel,
            '离线语音模型下载',
            channelDescription: 'KittenTTS 离线模型下载进度',
            importance: Importance.defaultImportance,
            priority: Priority.defaultPriority,
          ),
        ),
      );
    } catch (_) {}
  }

  /// 朗读一个英文片段（单词或句子）。返回是否成功。
  /// 首选 Kitten 离线合成，失败回退 Edge 在线，再回退系统 TTS。
  Future<bool> speak(String text) async {
    text = text.trim();
    if (text.isEmpty) return true;

    final kitten = await _kittenTts();
    if (kitten != null) {
      try {
        final result = await kitten.generate(text);
        return await _playBytes(base64Decode(result.wavBase64()));
      } catch (_) {
        // 离线合成失败，走在线方案
      }
    }
    return _speakEdge(text, _edgeVoice(_accent));
  }

  /// 朗读中文释义。
  Future<bool> speakCn(String text) async {
    text = text.trim();
    if (text.isEmpty) return true;
    return _speakEdge(text, _cnVoice);
  }

  /// 逐字母拼读：a p p l e
  Future<void> spellOut(String word) async {
    final letters = word.split('').map((c) => c.toLowerCase()).join(' ');
    await speak(letters);
  }

  /// Edge 在线流式合成：边合成边播放，失败则回退系统离线 TTS。
  Future<bool> _speakEdge(String text, String voice) async {
    final gen = _gen;
    try {
      final tts = await _edgeTts();
      if (tts.config.voice != voice) {
        tts.updateConfig(tts.config.copyWith(voice: voice));
      }
      // 流式：音频块边到达边写入播放数据源
      final source = _GrowingAudioSource();
      _activeSource = source;
      StreamSubscription sub = tts
          .synthesizeStream(text)
          .listen(
            (event) {
              if (event is EdgeTtsAudioChunkEvent) source.add(event.chunk);
            },
            onDone: source.finish,
            onError: (_) => source.finish(),
            cancelOnError: true,
          );

      await _player.stop();
      await _player.setAudioSource(source);
      await _player.play();
      final ok = await _waitPlayback(gen);
      await sub.cancel();
      source.finish();
      return ok;
    } catch (_) {
      return _speakSystem(text, voice);
    }
  }

  /// 播放完整音频字节（WAV/MP3），写入临时文件后交给播放器。
  Future<bool> _playBytes(Uint8List bytes) async {
    final gen = _gen;
    final dir = await getTemporaryDirectory();
    final f = File('${dir.path}/tts_$gen.wav');
    await f.writeAsBytes(bytes);
    await _player.stop();
    await _player.setFilePath(f.path);
    await _player.play();
    return _waitPlayback(gen);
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

  /// 系统离线 TTS 兜底。
  Future<bool> _speakSystem(String text, String voiceLocale) async {
    if (!_systemOk) return false;
    try {
      final tts = _systemTts ??= FlutterTts();
      await tts.setLanguage(voiceLocale);
      await tts.setSpeechRate(0.45);
      await tts.setVolume(1.0);
      await tts.awaitSpeakCompletion(true);
      await tts.speak(text);
      return true;
    } catch (_) {
      _systemOk = false;
      return false;
    }
  }
}

/// 边合成边增长的音频数据源：合成块到达即写入缓冲，播放器按需拉取。
// just_audio 的流式音频源目前标记为实验性 API
// ignore: experimental_member_use
class _GrowingAudioSource extends StreamAudioSource {
  final List<int> _buffer = [];
  bool _finished = false;

  void add(List<int> chunk) {
    _buffer.addAll(chunk);
  }

  void finish() => _finished = true;

  @override
  // ignore: experimental_member_use
  Future<StreamAudioResponse> request([int? start, int? end]) async {
    final from = start ?? 0;
    // ignore: experimental_member_use
    return StreamAudioResponse(
      rangeRequestsSupported: false,
      // 未合成完时长度未知，播放器以流方式持续拉取
      sourceLength: _finished ? _buffer.length : null,
      contentLength: null,
      offset: from,
      contentType: 'audio/mpeg',
      stream: _pullFrom(from, end),
    );
  }

  Stream<Uint8List> _pullFrom(int start, int? end) async* {
    var pos = start;
    const chunkSize = 64 * 1024;
    const prebuffer = 128 * 1024;
    while (true) {
      final available = _buffer.length - pos;
      if (available >= prebuffer || (_finished && available > 0)) {
        final stopAt = pos + (available > chunkSize ? chunkSize : available);
        yield Uint8List.fromList(_buffer.sublist(pos, stopAt));
        pos = stopAt;
      } else if (_finished) {
        break; // 合成结束且缓冲耗尽
      } else {
        // 等待新的合成块到达
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    }
  }
}

enum Accent { american, british }
