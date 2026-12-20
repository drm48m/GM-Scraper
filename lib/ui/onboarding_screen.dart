import 'package:flutter/material.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// شاشة تشرح كل صلاحية قبل ما يطلعلك طلب النظام.
class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({super.key});

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen>
    with WidgetsBindingObserver {
  bool _notif = false;
  bool _battery = false;
  final Set<String> _skipped = {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  /// Saved on "متابعة" only: opening the screen by accident should not make it
  /// disappear forever.
  Future<void> _finish() async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.setBool('onboarding_done', true);
    } catch (_) {}
    if (mounted) Navigator.of(context).pop();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  Future<bool> _safe(Future<bool> Function() f) async {
    try {
      return await f();
    } catch (_) {
      return false;
    }
  }

  Future<void> _refresh() async {
    final n = await _safe(() => Permission.notification.isGranted);
    final b = await _safe(
        () => FlutterForegroundTask.isIgnoringBatteryOptimizations);
    if (!mounted) return;
    setState(() {
      _notif = n;
      _battery = b;
    });
  }

  Future<void> _askNotif() async {
    try {
      await Permission.notification.request();
    } catch (_) {}
    await _refresh();
  }

  Future<void> _askBattery() async {
    try {
      await FlutterForegroundTask.requestIgnoreBatteryOptimization();
    } catch (_) {}
    // بند 2.2: طلب صلاحية الإشعارات مرة واحدة مع طلب البطارية.
    try {
      var perm = await FlutterForegroundTask.checkNotificationPermission();
      if (perm != NotificationPermission.granted) {
        await FlutterForegroundTask.requestNotificationPermission();
      }
    } catch (_) {}
    await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final allDone = _notif && _battery;
    return Scaffold(
      appBar: AppBar(title: const Text('الصلاحيات')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'التطبيق بحاجة لصلاحيتين. تحت كل وحدة شرح لشو بتعمل، وإنت بتقرر تسمح أو لا.',
            style: TextStyle(fontSize: 15),
          ),
          const SizedBox(height: 12),
          _PermCard(
            icon: Icons.notifications_active,
            title: 'الإشعارات',
            why:
                'عشان يظهر إشعار "جاري جمع البيانات" وتعرف إنه التطبيق شغال بالخلفية، وإشعار لما تخلص المهمة.',
            granted: _notif,
            skipped: _skipped.contains('n'),
            onAllow: _askNotif,
            onSkip: () => setState(() => _skipped.add('n')),
          ),
          _PermCard(
            icon: Icons.battery_charging_full,
            title: 'تجاهل توفير البطارية',
            why:
                'عشان نظام الجهاز (خصوصاً شاومي) ما يقتل التطبيق وإنت مش فاتحه، لأنه المهمة ممكن تاخد وقت طويل.',
            granted: _battery,
            skipped: _skipped.contains('b'),
            onAllow: _askBattery,
            onSkip: () => setState(() => _skipped.add('b')),
          ),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Row(children: [
                    Icon(Icons.save_alt),
                    SizedBox(width: 8),
                    Text('حفظ ملف CSV',
                        style: TextStyle(fontWeight: FontWeight.bold)),
                  ]),
                  const SizedBox(height: 8),
                  const Text(
                    'ما في داعي لأي صلاحية ملفات: الملف بينحفظ مباشرة في مجلد Downloads/GM-Scraper عن طريق نظام أندرويد نفسه.',
                  ),
                ],
              ),
            ),
          ),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Row(children: [
                    Icon(Icons.phone_android),
                    SizedBox(width: 8),
                    Text('إعدادات شاومي (يدوي)',
                        style: TextStyle(fontWeight: FontWeight.bold)),
                  ]),
                  const SizedBox(height: 8),
                  const Text(
                    'التطبيق ما بقدر يطلب هاي بالكود، فافتح إعدادات التطبيق وفعّل: التشغيل التلقائي (Autostart)، وتوفير البطارية "بدون قيود". وكمان ثبّت التطبيق (قفل) في قائمة التطبيقات الأخيرة.',
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: () => openAppSettings(),
                    icon: const Icon(Icons.settings),
                    label: const Text('فتح إعدادات التطبيق'),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          if (!allDone)
            const Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: Text(
                'تقدر تكمل بدون بعض الصلاحيات، بس الميزة المرتبطة فيها ما رح تشتغل بشكل كامل.',
                style: TextStyle(color: Colors.black54),
              ),
            ),
          FilledButton(
            onPressed: _finish,
            child: const Text('متابعة'),
          ),
        ],
      ),
    );
  }
}

class _PermCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String why;
  final bool granted;
  final bool skipped;
  final VoidCallback onAllow;
  final VoidCallback onSkip;

  const _PermCard({
    required this.icon,
    required this.title,
    required this.why,
    required this.granted,
    required this.skipped,
    required this.onAllow,
    required this.onSkip,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Icon(icon),
              const SizedBox(width: 8),
              Expanded(
                child: Text(title,
                    style: const TextStyle(fontWeight: FontWeight.bold)),
              ),
              if (granted)
                const Icon(Icons.check_circle, color: Colors.green)
              else if (skipped)
                const Text('تم التخطي', style: TextStyle(color: Colors.black54)),
            ]),
            const SizedBox(height: 8),
            Text(why),
            if (!granted) ...[
              const SizedBox(height: 8),
              Row(children: [
                FilledButton(onPressed: onAllow, child: const Text('السماح')),
                const SizedBox(width: 8),
                TextButton(onPressed: onSkip, child: const Text('مش هلأ')),
              ]),
            ],
          ],
        ),
      ),
    );
  }
}
