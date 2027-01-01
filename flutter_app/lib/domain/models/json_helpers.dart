double parseDouble(Object? value, {double fallback = 0.0}) {
  if (value == null) return fallback;
  if (value is num) return value.toDouble();
  if (value is String) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) return fallback;
    return double.tryParse(trimmed) ?? fallback;
  }
  return fallback;
}

int parseInt(Object? value, {int fallback = 0}) {
  if (value == null) return fallback;
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) return fallback;
    return int.tryParse(trimmed) ?? double.tryParse(trimmed)?.toInt() ?? fallback;
  }
  return fallback;
}

/// Stock quantity: whole numbers stay whole, Kg may carry up to 3 decimals.
num roundQty(num value) {
  final rounded = (value * 1000).round() / 1000;
  return rounded == rounded.truncate() ? rounded.truncate() : rounded;
}

/// Only weight and length units can be split.
bool allowsFraction(String unit) => const {
  'kg',
  'kgs',
  'ltr',
  'mtr',
}.contains(unit.trim().toLowerCase());

num parseQty(Object? value, {num fallback = 0}) =>
    roundQty(value is num ? value : num.tryParse('${value ?? ''}'.trim()) ?? fallback);

String? parseOptionalString(Object? value) {
  if (value == null) return null;
  final str = value.toString().trim();
  return str.isEmpty ? null : str;
}

DateTime parseDateTime(Object? value, {DateTime? fallback}) {
  if (value is String && value.trim().isNotEmpty) {
    final parsed = DateTime.tryParse(value.trim());
    if (parsed != null) return parsed;
  }
  return fallback ?? DateTime.now();
}

String toIsoCalendarDate(DateTime date) {
  final y = date.year.toString().padLeft(4, '0');
  final m = date.month.toString().padLeft(2, '0');
  final d = date.day.toString().padLeft(2, '0');
  return '$y-$m-$d';
}


/// Day, month, year for the screen: 01 Jan 2027.
/// Text that is not a date is returned unchanged.
String toDisplayDate(DateTime date) {
  const months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];
  final day = date.day.toString().padLeft(2, '0');
  return '$day ${months[date.month - 1]} ${date.year}';
}

String displayIsoDate(String iso) {
  final date = DateTime.tryParse(iso);
  return date == null ? iso : toDisplayDate(date);
}
