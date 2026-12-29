import 'dart:convert';
import 'dart:typed_data';

/// كاتب XLSX — وحدة مستقلة (R4c): بناء ملف Excel حقيقي (.xlsx) بلا
/// أي اعتماد خارجي. الصيغة: ZIP (مخزّن بلا ضغط) + XML بـ inline strings.

/// CRC-32 (IEEE) — يُختبر بمتجه معروف: '123456789' ← 0xCBF43926.
int crc32(List<int> data) {
  var crc = 0xFFFFFFFF;
  for (final b in data) {
    crc ^= b;
    for (var k = 0; k < 8; k++) {
      final mask = -(crc & 1);
      crc = ((crc >> 1) ^ (0xEDB88320 & mask)) & 0xFFFFFFFF;
    }
  }
  return (crc ^ 0xFFFFFFFF) & 0xFFFFFFFF;
}

/// ترميز نص خلية XML — يهرب & < > والاقتباس ويحذف محارف التحكم.
String xmlEscape(String s) {
  final b = StringBuffer();
  for (final r in s.runes) {
    if (r == 9 || r == 10 || r == 13 || (r >= 32 && r != 0xFFFE && r != 0xFFFF)) {
      if (r == 38) {
        b.write(String.fromCharCode(38) + 'amp;');
      } else if (r == 60) {
        b.write(String.fromCharCode(38) + 'lt;');
      } else if (r == 62) {
        b.write(String.fromCharCode(38) + 'gt;');
      } else if (r == 34) {
        b.writeCharCode(34);
      } else {
        b.writeCharCode(r);
      }
    }
  }
  return b.toString();
}

/// اسم عمود Excel (0 ← A، 25 ← Z، 26 ← AA).
String colRef(int index) {
  var i = index + 1;
  var s = '';
  while (i > 0) {
    final m = (i - 1) % 26;
    s = String.fromCharCode(65 + m) + s;
    i = (i - 1) ~/ 26;
  }
  return s;
}

List<int> _zip(List<MapEntry<String, List<int>>> entries) {
  final out = <int>[];
  final central = <int>[];
  for (final e in entries) {
    final nameBytes = utf8.encode(e.key);
    final data = e.value;
    final crc = crc32(data);
    final start = out.length;
    final lh = ByteData(30);
    lh.setUint32(0, 0x04034b50, Endian.little);
    lh.setUint16(4, 20, Endian.little);
    lh.setUint16(6, 0, Endian.little);
    lh.setUint16(8, 0, Endian.little);
    lh.setUint16(10, 0, Endian.little);
    lh.setUint16(12, 0x2821, Endian.little);
    lh.setUint32(14, crc, Endian.little);
    lh.setUint32(18, data.length, Endian.little);
    lh.setUint32(22, data.length, Endian.little);
    lh.setUint16(26, nameBytes.length, Endian.little);
    lh.setUint16(28, 0, Endian.little);
    out.addAll(lh.buffer.asUint8List());
    out.addAll(nameBytes);
    out.addAll(data);
    final ch = ByteData(46);
    ch.setUint32(0, 0x02014b50, Endian.little);
    ch.setUint16(4, 20, Endian.little);
    ch.setUint16(6, 20, Endian.little);
    ch.setUint16(8, 0, Endian.little);
    ch.setUint16(10, 0, Endian.little);
    ch.setUint16(12, 0, Endian.little);
    ch.setUint16(14, 0x2821, Endian.little);
    ch.setUint32(16, crc, Endian.little);
    ch.setUint32(20, data.length, Endian.little);
    ch.setUint32(24, data.length, Endian.little);
    ch.setUint16(28, nameBytes.length, Endian.little);
    ch.setUint16(30, 0, Endian.little);
    ch.setUint16(32, 0, Endian.little);
    ch.setUint16(34, 0, Endian.little);
    ch.setUint16(36, 0, Endian.little);
    ch.setUint32(38, 0, Endian.little);
    ch.setUint32(42, start, Endian.little);
    central.addAll(ch.buffer.asUint8List());
    central.addAll(nameBytes);
  }
  final cdStart = out.length;
  out.addAll(central);
  final eocd = ByteData(22);
  eocd.setUint32(0, 0x06054b50, Endian.little);
  eocd.setUint16(8, entries.length, Endian.little);
  eocd.setUint16(10, entries.length, Endian.little);
  eocd.setUint32(12, central.length, Endian.little);
  eocd.setUint32(16, cdStart, Endian.little);
  out.addAll(eocd.buffer.asUint8List());
  return out;
}

/// يبني ملف XLSX كاملاً من صفوف نصية (الصف الأول = العناوين).
List<int> buildXlsx(List<List<String>> rows) {
  final sheet = StringBuffer();
  sheet.write('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>');
  sheet.write('<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData>');
  for (var r = 0; r < rows.length; r++) {
    sheet.write('<row r="' + (r + 1).toString() + '">');
    for (var c = 0; c < rows[r].length; c++) {
      final ref = colRef(c) + (r + 1).toString();
      sheet.write('<c r="' + ref + '" t="inlineStr"><is><t xml:space="preserve">');
      sheet.write(xmlEscape(rows[r][c]));
      sheet.write('</t></is></c>');
    }
    sheet.write('</row>');
  }
  sheet.write('</sheetData></worksheet>');
  const types = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>' +
      '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">' +
      '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>' +
      '<Default Extension="xml" ContentType="application/xml"/>' +
      '<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>' +
      '<Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>' +
      '<Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>' +
      '</Types>';
  const rels = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>' +
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">' +
      '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>' +
      '</Relationships>';
  const workbook = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>' +
      '<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">' +
      '<sheets><sheet name="Sheet1" sheetId="1" r:id="rId1"/></sheets>' +
      '</workbook>';
  const wbRels = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>' +
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">' +
      '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/>' +
      '<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>' +
      '</Relationships>';
  const styles = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>' +
      '<styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">' +
      '<fonts count="1"><font><sz val="11"/><name val="Calibri"/></font></fonts>' +
      '<fills count="2"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill></fills>' +
      '<borders count="1"><border/></borders>' +
      '<cellStyleXfs count="1"><xf/></cellStyleXfs>' +
      '<cellXfs count="1"><xf xfId="0"/></cellXfs>' +
      '</styleSheet>';
  return _zip([
    MapEntry('[Content_Types].xml', utf8.encode(types)),
    MapEntry('_rels/.rels', utf8.encode(rels)),
    MapEntry('xl/workbook.xml', utf8.encode(workbook)),
    MapEntry('xl/_rels/workbook.xml.rels', utf8.encode(wbRels)),
    MapEntry('xl/styles.xml', utf8.encode(styles)),
    MapEntry('xl/worksheets/sheet1.xml', utf8.encode(sheet.toString())),
  ]);
}
