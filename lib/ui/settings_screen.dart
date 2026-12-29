import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../state/scraper_state.dart';
import 'export_columns_dialog.dart';
import 'onboarding_screen.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<ScraperState>();
    final s = state.settings;

    void changed() => state.refresh();
    void persist() => state.saveSettings();

    return Scaffold(
      appBar: AppBar(title: const Text('الإعدادات')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const _Header('الأساسي'),
          SwitchListTile(
            title: const Text('فحص مواقع الشركات'),
            subtitle: const Text('يدخل موقع كل شركة ويدوّر على الإيميل'),
            value: s.scanSites,
            onChanged: (v) {
              s.scanSites = v;
              changed();
              persist();
            },
          ),
          SwitchListTile(
            title: const Text('روابط السوشال'),
            subtitle: const Text('إنستغرام، فيسبوك، لينكدإن، تيك توك، يوتيوب، X'),
            value: s.withSocials,
            onChanged: (v) {
              s.withSocials = v;
              changed();
              persist();
            },
          ),
          ListTile(
            title: Text('أقصى عدد شركات للتفاصيل والفحص: ${s.maxSites}'),
            subtitle: Slider(
              value: s.maxSites.clamp(20, 500).toDouble(),
              min: 20,
              max: 500,
              divisions: 24,
              label: '${s.maxSites}',
              onChanged: (v) {
                s.maxSites = v.round();
                changed();
              },
              onChangeEnd: (_) => persist(),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.view_column),
            title: const Text('أعمدة التصدير'),
            subtitle:
                const Text('اختر الأعمدة التي تظهر عند التصدير (CSV/JSON)'),
            onTap: () => showExportColumnsDialog(context),
          ),
          const Divider(),
          const _Header('الحماية من الحظر'),
          const Padding(
            padding: EdgeInsets.only(bottom: 8),
            child: Text(
              'كل ما كانت الأرقام أبطأ وأهدى، قلّ خطر إنه جوجل تحظرك. الأرقام الافتراضية متوازنة.',
              style: TextStyle(color: Colors.black54),
            ),
          ),
          ListTile(
            title: Text(
                'التأخير العشوائي بين الصفحات: ${(s.delayMinMs / 1000).round()} إلى ${(s.delayMaxMs / 1000).round()} ثانية'),
            subtitle: RangeSlider(
              values: RangeValues(
                (s.delayMinMs / 1000).clamp(1, 15).toDouble(),
                (s.delayMaxMs / 1000).clamp(1, 15).toDouble(),
              ),
              min: 1,
              max: 15,
              divisions: 14,
              labels: RangeLabels(
                '${(s.delayMinMs / 1000).round()}',
                '${(s.delayMaxMs / 1000).round()}',
              ),
              onChanged: (v) {
                s.delayMinMs = (v.start * 1000).round();
                s.delayMaxMs = (v.end * 1000).round();
                changed();
              },
              onChangeEnd: (_) => persist(),
            ),
          ),
          ListTile(
            title: Text('استراحة (دقيقة إلى 3 دقايق) كل ${s.breakEvery} صفحة'),
            subtitle: Slider(
              value: s.breakEvery.clamp(5, 50).toDouble(),
              min: 5,
              max: 50,
              divisions: 9,
              label: '${s.breakEvery}',
              onChanged: (v) {
                s.breakEvery = v.round();
                changed();
              },
              onChangeEnd: (_) => persist(),
            ),
          ),
          ListTile(
            title: Text('أقصى صفحات تفاصيل بالساعة: ${s.hourlyDetailLimit}'),
            subtitle: Slider(
              value: s.hourlyDetailLimit.clamp(10, 200).toDouble(),
              min: 10,
              max: 200,
              divisions: 19,
              label: '${s.hourlyDetailLimit}',
              onChanged: (v) {
                s.hourlyDetailLimit = v.round();
                changed();
              },
              onChangeEnd: (_) => persist(),
            ),
          ),
          const Text(
            'لما توصل الحد، المهمة بتتوقف وبتنحفظ، وإنت بتضغط "استئناف" بعد شوي.',
            style: TextStyle(color: Colors.black54),
          ),
          SwitchListTile(
            title: const Text('الحفظ التلقائي بالدفعة'),
            subtitle: const Text(
                'مجلد بتاريخ البحث + ملف مرقّم لكل دفعة + ملف مدموج عند الاكتمال'),
            value: s.autoSnapshot,
            onChanged: (v) {
              s.autoSnapshot = v;
              changed();
              persist();
            },
          ),
          SwitchListTile(
            title: const Text('الاستئناف التلقائي بعد فتح الحصة'),
            subtitle: const Text(
                'المهمة تكمل نفسها تلقائياً عند وصول الحصة الجديدة'),
            value: s.autoResumeQuota,
            onChanged: (v) {
              s.autoResumeQuota = v;
              changed();
              persist();
            },
          ),
          const Divider(),
          ExpansionTile(
            title: const Text('متقدم'),
            children: [
              SwitchListTile(
                title: const Text('فحص عميق للمواقع'),
                subtitle: const Text(
                    'للمواقع اللي ما لقينا فيها إيميل: يفتحها بمتصفح مخفي (أبطأ)'),
                value: s.deepScan,
                onChanged: (v) {
                  s.deepScan = v;
                  changed();
                  persist();
                },
              ),
              ListTile(
                title: const Text('لما ما تظهر قائمة النتائج'),
                subtitle: const Text(
                    'الإجراء بعد كل محاولات نفس المنطقة: إعادة المحاولة مرة/مرتين، أو تخطّي المنطقة والاستمرار، أو التوقف'),
                trailing: DropdownButton<String>(
                  value: s.noFeedAction,
                  items: const [
                    DropdownMenuItem(value: 'once', child: Text('محاولة إضافية')),
                    DropdownMenuItem(value: 'twice', child: Text('محاولتان')),
                    DropdownMenuItem(value: 'skip', child: Text('تخطّي المنطقة')),
                    DropdownMenuItem(value: 'stop', child: Text('توقف')),
                  ],
                  onChanged: (v) {
                    s.noFeedAction = v ?? 'twice';
                    changed();
                    persist();
                  },
                ),
              ),
              ListTile(
                title: const Text('ترتيب مناطق النطاق'),
                subtitle: const Text(
                    'متسلسل: منطقة جنب منطقة (أهدأ وأشبه بسلوك شخص حقيقي)'),
                trailing: DropdownButton<String>(
                  value: s.gridOrder,
                  items: const [
                    DropdownMenuItem(value: 'snake', child: Text('متسلسل')),
                    DropdownMenuItem(value: 'random', child: Text('عشوائي')),
                  ],
                  onChanged: (v) {
                    s.gridOrder = v ?? 'snake';
                    changed();
                    persist();
                  },
                ),
              ),
              SwitchListTile(
                title: const Text('علامة حماية الهاتف لإكسيل'),
                subtitle: const Text(
                    'فعّلها لو بتفتح الملف بإكسيل (بتحافظ على + والصفر). اطفيها لو بتنقل الأرقام لتطبيق أو أداة ثانية'),
                value: s.csvPhoneMark,
                onChanged: (v) {
                  s.csvPhoneMark = v;
                  changed();
                  persist();
                },
              ),
              ListTile(
                title: const Text('لغة جوجل'),
                subtitle: Text(s.language.isEmpty
                    ? 'تلقائي (حسب الجهاز والشبكة) — الأفضل'
                    : (s.language == 'ar' ? 'عربي' : 'إنجليزي')),
                trailing: DropdownButton<String>(
                  value: s.language,
                  items: const [
                    DropdownMenuItem(value: '', child: Text('تلقائي')),
                    DropdownMenuItem(value: 'ar', child: Text('عربي')),
                    DropdownMenuItem(value: 'en', child: Text('إنجليزي')),
                  ],
                  onChanged: (v) {
                    s.language = v ?? '';
                    changed();
                    persist();
                  },
                ),
              ),
              SwitchListTile(
                title: const Text('وضع التشخيص'),
                subtitle: const Text('يسجّل تفاصيل كل بحث عشان تشاركها لو في مشكلة'),
                value: s.debugMode,
                onChanged: (v) {
                  s.debugMode = v;
                  changed();
                  persist();
                },
              ),
              ListTile(
                leading: const Icon(Icons.notifications_active),
                title: const Text('اختبار الإشعار'),
                subtitle: const Text('يعرض إشعاراً تجريبياً ثم يوقفه'),
                onTap: () async {
                  if (state.running) {
                    ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('في مهمة جارية')));
                    return;
                  }
                  final result = await state.testNotification();
                  if (!context.mounted) return;
                  showDialog<void>(
                    context: context,
                    builder: (ctx) => AlertDialog(
                      title: const Text('نتيجة اختبار الإشعار'),
                      content: Text(result),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.of(ctx).pop(),
                          child: const Text('إغلاق'),
                        ),
                      ],
                    ),
                  );
                },
              ),
              ListTile(
                title: Text('الكاش: ' +
                    state.cacheSize.toString() +
                    ' مكان (' +
                    (state.cacheBytes / 1024).toStringAsFixed(1) +
                    ' ك.ب)'),
                subtitle: const Text(
                    'الأماكن اللي انجمعت قبل ما بتنفتح على جوجل مرة ثانية'),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // مراجعة (2026-12) #16: حذف انتقائي لأماكن محددة.
                    TextButton(
                      onPressed: state.running
                          ? null
                          : () => _manageCacheDialog(context, state),
                      child: const Text('إدارة'),
                    ),
                    TextButton(
                      onPressed: state.running
                          ? null
                          : () async {
                              final ok = await _confirmClear(
                                  context,
                                  'مسح الكاش؟',
                                  'رح يُمسح الكاش (' +
                                      state.cacheSize.toString() +
                                      ' مكان) — والأماكن المجمعة قد تُفحص من جديد.');
                              if (ok != true) return;
                              await state.clearCache();
                              if (!context.mounted) return;
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(content: Text('تم مسح الكاش')),
                              );
                            },
                      child: const Text('مسح'),
                    ),
                  ],
                ),
              ),
              ListTile(
                leading: const Icon(Icons.security),
                title: const Text('إعادة عرض شاشة الصلاحيات'),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const OnboardingScreen()),
                ),
              ),
              ListTile(
                leading: const Icon(Icons.bug_report),
                title: const Text('تقرير التشخيص'),
                subtitle: const Text('نسخ أو مشاركة التقرير'),
                onTap: () => _showReport(context, state),
              ),
              ListTile(
                leading: const Icon(Icons.delete_outline, color: Colors.red),
                title: const Text('مسح النتائج المحفوظة'),
                onTap: state.running
                    ? null
                    : () async {
                        final ok = await _confirmClear(
                            context,
                            'مسح النتائج المحفوظة؟',
                            'رح تُمسح نتائج المهمة الحالية (' +
                                state.leads.length.toString() +
                                ' نتيجة) نهائياً.');
                        if (ok != true) return;
                        await state.clearResults();
                        if (!context.mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('تم مسح النتائج')),
                        );
                      },
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// حوار تأكيد قبل أي مسح (الخطأ 8 — كانت تتمسح بلمسة واحدة).
  Future<bool?> _confirmClear(
      BuildContext context, String title, String body) {
    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('نعم، امسح'),
          ),
        ],
      ),
    );
  }

  void _showReport(BuildContext context, ScraperState state) {
    final report = '${state.debugReport}\n'
        'آخر نوع صفحة: ${state.lastPageType}\n'
        'آخر خطأ: ${state.lastError ?? '-'}\n'
        'الحالة: ${state.status}\n'
        'النتائج: ${state.leads.length}\n'
        'notification=${state.notificationState} | checked_at=${state.notificationCheckedAt ?? '-'}\n'
        'وضع المتصفح: سطح المكتب\n'
        'إجراء no-feed: ${state.settings.noFeedAction}\n'
        'النظام: ${Platform.operatingSystemVersion}';
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('تقرير التشخيص'),
        content: SingleChildScrollView(child: SelectableText(report)),
        actions: [
          TextButton(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: report));
              Navigator.of(ctx).pop();
            },
            child: const Text('نسخ'),
          ),
          TextButton(
            onPressed: () => Share.share(report),
            child: const Text('مشاركة'),
          ),
        ],
      ),
    );
  }
}

/// مراجعة (2026-12) #16: حوار إدارة الكاش — عرض الأماكن المخزنة وحذف
/// المحدَّد منها فقط (بلا لمس البقية).
Future<void> _manageCacheDialog(BuildContext context, ScraperState state) async {
  final selected = <String>{};
  final titles = state.cacheTitles;
  await showDialog(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setSt) => AlertDialog(
        title: Text('إدارة الكاش (' + titles.length.toString() + ' مكان)'),
        content: SizedBox(
          width: 340,
          child: titles.isEmpty
              ? const Text('الكاش فارغ')
              : ListView.builder(
                  shrinkWrap: true,
                  itemCount: titles.length,
                  itemBuilder: (_, i) {
                    final t = titles[i];
                    return CheckboxListTile(
                      dense: true,
                      value: selected.contains(t),
                      title: Text(t, maxLines: 1, overflow: TextOverflow.ellipsis),
                      onChanged: (v) => setSt(() {
                        if (v == true) {
                          selected.add(t);
                        } else {
                          selected.remove(t);
                        }
                      }),
                    );
                  },
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('إلغاء'),
          ),
          TextButton(
            onPressed: selected.isEmpty
                ? null
                : () async {
                    Navigator.of(ctx).pop();
                    await state.clearCacheTitles(Set<String>.from(selected));
                  },
            child: const Text('حذف المحدَّد'),
          ),
        ],
      ),
    ),
  );
}
class _Header extends StatelessWidget {
  final String text;
  const _Header(this.text);

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 4, bottom: 6),
        child: Text(
          text,
          style: Theme.of(context)
              .textTheme
              .titleMedium
              ?.copyWith(fontWeight: FontWeight.bold),
        ),
      );
}
