import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;

import 'db.dart';

/// 预置词书导入状态（页面横幅与按钮置灰用）
class BookImport {
  BookImport._();
  /// 正在导入的词书名，null = 空闲
  static final current = ValueNotifier<String?>(null);
  /// 当前词书导入进度 0~1
  static final progress = ValueNotifier<double>(0);
}

/// 预置词书：内置词库（初中/高中/四级/六级/考研/托福/SAT）。
/// 词书只存单词，不存释义；释义在运行时由默认词典提供。
class PresetBooks {
  PresetBooks._();

  /// 预置词书清单：资产路径 -> 显示名
  static const manifest = <String, String>{
    'assets/books/chuzhong.txt': '初中词汇',
    'assets/books/gaozhong.txt': '高中词汇',
    'assets/books/cet4.txt': '四级词汇',
    'assets/books/cet6.txt': '六级词汇',
    'assets/books/kaoyan.txt': '考研词汇',
    'assets/books/tuofu.txt': '托福词汇',
    'assets/books/sat.txt': 'SAT词汇',
  };

  /// 导入预置词书（幂等：同名词书已存在则跳过；导入中重复点击直接忽略）。
  /// 返回是否实际导入了新词书。
  static Future<bool> import(String asset, String name) async {
    if (BookImport.current.value != null) return false; // 防重入
    if (await Db.instance.hasBook(name)) return false;
    BookImport.current.value = name;
    BookImport.progress.value = 0;
    try {
      final text = await rootBundle.loadString(asset);
      // 每行：单词 \t 释义 —— 词书只取单词列；去重避免 UNIQUE 冲突
      final terms = <String>{};
      for (final line in text.split('\n')) {
        final t = line.trim().split('\t').first.trim();
        if (t.isNotEmpty) terms.add(t);
      }
      if (terms.isEmpty) return false;
      await Db.instance.createBookWithTerms(name, terms.toList(),
          onProgress: (p) => BookImport.progress.value = p);
      return true;
    } finally {
      BookImport.current.value = null;
      BookImport.progress.value = 0;
    }
  }
}
