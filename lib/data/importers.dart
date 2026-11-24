/// 词库与词典导入。
///
/// 词库：CSV（term,definition[,example[,exampleCn]]）、纯文本（每行一个词，
/// 或「word`<TAB>`释义」「word 释义」用制表/双空格分隔）。
/// 词典（离线查词用）：StarDict(.ifo/.idx/.dict)、DICT/dictd(.index/.dict)、
/// 纯文本词典、ZIM（仅未压缩 cluster 的简化解析）。
/// 导入单词时缺释义的，自动用已导入词典补全。
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;

import 'models.dart';

/// 词典解析结果（用于跨 isolate 传递）。
class DictImportResult {
  final Map<String, String> entries; // 已清洗的词条
  final int count; // 词条数
  DictImportResult(this.entries, this.count);
}

/// 在后台 isolate 解析词典文件（tar.bz2 / .ifo / .index / .zim / 纯文本）。
/// 不依赖 UI 状态，可整体放进 Isolate.run 跑。
/// [extractDir] 仅 tar.bz2 需要：解包目标目录。
Future<DictImportResult> parseDictionaryFile(String path, String? extractDir) async {
  final store = DictionaryStore();
  int n;
  if (path.endsWith('.tar.bz2') || path.endsWith('.tbz2')) {
    n = await loadStarDictTarBz2(path, store, extractDir!);
    if (n == -1) {
      throw Exception('压缩包里没有找到 .ifo 词典文件');
    }
  } else if (path.endsWith('.ifo')) {
    n = await store.loadStarDict(path);
  } else if (path.endsWith('.index')) {
    n = await store.loadDictd(path);
  } else if (path.endsWith('.zim')) {
    n = await store.loadZim(path);
  } else {
    // 默认按纯文本词典处理
    store.addFromLines(await File(path).readAsString());
    n = store.entryCount;
  }
  return DictImportResult(store.entriesMap, n);
}

/// 清洗词典原始文本：去掉排版标记，保留可读内容。
/// - `<![CDATA[...]]>` 提取内容
/// - 剩余 `<tag>` 全部剥掉
/// - `&x{...}` 之类的私有占位符删除
/// - 实体解码，多余空行收敛
String cleanDictText(String raw) {
  var s = raw;
  s = s.replaceAllMapped(
      RegExp(r'<!\[CDATA\[(.*?)\]\]>', dotAll: true), (m) => m.group(1)!);
  s = s.replaceAll(RegExp(r'<[^>]*>'), ' ');
  s = s.replaceAll(RegExp(r'&x\{[^}]*\}'), ' ');
  s = s
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&apos;', "'")
      .replaceAll('&amp;', '&');
  s = s.replaceAll(RegExp(r'[ \t]+'), ' ');
  s = s.replaceAll(RegExp(r'\n[ \t]+'), '\n');
  s = s.replaceAll(RegExp(r'\n{3,}'), '\n\n');
  return s.trim();
}

/// 导入结果。
class ImportResult {
  int added = 0;
  int skipped = 0;
  int filledFromDict = 0;
  final List<String> warnings = [];
}

/// 解析词库文件为词条列表。格式自动识别。
List<Word> parseWordList(String text, int bookId, {required int nowMs}) {
  final words = <Word>[];
  final lines = const LineSplitter().convert(text);
  for (var line in lines) {
    line = line.trim();
    if (line.isEmpty || line.startsWith('#')) continue;
    String term, def = '', example = '', exampleCn = '';

    if (line.contains(',')) {
      // 尝试 CSV：term,definition[,example[,exampleCn]]
      final parts = _splitCsv(line);
      if (parts.length >= 2) {
        term = parts[0].trim();
        def = parts.length > 1 ? parts[1].trim() : '';
        example = parts.length > 2 ? parts[2].trim() : '';
        exampleCn = parts.length > 3 ? parts[3].trim() : '';
        words.add(Word(
          bookId: bookId,
          term: term,
          definition: def,
          example: example,
          exampleCn: exampleCn,
          createdAt: nowMs,
        ));
        continue;
      }
    }
    // TAB 或多空格分隔
    final m = RegExp(r'^(\S+)\s+(?:\t\s*)?(.*)$').firstMatch(line);
    if (m != null) {
      term = m.group(1)!;
      def = m.group(2)!.trim();
    } else {
      term = line;
    }
    words.add(Word(bookId: bookId, term: term, definition: def, createdAt: nowMs));
  }
  return words;
}

List<String> _splitCsv(String line) {
  final out = <String>[];
  var cur = StringBuffer();
  var inQuote = false;
  for (var i = 0; i < line.length; i++) {
    final c = line[i];
    if (c == '"') {
      if (inQuote && i + 1 < line.length && line[i + 1] == '"') {
        cur.write('"');
        i++;
      } else {
        inQuote = !inQuote;
      }
    } else if (c == ',' && !inQuote) {
      out.add(cur.toString());
      cur = StringBuffer();
    } else {
      cur.write(c);
    }
  }
  out.add(cur.toString());
  return out;
}

/// 缺释义自动补全：用已导入词典查询。
void fillDefinitions(List<Word> words, DictionaryStore dicts, ImportResult r) {
  for (var i = 0; i < words.length; i++) {
    final w = words[i];
    if (w.definition.isEmpty) {
      final def = dicts.lookup(w.term);
      if (def != null && def.isNotEmpty) {
        words[i] = w.copyWith(definition: def);
        r.filledFromDict++;
      }
    }
  }
}

// ============================================================================
// 词典存储
// ============================================================================

/// 已导入的离线词典集合（内存索引，查询按 word -> 释义）。
class DictionaryStore {
  final Map<String, String> _entries = {};
  int get entryCount => _entries.length;

  /// 全部条目（导入后可整体写入数据库）。
  Map<String, String> get entriesMap => _entries;

  void add(String term, String definition) {
    final key = term.toLowerCase().trim();
    if (key.isEmpty) return;
    final def = cleanDictText(definition);
    if (def.isEmpty) return;
    if (!_entries.containsKey(key)) {
      _entries[key] = def;
    } else {
      _entries[key] = '${_entries[key]!}\n$def';
    }
  }

  String? lookup(String term) => _entries[term.toLowerCase().trim()];

  void addFromLines(String text) {
    // 纯文本词典：word<TAB>def 或 word  def（双空格）
    for (var line in const LineSplitter().convert(text)) {
      line = line.trim();
      if (line.isEmpty) continue;
      final m = RegExp(r'^(\S+)\s+(?:\t\s*)?(.+)$').firstMatch(line);
      if (m != null) add(m.group(1)!, m.group(2)!.trim());
    }
  }

  /// 从 StarDict(.ifo/.idx/.dict 同名文件) 解析。
  /// 仅支持未压缩 .dict；.dict.dz 需先解压（给出警告）。
  Future<int> loadStarDict(String ifoPath) async {
    final base = ifoPath.endsWith('.ifo') ? ifoPath.substring(0, ifoPath.length - 4) : ifoPath;
    final idxFile = File('$base.idx');
    final dictFile = File('$base.dict');
    final dictDz = File('$base.dict.dz');
    if (!idxFile.existsSync()) {
      throw Exception('缺少 $base.idx');
    }
    if (!dictFile.existsSync() && dictDz.existsSync()) {
      throw Exception('检测到 .dict.dz 压缩词典，请先用解压工具转出未压缩的 .dict 文件');
    }
    if (!dictFile.existsSync()) throw Exception('缺少 $base.dict');

    final idxBytes = await idxFile.readAsBytes();
    final dictBytes = await dictFile.readAsBytes();
    // .ifo 里可读 wordCount，但直接解析 idx 更可靠
    var pos = 0;
    var count = 0;
    while (pos < idxBytes.length) {
      // word\0 + 4字节偏移 + 4字节大小（大端）
      var end = pos;
      while (end < idxBytes.length && idxBytes[end] != 0) {
        end++;
      }
      if (end >= idxBytes.length) break;
      final term = utf8.decode(idxBytes.sublist(pos, end));
      if (end + 9 > idxBytes.length) break;
      final off = _readU32(idxBytes, end + 1);
      final size = _readU32(idxBytes, end + 5);
      pos = end + 9;
      if (off + size <= dictBytes.length) {
        add(term, utf8.decode(dictBytes.sublist(off, off + size)));
        count++;
      }
    }
    return count;
  }

  /// 从 DICT/dictd 格式(.index + .dict)解析。
  Future<int> loadDictd(String indexPath) async {
    final base = indexPath.endsWith('.index')
        ? indexPath.substring(0, indexPath.length - 6)
        : indexPath;
    final dictFile = File('$base.dict');
    final dictBytes =
        dictFile.existsSync() ? await dictFile.readAsBytes() : Uint8List(0);
    final indexText = await File(indexPath).readAsString();
    var count = 0;
    for (var line in const LineSplitter().convert(indexText)) {
      if (line.startsWith('#') || line.trim().isEmpty) continue;
      final parts = line.split('\t');
      if (parts.length < 3) continue;
      final term = parts[0];
      final off = int.parse(parts[1]);
      final size = int.parse(parts[2]);
      if (off + size <= dictBytes.length) {
        add(term, utf8.decode(dictBytes.sublist(off, off + size)));
        count++;
      }
    }
    return count;
  }

  /// 从 ZIM 文件解析（简化版：仅支持未压缩 cluster，type=0/1 条目）。
  /// 覆盖大多数用 wikitoolkit 导出的纯文本词典型 zim 的正文条目。
  Future<int> loadZim(String path, {int maxEntries = 200000}) async {
    final raf = await File(path).open();
    try {
      final header = await _readZimHeader(raf);
      // 目录索引从第 entryPtrPos 个指针开始
      raf.setPosition(header.entryPtrPos);
      final ptrData = await raf.read(header.entryCount * 8);
      final r = RandomAccessFileStream(raf);
      var count = 0;
      for (var i = 0; i < header.entryCount && count < maxEntries; i++) {
        final ptr = ByteData.sublistView(ptrData).getUint64(i * 8, Endian.little);
        final e = await _readZimEntry(r, ptr);
        if (e == null) continue;
        if (e.$3 && e.$1.isNotEmpty) {
          add(e.$1, e.$2);
          count++;
        }
      }
      return count;
    } finally {
      await raf.close();
    }
  }

  Future<({int entryCount, int entryPtrPos})> _readZimHeader(RandomAccessFile raf) async {
    await raf.setPosition(0);
    final head = await raf.read(80);
    final bd = ByteData.sublistView(head);
    final magic = bd.getUint32(16, Endian.little); // 'ZIM^18'后 magic 0x494D495A
    if (magic != 0x494D495A) throw Exception('不是有效的 ZIM 文件');
    final entryCount = bd.getUint32(24, Endian.little);
    final entryPtrPos = bd.getUint64(40, Endian.little);
    return (entryCount: entryCount, entryPtrPos: entryPtrPos);
  }

  /// 读取一条目录记录，返回 (title, htmlText, isArticle)。
  Future<(String, String, bool)?> _readZimEntry(RandomAccessFileStream r, int ptr) async {
    await r.seek(ptr);
    final b = await r.read(1);
    if (b.isEmpty) return null;
    final mimeType = b[0];
    if (mimeType != 0) {
      await r.skip(3); // aux
      // namespace + revision
      final ns = await r.read(1);
      await r.skip(4); // revision
      // title \0 结尾
      final title = await _readCString(r);
      // url \0 结尾
      await _readCString(r);
      final isArticle = ns.isNotEmpty && ns[0] == 0x41 || ns.isNotEmpty && ns[0] == 0x61; // A/a
      final data = await r.readUntilMimeEnd(mimeType);
      final text = utf8.decode(data, allowMalformed: true);
      return (title, _stripHtml(text), isArticle);
    }
    return null;
  }

  Future<String> _readCString(RandomAccessFileStream r) async {
    final buf = <int>[];
    while (true) {
      final b = await r.read1();
      if (b < 0 || b == 0) break;
      buf.add(b);
      if (buf.length > 512) break; // 防御
    }
    return utf8.decode(buf, allowMalformed: true);
  }

  String _stripHtml(String html) {
    var s = html.replaceAll(RegExp(r'<[^>]+>'), ' ');
    s = s.replaceAll('&lt;', '<').replaceAll('&gt;', '>').replaceAll('&amp;', '&');
    return s.replaceAll(RegExp(r'\s+'), ' ').trim();
  }
}

int _readU32(Uint8List b, int i) =>
    (b[i] << 24) | (b[i + 1] << 16) | (b[i + 2] << 8) | b[i + 3];

/// 从 tar.bz2 包中导入 StarDict 词典（支持内含 .dict.dz）。
/// 文件解压到 [targetDir]（.dict.dz 自动解为 .dict），返回词条数。
/// 返回值 -1 表示包内没有 .ifo。
Future<int> loadStarDictTarBz2(
    String tarBz2Path, DictionaryStore store, String targetDir) async {
  final dir = Directory(targetDir);
  if (!dir.existsSync()) dir.createSync(recursive: true);

  final bz2Bytes = await File(tarBz2Path).readAsBytes();
  final tarBytes = BZip2Decoder().decodeBytes(bz2Bytes);
  for (final f in TarDecoder().decodeBytes(tarBytes)) {
    if (!f.isFile) continue;
    // 只取文件名本身，忽略包内目录层级
    final out = File(p.join(targetDir, p.basename(f.name)));
    await out.writeAsBytes(f.content);
  }

  // .dict.dz（dictzip，gzip 兼容）→ .dict
  String? ifoPath;
  String? dzPath;
  await for (final e in dir.list()) {
    if (e.path.endsWith('.ifo')) {
      ifoPath = e.path;
    } else if (e.path.endsWith('.dict.dz')) {
      dzPath = e.path;
    }
  }
  if (dzPath != null) {
    final gz = await File(dzPath).readAsBytes();
    final dictBytes = GZipDecoder().decodeBytes(gz);
    await File(dzPath.replaceAll('.dict.dz', '.dict')).writeAsBytes(dictBytes);
  }
  if (ifoPath == null) return -1;
  return store.loadStarDict(ifoPath);
}

/// 流式读取辅助。
class RandomAccessFileStream {
  final RandomAccessFile raf;
  int _pos = 0;
  RandomAccessFileStream(this.raf);

  Future<void> seek(int pos) async {
    await raf.setPosition(pos);
    _pos = pos;
  }

  Future<Uint8List> read(int n) async {
    final data = await raf.read(n);
    _pos += data.length;
    return data;
  }

  Future<void> skip(int n) async {
    await raf.setPosition(_pos + n);
    _pos += n;
  }

  Future<int> read1() async {
    final data = await raf.read(1);
    _pos += data.length;
    return data.isEmpty ? -1 : data[0];
  }

  /// ZIM 目录记录后紧跟正文 blob；大小未知，取 64KB 上限，
  /// 截到第一个空字符为止（简化实现，覆盖纯文本词条）。
  Future<Uint8List> readUntilMimeEnd(int mime) async {
    final data = await read(65536);
    var end = data.indexOf(0);
    if (end < 0) end = data.length;
    return data.sublist(0, end);
  }
}
