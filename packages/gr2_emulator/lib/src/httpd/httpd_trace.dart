/// What the daemon tells the program's log.
library;

/// The moments the daemon reports.
enum HttpdEventKind {
  /// A client got a connection slot.
  accepted,

  /// A request's header block was read and parsed, or refused.
  request,

  /// An answer went out. Finite answers are reported once their last byte
  /// has been written; an answer cut off by the connection's end is not
  /// reported. The live view stream, the change notifications and a
  /// WebSocket handshake are reported when they start.
  answer,

  /// A connection left its slot.
  closed,

  /// Something went wrong on a connection: the application threw (a
  /// handler, a load, a media read, a live view frame, a notification
  /// source, a release or a cleanup), an answer could not be started
  /// (`answer threw`), a transfer failed (`transfer threw`), or a
  /// WebSocket handshake send was cut short (`FUN_a02c118e`), which the
  /// firmware answers with the 500 page.
  fault,
}

/// One entry for the log.
final class HttpdEvent {
  /// An event of [kind] on TCP connection [socket].
  const new({
    required this.kind,
    required this.socket,
    required this.remote,
    this.method = '',
    this.uri = '',
    this.statusLine = '',
    this.bytesIn = 0,
    this.bytesOut = 0,
    this.note = '',
  });

  /// What happened.
  final HttpdEventKind kind;

  /// The TCP connection, counted from 1 in the order of acceptance; 0 for
  /// an event that belongs to no connection.
  final int socket;

  /// The client as `address:port`.
  final String remote;

  /// The request's method, when its request line was accepted.
  final String method;

  /// The request URI as written, when its request line was accepted.
  final String uri;

  /// The status line of an answer without its line end, for example
  /// `HTTP/1.1 200 OK`; empty when the answer has none, as for change
  /// notifications (the `101` of their handshake is traced as its own
  /// answer).
  final String statusLine;

  /// For a request: the bytes received when it was parsed, header block and
  /// the body bytes that came with it. For [HttpdEventKind.closed]: every
  /// byte received on the connection.
  final int bytesIn;

  /// For an answer: its bytes, header block included. For
  /// [HttpdEventKind.closed]: every byte sent on the connection.
  final int bytesOut;

  /// For a request: its first line as received. For an answer: its sort
  /// (`json`, `media`, `page`, …). For a close or a fault: the
  /// reason.
  final String note;

  @override
  String toString() {
    final text = StringBuffer('#$socket $remote ${kind.name}');
    if (method.isNotEmpty) text.write(' $method $uri');
    if (statusLine.isNotEmpty) text.write(' $statusLine');
    if (note.isNotEmpty) text.write(' [$note]');
    if (bytesIn > 0) text.write(' in=$bytesIn');
    if (bytesOut > 0) text.write(' out=$bytesOut');
    return text.toString();
  }
}

/// Receives the daemon's events.
typedef HttpdTrace = void Function(HttpdEvent event);
