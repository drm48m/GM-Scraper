/// أدوات واتساب — وحدة مستقلة (R4b): تحويل الهاتف لأرقام دولية جاهزة.
///
/// بلا أي اعتماد على نطاق الشركة أو الأسماء المتعارف عليها —
/// الرقم يُحوَّل بقواعد الهاتف فقط.

/// أرقام wa.me (دولية بلا +) من أي صيغة هاتف؛ '' إذا لم يصلح (أقصر من 7).
String whatsappDigits(String phone, {String countryDial = ''}) {
  final p = phone.replaceAll(RegExp(r'[^\d+]'), '');
  if (p.startsWith('+')) return p.substring(1);
  if (p.startsWith('00')) return p.substring(2);
  final cc = countryDial.replaceAll(RegExp(r'[^0-9]'), '');
  if (cc.isNotEmpty && p.startsWith('0')) return cc + p.substring(1);
  return '';
}

/// رابط wa.me جاهز من الأرقام الدولية.
String waMeUrl(String digits) =>
    digits.isEmpty ? '' : 'https://wa.me/' + digits;
