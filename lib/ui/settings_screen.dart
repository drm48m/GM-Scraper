import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../state/scraper_state.dart';

// GM Scraper - settings v1.0.1
class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<ScraperState>();
    final s = state.settings;

    return Scaffold(
      appBar: AppBar(title: const Text('الإعدادات')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('السرعة والحماية', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 8),
          Text('التأخير بين الطلبات: ' + s.delayMs.toString() + ' مللي ثانية'),
          Slider(
            value: s.delayMs.toDouble(),
            min: 300,
            max: 3000,
            divisions: 27,
            label: s.delayMs.toString(),
            onChanged: (v) {
              s.delayMs = v.round();
              state.refresh();
            },
          ),
          const Text(
            'كلما زاد التأخير قلّ خطر الحظر من جوجل، وبطء المهمة.',
            style: TextStyle(color: Colors.grey),
          ),
          const Divider(height: 32),
          SwitchListTile(
            title: const Text('فحص مواقع الشركات'),
            subtitle: const Text('استخراج الإيميلات وروابط السوشال من موقع كل شركة'),
            value: s.scanSites,
            onChanged: (v) {
              s.scanSites = v;
              state.refresh();
            },
          ),
          SwitchListTile(
            title: const Text('أعمدة السوشال ميديا'),
            value: s.withSocials,
            onChanged: (v) {
              s.withSocials = v;
              state.refresh();
            },
          ),
          SwitchListTile(
            title: const Text('كشف إعلانات Meta و Google'),
            subtitle: const Text('يضيف درجة السخونة ويرتّب الأفضل للبيع أولاً'),
            value: s.withTech,
            onChanged: (v) {
              s.withTech = v;
              state.refresh();
            },
          ),
          SwitchListTile(
            title: const Text('محرك المتصفح المخفي (WebView)'),
            subtitle: const Text(
                'الأساسي للنتائج — جوجل تتطلب JavaScript، بدونه لا توجد نتائج'),
            value: s.useWebViewFallback,
            onChanged: (v) {
              s.useWebViewFallback = v;
              state.refresh();
            },
          ),
          SwitchListTile(
            title: const Text('إثراء التفاصيل (هاتف + موقع)'),
            subtitle: const Text(
                'يزور صفحة كل شركة لجمع الهاتف والموقع والعنوان — أبطأ لكنه بيانات كاملة'),
            value: s.enrichDetails,
            onChanged: (v) {
              s.enrichDetails = v;
              state.refresh();
            },
          ),
          SwitchListTile(
            title: const Text('الوضع التجريبي (Debug)'),
            subtitle: const Text('يسجّل تقرير تشخيص للمشاركة عند وجود مشكلة'),
            value: s.debugMode,
            onChanged: (v) {
              s.debugMode = v;
              state.refresh();
            },
          ),
          const Divider(height: 32),
          Text('حد المواقع المفحوصة: ' + s.maxSites.toString()),
          Slider(
            value: s.maxSites.toDouble(),
            min: 20,
            max: 500,
            divisions: 24,
            onChanged: (v) {
              s.maxSites = v.round();
              state.refresh();
            },
          ),
          const Divider(height: 32),
          const Card(
            child: Padding(
              padding: EdgeInsets.all(12),
              child: Text(
                '⚖️ استخدام مسؤول: تأكد أن استخدامك للبيانات يتوافق مع قوانين '
                'الحماية من الرسائل غير المرغوبة في بلدك (مثل GDPR و CAN-SPAM)، '
                'ولا ترسل رسائل مزعجة.',
              ),
            ),
          ),
        ],
      ),
    );
  }
}
