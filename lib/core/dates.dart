/// Dates as the screens show them, in local time.
library;

const List<String> _months = [
  ...['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun'],
  ...['Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'],
];

String _two(int number) => '$number'.padLeft(2, '0');

/// The time for today, the day for this year, else the full date.
String shortDate(DateTime date, DateTime now) {
  final d = date.toLocal();
  if (d.year != now.year) return '${d.year}-${_two(d.month)}-${_two(d.day)}';
  if (d.month != now.month || d.day != now.day) {
    return '${d.day} ${_months[d.month - 1]}';
  }
  return '${_two(d.hour)}:${_two(d.minute)}';
}

/// Day and time, such as `2026-12-23 09:05`.
String longDate(DateTime date) {
  final d = date.toLocal();
  return '${d.year}-${_two(d.month)}-${_two(d.day)} '
      '${_two(d.hour)}:${_two(d.minute)}';
}
