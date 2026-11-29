import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// 文件读写辅助：备份导出/导入用。
class DefaultFileIO {
  DefaultFileIO();

  Future<String> readString(String path) => File(path).readAsString();

  /// 应用文档目录。
  Future<Directory> appSupportDir() async => getApplicationDocumentsDirectory();
}

/// 目录分隔符。
const String separator = '/';
