import 'dart:async';

import 'dart:ui' show ImageFilter;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'audio/tts.dart';
import 'controllers/app_state.dart';
import 'data/dict_json.dart';
import 'ui/books/books_page.dart';
import 'ui/onboarding/onboarding_page.dart';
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
  // 首次启动：导入内置词典 + 预置默认词书
  await Seed.ensureSeeded();
  // 首次启动先显示引导页（申请通知权限）；之后启动直接进入并预下载模型
  final sp = await SharedPreferences.getInstance();
  final onboarded = sp.getBool('onboardingDone') ?? false;
  if (onboarded) {
    unawaited(Tts.instance.preloadKitten(showNotifications: true));
  }
  runApp(LearnEnglishApp(showOnboarding: !onboarded));
}

class LearnEnglishApp extends StatefulWidget {
  const LearnEnglishApp({super.key, required this.showOnboarding});

  final bool showOnboarding;

  @override
  State<LearnEnglishApp> createState() => _LearnEnglishAppState();
}

class _LearnEnglishAppState extends State<LearnEnglishApp> {
  late bool _onboarding = widget.showOnboarding;

  @override
  Widget build(BuildContext context) {
    // 跟随系统深浅色；字号整体偏大、极简干净
    return MaterialApp(
      title: '背单词',
      debugShowCheckedModeBanner: false,
      theme: _theme(Brightness.light),
      darkTheme: _theme(Brightness.dark),
      themeMode: ThemeMode.system,
      home: _onboarding
          ? OnboardingPage(onFinished: () => setState(() => _onboarding = false))
          : const HomeShell(),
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

  static const _icons = [
    Icons.school_outlined,
    Icons.graphic_eq,
    Icons.insights_outlined,
    Icons.auto_stories_outlined,
    Icons.settings_outlined,
  ];
  static const _labels = ['学习', '朗读', '统计', '词书', '设置'];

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
      // 悬浮 tab 栏：左右留边、圆角胶囊、带投影，与屏幕底部脱开
      bottomNavigationBar: Padding(
        padding: EdgeInsets.fromLTRB(16, 0, 16, MediaQuery.paddingOf(context).bottom + 12),
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(24),
            boxShadow: [
              BoxShadow(
                color: scheme.shadow.withValues(alpha: 0.15),
                blurRadius: 16,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: ClipRRect(
            // 毛玻璃效果：内容从导航栏后面滚过
            borderRadius: BorderRadius.circular(24),
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
              child: Container(
                height: 60,
                color: scheme.surface.withValues(alpha: 0.72),
                child: Row(
                  children: [
                    for (final i in List.generate(pages.length, (i) => i))
                      Expanded(
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => setState(() => _tab = i),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                _icons[i],
                                size: 22,
                                color: i == _tab ? scheme.primary : scheme.onSurfaceVariant,
                              ),
                              const SizedBox(height: 2),
                              Text(
                                _labels[i],
                                style: TextStyle(
                                  fontSize: 11,
                                  height: 1.0,
                                  color: i == _tab ? scheme.primary : scheme.onSurfaceVariant,
                                  fontWeight: i == _tab ? FontWeight.w600 : FontWeight.w400,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
