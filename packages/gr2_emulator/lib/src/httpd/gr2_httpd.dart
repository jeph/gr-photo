/// The camera's HTTP daemon on raw sockets.
///
/// The firmware's daemon (RimHttpd) is a polled state machine: the HTTP
/// task accepts and polls (`FUN_a02b479e`, `FUN_a02b4820`), a transfer task
/// runs one step per connection (`FUN_a02bad7e`, `FUN_a02c3682`), and the
/// web API task runs every route handler (research/protocol/gr2-http-api.md
/// §2.1). This port is driven by socket events
/// instead of polls, and keeps what a client can see: which bytes are read
/// when, every answer byte, who closes, and when a connection is dropped.
library;

import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:gr2_emulator/src/httpd/http_texts.dart';
import 'package:gr2_emulator/src/httpd/httpd_options.dart';
import 'package:gr2_emulator/src/httpd/httpd_trace.dart';
import 'package:gr2_emulator/src/httpd/request_parser.dart';
import 'package:gr2_emulator/src/httpd/web_app.dart';

/// Where a connection is in the daemon's step function `FUN_a02c3682` and,
/// for a web API request, in the application handler `FUN_a02bb072`.
enum _Mode {
  /// Phase 0: the header block is being received (`FUN_a02c3954`).
  request,

  /// Web API state 1: the rest of the body is being received.
  body,

  /// Web API states 2 to 5 for everything but change notifications: the
  /// handler is queued or running, or its answer is being sent. Nothing is
  /// read from the client.
  api,

  /// Web API state 4 with a change notification answer: the client's
  /// frames are read and looked at.
  changes,

  /// Phase 1: one of the daemon's pages is being sent.
  page,

  /// The daemon has closed its side and waits for the client's close.
  lingering,

  /// Closed.
  gone,
}

final class _Write {
  new(this.bytes);

  final Uint8List bytes;
  final Completer<bool> done = Completer<bool>();
  int offset = 0;
}

/// One of the firmware's host info records (`FUN_a02bb9f8`): taken by a
/// connection's web API request and freed when that connection closes.
///
/// A connection holds at most one. The firmware takes another record for
/// each further request on a kept connection and frees only one at the
/// close (research/protocol/gr2-http-api.md §2.1); the emulator hangs up
/// on such a request instead \[design\]. The JSON, image, movie and
/// `OPTIONS` answers say `Connection: close`, so a client that follows
/// them never sends one; the live view and WebSocket streams never end
/// an answer that a second request could follow.
final class _Record {
  new(this.position, this.connection);

  /// The record's position in the table of six (`FUN_a02bb9f8` hands out
  /// the first free one), which is the number the web API knows the
  /// request by: the firmware's handlers, loader slots and release key on
  /// the record's address, which a later request gets once this one is
  /// freed (research/protocol/gr2-http-api.md §2.1, §6.4).
  final int position;

  /// The connection whose request took the record.
  final _Connection connection;

  /// Whether the request reached the web API.
  bool delivered = false;

  /// The notification source of a changes record, cancelled when the
  /// record is freed.
  StreamSubscription<String>? notifications;

  /// Ends the notification source, if any.
  Future<void>? cancelNotifications() {
    final cancelled = notifications?.cancel();
    notifications = null;
    return cancelled;
  }

  /// Whether the record has been freed: its connection has closed.
  bool freed = false;
}

final class _Connection {
  new(
    this.serial,
    this.slot,
    this.socket,
    this.remote,
    int bufferSize,
    this.lastActivity,
  ) : rx = Uint8List(bufferSize);

  final int serial;
  final int slot;
  final RawSocket socket;
  final String remote;

  /// The receive buffer and its fill (`0x45b4`).
  final Uint8List rx;
  int rxLength = 0;

  _Mode mode = _Mode.request;

  /// Something was received since the accept (`C+0x2c`).
  bool gotData = false;

  /// The daemon's `C+0x30`, in clock ticks.
  int lastActivity;

  /// `R+0x32`.
  bool keepAlive = false;

  /// The socket is unusable but the connection keeps its slot.
  bool dead = false;

  /// The client has closed its side.
  bool peerClosed = false;

  /// Counts the connection's ends, so work in flight can tell.
  int epoch = 0;

  ParsedRequest? request;

  /// The host info record of the connection's web API request, once it
  /// has made one.
  _Record? record;

  Uint8List body = Uint8List(0);
  int bodyLength = 0;
  int announced = 0;

  final Queue<_Write> out = Queue<_Write>();
  int progress = 0;
  int bytesIn = 0;
  int bytesOut = 0;

  StreamSubscription<RawSocketEvent>? events;
  Timer? linger;

  Future<void>? cancelEvents() => events?.cancel();
}

/// Runs jobs one at a time in the order given: the web API task. Every
/// job is synchronous and runs whole in its turn, so no job holds the
/// ones behind it \[design\].
final class _SerialQueue {
  Future<void> get drained => _tail;
  Future<void> _tail = Future<void>.value();

  /// Queues [job]; the future completes once it has run, or with what it
  /// threw.
  Future<void> run(void Function() job) {
    final result = Completer<void>();
    _tail = _tail.then((_) {
      try {
        job();
        result.complete();
      } on Object catch (error, stack) {
        result.completeError(error, stack);
      }
    });
    return result.future;
  }
}

/// Hands [count] bytes of [bytes], from [offset], to [socket] and returns
/// how many it took, as [RawSocket.write] does.
typedef SocketWrite = int Function(
  RawSocket socket,
  List<int> bytes,
  int offset,
  int count,
);

int _systemWrite(RawSocket socket, List<int> bytes, int offset, int count) =>
    socket.write(bytes, offset, count);

/// The GR II's HTTP daemon.
///
/// One listener, [Gr2HttpdOptions.maxConnections] connection slots shared
/// by every kind of request, and no accept while they are all taken
/// (research/protocol/gr2-http-api.md §2.1; `FUN_a02b479e`). Requests for
/// the web API go to [app], one at a time; everything else gets one of
/// the daemon's own pages. A plain file path gets the 404 page: the
/// emulator serves no files from the document root \[design\]
/// (research/protocol/gr2-http-api.md §2.5 describes the firmware's).
final class Gr2Httpd implements WebHost {
  /// A daemon that hands web API requests to [app].
  ///
  /// Throws an [ArgumentError] when [Gr2HttpdOptions.acceptedHosts] holds
  /// an empty name.
  new(
    this.app, {
    this.options = const Gr2HttpdOptions(),
    this.trace,
    this.runsClock = true,
    this.socketWrite = _systemWrite,
  }) {
    final hosts = options.acceptedHosts;
    if (hosts != null && hosts.contains('')) {
      throw ArgumentError.value(
        hosts,
        'options.acceptedHosts',
        'holds an empty name',
      );
    }
  }

  /// The web API.
  final WebApp app;

  /// Limits and timeouts.
  final Gr2HttpdOptions options;

  /// Receives every request, answer and close for the log.
  final HttpdTrace? trace;

  /// Every write to a client socket goes through this. A test substitutes
  /// one that takes fewer bytes, the way a full send buffer does, to make
  /// a short write happen when it wants \[design\].
  final SocketWrite socketWrite;

  /// Whether [start] makes the daemon's clock run by itself, one tick per
  /// [Gr2HttpdOptions.clockTick]. With false the clock stands still until
  /// [advance] moves it \[design\]: how a test passes 60 s in no time.
  final bool runsClock;

  RawServerSocket? _server;
  Future<void>? _starting;
  Future<void>? _stopping;

  /// The start the stop in flight waits for.
  Future<void>? _stopCovers;
  StreamSubscription<RawSocket>? _accepting;
  bool _acceptPaused = false;
  Timer? _clock;

  /// The daemon's clock: the firmware's counts seconds (`FUN_a0315e6e`),
  /// this one [Gr2HttpdOptions.clockTick]s.
  int _tick = 0;
  int _serial = 0;
  List<_Connection?> _slots = [];
  List<_Record?> _records = [];
  final Queue<RawSocket> _parked = Queue<RawSocket>();
  final Set<_Connection> _lingering = {};
  final _SerialQueue _api = _SerialQueue();
  final Set<Future<void>> _cleanup = {};

  void _release(Future<void>? cleanup) {
    if (cleanup == null) return;
    late final Future<void> tracked;
    tracked = cleanup
        .catchError((Object error) {
          _emitFault('cleanup threw: $error');
        })
        .whenComplete(() => _cleanup.remove(tracked));
    _cleanup.add(tracked);
  }

  /// Whether the listener is open.
  bool get isRunning => _server != null;

  /// The port the listener is bound to: the one given to [start], or the
  /// one the system chose for port 0.
  int get port => _server?.port ?? 0;

  /// How many connection slots are taken.
  int get connections => _slots.nonNulls.length;

  /// Opens the listener on [address] and [port] (the camera: port 80,
  /// `FUN_a02b46e8`) with empty connection and host info tables, as the
  /// firmware's start does (`FUN_a02bb9ec`).
  /// A start during shutdown waits for every release and cancellation;
  /// concurrent starts are rejected \[design\].
  Future<void> start(InternetAddress address, int port) {
    if (_starting != null || _server != null) {
      return Future<void>.error(StateError('the daemon is already running'));
    }
    final done = Completer<void>();
    _starting = done.future;
    unawaited(
      _start(address, port).then(
        (_) {
          _starting = null;
          done.complete();
        },
        onError: (Object error, StackTrace stack) {
          _starting = null;
          done.completeError(error, stack);
        },
      ),
    );
    return done.future;
  }

  Future<void> _start(InternetAddress address, int port) async {
    await _stopping;
    final server = await RawServerSocket.bind(
      address,
      port,
      backlog: options.backlog,
    );
    if (_server != null) {
      await server.close();
      throw StateError('the daemon is already running');
    }
    app.attach(this);
    _slots = List<_Connection?>.filled(options.maxConnections, null);
    _records = List<_Record?>.filled(options.maxConnections, null);
    _tick = 0;
    _acceptPaused = false;
    _server = server;
    _accepting = server.listen(_onSocket);
    if (runsClock) {
      _clock = Timer.periodic(options.clockTick, (_) => advance());
    }
  }

  /// Drops every connection at once, with nothing more sent, which frees
  /// every host info record, and closes the listener (`FUN_a02b4b24`): the
  /// camera powering off, which ends the web API task, and the access
  /// point going down, which takes every client's connection with it.
  /// Apart from the release of each delivered request the web API is not
  /// touched; a later [start] listens again.
  /// A web service stop is [stopAsJob].
  /// All delivered requests receive their release callback before this
  /// future completes.
  /// Concurrent callers share this cleanup future. A bind already in
  /// flight is stopped too, and so is a start queued behind a stop in
  /// flight: its own stop follows the earlier one.
  Future<void> stop() {
    final stopping = _stopping;
    final starting = _starting;
    if (stopping != null &&
        (starting == null || identical(starting, _stopCovers))) {
      return stopping;
    }
    final done = Completer<void>();
    _stopping = done.future;
    _stopCovers = starting;
    void settled() {
      if (identical(_stopping, done.future)) _stopping = null;
    }

    unawaited(
      _stopAfter(stopping, starting).then(
        (_) {
          settled();
          done.complete();
        },
        onError: (Object error, StackTrace stack) {
          settled();
          done.completeError(error, stack);
        },
      ),
    );
    return done.future;
  }

  /// The web service stop as the firmware runs it: a job of the web API
  /// task (message `0x25004003`, job 1 `FUN_a02a8910`, which posts
  /// `0x25104005` to this daemon and waits for `0x25000102`), so it waits
  /// behind the requests and releases queued before it.
  /// Until then the daemon keeps running: it accepts, parses and queues as
  /// before.
  ///
  /// In its turn the daemon stops as [stop] does and calls [stopped], the
  /// web API's own stop (`FUN_a02b563e`, after `0x25000102`). A request
  /// queued behind the stop runs nothing: its connection has closed and
  /// freed its record (research/protocol/gr2-http-api.md §2.1). The
  /// future completes once the stop has, so a [start] comes after it.
  /// With nothing listening it stops and calls [stopped] at once.
  Future<void> stopAsJob({required void Function() stopped}) async {
    if (_server == null) {
      final done = stop();
      stopped();
      await done;
      return;
    }
    late final Future<void> done;
    // The turn must not wait for the stop, which drains the task.
    await _api.run(() {
      done = stop();
      stopped();
    });
    await done;
  }

  Future<void> _stopAfter(Future<void>? earlier, Future<void>? starting) async {
    if (earlier != null) {
      try {
        await earlier;
      } on Object {
        // The earlier stop's own callers receive its failure.
      }
    }
    await _stop(starting);
  }

  Future<void> _stop(Future<void>? starting) async {
    if (starting != null) {
      try {
        await starting;
      } on Object {
        // A failed bind leaves no listener to close.
      }
    }
    final server = _server;
    if (server == null) return;
    _server = null;
    _clock?.cancel();
    _clock = null;
    for (final connection in _slots.nonNulls.toList()) {
      _drop(connection, 'server stopped');
    }
    _lingering.toList().forEach(_endLinger);
    while (_parked.isNotEmpty) {
      unawaited(_parked.removeFirst().close());
    }
    await _accepting?.cancel();
    _accepting = null;
    await server.close();
    await _api.drained;
    while (_cleanup.isNotEmpty) {
      await Future.wait(_cleanup.toList());
    }
  }

  /// Runs [action] as a turn of the web API task, behind everything queued
  /// before it; the future completes after the action, or reports its
  /// error. A test uses it as a barrier that the task has run what was
  /// queued \[design\]. The turn ends when [action] returns: an
  /// asynchronous action holds nothing, and what it does after its first
  /// wait runs outside the task.
  Future<void> schedule(void Function() action) => _api.run(action);

  /// Closes the connection of request [connection]: the connection whose
  /// request holds the host info record at that position now
  /// (`FUN_a02b494a`), which is a later request's once the request's own
  /// connection closed and its record was handed out again. A free
  /// position closes nothing.
  @override
  void close(int connection) {
    if (connection < 0 || connection >= _records.length) return;
    final record = _records[connection];
    if (record != null) _drop(record.connection, 'closed by the web API');
  }

  // Accepting.

  void _onSocket(RawSocket socket) {
    if (_server == null) {
      unawaited(socket.close());
      return;
    }
    if (_slots.contains(null)) {
      _admit(socket);
    } else if (options.whenFull == WhenFull.refuse) {
      unawaited(socket.close());
    } else {
      // The system had completed this connection before the listener was
      // paused. It waits like the ones still in the listen queue.
      _parked.add(socket);
    }
  }

  void _admit(RawSocket socket) {
    // FUN_a02c43f8 takes the first free connection structure.
    final slot = _slots.indexOf(null);
    var remote = '';
    // A peer that already reset makes the lookup fail: SocketException
    // once Dart has closed the socket, OSError from the system call.
    try {
      remote = '${socket.remoteAddress.address}:${socket.remotePort}';
    } on SocketException {
      remote = 'gone';
    } on OSError {
      remote = 'gone';
    }
    _serial++;
    final connection = _Connection(
      _serial,
      slot,
      socket,
      remote,
      options.requestBufferSize,
      _tick,
    );
    _slots[slot] = connection;
    socket.writeEventsEnabled = false;
    connection.events = socket.listen(
      (event) => _onEvent(connection, event),
      onError: (Object _) => _onLost(connection, 'socket error'),
      onDone: () => _onLost(connection, 'socket closed'),
    );
    _emit(connection, HttpdEventKind.accepted);
    if (!_slots.contains(null) &&
        options.whenFull == WhenFull.wait &&
        !_acceptPaused) {
      _acceptPaused = true;
      _accepting?.pause();
    }
  }

  void _slotFreed() {
    if (_server == null) return;
    while (_parked.isNotEmpty && _slots.contains(null)) {
      _admit(_parked.removeFirst());
    }
    if (_acceptPaused && _slots.contains(null)) {
      _acceptPaused = false;
      _accepting?.resume();
    }
  }

  // Socket events.

  void _onEvent(_Connection c, RawSocketEvent event) {
    if (event == RawSocketEvent.read) {
      _readable(c);
    } else if (event == RawSocketEvent.write) {
      _drain(c);
    } else if (event == RawSocketEvent.readClosed) {
      _peerClosed(c);
    } else if (event == RawSocketEvent.closed) {
      _onLost(c, 'socket closed');
    }
  }

  static bool _reads(_Mode mode) =>
      mode == _Mode.request ||
      mode == _Mode.body ||
      mode == _Mode.changes ||
      mode == _Mode.lingering;

  void _enter(_Connection c, _Mode mode) {
    c.mode = mode;
    if (c.dead) return;
    final reads = _reads(mode);
    c.socket.readEventsEnabled = reads;
    if (reads) scheduleMicrotask(() => _readable(c));
  }

  /// One `recv` per turn, of the size the firmware asks for: what is left
  /// of the receive buffer for a header block (`FUN_a02c3954`), the whole
  /// buffer otherwise (`FUN_a02c1004`).
  void _readable(_Connection c) {
    while (_reads(c.mode) && !c.dead) {
      final room = c.mode == _Mode.request
          ? c.rx.length - c.rxLength
          : c.rx.length;
      final data = c.socket.read(room);
      if (data == null || data.isEmpty) return;
      c.bytesIn += data.length;
      if (c.mode == _Mode.request) {
        _onRequestBytes(c, data);
      } else if (c.mode == _Mode.body) {
        _onBodyBytes(c, data);
      } else if (c.mode == _Mode.changes && data[0] & 0x0f == 8) {
        // FUN_a02bb072 state 4: only the first byte of what one recv
        // delivered is looked at, and only for the Close opcode. The
        // handler's -1 becomes the 500 page
        // (research/protocol/gr2-http-api.md §10).
        _page(c, 500);
      }
    }
  }

  void _peerClosed(_Connection c) {
    c.peerClosed = true;
    if (c.mode == _Mode.request) {
      // recv 0 in FUN_a02c3954: -16, the connection is closed.
      _drop(c, 'closed by the client');
    } else if (c.mode == _Mode.body) {
      // FUN_a02c1004 fails in state 1: the handler returns -1.
      _page(c, 500);
    } else if (c.mode == _Mode.lingering) {
      _endLinger(c);
    }
    // In state 4 the result of the recv is not looked at
    // (research/protocol/gr2-http-api.md §10): the connection stays.
  }

  void _onLost(_Connection c, String why) {
    if (c.mode == _Mode.gone) return;
    c.dead = true;
    if (c.mode == _Mode.changes || (c.mode == _Mode.api && c.out.isEmpty)) {
      // Web API state 4 makes no receive or send for any record but a
      // changes record, whose receive result is not looked at
      // (FUN_a02bb072): the firmware has not seen the socket fail. The
      // connection keeps its slot and record until the web API hangs it
      // up, the busy timeout passes, the server stops or, in state 4
      // outside a change notification connection, whose sends nobody
      // checks (FUN_a02c1584), its next send fails ([_send]).
      _failWrites(c);
    } else if (c.mode == _Mode.lingering) {
      _endLinger(c);
    } else {
      _drop(c, why);
    }
  }

  // Sending.

  /// Queues [bytes]; true once they are all written, false when the
  /// connection ended first.
  ///
  /// On a socket that has failed while the connection waited in web API
  /// state 4 ([_onLost]) the send is where the firmware notices: it fails
  /// (`FUN_a02c0f70`: -14), `FUN_a02baf40` resets the web API state to 0,
  /// and `FUN_a02c3682` tries its 500 page, whose send fails too, and
  /// closes the connection (`FUN_a02c2ce4`).
  Future<bool> _send(_Connection c, Uint8List bytes) {
    if (c.mode == _Mode.gone || c.mode == _Mode.lingering) {
      return Future<bool>.syncValue(false);
    }
    if (c.dead) {
      _drop(c, 'send failed');
      return Future<bool>.syncValue(false);
    }
    if (bytes.isEmpty) return Future<bool>.syncValue(true);
    final write = _Write(bytes);
    if (c.out.isEmpty) c.progress = _tick;
    c.out.add(write);
    if (c.out.length == 1) _drain(c);
    return write.done.future;
  }

  void _drain(_Connection c) {
    while (c.out.isNotEmpty && !c.dead) {
      final write = c.out.first;
      final left = write.bytes.length - write.offset;
      var written = 0;
      try {
        written = socketWrite(c.socket, write.bytes, write.offset, left);
      } on SocketException {
        _onLost(c, 'send failed');
        return;
      }
      if (written > 0) {
        write.offset += written;
        c
          ..bytesOut += written
          ..progress = _tick;
      }
      if (written < left) {
        c.socket.writeEventsEnabled = true;
        return;
      }
      c.out.removeFirst();
      write.done.complete(true);
    }
    if (!c.dead) c.socket.writeEventsEnabled = false;
  }

  void _failWrites(_Connection c) {
    while (c.out.isNotEmpty) {
      c.out.removeFirst().done.complete(false);
    }
  }

  /// Runs [next] when [sent] reports success and the connection has not
  /// ended meanwhile.
  void _then(_Connection c, Future<bool> sent, void Function() next) {
    final epoch = c.epoch;
    unawaited(
      sent.then((ok) {
        if (ok && c.epoch == epoch) next();
      }),
    );
  }

  // Closing.

  /// Takes [c] out of its slot and frees its host info record. [graceful]
  /// is the daemon's own close after an answer (`FUN_a02c2ce4` from
  /// `LAB_a02c38a4`): the write side is closed and the client given
  /// [Gr2HttpdOptions.closeLinger] to close too. Otherwise the socket is
  /// closed at once.
  void _drop(_Connection c, String why, {bool graceful = false}) {
    if (c.mode == _Mode.gone || c.mode == _Mode.lingering) return;
    c.epoch++;
    _failWrites(c);
    _slots[c.slot] = null;
    _emit(
      c,
      HttpdEventKind.closed,
      bytesIn: c.bytesIn,
      bytesOut: c.bytesOut,
      note: why,
    );
    _freeRecord(c);
    var lingers =
        graceful &&
        !c.dead &&
        !c.peerClosed &&
        options.closeLinger > Duration.zero;
    if (lingers) {
      try {
        c.socket.shutdown(SocketDirection.send);
      } on SocketException {
        lingers = false;
      }
    }
    if (lingers) {
      _lingering.add(c);
      c.linger = Timer(options.closeLinger, () => _endLinger(c));
      _enter(c, _Mode.lingering);
    } else {
      c.mode = _Mode.gone;
      _closeSocket(c);
    }
    _slotFreed();
  }

  void _endLinger(_Connection c) {
    if (c.mode != _Mode.lingering) return;
    c.linger?.cancel();
    _lingering.remove(c);
    c.mode = _Mode.gone;
    _closeSocket(c);
  }

  void _closeSocket(_Connection c) {
    _release(c.cancelEvents());
    c.events = null;
    _release(c.socket.close().then<void>((_) {}));
  }

  /// The end of an answer (`FUN_a02c38d8`, then `LAB_a02c38a4`): the
  /// receive buffer is emptied, which loses anything a client had sent
  /// behind its request, and the daemon closes the connection only when
  /// the keep-alive flag is off. With the flag on it waits for a new
  /// request, whatever `Connection` header the answer carried
  /// (research/protocol/gr2-http-api.md §2.1).
  void _finish(_Connection c) {
    c
      ..rxLength = 0
      ..request = null
      ..lastActivity = _tick;
    if (c.keepAlive) {
      _enter(c, _Mode.request);
    } else {
      _drop(c, 'answered', graceful: true);
    }
  }

  // The clock.

  /// Moves the daemon's clock by [ticks] and applies the timeout test of
  /// `FUN_a02c3682` after each: a connection is dropped when the clock is
  /// past its last activity plus a limit. The limit is
  /// [Gr2HttpdOptions.firstByteTimeout] until a byte has arrived, then
  /// [Gr2HttpdOptions.busyTimeout] while a web API request of the
  /// connection is under way (receiving its body, waiting for or sending
  /// its answer, or sending change notifications) and
  /// [Gr2HttpdOptions.idleTimeout] otherwise.
  void advance([int ticks = 1]) {
    for (var i = 0; i < ticks && _server != null; i++) {
      _onTick();
    }
  }

  void _onTick() {
    _tick++;
    final tick = options.clockTick.inMicroseconds;
    int ticks(Duration time) => time.inMicroseconds ~/ tick;
    final stalled = options.stalledSendTimeout;
    for (final c in _slots.nonNulls.toList()) {
      if (stalled != null &&
          c.out.isNotEmpty &&
          _tick > c.progress + ticks(stalled)) {
        _drop(c, 'send stalled');
        continue;
      }
      final busy =
          c.mode == _Mode.body ||
          c.mode == _Mode.api ||
          c.mode == _Mode.changes;
      final limit = !c.gotData
          ? options.firstByteTimeout
          : busy
          ? options.busyTimeout
          : options.idleTimeout;
      if (_tick > c.lastActivity + ticks(limit)) _drop(c, 'timed out');
    }
  }

  // Requests.

  void _onRequestBytes(_Connection c, Uint8List data) {
    c.rx.setRange(c.rxLength, c.rxLength + data.length, data);
    c
      ..rxLength += data.length
      ..gotData = true
      ..lastActivity = _tick;
    if (headerComplete(c.rx, c.rxLength)) {
      _onHeader(c);
    } else if (c.rxLength >= c.rx.length) {
      _emit(
        c,
        HttpdEventKind.request,
        bytesIn: c.rxLength,
        note: _firstLine(c),
      );
      _page(c, 413);
    }
  }

  static String _firstLine(_Connection c) {
    var end = 0;
    while (end < c.rxLength && end < 120 && c.rx[end] >= 0x20) {
      end++;
    }
    return String.fromCharCodes(c.rx, 0, end);
  }

  void _onHeader(_Connection c) {
    final outcome = parseRequest(
      c.rx,
      c.rxLength,
      maxValueLength: options.maxValueLength,
      acceptedHosts: options.acceptedHosts,
    );
    switch (outcome) {
      case RequestRejected(:final status, :final head):
        _emit(
          c,
          HttpdEventKind.request,
          bytesIn: c.rxLength,
          note: _firstLine(c),
        );
        _page(c, status, head: head);
      case ParsedRequest():
        _emit(
          c,
          HttpdEventKind.request,
          method: outcome.method,
          uri: outcome.uri,
          bytesIn: c.rxLength,
          note: _firstLine(c),
        );
        _route(c, outcome);
    }
  }

  void _route(_Connection c, ParsedRequest parsed) {
    c
      ..request = parsed
      ..keepAlive = parsed.keepAlive;
    final rejected = resolveTarget(
      parsed,
      maxPathLength: options.maxPathLength,
    );
    if (rejected != null) {
      _page(
        c,
        rejected.status,
        head: parsed.head,
        allowPost: rejected.allowPost,
      );
      return;
    }
    switch (parsed.kind) {
      case UriKind.webApi:
        _apiStart(c, parsed);
      case UriKind.shtml:
        _page(c, 404);
      case UriKind.file:
        // The page the firmware sends for a file it does not find
        // (research/protocol/gr2-http-api.md §2.5) \[design\].
        _page(c, 404, head: parsed.head);
    }
  }

  /// Sends one of the daemon's pages and closes: pages force the
  /// keep-alive flag off (`FUN_a02c3682`, `LAB_a02c37dc`).
  void _page(_Connection c, int status, {bool head = false, bool? allowPost}) {
    _enter(c, _Mode.page);
    final bytes = statusPage(status, head: head, allowPost: allowPost);
    _then(c, _send(c, bytes), () {
      _emit(
        c,
        HttpdEventKind.answer,
        statusLine: statusLine(status),
        bytesOut: bytes.length,
        note: 'page',
      );
      _drop(c, 'page sent', graceful: true);
    });
  }

  // The web API.

  /// `FUN_a02bb072` state 0: the body is what followed the first
  /// `\r\n\r\n` in the receive buffer. A `Content-Length` above
  /// [Gr2HttpdOptions.maxBodyLength], or more body bytes than that in the
  /// header's segment, is the 500 page \[design\]: the firmware compares
  /// the length as a signed number and copies an overlong body past its
  /// buffer (research/protocol/gr2-http-api.md §2.1, §3.1).
  ///
  /// A second web API request on a kept connection is hung up, with
  /// nothing sent \[design\]; see [_Record].
  void _apiStart(_Connection c, ParsedRequest parsed) {
    if (c.record != null) {
      _drop(c, 'second web API request');
      return;
    }
    _enter(c, _Mode.api);
    final announced = firmwareDecimal(parsed.contentLength);
    final start = bodyStart(c.rx, c.rxLength);
    final limit = options.maxBodyLength;
    final length = c.rxLength - start;
    if (start < 0 || announced > limit || length > limit) {
      _page(c, 500);
      return;
    }
    if (c.body.length != limit) c.body = Uint8List(limit);
    c.body.setRange(0, length, c.rx, start);
    c
      ..bodyLength = length
      ..announced = announced;
    if (length < announced) {
      _enter(c, _Mode.body);
    } else {
      _apiDispatch(c, parsed);
    }
  }

  /// `FUN_a02bb072` state 1: what one recv delivers is added when it fits
  /// the 512-byte body buffer, otherwise the 500 page.
  void _onBodyBytes(_Connection c, Uint8List data) {
    final parsed = c.request!;
    if (data.length > options.maxBodyLength - c.bodyLength) {
      _page(c, 500);
      return;
    }
    c.body.setRange(c.bodyLength, c.bodyLength + data.length, data);
    c.bodyLength += data.length;
    if (c.bodyLength >= c.announced) _apiDispatch(c, parsed);
  }

  /// `FUN_a02bb072` state 2: the WebSocket step, a host info record, the
  /// URI limit, then the message to the web API task.
  ///
  /// The WebSocket step `FUN_a02c118e` runs for every web API request that
  /// carries `Sec-WebSocket-Key`: a key of 32 characters or more is the
  /// 500 page, any other gets the 101 answer at once, before the route is
  /// known (research/protocol/gr2-http-api.md §10).
  void _apiDispatch(_Connection c, ParsedRequest parsed) {
    _enter(c, _Mode.api);
    final key = parsed.webSocketKey;
    if (key.isNotEmpty) {
      if (key.length >= 32) {
        _page(c, 500);
        return;
      }
      final accept = webSocketAccept(key);
      // FUN_a02c118e sends the block with one send and fails the request
      // when that send is short: -14 before a host info record is taken
      // (FUN_a02bb072), then the 500 page. Nothing is queued ahead: this
      // is the connection's first web API request.
      final int written;
      try {
        written = socketWrite(c.socket, accept, 0, accept.length);
      } on SocketException {
        // The failed send is seen at once: -14, the 500 page, whose send
        // fails too, and the close.
        _drop(c, 'send failed');
        return;
      }
      c
        ..bytesOut += written
        ..progress = _tick;
      if (written < accept.length) {
        _emit(
          c,
          HttpdEventKind.fault,
          note: 'handshake cut short at $written of ${accept.length} bytes',
        );
        _page(c, 500);
        return;
      }
      _emit(
        c,
        HttpdEventKind.answer,
        statusLine: 'HTTP/1.1 101 Switching Protocols',
        bytesOut: accept.length,
        note: 'handshake',
      );
    }
    // A record is always free: each connection holds at most one, and its
    // close frees it.
    final record = _Record(_records.indexOf(null), c);
    _records[record.position] = record;
    c.record = record;
    if (parsed.uri.length > options.maxApiUriLength) {
      _page(c, 500);
      return;
    }
    final request = WebRequest(
      connection: record.position,
      method: switch (parsed.method) {
        'POST' => WebMethod.post,
        'PUT' => WebMethod.put,
        'OPTIONS' => WebMethod.options,
        _ => WebMethod.get,
      },
      uri: parsed.uri,
      body: Uint8List.fromList(Uint8List.sublistView(c.body, 0, c.bodyLength)),
    );
    unawaited(
      _api.run(() {
        // A request whose connection closed while it was queued, also by a
        // stop, runs nothing: the close freed its record \[design\]
        // (research/protocol/gr2-http-api.md §2.1).
        if (record.freed) return;
        record.delivered = true;
        _onOutcome(record, _handle(record, request));
      }),
    );
  }

  /// Runs the delivery of a loader result once the loader is done
  /// (`0x25004004`, `FUN_a02b57ee`; research/protocol/gr2-http-api.md
  /// §6.4), or of a timed `shoot/start` once its wait ends (§8.3), and
  /// sends the answer it gives. The firmware posts a load's delivery to
  /// the web API task and runs the timed wait inside it; the emulator runs
  /// the delivery as soon as [WebLoad.loaded] completes, outside the task
  /// \[design\]. The delivery runs even when the connection has gone, since
  /// it may release the transfer (`FUN_a02b57ee` looks only at the transfer
  /// counters); only the send is dropped then.
  void _whenLoaded(_Record record, WebLoad load) {
    final c = record.connection;
    void failed(Object error) {
      _emit(c, HttpdEventKind.fault, note: 'load threw: $error');
      if (!record.freed) _page(c, 500);
    }

    unawaited(
      load.loaded.then((deliver) {
        final WebAnswer answer;
        try {
          answer = deliver();
        } on Object catch (error) {
          failed(error);
          return;
        }
        _onOutcome(record, answer);
      }, onError: failed),
    );
  }

  /// Sends a handler's or a load delivery's [answer] on [record]'s
  /// connection: in the handler's turn of the web API task, or in the
  /// delivery (research/protocol/gr2-http-api.md §2.1). The firmware's
  /// handlers fill the record and post response-ready (`FUN_a02bcaee`,
  /// `FUN_a02bcd88`, `FUN_a02bcd4c`, `FUN_a02bce20`), and the response
  /// writer `FUN_a02bb31a` sends what the record holds.
  ///
  /// A close (`FUN_a02bce32`, `0x25104006`) ends the connection with
  /// nothing sent. A load is delivered later ([_whenLoaded]). A changes
  /// record is registered with its source (`FUN_a02b4ef8`). A live view
  /// stream is started; its frames are sent as they arrive ([_stream]).
  /// An unanswered record posts nothing. Once the connection has closed,
  /// nothing else happens.
  void _onOutcome(_Record record, WebAnswer answer) {
    if (answer is WebLoad) {
      _whenLoaded(record, answer);
      return;
    }
    if (record.freed) return;
    final c = record.connection;
    try {
      switch (answer) {
        // A load returned above; the pattern completes the switch.
        case WebNoAnswer() || WebLoad():
          break;
        case WebChanges():
          _startChanges(c, record, answer);
        case WebHangUp():
          _drop(c, 'closed by the web API');
        case WebLiveView():
          _transfer(c, () => _stream(c, record, answer));
        case WebMedia():
          _startMedia(c, record, answer);
        case WebJson():
          _sendJson(c, answer);
        case WebOptions():
          _sendOptions(c);
        case WebStatusPage(:final page):
          _page(c, page.status);
      }
    } on Object catch (error) {
      _emit(c, HttpdEventKind.fault, note: 'answer threw: $error');
      _drop(c, 'answer failed');
    }
  }

  /// One turn of the web API task: the handler.
  WebAnswer _handle(_Record record, WebRequest request) {
    try {
      return app.handle(request);
    } on Object catch (error) {
      // The firmware has no failing handler; the 500 page is what its
      // response writer sends for any status it does not know \[design\].
      _emit(
        record.connection,
        HttpdEventKind.fault,
        note: 'handler threw: $error',
      );
      return const WebStatusPage(WebPage.internalServerError);
    }
  }

  /// Frees the host info record of [c]'s web API request, if any, when
  /// [c] closes (`FUN_a02bad7e`, `FUN_a02bba3e`), and ends its
  /// notification source.
  ///
  /// The release of a request that reached the web API is message
  /// `0x25000103` (`FUN_a02b5790`), queued behind whatever the task already
  /// holds: requests queued before the close run before it.
  void _freeRecord(_Connection c) {
    final record = c.record;
    if (record == null || record.freed) return;
    _records[record.position] = null;
    record.freed = true;
    _release(record.cancelNotifications());
    if (record.delivered) {
      unawaited(_api.run(() => _notifyClosed(record)));
    }
  }

  void _notifyClosed(_Record record) {
    try {
      app.connectionClosed(record.position);
    } on Object catch (error) {
      _emitFault('connectionClosed threw: $error');
    }
  }

  /// Header block and text in one write: the firmware builds both in its
  /// 4,096-byte transmit buffer (`FUN_a02bb31a`). The text is a byte
  /// string, sent unchanged.
  void _sendJson(_Connection c, WebJson json) {
    final text = latin1.encode(json.text);
    final bytes = BytesBuilder(copy: false)
      ..add(
        apiHeader(
          contentLength: text.length,
          allowOrigin: app.allowOrigin,
          contentType: 'application/json',
        ),
      )
      ..add(text);
    final length = bytes.length;
    _then(c, _send(c, bytes.takeBytes()), () {
      _answered(c, length, 'json');
      _finish(c);
    });
  }

  void _sendOptions(_Connection c) {
    final bytes = optionsAnswer(app.allowOrigin);
    _then(c, _send(c, bytes), () {
      _answered(c, bytes.length, 'options');
      _finish(c);
    });
  }

  void _answered(_Connection c, int bytes, String note) => _emit(
    c,
    HttpdEventKind.answer,
    statusLine: statusLine(200),
    bytesOut: bytes,
    note: note,
  );

  /// An image or movie in pieces of [Gr2HttpdOptions.mediaPieceSize]
  /// (`FUN_a02bcd88`, `FUN_a02baf40`): the header block and the first
  /// piece, taken from what the loader that delivered the answer has
  /// already read ([WebMedia.first]), go out at once, in the delivery
  /// (`FUN_a02b57ee`); each further piece is read when the one before has
  /// been sent.
  void _startMedia(_Connection c, _Record record, WebMedia media) {
    final header = _mediaHeader(media);
    final first = media.first;
    final piece = Uint8List.sublistView(
      first,
      0,
      min(first.length, min(media.length, options.mediaPieceSize)),
    );
    unawaited(_send(c, header));
    final sent = _send(c, piece);
    _transfer(c, () async {
      if (!await sent || record.freed) return;
      await _sendMedia(
        c,
        record,
        media,
        from: piece.length,
        sent: header.length + piece.length,
      );
    });
  }

  Uint8List _mediaHeader(WebMedia media) => apiHeader(
    contentLength: media.length,
    allowOrigin: app.allowOrigin,
    contentType: media.type.contentType,
  );

  /// The pieces of [media] from [from] on, after [sent] bytes of header
  /// block and first piece: each one read when the one before has been
  /// sent, and sent as soon as it arrives. The firmware posts each load
  /// and its result through the web API task (`FUN_a02bd964`,
  /// `FUN_a02b57ee`); the emulator reads and sends outside the task
  /// \[design\], as it does live view frames ([_stream]).
  Future<void> _sendMedia(
    _Connection c,
    _Record record,
    WebMedia media, {
    required int from,
    required int sent,
  }) async {
    var offset = from;
    var total = sent;
    while (offset < media.length) {
      final want = min(options.mediaPieceSize, media.length - offset);
      final Uint8List data;
      try {
        data = await media.read(offset, want);
      } on WebMediaGone {
        // Loader -2: FUN_a02b57ee releases the transfer and asks for the
        // 404 page (FUN_a02bce20); the response writer returns -20 for it
        // whatever was sent, and FUN_a02c3682 sends the page and closes.
        if (record.freed) return;
        media.onReadFailed?.call();
        _page(c, WebPage.notFound.status);
        return;
      } on Object catch (error) {
        // Loader -1: FUN_a02b57ee releases the transfer, then closes
        // through FUN_a02bce32.
        if (record.freed) return;
        _emit(c, HttpdEventKind.fault, note: 'media read threw: $error');
        media.onReadFailed?.call();
        _drop(c, 'media read failed');
        return;
      }
      if (record.freed) return;
      if (data.isEmpty) {
        // FUN_a02b57ee releases the transfer, then closes through
        // FUN_a02bce32.
        media.onReadFailed?.call();
        _drop(c, 'media read failed');
        return;
      }
      if (!await _send(c, data) || record.freed) return;
      total += data.length;
      offset += data.length;
    }
    _answered(c, total, 'media');
    _finish(c);
  }

  /// The live view stream (research/protocol/gr2-http-api.md §8.5;
  /// `FUN_a02bb31a` type 3, `FUN_a02baf40`): the header block with the
  /// first delimiter, then each JPEG followed by the 53-byte delimiter and
  /// part header. The firmware takes each frame inside the web API task:
  /// the first in the handler (`FUN_a02b5152`), each later one in the sent
  /// callback `FUN_a02b5684` with its `maxfps` sleep (`FUN_a02bf7e0`). The
  /// emulator waits for each frame outside the task, so a frame wait holds
  /// no request, delivery, release, notification or stop \[design\]: the
  /// first once the handler has answered, each later one once the frame
  /// before has been sent. Each frame is sent as soon as it arrives. A
  /// missing frame closes the connection with no closing delimiter. A
  /// first frame that throws gets the 500 page, as a handler that throws
  /// does; a later one closes the connection \[design\].
  Future<void> _stream(_Connection c, _Record record, WebLiveView view) async {
    var header = true;
    while (true) {
      Uint8List? frame;
      var threw = false;
      try {
        frame = await view.nextFrame();
      } on Object catch (error) {
        threw = true;
        _emit(c, HttpdEventKind.fault, note: 'live view threw: $error');
      }
      if (record.freed) return;
      if (threw && header) {
        _page(c, 500);
        return;
      }
      if (frame == null || frame.isEmpty) {
        // FUN_a02b5152 and FUN_a02b5684 close through FUN_a02bce32.
        _drop(c, 'no live view frame');
        return;
      }
      if (!await _sendFrame(c, frame, header: header) || record.freed) return;
      header = false;
    }
  }

  /// Queues [frame] and its trailer, after the header block when [header],
  /// and returns the wait for the socket.
  Future<bool> _sendFrame(
    _Connection c,
    Uint8List frame, {
    required bool header,
  }) {
    final bytes = BytesBuilder(copy: false);
    if (header) {
      final block = liveViewHeader();
      bytes.add(block);
      _emit(
        c,
        HttpdEventKind.answer,
        statusLine: statusLine(200),
        bytesOut: block.length,
        note: 'live view',
      );
    }
    bytes
      ..add(frame)
      ..add(_liveViewTrailer);
    return _send(c, bytes.takeBytes());
  }

  static final Uint8List _liveViewTrailer = latin1.encode(liveViewTrailer);

  /// Change notifications (research/protocol/gr2-http-api.md §10;
  /// `FUN_a02c1584`): each message is one unmasked text frame, sent with
  /// one `send` whose result nobody checks.
  ///
  /// Registering sends nothing. Each notification is sent when its source
  /// publishes it, without a turn of the web API task \[design\]: the
  /// firmware posts it to that task (research/protocol/gr2-http-api.md
  /// §10). The receive step looks for a Close frame (`FUN_a02bb072`
  /// state 4).
  void _startChanges(_Connection c, _Record record, WebChanges changes) {
    _enter(c, _Mode.changes);
    _emit(c, HttpdEventKind.answer, note: 'changes');
    record.notifications = changes.messages.listen(
      (message) => _notify(record, message),
      // A failing source closes its connection \[design\].
      onError: (Object error) {
        _emit(c, HttpdEventKind.fault, note: 'changes threw: $error');
        _drop(c, 'notification source failed');
      },
    );
  }

  /// Sends [message] as one frame on [record]'s connection
  /// (`FUN_a02bcc08`, `FUN_a02bcbbc`, `FUN_a02bb31a` type 9): nothing for
  /// a text over 100 bytes (`FUN_a02c1584`).
  void _notify(_Record record, String message) {
    if (record.freed) return;
    final frame = webSocketFrame(latin1.encode(message));
    if (frame != null) _sendNotification(record.connection, frame);
  }

  /// One notification [frame], written once without awaiting backpressure.
  /// `FUN_a02c1584` ignores a short write and returns -14 when the send
  /// fails or would block, which its caller `FUN_a02bb31a` drops. On a
  /// socket already failed ([_onLost]) the result would go unseen as well.
  void _sendNotification(_Connection c, Uint8List frame) {
    if (c.dead) return;
    try {
      c.bytesOut += socketWrite(c.socket, frame, 0, frame.length);
    } on SocketException {
      _onLost(c, 'notification send failed');
    }
  }

  void _emitFault(String note) {
    trace?.call(
      HttpdEvent(kind: HttpdEventKind.fault, socket: 0, remote: '', note: note),
    );
  }

  /// Runs a media or live view transfer outside the web API task, and
  /// drops the connection as soon as it throws, outside the task too
  /// \[design\].
  void _transfer(_Connection c, Future<void> Function() work) {
    final epoch = c.epoch;
    void fail(Object error) {
      if (c.epoch != epoch) return;
      _emit(c, HttpdEventKind.fault, note: 'transfer threw: $error');
      _drop(c, 'transfer failed');
    }

    unawaited(Future<void>.sync(work).catchError(fail));
  }

  void _emit(
    _Connection c,
    HttpdEventKind kind, {
    String method = '',
    String uri = '',
    String statusLine = '',
    int bytesIn = 0,
    int bytesOut = 0,
    String note = '',
  }) {
    trace?.call(
      HttpdEvent(
        kind: kind,
        socket: c.serial,
        remote: c.remote,
        method: method,
        uri: uri,
        statusLine: statusLine,
        bytesIn: bytesIn,
        bytesOut: bytesOut,
        note: note,
      ),
    );
  }
}
