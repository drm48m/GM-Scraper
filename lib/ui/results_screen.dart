import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../export/csv_exporter.dart';
import '../export/export_columns.dart';
import '../models/lead.dart';
import '../state/scraper_state.dart';

enum _Sort { score, rating, name }

class ResultsScreen extends StatefulWidget {
  /// معرّف المهمة المعروضة — تُفتح نتائجها عبر openJob (بند 4).
  final String? jobId;
  const ResultsScreen({super.key, this.jobId});

  @override
  State<ResultsScreen> createState() => _ResultsScreenState();
}

class _ResultsScreenState extends State<ResultsScreen> {
  @override
  void initState() {
    super.initState();
    final id = widget.jobId;
    if (id != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) context.read<ScraperState>().openJob(id);
      });
    }
  }

  String _query = '';
  bool _onlyEmail = false;
  bool _onlyPhone = false;
  _Sort _sort = _Sort.score;

  List<Lead> _rows(ScraperState state) {
    var rows = state.filter(_query).toList();
    if (_onlyEmail) rows = rows.where((l) => l.emails.isNotEmpty).toList();
    if (_onlyPhone) rows = rows.where((l) => l.phone.isNotEmpty).toList();
    double rating(Lead l) => double.tryParse(l.rating) ?? 0;
    switch (_sort) {
      case _Sort.score:
        rows.sort((a, b) {
          final c = b.score.compareTo(a.score);
          return c != 0 ? c : rating(b).compareTo(rating(a));
        });
        break;
      case _Sort.rating:
        rows.sort((a, b) => rating(b).compareTo(rating(a)));
        break;
      case _Sort.name:
        rows.sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
        break;
    }
    return rows;
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _save(ScraperState state) async {
    if (state.leads.isEmpty) return;
    try {
      final path = await CsvExporter.save(state.leads,
          label: state.jobQuery + ' ' + state.jobCity,
          phoneMark: state.settings.csvPhoneMark,
          hidden: await ExportColumns.loadHidden());
      if (CsvExporter.isPublicPath(path)) {
        _snack('انحفظ في مجلد Downloads/GM-Scraper — افتح مدير الملفات > التنزيلات');
      } else {
        _snack('انحفظ داخل مجلد التطبيق — استخدم زر المشاركة للوصول له');
      }
    } catch (e) {
      _snack('تعذر حفظ الملف: $e');
    }
  }

  Future<void> _share(ScraperState state) async {
    if (state.leads.isEmpty) return;
    try {
      final path = await CsvExporter.saveForShare(state.leads,
          label: state.jobQuery + ' ' + state.jobCity,
          phoneMark: state.settings.csvPhoneMark,
          hidden: await ExportColumns.loadHidden());
      await Share.shareXFiles([XFile(path)], text: 'نتائج GM Scraper');
    } catch (e) {
      _snack('تعذرت المشاركة: $e');
    }
  }
  // مراجعة (2026-12) #11: تصدير JSON بنفس منطق CSV (بلا قص ولا فلترة).
  Future<void> _json(ScraperState state, {required bool share}) async {
    if (state.leads.isEmpty) return;
    final label = state.jobQuery + ' ' + state.jobCity;
    try {
      if (share) {
        final path = await CsvExporter.saveJsonForShare(state.leads,
            label: label, hidden: await ExportColumns.loadHidden());
        await Share.shareXFiles([XFile(path)], text: 'نتائج GM Scraper (JSON)');
      } else {
        final path = await CsvExporter.saveJson(state.leads,
            label: label, hidden: await ExportColumns.loadHidden());
        _snack(CsvExporter.isPublicPath(path)
            ? 'انحفظ JSON في مجلد Downloads/GM-Scraper'
            : 'انحفظ JSON داخل مجلد التطبيق — استخدم المشاركة للوصول له');
      }
    } catch (e) {
      _snack('تعذر تصدير JSON: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<ScraperState>();
    final rows = _rows(state);
    return Scaffold(
      appBar: AppBar(
        title: Text('النتائج (${state.leads.length})'),
        actions: [
          PopupMenuButton<_Sort>(
            tooltip: 'ترتيب',
            icon: const Icon(Icons.sort),
            onSelected: (v) => setState(() => _sort = v),
            itemBuilder: (_) => const [
              PopupMenuItem(value: _Sort.score, child: Text('حسب اكتمال البيانات')),
              PopupMenuItem(value: _Sort.rating, child: Text('حسب التقييم')),
              PopupMenuItem(value: _Sort.name, child: Text('حسب الاسم')),
            ],
          ),
          IconButton(
            tooltip: 'مشاركة CSV',
            icon: const Icon(Icons.share),
            onPressed: () => _share(state),
          ),
          IconButton(
            tooltip: 'حفظ CSV',
            icon: const Icon(Icons.save_alt),
            onPressed: () => _save(state),
          ),
          // مراجعة (2026-12) #11: تصدير JSON.
          PopupMenuButton<bool>(
            tooltip: 'تصدير JSON',
            icon: const Icon(Icons.data_object),
            onSelected: (share) => _json(state, share: share),
            itemBuilder: (_) => const [
              PopupMenuItem(value: false, child: Text('حفظ JSON')),
              PopupMenuItem(value: true, child: Text('مشاركة JSON')),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
            child: TextField(
              decoration: const InputDecoration(
                hintText: 'بحث داخل النتائج',
                prefixIcon: Icon(Icons.search),
                border: OutlineInputBorder(),
                isDense: true,
              ),
              onChanged: (v) => setState(() => _query = v),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(children: [
              FilterChip(
                label: const Text('عنده إيميل'),
                selected: _onlyEmail,
                onSelected: (v) => setState(() => _onlyEmail = v),
              ),
              const SizedBox(width: 8),
              FilterChip(
                label: const Text('عنده هاتف'),
                selected: _onlyPhone,
                onSelected: (v) => setState(() => _onlyPhone = v),
              ),
              const Spacer(),
              Text('${rows.length} من ${state.leads.length}',
                  style: const TextStyle(color: Colors.black54)),
            ]),
          ),
          Expanded(
            child: rows.isEmpty
                ? const Center(child: Text('ما في نتائج'))
                : ListView.builder(
                    padding: const EdgeInsets.all(12),
                    itemCount: rows.length,
                    itemBuilder: (_, i) => _LeadCard(
                      lead: rows[i],
                      onMessage: _snack,
                      countryDial: state.settings.phoneCountryCode,
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

class _LeadCard extends StatelessWidget {
  final Lead lead;
  final void Function(String) onMessage;
  final String countryDial;

  const _LeadCard(
      {required this.lead, required this.onMessage, this.countryDial = ''});

  Color _badgeColor() {
    if (lead.score >= 75) return Colors.green.shade100;
    if (lead.score >= 50) return Colors.orange.shade100;
    return Colors.grey.shade300;
  }

  Future<void> _open(Uri uri) async {
    try {
      final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!ok) onMessage('تعذر فتح الرابط');
    } catch (_) {
      onMessage('تعذر فتح الرابط');
    }
  }

  /// فتح رابط قادم من بيانات غير موثوقة — لا استثناء من Uri.parse (بند 5.3).
  void _openSafe(String url) {
    final u = Uri.tryParse(url);
    if (u == null) {
      onMessage('رابط غير صالح');
      return;
    }
    _open(u);
  }

  String _cleanPhone() => lead.phone.replaceAll(RegExp(r'[^\d+]'), '');

  String? _whatsappDigits() {
    final p = _cleanPhone();
    String? digits;
    if (p.startsWith('+')) {
      digits = p.substring(1);
    } else if (p.startsWith('00')) {
      digits = p.substring(2);
    } else {
      // رقم محلي (059...): حوّله لصيغة دولية بمفتاح الدولة من الإعدادات.
      final cc = countryDial.replaceAll(RegExp(r'[^0-9]'), '');
      if (cc.isNotEmpty && p.startsWith('0')) digits = cc + p.substring(1);
    }
    // رقم ناقص (أقصر من 7 أرقام) لا يفتح زر واتساب (بند 7.2).
    if (digits == null || digits.length < 7) return null;
    return digits;
  }

  String _siteUrl() {
    final w = lead.website.trim();
    return w.startsWith('http') ? w : 'https://$w';
  }

  void _copy(String text, String what) {
    Clipboard.setData(ClipboardData(text: text));
    onMessage('تم نسخ $what');
  }

  @override
  Widget build(BuildContext context) {
    final wa = lead.phone.isEmpty ? null : _whatsappDigits();
    final firstEmail = lead.emails.split(';').first.trim();
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Expanded(
                child: Text(lead.title,
                    style: const TextStyle(
                        fontWeight: FontWeight.bold, fontSize: 16)),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: _badgeColor(),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text('اكتمال البيانات ${lead.score}%',
                    style: const TextStyle(fontSize: 12)),
              ),
            ]),
            if (lead.category.isNotEmpty)
              Text(lead.category, style: const TextStyle(color: Colors.black54)),
            if (lead.rating.isNotEmpty)
              Text(
                  'التقييم: ${lead.rating}${lead.reviewCount.isEmpty ? '' : ' (${lead.reviewCount} مراجعة)'}'),
            if (lead.address.isNotEmpty) Text(lead.address),
            if (lead.phone.isNotEmpty) Text('الهاتف: ${lead.phone}'),
            if (lead.emails.isNotEmpty) Text('الإيميل: ${lead.emails}'),
            if (lead.website.isNotEmpty) Text('الموقع: ${lead.website}'),
            // R4b: ساعات العمل + واتساب (تظهر دائماً — إخفاؤها بالتصدير فقط).
            if (lead.hours.isNotEmpty) Text('العمل: ${lead.hours}'),
            if (lead.whatsapp.isNotEmpty) Text('واتساب: +${lead.whatsapp}'),
            Wrap(spacing: 4, children: [
              if (lead.phone.isNotEmpty)
                IconButton(
                  tooltip: 'اتصال',
                  icon: const Icon(Icons.call),
                  onPressed: () => _openSafe('tel:${_cleanPhone()}'),
                ),
              if (wa != null)
                IconButton(
                  tooltip: 'واتساب',
                  icon: const Icon(Icons.chat),
                  onPressed: () => _openSafe('https://wa.me/$wa'),
                ),
              if (lead.phone.isNotEmpty)
                IconButton(
                  tooltip: 'نسخ الهاتف',
                  icon: const Icon(Icons.copy),
                  onPressed: () => _copy(lead.phone, 'الهاتف'),
                ),
              if (lead.emails.isNotEmpty) ...[
                IconButton(
                  tooltip: 'إرسال إيميل',
                  icon: const Icon(Icons.email),
                  onPressed: () => _openSafe('mailto:$firstEmail'),
                ),
                IconButton(
                  tooltip: 'نسخ الإيميلات',
                  icon: const Icon(Icons.copy_all),
                  onPressed: () => _copy(lead.emails, 'الإيميلات'),
                ),
              ],
              if (lead.website.isNotEmpty)
                IconButton(
                  tooltip: 'فتح الموقع',
                  icon: const Icon(Icons.language),
                  onPressed: () => _openSafe(_siteUrl()),
                ),
              if (lead.mapsUrl.isNotEmpty)
                IconButton(
                  tooltip: 'فتح في الخرائط',
                  icon: const Icon(Icons.map),
                  onPressed: () => _openSafe(lead.mapsUrl),
                ),
            ]),
          ],
        ),
      ),
    );
  }
}
