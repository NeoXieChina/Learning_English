import 'dart:ui' show ImageFilter;

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'controllers/app_state.dart';
import 'ui/books/books_page.dart';
import 'ui/player/player_page.dart';
import 'ui/settings/settings_page.dart';
import 'ui/stats/stats_page.dart';
import 'ui/study/study_page.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // 沉浸式：边缘到边缘绘制，系统栏透明
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    systemNavigationBarColor: Colors.transparent,
    systemNavigationBarDividerColor: Colors.transparent,
  ));
  await AppState.instance.load();
  runApp(const LearnEnglishApp());
}

class LearnEnglishApp extends StatelessWidget {
  const LearnEnglishApp({super.key});

  @override
  Widget build(BuildContext context) {
    // 跟随系统深浅色；字号整体偏大、极简干净
    return MaterialApp(
      title: '背单词',
      debugShowCheckedModeBanner: false,
      theme: _theme(Brightness.light),
      darkTheme: _theme(Brightness.dark),
      themeMode: ThemeMode.system,
      home: const HomeShell(),
    );
  }

  ThemeData _theme(Brightness b) {
    final scheme = ColorScheme.fromSeed(
      seedColor: const Color(0xFF4A6AAB),
      brightness: b,
    );
    return ThemeData(
      colorScheme: scheme,
      useMaterial3: true,
      fontFamily: null,
      textTheme: Typography.material2021(platform: defaultTargetPlatform)
          .englishLike
          .apply(bodyColor: scheme.onSurface, displayColor: scheme.onSurface)
          .copyWith(
            titleMedium: const TextStyle(fontSize: 20),
            titleLarge: const TextStyle(fontSize: 24),
            displayMedium: const TextStyle(fontSize: 48, fontWeight: FontWeight.w600),
            bodyMedium: const TextStyle(fontSize: 18),
            bodySmall: const TextStyle(fontSize: 15),
          ),
      cardTheme: CardThemeData(
        elevation: 0,
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.4),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
    );
  }
}

/// 底部导航：学习（启动默认页）/ 朗读 / 统计 / 词书 / 设置。
/// 核心功能不超过两次点击：打开 app → 学习。
class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _tab = 0;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final pages = const [
      StudyPage(),
      PlayerPage(),
      StatsPage(),
      BooksPage(),
      SettingsPage(),
    ];
    return Scaffold(
      // 沉浸式：页面内容延伸到底部导航栏后面
      extendBody: true,
      body: _tab == 1
          ? pages[_tab]
          : SafeArea(top: true, bottom: false, child: pages[_tab]),
      bottomNavigationBar: ClipRect(
        // 毛玻璃效果：内容从导航栏后面滚过
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
          child: NavigationBar(
            backgroundColor: scheme.surface.withValues(alpha: 0.72),
            selectedIndex: _tab,
            onDestinationSelected: (i) => setState(() => _tab = i),
            destinations: const [
              NavigationDestination(icon: Icon(Icons.school_outlined), label: '学习'),
              NavigationDestination(icon: Icon(Icons.graphic_eq), label: '朗读'),
              NavigationDestination(icon: Icon(Icons.insights_outlined), label: '统计'),
              NavigationDestination(icon: Icon(Icons.auto_stories_outlined), label: '词书'),
              NavigationDestination(icon: Icon(Icons.settings_outlined), label: '设置'),
            ],
          ),
        ),
      ),
    );
  }
}
