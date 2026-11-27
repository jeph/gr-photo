/// The seam between the HTTP daemon and the web API.
///
/// In the firmware the daemon (RimHttpd, `FUN_a02c3682`) parses a request,
/// its application handler `FUN_a02bb072` copies URI, method and body into a
/// "host info" record and posts it to the web API task, and that task's
/// router and route handlers fill the record with an answer which the
/// response writer `FUN_a02bb31a` sends (research/protocol/gr2-http-api.md
/// §3.1). The types here are that record: [WebRequest] is what the handler
/// copied in, [WebAnswer] is what a route handler can leave in it.
library;

import 'dart:async';
import 'dart:typed_data';

/// The methods that reach the web API. `HEAD` on a web API path is answered
/// by the daemon with a 405 page, and every other method with a 400 page
/// (research/protocol/gr2-http-api.md §2.2; `FUN_a02c3e3c`, `FUN_a02c3954`).
enum WebMethod {
  /// Host info method 0.
  get('GET'),

  /// Host info method 1.
  post('POST'),

  /// Host info method 2.
  put('PUT'),

  /// Host info method 3.
  options('OPTIONS');

  new(this.token);

  /// The method as the request line spells it.
  final String token;
}

/// One request as the daemon hands it to the web API task (message
/// `0x25000104`; `FUN_a02bb072` state 2).
final class WebRequest {
  /// A request on [connection].
  const new({
    required this.connection,
    required this.method,
    required this.uri,
    required this.body,
  });

  /// The number that names this request's connection to the web API: the
  /// position of the request's host info record in the daemon's table of
  /// six, which stands for the record's address the firmware passes
  /// around. The daemon hands out the first free record per request and
  /// frees it when the connection closes (`FUN_a02bb9f8`, `FUN_a02bba3e`),
  /// so a later request gets the number again: the web API's handles and
  /// loader slots then match it as the firmware's do
  /// (research/protocol/gr2-http-api.md §2.1, §6.4). [WebApp.connectionClosed]
  /// and [WebHost.close] take it. A connection makes at most one web API
  /// request: the daemon hangs up on a second one \[design\].
  final int connection;

  /// GET, POST, PUT or OPTIONS.
  final WebMethod method;

  /// The request URI as the client wrote it, query included, not decoded:
  /// at most 127 characters (`FUN_a02bb072`).
  final String uri;

  /// Every body byte that had arrived when the announced `Content-Length`
  /// was reached: at most 512 bytes, and more than `Content-Length` when
  /// the client sent more in the same segment (`FUN_a02bb072` states 0 and
  /// 1). The firmware's parameter parser reads it as a C string, so it
  /// stops at a zero byte.
  final Uint8List body;
}

/// The `Content-Type` values the response writer prints for the files a
/// GR II makes, by the host info type byte (`FUN_a02bb31a`;
/// research/protocol/gr2-http-api.md §2.3, which lists the writer's other
/// types).
enum WebMediaType {
  /// Type 2.
  jpeg('image/jpeg'),

  /// Type 4.
  dng('image/x-adobe-dng'),

  /// Type 6.
  quickTime('video/quicktime');

  new(this.contentType);

  /// The value after `Content-Type: `.
  final String contentType;
}

/// Reads `length` bytes of a media item starting at `offset`.
///
/// The daemon asks for the consecutive pieces of 163,840 bytes (`0x28000`,
/// `FUN_a02bd964`) after the first one ([WebMedia.first]), each one only
/// when the piece before has been sent. An
/// empty answer, or any error but [WebMediaGone], is the firmware's read
/// failure: the connection is closed with nothing more sent
/// (`FUN_a02b57ee`, loader result -1). [WebMediaGone] is the loader's -2:
/// the daemon's 404 page follows what was sent.
/// The firmware posts each load and its result through the web API task
/// (`FUN_a02bd964`, `FUN_a02b57ee`); the daemon calls this and sends each
/// piece as it arrives, outside that task \[design\].
typedef WebMediaRead = FutureOr<Uint8List> Function(int offset, int length);

/// Thrown by a [WebMediaRead] when the item's file no longer exists: the
/// loader, which tests that for every piece, returns -2 (`FUN_a00310d6` in
/// `FUN_a02b7d78`). `FUN_a02b57ee` releases the transfer and asks for the
/// 404 page (`FUN_a02bce20`), which the daemon sends after the header
/// block and the pieces already sent, then closes
/// (research/protocol/gr2-http-api.md §6.4).
final class WebMediaGone implements Exception {
  /// The missing file.
  const new();

  @override
  String toString() => 'WebMediaGone';
}

/// The two pages of the daemon a route handler can ask for
/// (`FUN_a02bce20`).
enum WebPage {
  /// Host info status `0x194`: the 404 page.
  notFound(404),

  /// Any other non-zero status (the firmware passes 500): the 500 page.
  internalServerError(500);

  new(this.status);

  /// The HTTP status of the page.
  final int status;
}

/// What a route handler leaves in the host info record.
sealed class WebAnswer {
  const new();
}

/// A JSON text, sent after the web API header block with
/// `Content-Type: application/json` (`FUN_a02bcaee`, `FUN_a02bccee`,
/// `FUN_a02bcd12`).
final class WebJson extends WebAnswer {
  /// The answer [text].
  const new(this.text);

  /// The body exactly as sent, including a final line feed where the
  /// firmware's text has one: a byte string, one code unit per byte of the
  /// firmware's C string, sent as Latin-1 without transcoding.
  /// `Content-Length` is its length; a code unit above 0xff fails the
  /// answer.
  final String text;
}

/// An image or movie, sent in pieces after the web API header block
/// (`FUN_a02bcd88`).
final class WebMedia extends WebAnswer {
  /// An item of [length] bytes that starts with [first] and that [read]
  /// delivers after it. [length] and [first] each hold at least one byte:
  /// a media answer is built only after a non-empty first piece, as the
  /// firmware sends a piece only for a positive loaded count (`FUN_a02b57ee`;
  /// research/protocol/gr2-http-api.md §6.4).
  new({
    required this.type,
    required this.length,
    required this.read,
    required this.first,
    this.onReadFailed,
  }) : assert(length > 0, 'a media answer has at least one byte'),
       assert(first.isNotEmpty, 'a media answer has a loaded first piece');

  /// The `Content-Type`.
  final WebMediaType type;

  /// The `Content-Length`: the size of the whole item.
  final int length;

  /// Delivers the item's bytes after the first piece.
  final WebMediaRead read;

  /// The start of the item, which the loader whose result this answer is
  /// has already read; never empty. The first piece is sent from it with
  /// the header block as soon as the answer is given, in a [WebLoad]
  /// delivery (`FUN_a02b57ee` calls `FUN_a02bcd88`, which posts
  /// response-ready before it returns), and [read] is asked only for the
  /// pieces after that.
  final Uint8List first;

  /// Called when a later piece's load fails (its read returns no bytes or
  /// throws), before the connection is closed or, for [WebMediaGone],
  /// before the 404 page: the loader result `FUN_a02b57ee` delivers, which
  /// releases the transfer (research/protocol/gr2-http-api.md §6.4). Not
  /// called when the connection has already ended.
  final void Function()? onReadFailed;
}

/// The answer to a routed `OPTIONS`: a header block of its own and no body
/// (`FUN_a02bcb98`; research/protocol/gr2-http-api.md §2.3).
final class WebOptions extends WebAnswer {
  /// The `OPTIONS` answer.
  const new();
}

/// One of the daemon's own HTML pages, after which the daemon closes the
/// connection (`FUN_a02bce20`).
final class WebStatusPage extends WebAnswer {
  /// The page [page].
  const new(this.page);

  /// Which page.
  final WebPage page;
}

/// Closes the connection with nothing sent (`FUN_a02bce32`, message
/// `0x25104006`).
final class WebHangUp extends WebAnswer {
  /// The hang-up.
  const new();
}

/// The handler leaves the record unanswered: nothing is posted, nothing is
/// sent and the connection stays busy until the web API hangs it up, the
/// busy timeout ends it or the server stops; a client close or reset alone
/// does not end it (`FUN_a02b57ee`; research/protocol/gr2-http-api.md §2.1,
/// §6.4).
final class WebNoAnswer extends WebAnswer {
  /// The unanswered record.
  const new();
}

/// An answer that comes after the handler has returned with the record
/// still empty. Mostly a load the handler has posted (`FUN_a02b4cae`,
/// `FUN_a02b4d6c`): the loader works outside the web API task, and the
/// firmware delivers its result as a later job of the task (message
/// `0x25004004`, job 5 in table `0xa03391e8`, `FUN_a02b57ee`), behind
/// whatever was posted before it, another connection's close among them
/// (research/protocol/gr2-http-api.md §6.4). Also the end of a timed
/// `shoot/start`, which the firmware's handler sleeps through inside the
/// task (`FUN_a02bfa9c`, §8.3). The emulator delivers either as soon as
/// [loaded] completes, outside the task's queue \[design\].
final class WebLoad extends WebAnswer {
  /// An answer that [loaded] brings.
  const new(this.loaded);

  /// Completes, outside the web API task, when the loader is done or the
  /// timed wait has ended, with the delivery of its result. The daemon
  /// runs that delivery as soon as this completes, outside the task too
  /// \[design\], and sends the answer it gives. The delivery runs even when
  /// the request's connection has gone, since it may release the transfer;
  /// only the send is dropped then.
  final Future<WebAnswer Function()> loaded;
}

/// The live view stream (`FUN_a02b5152`;
/// research/protocol/gr2-http-api.md §8.5).
final class WebLiveView extends WebAnswer {
  /// A stream of the JPEG frames [nextFrame] delivers.
  const new(this.nextFrame);

  /// Delivers the next JPEG, or null (or an empty list) when the camera has
  /// no frame, which closes the connection. The daemon calls it once the
  /// handler has answered, then each time the frame before has been sent,
  /// and waits for it outside the web API task: the wait, the `maxfps`
  /// sleep included, holds no request, delivery, release, notification or
  /// stop \[design\]. The firmware takes each frame inside the task
  /// (`FUN_a02b5684`, `FUN_a02bf7e0`; research/protocol/gr2-http-api.md
  /// §8.5). Each frame is sent as soon as it arrives.
  final Future<Uint8List?> Function() nextFrame;
}

/// The change notifications of `GET /v1/changes` (`FUN_a02b4ef8`;
/// research/protocol/gr2-http-api.md §10). Nothing is sent at once; the
/// handshake answer, when the request carried a key, has already gone out.
/// Each notification is sent when it is published.
final class WebChanges extends WebAnswer {
  /// Notifications from [messages].
  const new(this.messages);

  /// The texts to send, each as one WebSocket text frame: byte strings,
  /// sent as Latin-1 like [WebJson.text]. A text of more than 100 bytes is
  /// dropped (`FUN_a02c1584`). The subscription ends when the connection
  /// closes, a stop included; resetting the application's producer is
  /// separate. Each text is sent when the stream publishes it, without a
  /// turn of the web API task \[design\].
  final Stream<String> messages;
}

/// What the daemon offers the web API.
abstract interface class WebHost {
  /// Closes the connection of request [connection] at once, with nothing
  /// more sent (`FUN_a02bce32`, `FUN_a02b494a`): how a new live view or
  /// change client replaces the one before. It closes the connection the
  /// host info record at that position points at now, a later request's
  /// when the record was freed and handed out again; a free position is
  /// ignored.
  void close(int connection);
}

/// The web API as the daemon sees it.
abstract interface class WebApp {
  /// Gives the web API its way back into the daemon.
  void attach(WebHost host);

  /// Routes and answers [request]. The daemon calls this strictly one at a
  /// time, in arrival order: the firmware runs the router and every route
  /// handler in one task (research/protocol/gr2-http-api.md §2.1). The
  /// answer is given at once, in the request's turn of that task; a
  /// request whose connection closed while it was queued is not handed
  /// over \[design\]. The web service stop is a turn of the same task, so
  /// no request of a later run is handed over before it.
  WebAnswer handle(WebRequest request);

  /// The connection of request [connection] is gone (message
  /// `0x25000103`, `FUN_a02b5790`). It arrives in the same FIFO queue as
  /// [handle], behind the requests queued before the connection ended.
  /// The firmware posts it only for answers that asked for it
  /// (`FUN_a02bce44`: lists, images, info, live view, changes), including
  /// a live view or changes record a newer one replaced. The emulator
  /// posts it whenever the connection of a delivered request closes, a
  /// stop included, and the web API ignores numbers that asked for none
  /// \[design\].
  void connectionClosed(int connection);

  /// The value of `Access-Control-Allow-Origin`: the stored origin
  /// (`FUN_a02bb31a`; research/protocol/gr2-http-api.md §2.3), a byte
  /// string sent as Latin-1.
  String get allowOrigin;
}
