import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../audio/tts.dart';

/// 首次启动引导页：说明通知权限用途，授权后进入主界面。
/// 权限允许后，模型下载进度会显示在通知栏。
class OnboardingPage extends StatelessWidget {
  const OnboardingPage({super.key, required this.onFinished});

  /// 引导完成（权限处理完毕）后回到主界面。
  final VoidCallback onFinished;

  Future<void> _start() async {
    // 申请通知权限；允许后下载进度会显示在通知栏，拒绝则静默下载
    final granted = await Tts.instance.requestNotificationPermission();
    unawaited(Tts.instance.preloadKitten(showNotifications: granted));

    final sp = await SharedPreferences.getInstance();
    await sp.setBool('onboardingDone', true);
    onFinished();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            children: [
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.school_outlined,
                        size: 72, color: theme.colorScheme.primary),
                    const SizedBox(height: 16),
                    Text('欢迎使用背单词', style: theme.textTheme.titleLarge),
                    const SizedBox(height: 24),
                    // 权限说明条目
                    _featureTile(theme, Icons.notifications_outlined,
                        '通知权限', '离线语音模型下载时在通知栏显示进度，便于了解情况'),
                    _featureTile(theme, Icons.wifi_off_outlined,
                        '离线朗读', '模型下载完成后，朗读完全离线可用，无需网络'),
                    _featureTile(theme, Icons.tune_outlined,
                        '自动学习计划', '按你的每日上限安排新词与复习'),
                  ],
                ),
              ),
              FilledButton(
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                ),
                onPressed: _start,
                child: const Text('允许通知并开始', style: TextStyle(fontSize: 18)),
              ),
              const SizedBox(height: 8),
              Text('模型下载约 25MB，建议在 Wi-Fi 下进行',
                  style: theme.textTheme.bodySmall),
            ],
          ),
        ),
      ),
    );
  }

  Widget _featureTile(ThemeData theme, IconData icon, String title, String subtitle) {
    return ListTile(
      leading: Icon(icon, color: theme.colorScheme.primary),
      title: Text(title),
      subtitle: Text(subtitle),
    );
  }
}
