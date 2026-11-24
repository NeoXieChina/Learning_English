import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart' show kIsWeb;

import '../../audio/continuous_player.dart';
import '../../data/db.dart';
import '../../data/models.dart';

/// 连续朗读页面：超大字号显示当前单词、自定义背景、进度显示。
class PlayerPage extends StatefulWidget {
  const PlayerPage({super.key});

  @override
  State<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends State<PlayerPage> {
  List<Word> _words = [];
  int _index = 0;
  bool _playing = false;
  StreamSubscription<int>? _sub;

  Color _bgColor = Colors.black;
  String? _bgImagePath;

  @override
  void initState() {
    super.initState();
    _load();
    _sub = ContinuousPlayer.instance.progress.listen((i) {
      if (!mounted) return;
      setState(() {
        _playing = i >= 0;
        if (i >= 0) _index = i;
      });
    });
  }

  Future<void> _load() async {
    final books = await Db.instance.books();
    if (books.isEmpty) return;
    var bookId = books.first.id!;
    final words = await Db.instance.wordsOfBook(bookId);
    setState(() => _words = words);
  }

  @override
  void dispose() {
    _sub?.cancel();
    ContinuousPlayer.instance.stop();
    super.dispose();
  }

  Future<void> _toggle() async {
    if (_playing) {
      await ContinuousPlayer.instance.stop();
      return;
    }
    if (_words.isEmpty) return;
    await ContinuousPlayer.instance.start(_words, fromIndex: _index);
  }

  Future<void> _pickBackground() async {
    if (kIsWeb) return;
    final f = await FilePicker.pickFile(type: FileType.image);
    if (f != null && f.path != null) {
      setState(() => _bgImagePath = f.path);
    }
  }

  @override
  Widget build(BuildContext context) {
    final w = _index < _words.length ? _words[_index] : null;
    // 前景色按背景亮度取：深底用白、浅底用黑；背景图强制白字（底部有暗色叠层）
    final bool hasImage = _bgImagePath != null && !kIsWeb && File(_bgImagePath!).existsSync();
    final bool darkBg = hasImage || _bgColor.computeLuminance() < 0.5;
    final Color fg = darkBg ? Colors.white : Colors.black87;
    final Color fgDim = darkBg ? Colors.white70 : Colors.black54;
    Widget body = Column(
      children: [
        // 单词与释义：占满剩余空间，超长时可上下滚动
        Expanded(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  // 占满整行宽度再居中，避免被长释义带偏成左对齐
                  SizedBox(
                    width: double.infinity,
                    child: Text(
                      w?.term ?? '暂无词库',
                      style: TextStyle(
                        fontSize: 64,
                        fontWeight: FontWeight.bold,
                        color: fg,
                      ),
                      textAlign: TextAlign.center,
                    ),
                  ),
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    child: Text(
                      w?.definition ?? '',
                      style: TextStyle(fontSize: 24, color: fg.withValues(alpha: 0.9)),
                      textAlign: TextAlign.center,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        // 进度与播放控制：固定在底部
        Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: Text(
            _words.isEmpty ? '' : '${_index + 1} / ${_words.length}',
            style: TextStyle(fontSize: 18, color: fgDim),
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(bottom: 24),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                icon: Icon(Icons.skip_previous, color: fg, size: 40),
                onPressed: () => ContinuousPlayer.instance.jumpTo(_index - 1),
              ),
              const SizedBox(width: 24),
              FloatingActionButton.large(
                onPressed: _toggle,
                child: Icon(_playing ? Icons.pause : Icons.play_arrow, size: 48),
              ),
              const SizedBox(width: 24),
              IconButton(
                icon: Icon(Icons.skip_next, color: fg, size: 40),
                onPressed: () => ContinuousPlayer.instance.jumpTo(_index + 1),
              ),
            ],
          ),
        ),
      ],
    );

    // 背景：自定义图片 > 纯色；图片加暗色叠层保证前景始终可读
    Decoration deco = BoxDecoration(color: _bgColor);
    if (hasImage) {
      deco = BoxDecoration(
        image: DecorationImage(image: FileImage(File(_bgImagePath!)), fit: BoxFit.cover),
      );
    }
    body = Container(
      decoration: deco,
      foregroundDecoration: hasImage
          ? BoxDecoration(color: Colors.black.withValues(alpha: 0.3))
          : null,
      child: SafeArea(child: body),
    );

    return Scaffold(
      // 沉浸式：背景铺满整屏（含标题栏和状态栏后面），颜色统一
      extendBodyBehindAppBar: true,
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        title: const Text('连续朗读'),
        backgroundColor: Colors.transparent,
        foregroundColor: fg,
        elevation: 0,
        systemOverlayStyle: darkBg ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
        actions: [
          IconButton(
            icon: const Icon(Icons.settings),
            onPressed: () => _showSettings(context),
          ),
          IconButton(
            icon: const Icon(Icons.image_outlined),
            onPressed: _pickBackground,
          ),
          IconButton(
            icon: const Icon(Icons.color_lens_outlined),
            onPressed: () async {
              final c = await showColorPicker(context);
              if (c != null) setState(() => _bgColor = c);
            },
          ),
        ],
      ),
      body: body,
    );
  }

  Future<void> _showSettings(BuildContext context) async {
    final p = ContinuousPlayer.instance;
    await showModalBottomSheet(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('朗读模式'),
              SegmentedButton<int>(
                segments: const [
                  ButtonSegment(value: 0, label: Text('纯英文')),
                  ButtonSegment(value: 1, label: Text('中+英')),
                  ButtonSegment(value: 2, label: Text('中+英+拼读')),
                ],
                selected: {p.mode},
                onSelectionChanged: (m) {
                  p.mode = m.first;
                  setSheet(() {});
                },
              ),
              const SizedBox(height: 12),
              Row(children: [
                const Text('每词重复'),
                Expanded(
                  child: Slider(
                    value: p.repeatsPerWord.toDouble(),
                    min: 1,
                    max: 5,
                    divisions: 4,
                    label: '${p.repeatsPerWord}',
                    onChanged: (v) {
                      p.repeatsPerWord = v.toInt();
                      setSheet(() {});
                    },
                  ),
                ),
              ]),
              Row(children: [
                const Text('词间间隔'),
                Expanded(
                  child: Slider(
                    value: p.gapSeconds.toDouble(),
                    min: 0,
                    max: 10,
                    divisions: 10,
                    label: '${p.gapSeconds}秒',
                    onChanged: (v) {
                      p.gapSeconds = v.toInt();
                      setSheet(() {});
                    },
                  ),
                ),
              ]),
              SwitchListTile(
                title: const Text('循环播放'),
                subtitle: const Text('关闭时播完整个词表后暂停'),
                value: p.loop,
                onChanged: (v) {
                  p.loop = v;
                  setSheet(() {});
                },
              ),
              SwitchListTile(
                title: const Text('朗读例句'),
                subtitle: const Text('关闭后只读单词（中+英/拼读模式下生效）'),
                value: p.exampleEnabled,
                onChanged: (v) {
                  p.exampleEnabled = v;
                  setSheet(() {});
                },
              ),
              SwitchListTile(
                title: const Text('30 分钟后自动停止'),
                value: p.stopAfterMinutes == 30,
                onChanged: (v) {
                  p.stopAfterMinutes = v ? 30 : null;
                  setSheet(() {});
                },
              ),
              SwitchListTile(
                title: const Text('读完 50 词后自动停止'),
                value: p.stopAfterCount == 50,
                onChanged: (v) {
                  p.stopAfterCount = v ? 50 : null;
                  setSheet(() {});
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Future<Color?> showColorPicker(BuildContext context) async {
  const colors = [
    Colors.black, Colors.indigo, Colors.teal, Colors.deepPurple,
    Colors.brown, Colors.blueGrey, Colors.red, Colors.green,
  ];
  return showDialog<Color>(
    context: context,
    builder: (ctx) => SimpleDialog(
      title: const Text('背景颜色'),
      children: [
        SizedBox(
          width: 280,
          child: Wrap(
            alignment: WrapAlignment.center,
            children: [
              for (final c in colors)
                Padding(
                  padding: const EdgeInsets.all(6),
                  child: GestureDetector(
                    onTap: () => Navigator.pop(ctx, c),
                    child: CircleAvatar(backgroundColor: c, radius: 22),
                  ),
                ),
            ],
          ),
        ),
      ],
    ),
  );
}
