import 'package:flutter_test/flutter_test.dart';

import 'package:maps_lead_kit/core/text_utils.dart';
import 'package:maps_lead_kit/export/csv_exporter.dart';
import 'package:maps_lead_kit/models/lead.dart';

void main() {
  group('R4 — الكلمات المتعددة: التحليل', () {
    test('الفاصلة العربية والإنجليزية تفصل الكلمات', () {
      expect(parseKeywords('مطاعم، بيتزا, برجر'),
          ['مطاعم', 'بيتزا', 'برجر']);
    });

    test('كلمة واحدة تبقى كما هي (لا تغيير للوظيفة الحالية)', () {
      expect(parseKeywords('عيادات أسنان'), ['عيادات أسنان']);
    });

    test('التكرار والفراغات تُحذف', () {
      expect(parseKeywords(' مطاعم ، مطاعم ،  '), ['مطاعم']);
    });

    test('استعلام فارغ يعطي قائمة غير فارغة', () {
      expect(parseKeywords('، ،').length, greaterThanOrEqualTo(1));
    });
  });

  group('R4 — الكلمات المتعددة: مصدر الاكتشاف', () {
    test('المكان الواحد بكلمتين يجمعهما بلا تكرار', () {
      final l = Lead(title: 'مطعم');
      l.addSourceKeyword('بيتزا');
      l.addSourceKeyword('مطاعم');
      l.addSourceKeyword('بيتزا'); // مكررة
      expect(l.sourceKeywords, 'بيتزا;مطاعم');
      expect(l.hasKeyword('مطاعم'), isTrue);
      expect(l.hasKeyword('برجر'), isFalse);
    });

    test('يُصدَّر بعمود source_keyword ويبقى بعد toJson', () {
      final l = Lead(title: 'x')..addSourceKeyword('بيتزا');
      final csv = CsvExporter.build([l]);
      expect(csv, contains('source_keyword'));
      expect(csv, contains('بيتزا'));
      expect(Lead.fromJson(l.toJson()).sourceKeywords, 'بيتزا');
    });

    test('عمود source_keyword لا يغيّر ترتيب الأعمدة القديمة', () {
      final l = Lead(title: 't', phone: '1', emails: 'a@x.com')
        ..placeId = 'p';
      expect(l.toCsvRow().length, Lead.csvHeaders.length);
      expect(Lead.csvHeaders.first, 'title');
      expect(Lead.csvHeaders.indexOf('emails'),
          l.toCsvRow().indexOf('a@x.com'));
    });
  });
}
