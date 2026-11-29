import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 首次启动引导页：简介功能，确认后进入主界面。
class OnboardingPage extends StatelessWidget {
  const OnboardingPage({super.key, required this.onFinished});

  /// 引导完成后回到主界面。
  final VoidCallback onFinished;

  Future<void> _start() async {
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
                    Text('欢迎使用学了么', style: theme.textTheme.titleLarge),
                    const SizedBox(height: 24),
                    _featureTile(theme, Icons.record_voice_over_outlined,
                        '在线朗读', '采用微软神经语音，发音准确自然'),
                    _featureTile(theme, Icons.schedule_outlined,
                        '自动学习计划', '按你的每日上限安排新词与复习'),
                    _featureTile(theme, Icons.backup_outlined, '数据备份',
                        '学习数据可导出为 JSON，随时恢复'),
                  ],
                ),
              ),
              FilledButton(
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                ),
                onPressed: _start,
                child: const Text('开始使用', style: TextStyle(fontSize: 18)),
              ),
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
