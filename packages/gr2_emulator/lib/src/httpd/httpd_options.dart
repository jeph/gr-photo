/// The firmware's own host name: the only name a `Host` value may merely
/// start with (`FUN_a02c23b4`; the name is set once, in `FUN_a02c180e`).
const cameraHostName = '192.168.0.1';

/// What the daemon does with a client when every connection slot is taken.
enum WhenFull {
  /// The client's TCP connection is completed by the listen queue and then
  /// nothing happens until a slot frees: the firmware's accept loop
  /// `FUN_a02b479e` only accepts while a slot is free, and its listen queue
  /// holds 6 (`FUN_a02c4264`) \[inferred\].
  wait,

  /// The client is cut off at once. What the camera's TCP stack really
  /// shows a seventh client is \[unknown\]
  /// (research/protocol/gr2-http-api.md §12, question 8); this is the
  /// other candidate.
  refuse,
}

/// The limits and timeouts of the HTTP daemon.
///
/// Each default is the firmware's value (research/protocol/gr2-http-api.md
/// §2.1) unless its field says it is an estimate or a design choice, as
/// [stalledSendTimeout] and [closeLinger] do; tests shrink them.
final class Gr2HttpdOptions {
  /// The defaults described above, unless overridden.
  const new({
    this.maxConnections = 6,
    this.backlog = 6,
    this.requestBufferSize = 2048,
    this.maxValueLength = 576,
    this.maxBodyLength = 512,
    this.maxApiUriLength = 127,
    this.maxPathLength = 255,
    this.firstByteTimeout = const Duration(seconds: 60),
    this.idleTimeout = const Duration(seconds: 10),
    this.busyTimeout = const Duration(seconds: 86400),
    this.clockTick = const Duration(seconds: 1),
    this.mediaPieceSize = 163840,
    this.acceptedHosts = const [cameraHostName],
    this.whenFull = WhenFull.wait,
    this.stalledSendTimeout = const Duration(seconds: 45),
    this.closeLinger = const Duration(seconds: 1),
  });

  /// Connection slots, shared by JSON requests, transfers, the live view
  /// stream and the WebSocket (table `0xa07473d0`, `FUN_a02b479e`). The
  /// firmware has as many host info records (`FUN_a02bb9f8`).
  final int maxConnections;

  /// The listen queue (`FUN_a02c4264`, argument 6).
  final int backlog;

  /// The receive buffer: the request line and headers must end inside it,
  /// otherwise the 413 page (`FUN_a02c3954`, `0x800`).
  final int requestBufferSize;

  /// The longest request URI and the longest header value, repeated headers
  /// joined; longer gets the 414 page (`FUN_a02c15f8`, `0x240`).
  final int maxValueLength;

  /// The longest request body; more gets the 500 page (`FUN_a02bb072`,
  /// `0x200`).
  final int maxBodyLength;

  /// The longest web API request URI; a longer one gets the 500 page
  /// (`FUN_a02bb072` state 2, `< 0x80`).
  final int maxApiUriLength;

  /// The longest file path the firmware builds from a request URI, with
  /// its 7-character document root; a longer one gets the 500 page, on web
  /// API paths too (`FUN_a02c3d70`, `< 0x100`).
  final int maxPathLength;

  /// How long a connection that has sent nothing is kept (`FUN_a02c3682`,
  /// 60 s while `C+0x2c` is 0).
  final Duration firstByteTimeout;

  /// How long a connection is kept after its last received request byte or
  /// its last finished answer while its web API state is 0
  /// (`FUN_a02c3682`, 10 s). This is the limit for a request header that
  /// arrives in parts, for a page being sent and for a kept connection
  /// between requests.
  final Duration idleTimeout;

  /// The limit while the connection's web API state is not 0: while its
  /// body arrives, during a request, a transfer, a stream or the WebSocket
  /// (`FUN_a02c3682`, `0x15180` s). It counts from the request's last
  /// header byte; nothing renews it.
  ///
  /// The firmware keeps the state in the connection structure, so the
  /// slot's next connection can inherit it (research/protocol/gr2-http-api.md
  /// §2.1); the emulator follows each connection's own state \[design\].
  final Duration busyTimeout;

  /// The resolution of the daemon's clock: `FUN_a0315e6e` counts whole
  /// seconds and the comparisons are strict, so a limit of 10 s ends
  /// between 10 and 11 s after the event.
  final Duration clockTick;

  /// The size of the pieces a media answer is read and sent in (`0x28000`,
  /// `FUN_a02bd964`).
  final int mediaPieceSize;

  /// Host names an HTTP/1.1 request may address; null turns the test off
  /// \[design\]. HTTP/1.0 requests are never tested, and an empty `Host`
  /// value is always the 400 page.
  ///
  /// The firmware answers the 400 page unless the lower-cased `Host` value
  /// starts with its own host name [cameraHostName] (`FUN_a02c23b4`). That
  /// name keeps the prefix rule here. An emulator is also reached under
  /// other names (`10.0.2.2`, `127.0.0.1`, `localhost`): any other entry
  /// matches only a value that is the name, optionally followed by `:` and
  /// decimal digits, up to its end or to the `,` of a joined repeated
  /// header, so `localhost.example` does not pass as `localhost`
  /// \[design\]. (When `Host: localhost:8080` is the last header and at most
  /// one body byte follows the blank line, the header scanner turns it into
  /// `localhost:8080,8080`: it finds `host:` again inside the value.)
  /// Entries are compared without regard to ASCII case. An empty entry is
  /// an error: `Gr2Httpd` throws an [ArgumentError].
  final List<String>? acceptedHosts;

  /// What a client beyond [maxConnections] sees.
  final WhenFull whenFull;

  /// How long a send may stay blocked before the connection is dropped;
  /// null never drops it.
  ///
  /// The firmware's send wrapper `FUN_a0315faa` gives up after 10,000
  /// consecutive sends that would block (counted over all connections,
  /// reset by any send that succeeds), which the daemon treats as a send
  /// error. How long that takes depends on the task timing and is
  /// \[unknown\]; 45 s is an estimate from three attempts per 10-tick pass
  /// and a 10-tick sleep every ten attempts \[inferred\].
  final Duration? stalledSendTimeout;

  /// How long the emulator waits for the client to close after the daemon
  /// closed a connection it had answered, before it resets the socket
  /// \[design\]: closing at once could discard the answer when unread
  /// request bytes remain. The slot is free from the start of the wait.
  final Duration closeLinger;
}
