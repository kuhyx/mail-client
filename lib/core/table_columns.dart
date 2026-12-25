/// How wide the columns of a table get, the way browsers share out the room.
library;

import 'dart:math';

/// What one column asks for.
class ColumnWish {
  /// The longest word in it.
  double least = 0;

  /// All of its content on one line.
  double most = 0;

  /// What its pictures need to keep their size.
  double kept = 0;

  /// The width the sender wrote down, in pixels.
  double? pixels;

  /// The same as a part of the table, 1 being all of it.
  double? share;
}

/// The width a table takes when it has [room] and nothing says how wide it is.
double tableWidth(List<ColumnWish> wishes, double room) {
  var width = 0.0;
  var rest = 0.0;
  var shares = 0.0;
  for (final wish in wishes) {
    if (wish.share case final share? when share > 0) {
      width = max(width, wish.most / share);
      shares += share;
    } else {
      rest += _wanted(wish);
    }
  }
  if (rest > 0) width = max(width, shares < 1 ? rest / (1 - shares) : room);
  return min(width, room);
}

/// Shares [width] out among [wishes].
List<double> columnWidths(List<ColumnWish> wishes, double width) {
  final widths = _shared(wishes, width);
  // A picture that can be whole in this table gets what other columns have to
  // spare; one that cannot stays inside its own column.
  final whole = [for (final wish in wishes) max(wish.least, wish.kept)];
  if (_sum(whole) > width) return widths;
  final lack = [
    for (final (i, had) in widths.indexed) max<double>(0, whole[i] - had),
  ];
  final spare = [
    for (final (i, had) in widths.indexed) max<double>(0, had - wishes[i].most),
  ];
  final moved = min(_sum(lack), _sum(spare));
  final more = _spread(lack, moved);
  final less = _spread(spare, moved);
  return [for (final (i, had) in widths.indexed) had + more[i] - less[i]];
}

List<double> _shared(List<ColumnWish> wishes, double width) {
  // Each step gives more to some columns; the table ends up between two steps.
  final steps = [
    [for (final wish in wishes) wish.least],
    [for (final wish in wishes) max(wish.least, (wish.share ?? 0) * width)],
    [for (final wish in wishes) max(wish.least, _written(wish, width) ?? 0)],
    [
      for (final wish in wishes)
        max(wish.least, _written(wish, width) ?? wish.most),
    ],
  ];
  if (_sum(steps.first) >= width) return _spread(steps.first, width);
  for (var i = 1; i < steps.length; i++) {
    final (before, after) = (_sum(steps[i - 1]), _sum(steps[i]));
    if (after < width) continue;
    final part = (width - before) / (after - before);
    return [
      for (final (column, from) in steps[i - 1].indexed)
        from + (steps[i][column] - from) * part,
    ];
  }
  // More room than anyone asked for: columns without a wish take it first.
  final open = [
    for (final wish in wishes) wish.share == null && wish.pixels == null,
  ];
  final any = open.contains(true);
  final all = steps.last;
  final takers = [
    for (final (i, had) in all.indexed)
      if (!any || open[i]) had else 0.0,
  ];
  if (_sum(takers) == 0) {
    for (var i = 0; i < takers.length; i++) {
      takers[i] = !any || open[i] ? 1 : 0;
    }
  }
  final more = _spread(takers, width - _sum(all));
  return [for (final (i, had) in all.indexed) had + more[i]];
}

double _wanted(ColumnWish wish) => max(wish.least, wish.pixels ?? wish.most);

double? _written(ColumnWish wish, double width) =>
    wish.share == null ? wish.pixels : wish.share! * width;

double _sum(List<double> widths) => widths.fold(0, (sum, width) => sum + width);

// Shares [width] out in the proportions of [parts].
List<double> _spread(List<double> parts, double width) {
  final sum = _sum(parts);
  return [
    for (final part in parts)
      if (sum == 0) 0 else part * width / sum,
  ];
}
