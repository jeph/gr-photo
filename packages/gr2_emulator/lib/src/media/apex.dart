/// The exposure table of firmware 3.00 and the conversions around it.
///
/// The firmware keeps aperture, sensitivity and exposure compensation of a
/// loaded picture as positions in one table of 181 rows (`0xa012ac88`, 16
/// bytes a row: a shutter column that the picture loader does not use, ISO,
/// F number × 10, compensation × 10). A stored value counts eighths of a
/// row from the middle one, so row = value / 8 + 90, and a row is one sixth
/// of a stop (the compensation column is `round(5k/3)` for k = -90..90).
/// `/info` prints the table entry of the stored value
/// (research/protocol/gr2-http-api.md §6.5; `FUN_a02bd418`).
library;

/// Number of rows of the table.
const int _rows = 181;

/// What the comparisons see next to the table. The words before and after
/// it are addresses inside the firmware image, large negative numbers when
/// read as the signed integers the search compares; one stand-in serves
/// for all of them.
const int _outside = -1609430400;

/// The ISO column as value, count pairs.
const List<int> _isoRuns = [
  50, 116, 64, 1, 70, 1, 80, 1, 100, 3, 125, 1, 140, 1, 160, 1, //
  200, 3, 250, 1, 280, 1, 320, 1, 400, 3, 500, 1, 560, 1, 640, 1,
  800, 3, 1000, 1, 1100, 1, 1250, 1, 1600, 3, 2000, 1, 2200, 1, 2500, 1,
  3200, 3, 4000, 1, 4500, 1, 5000, 1, 6400, 3, 8000, 1, 9000, 1, 10000, 1,
  12800, 3, 16000, 1, 18000, 1, 20000, 1, 25600, 3, 32000, 1, 36000, 1,
  40000, 1, 51200, 8,
];

/// The F number × 10 column as value, count pairs.
const List<int> _fNumberRuns = [
  10, 92, 11, 1, 12, 2, 14, 3, 16, 1, 18, 2, 20, 3, 22, 1, 24, 1, 25, 1, //
  28, 3, 32, 1, 35, 2, 40, 3, 45, 2, 50, 1, 56, 3, 63, 1, 67, 1, 71, 1,
  80, 3, 90, 1, 95, 1, 100, 1, 110, 3, 130, 2, 140, 1, 160, 3, 180, 1,
  190, 1, 200, 1, 220, 3, 250, 1, 270, 1, 290, 1, 320, 32,
];

List<int> _expand(List<int> runs) => [
  for (var i = 0; i < runs.length; i += 2)
    for (var n = 0; n < runs[i + 1]; n++) runs[i],
];

final List<int> _isoColumn = _expand(_isoRuns);
final List<int> _fNumberColumn = _expand(_fNumberRuns);
final List<int> _biasColumn = [
  for (var k = -90; k <= 90; k++) k.sign * ((10 * k.abs() + 3) ~/ 6),
];

/// The row of the table a stored [value] stands for: the value divided by
/// 8 and rounded to the nearest whole number, halves away from zero, kept
/// within the table (`FUN_a00f1dfe`, `FUN_a00f1d32`, `FUN_a00f202e`, which
/// first limit the value to ±720).
int apexRow(int value) {
  if (value < -720) return 0;
  if (value > 720) return _rows - 1;
  return (value < 0 ? -((4 - value) ~/ 8) : (value + 4) ~/ 8) + 90;
}

/// The F number × 10 that `/info` prints (divided by 10, `%.1f`) for the
/// stored aperture [av] (`FUN_a00f1dfe`).
int apexFNumberTenths(int av) => _fNumberColumn[apexRow(av)];

/// The ISO number that `/info` prints (`%d`) for the stored sensitivity
/// [sv] (`FUN_a00f1d32`).
int apexIso(int sv) => _isoColumn[apexRow(sv)];

/// The exposure compensation × 10 that `/info` prints (divided by 10,
/// `%.1f`) for the stored compensation [xv] (`FUN_a00f202e`).
int apexBiasTenths(int xv) => _biasColumn[apexRow(xv)];

/// The stored aperture for an F number × 10, as the metadata reader finds
/// it (`FUN_a00f21fc`).
int apexFromFNumberTenths(int fNumberTenths) =>
    _search(_fNumberColumn, fNumberTenths);

/// The stored sensitivity for an ISO number (`FUN_a00f21f8`).
int apexFromIso(int iso) => _search(_isoColumn, iso);

/// The stored compensation for an exposure compensation × 10
/// (`FUN_a00f2212`).
int apexFromBiasTenths(int biasTenths) => _search(_biasColumn, biasTenths);

/// The integer the firmware keeps for an exposure time of [numerator] /
/// [denominator] seconds, both taken as signed 32-bit numbers
/// (`FUN_a00f1f06`): ten times the reciprocal for times up to a second
/// (2500 for 1/250 s, 13 for 10/13 s), minus ten times the seconds for
/// longer ones (-300 for 30 s), and 0 when either number is not positive.
/// Both divisions drop the remainder.
int exposureTv(int numerator, int denominator) {
  final n = numerator.toSigned(32);
  final d = denominator.toSigned(32);
  if (d < n) return d > 0 ? -((n * 10).toSigned(32) ~/ d) : 0;
  return n > 0 ? (d * 10).toSigned(32) ~/ n : 0;
}

int _at(List<int> column, int row) =>
    row < 0 || row >= _rows ? _outside : column[row];

/// The search shared by `FUN_a00f21f8`, `FUN_a00f21fc` and `FUN_a00f2212`:
/// a binary search for [value], the nearer neighbour when it is not in the
/// table (the larger one on a tie), then forward to the last row holding
/// the same number. The answer is that row as a stored value.
///
/// A number above the table gives 728, one row past the end; the lookups
/// bring it back to the last row.
int _search(List<int> column, int value) {
  final wanted = value.toSigned(32);
  var low = 0;
  var high = _rows - 1;
  var row = 0;
  var found = false;
  while (low <= high) {
    row = (low + high) ~/ 2;
    final here = column[row];
    if (wanted < here) {
      high = row - 1;
    } else if (wanted == here) {
      found = true;
      break;
    } else {
      low = row + 1;
    }
  }
  if (!found) {
    final above = (_at(column, low) - wanted).toSigned(32);
    final below = (wanted - _at(column, high)).toSigned(32);
    row = above <= below ? low : high;
  }
  final here = _at(column, row);
  // The firmware first steps to an even distance from the end of the
  // table, then goes on two rows at a time.
  final odd = row < _rows - 1 ? ~(_rows - row) & 1 : 0;
  if (odd == 1 && _at(column, row + 1) != here) return (row + 1) * 8 - 728;
  var next = row + odd + 1;
  while (next < _rows) {
    if (_at(column, next) != here) break;
    if (_at(column, next + 1) != here) {
      next++;
      break;
    }
    next += 2;
  }
  return next * 8 - 728;
}
