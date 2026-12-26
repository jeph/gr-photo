/// Which of the phone's networks the map fetches its tiles over.
abstract interface class MapNetwork {
  /// Has the map fetch its tiles over the phone's internet connection. Call
  /// it before a map is shown; a second call does nothing.
  Future<void> useInternet();
}
