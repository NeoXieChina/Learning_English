import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// 文件读写辅助：读取导入文件、词典目录管理。
class DefaultFileIO {
  DefaultFileIO();

  Future<String> readString(String path) => File(path).readAsString();

  /// 应用文档目录。
  Future<Directory> appSupportDir() async => getApplicationDocumentsDirectory();

  /// 词典持久目录：documents/dicts。
  Future<String> dictsDir() async {
    final docs = await getApplicationDocumentsDirectory();
    final d = Directory('${docs.path}/dicts');
    if (!d.existsSync()) d.createSync(recursive: true);
    return d.path;
  }

  /// 把导入的词典文件拷入 documents/dicts/ 目录持久保存。
  Future<void> copyToDicts(String srcPath) async {
    final docs = await getApplicationDocumentsDirectory();
    final dicts = Directory('${docs.path}/dicts');
    if (!dicts.existsSync()) dicts.createSync(recursive: true);
    final src = File(srcPath);
    // StarDict 有伴生文件：同名一起拷
    final base = srcPath.endsWith('.ifo')
        ? srcPath.substring(0, srcPath.length - 4)
        : (srcPath.endsWith('.index')
            ? srcPath.substring(0, srcPath.length - 6)
            : null);
    await src.copy('${dicts.path}/${src.uri.pathSegments.last}');
    if (base != null) {
      for (final ext in ['.idx', '.dict', '.dict.dz', '.syn']) {
        final f = File('$base$ext');
        if (f.existsSync()) {
          await f.copy('$dicts/${f.uri.pathSegments.last}');
        }
      }
    }
  }
}

/// 目录分隔符。
const String separator = '/';
