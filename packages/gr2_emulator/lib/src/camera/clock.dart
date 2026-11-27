/// The camera's real-time clock: the host's local time at start, or a time
/// set by `datetime` of `PUT /v1/params/device` (`FUN_a00341ee`), advanced
/// by the time the injected clock has run since.
///
/// The camera keeps local time without a zone; so does this. Its times are
/// [DateTime.utc] values whose fields are the RTC's, so the host's time zone
/// and its daylight saving changes never move or normalize them.
class CameraClock {
  /// A clock that reads the given wall clock's own fields now.
  new(this._source, {Duration Function()? elapsedClock})
    : _elapsedClock = elapsedClock ?? _monotonicClock() {
    _setAt = _source();
    _setTo = _fields(_setAt);
  }

  /// First and last year the RTC driver accepts (it asserts
  /// `year - 2000 <= 0x7f`). The web API narrows the first to 2015.
  static const firstYear = 2000;

  /// See [firstYear].
  static const lastYear = 2127;

  final DateTime Function() _source;
  final Duration Function() _elapsedClock;

  /// The wall clock's instant at the last set.
  late DateTime _setAt;

  /// The RTC's fields at the last set.
  late DateTime _setTo;

  /// Subsecond elapsed time, independent of RTC writes. Tests may inject a
  /// monotonic duration source; production uses a running stopwatch.
  Duration get elapsed => _elapsedClock();

  static Duration Function() _monotonicClock() {
    final stopwatch = Stopwatch()..start();
    return () => stopwatch.elapsed;
  }

  static DateTime _fields(DateTime time) => DateTime.utc(
    time.year,
    time.month,
    time.day,
    time.hour,
    time.minute,
    time.second,
    time.millisecond,
    time.microsecond,
  );

  /// The camera's time, to the second as the RTC holds it.
  DateTime get now {
    final time = _setTo.add(_source().difference(_setAt));
    return DateTime.utc(
      time.year,
      time.month,
      time.day,
      time.hour,
      time.minute,
      time.second,
    );
  }

  /// Sets the RTC to the fields of [time], whatever its zone. Throws for a
  /// year the driver would assert on.
  void set(DateTime time) {
    if (time.year < firstYear || time.year > lastYear) {
      throw ArgumentError.value(time, 'time', 'outside $firstYear-$lastYear');
    }
    _setAt = _source();
    _setTo = _fields(time);
  }
}
