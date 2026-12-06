import 'dart:async' show unawaited;
import 'dart:ui' show ImageFilter;

import 'package:flutter/foundation.dart'
    show defaultTargetPlatform;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'controllers/app_state.dart';
import 'data/daily_sentence.dart';
import 'data/dict_json.dart';
import 'ui/books/books_page.dart';
import 'ui/dict/dict_page.dart';
import 'ui/mine/mine_page.dart';
import 'ui/onboarding/onboarding_page.dart';
import 'ui/player/player_page.dart';
import 'ui/study/study_page.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // 沉浸式：边缘到边缘绘制，系统栏透明；图标亮度跟随系统深浅色
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  final darkMode =
      WidgetsBinding.instance.platformDispatcher.platformBrightness ==
          Brightness.dark;
  SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: darkMode ? Brightness.light : Brightness.dark,
    statusBarBrightness: darkMode ? Brightness.dark : Brightness.light,
    systemNavigationBarColor: Colors.transparent,
    systemNavigationBarDividerColor: Colors.transparent,
    systemNavigationBarIconBrightness:
        darkMode ? Brightness.light : Brightness.dark,
  ));
  await AppState.instance.load();
  // 首次启动：导入内置词典 + 预置默认词书
  await Seed.ensureSeeded();
  // 首次启动先显示引导页；之后启动直接进入主界面
  final sp = await SharedPreferences.getInstance();
  final onboarded = sp.getBool('onboardingDone') ?? false;
  runApp(LearnEnglishApp(showOnboarding: !onboarded));
  // 每次启动获取一次随机英语句子（我的页底部展示，会话内不变）
  unawaited(DailySentenceService.instance.load());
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
  void initState() {
    super.initState();
    // 设置页修改界面颜色后，主题随之重建
    AppState.instance.addListener(_onSettingsChanged);
  }

  @override
  void dispose() {
    AppState.instance.removeListener(_onSettingsChanged);
    super.dispose();
  }

  void _onSettingsChanged() => setState(() {});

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
    // 暖色系：与木白背景配套的赤陶棕/琥珀
    final scheme = ColorScheme.fromSeed(
      seedColor: const Color(0xFFB5651D),
      brightness: b,
    );
    // 浅色模式用暖棕文字体系
    final onSurface =
        b == Brightness.light ? const Color(0xFF4E342E) : scheme.onSurface;
    final onSurfaceVariant = b == Brightness.light
        ? const Color(0xFF6D4C41)
        : scheme.onSurfaceVariant;
    final adjusted = scheme.copyWith(
      onSurface: onSurface,
      onSurfaceVariant: onSurfaceVariant,
    );
    // fitness_app 交互色：浅色暖琥珀；深色用调暗的赤陶棕，避免按钮刺眼
    final actionColor = b == Brightness.light
        ? const Color(0xFFB5651D)
        : const Color(0xFF8D4E1A);
    return ThemeData(
      colorScheme: adjusted.copyWith(primary: actionColor),
      useMaterial3: true,
      // 浅色模式背景跟随设置（默认木白）；深色模式跟随 scheme 的深色 surface，避免整体偏白
      scaffoldBackgroundColor: b == Brightness.light
          ? Color(AppState.instance.bgColorValue)
          : scheme.surface,
      fontFamily: 'SourceHanSerifCN',
      // 按钮与开关统一 fitness 蓝色系
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) =>
            states.contains(WidgetState.selected) ? Colors.white : null),
        trackColor: WidgetStateProperty.resolveWith((states) =>
            states.contains(WidgetState.selected)
                ? actionColor
                : null),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: actionColor,
          foregroundColor: Colors.white,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: SegmentedButton.styleFrom(
          selectedBackgroundColor: actionColor.withValues(alpha: 0.15),
          selectedForegroundColor: actionColor,
        ),
      ),
      textTheme: Typography.material2021(platform: defaultTargetPlatform)
          .englishLike
          .apply(
            bodyColor: onSurface,
            displayColor: onSurface,
            fontFamily: 'SourceHanSerifCN',
          )
          .copyWith(
            titleMedium: const TextStyle(fontSize: 20, letterSpacing: 0.18),
            titleLarge: const TextStyle(fontSize: 24, letterSpacing: 0.27),
            displayMedium: TextStyle(
                fontSize: 48,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.4,
                color: onSurface),
            bodyMedium: const TextStyle(fontSize: 18, letterSpacing: 0.2),
            bodySmall: TextStyle(
                fontSize: 15, letterSpacing: 0.1, color: onSurfaceVariant),
          ),
      cardTheme: CardThemeData(
        // fitness_app 风格：白卡 + 柔和投影（浅色）；深色用不透明的亮一档 surface，保证卡片边界可见
        elevation: b == Brightness.light ? 2 : 0,
        shadowColor: const Color(0xFF3A5160).withValues(alpha: 0.2),
        color: b == Brightness.light
            ? Colors.white
            : scheme.surfaceContainerHigh,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
      // 透明 AppBar；系统栏图标亮度跟随深浅色主题
      appBarTheme: AppBarTheme(
        backgroundColor: Colors.transparent,
        elevation: 0,
        systemOverlayStyle: SystemUiOverlayStyle(
          statusBarColor: Colors.transparent,
          statusBarIconBrightness:
              b == Brightness.dark ? Brightness.light : Brightness.dark,
          statusBarBrightness: b,
          systemNavigationBarColor: Colors.transparent,
          systemNavigationBarDividerColor: Colors.transparent,
          systemNavigationBarIconBrightness:
              b == Brightness.dark ? Brightness.light : Brightness.dark,
        ),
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
  // 系统手势条高度：只在首次依赖变化时采集一次，
  // 避免 extendBody 注入的导航栏高度与页面避让形成循环放大
  double _bottomInset = 0;
  bool _insetCaptured = false;

  static const _icons = [
    Icons.school_outlined,
    Icons.graphic_eq,
    Icons.search,
    Icons.auto_stories_outlined,
    Icons.person_outline,
  ];
  static const _labels = ['学习', '朗读', '查词', '词书', '我的'];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_insetCaptured) {
      _insetCaptured = true;
      _bottomInset = MediaQuery.paddingOf(context).bottom;
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final pages = [
      StudyPage(bottomGap: _bottomInset + 72),
      // 传入悬浮 tab 栏让出的高度（手势条 + 72 高 + 12 间距），供底部按钮避让
      PlayerPage(bottomGap: _bottomInset + 72),
      DictPage(),
      BooksPage(bottomGap: _bottomInset + 72),
      MinePage(bottomGap: _bottomInset + 72),
    ];
    // 热重载后 _tab 可能残留越界旧值（如曾指向已移除的统计/设置）
    final tab = _tab.clamp(0, pages.length - 1);
    return Scaffold(
      // 沉浸式：页面内容延伸到底部导航栏后面
      extendBody: true,
      body: tab == 1
          ? pages[tab]
          : SafeArea(top: true, bottom: false, child: pages[tab]),
      // 悬浮 tab 栏：圆角胶囊、带投影；折叠屏/平板保持与手机一致的胶囊长度
      bottomNavigationBar: Padding(
        padding: EdgeInsets.only(bottom: _bottomInset + 12),
        child: Align(
          alignment: Alignment.bottomCenter,
          child: SizedBox(
            width: (MediaQuery.sizeOf(context).width - 144).clamp(0.0, 280.0),
            child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(30),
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
            borderRadius: BorderRadius.circular(30),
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
                                color: i == tab ? scheme.primary : scheme.onSurfaceVariant,
                              ),
                              const SizedBox(height: 2),
                              Text(
                                _labels[i],
                                style: TextStyle(
                                  fontSize: 11,
                                  height: 1.0,
                                  color: i == tab ? scheme.primary : scheme.onSurfaceVariant,
                                  fontWeight: i == tab ? FontWeight.w600 : FontWeight.w400,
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
        ),
      ),
    );
  }
}
