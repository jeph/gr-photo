import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:gr_camera/gr_camera.dart';
import 'package:grphoto/src/connection/domain/camera_error_code.dart';
import 'package:grphoto/src/connection/domain/connection_controller.dart';
import 'package:grphoto/src/looks/domain/looks_store.dart';
import 'package:grphoto/src/looks/domain/saved_look.dart';

enum SlotsState {
  /// Waiting for the Bluetooth link, or for the Looks tab to show; always,
  /// away from a camera.
  idle,

  /// Turning the camera on and reading C1–C3.
  reading,

  /// [LooksModel.slots] holds what the camera reported.
  ready,

  /// Turning the camera on or reading the slots failed.
  failed,

  /// The camera's model has the Custom slots from a firmware version newer
  /// than the one it runs ([LooksModel.slotsFirmware]).
  needsFirmware,
}

/// A look the camera did not take, for a toast.
final class LoadRefusal {
  const new(this.slot, this.code);

  /// The slot (1–3) the look was meant for.
  final int slot;

  /// The error's technical code ([cameraErrorCode]); null when it has none.
  final String? code;
}

/// A Looks page's state: the user's saved looks ([LooksStore]) and, on a
/// camera's page, the camera's Custom slots C1–C3 for this visit, matched
/// against them.
///
/// Showing a camera's page turns the camera on when it is off ([turnsOn]),
/// because a camera that is off does not serve its slots \[inferred\], and
/// leaves one that is on in the mode it is in (`CameraLooks.wake`); then
/// C1–C3 are read, once per visit.
final class LooksModel extends ChangeNotifier {
  /// The Looks page of [connection]'s camera, which has Custom slots
  /// ([CameraFeature.lookSlots], `ConnectionController.tabs`).
  factory camera({
    required ConnectionController connection,
    required LooksStore store,
    bool turnsOn = true,
  }) => LooksModel._(connection, store, turnsOn: turnsOn);

  /// The looks saved on the phone, away from any camera: nothing to load
  /// them into.
  factory phone({required LooksStore store}) =>
      LooksModel._(null, store, turnsOn: false);

  new _(this.connection, this.store, {required this._turnsOn}) {
    connection?.addListener(_sync);
    store.addListener(_onChange);
    _sync();
  }

  /// Null on the phone's page.
  final ConnectionController? connection;
  final LooksStore store;

  final _refusals = StreamController<LoadRefusal>.broadcast();

  CameraSession? _session;
  CameraLooks? _looks;
  bool _turnsOn;
  bool _visible = false;
  bool _disposed = false;
  int _run = 0;
  SlotsState _state = SlotsState.idle;
  String? _failureCode;
  int? _loading;

  Stream<LoadRefusal> get refusals => _refusals.stream;

  bool get onCamera => connection != null;

  /// A camera's page is shown only for a model with Custom slots
  /// (`ConnectionController.tabs`); one on a firmware without them waits
  /// for an update.
  SlotsState get state =>
      !onCamera || body.supports(CameraFeature.lookSlots) || _firmwareToCome
      ? _state
      : SlotsState.needsFirmware;

  /// A saved camera's firmware may be known only once it is linked.
  bool get _firmwareToCome =>
      body.firmware == null && !(connection?.canWake ?? false);

  /// The firmware version the camera needs for its slots; null when no
  /// version of its model has them.
  String? get slotsFirmware => body.minimumFirmware(CameraFeature.lookSlots);

  /// The technical code of the last failure to read the slots.
  String? get failureCode => _failureCode;

  /// What C1–C3 hold; null until read on this connection.
  List<LookSlot>? get slots => _looks?.slots;

  /// The slots cannot be shown, for the camera's firmware or because reading
  /// them failed ([state]).
  bool get slotsUnavailable =>
      state == SlotsState.needsFirmware ||
      (state == SlotsState.failed && slots == null);

  /// The slot (1–3) a load is being written to.
  int? get loading => _loading;

  /// The camera's model and firmware, for the slots and base images it
  /// offers ([ConnectionController.body]); unknown away from a camera.
  CameraBody get body => connection?.body ?? CameraBody.unknown;

  /// A look the camera produced, whose header a new look copies
  /// (`Look.onBase`): a slot's look, else a saved look's; null when there
  /// is neither.
  Look? get template {
    for (final s in slots ?? const <LookSlot>[]) {
      if (s.look case final look?) return look;
    }
    for (final saved in store.looks) {
      if (saved.look case final look?) return look;
    }
    return null;
  }

  /// The base images [look] can be given in the editor: the camera's
  /// ([lookBases]) on its page, else those of the bodies that offer the
  /// look's own base ([lookBasesWith]).
  List<LookBase> basesFor(Look look) =>
      onCamera ? lookBases(body) : lookBasesWith(look.base);

  /// Whether [look] can be loaded into a slot now: on the camera's page,
  /// with its slots read, no other load running and a base the camera
  /// offers.
  bool canLoad(Look look) =>
      onCamera &&
      look.offeredBy(body) &&
      state == SlotsState.ready &&
      _loading == null;

  /// Turns a camera that is off on to read its slots. Without it only those
  /// of a camera that is on are read.
  bool get turnsOn => _turnsOn;
  set turnsOn(bool value) {
    if (_turnsOn == value) return;
    _turnsOn = value;
    _sync();
  }

  /// Whether the Looks tab is showing. Showing it reads C1–C3 (once per
  /// visit).
  bool get visible => _visible;
  set visible(bool value) {
    if (_visible == value) return;
    _visible = value;
    if (value) _state = SlotsState.idle;
    _sync();
  }

  void retry() {
    if (_state != SlotsState.failed) return;
    _state = SlotsState.idle;
    _sync();
  }

  /// The saved look [slot] holds: one with the same settings
  /// ([LookSettings]). A library from before saved looks had to differ can
  /// hold several; the one under the slot's name comes first, then the one
  /// the camera has under that name ([cameraLookName]).
  SavedLook? savedLookIn(LookSlot slot) {
    final inSlot = slot.look?.settings;
    if (inSlot == null) return null;
    SavedLook? same;
    SavedLook? renamed;
    for (final saved in store.looks) {
      if (saved.settings != inSlot) continue;
      if (saved.name == slot.name) return saved;
      if (_isCameraNameOf(saved, slot)) renamed ??= saved;
      same ??= saved;
    }
    return renamed ?? same;
  }

  /// What the look in [slot] is called on the phone: the name of the saved
  /// look it holds when the slot's name is what the camera got for that
  /// ([cameraLookName]), else the slot's name.
  String nameOf(LookSlot slot) {
    final saved = savedLookIn(slot);
    return saved != null && _isCameraNameOf(saved, slot)
        ? saved.name
        : slot.name;
  }

  static bool _isCameraNameOf(SavedLook saved, LookSlot slot) {
    final base = saved.look?.base;
    return base != null && cameraLookName(saved.name, base) == slot.name;
  }

  /// The slots (1–3) holding [look]; none away from a camera.
  List<int> slotsHolding(SavedLook look) => [
    for (final s in slots ?? const <LookSlot>[])
      if (savedLookIn(s)?.id == look.id) s.number,
  ];

  /// Loads [look] into slot [number] under [name]. A refusal goes to
  /// [refusals]; returns whether the camera took it.
  Future<bool> load(
    int number, {
    required String name,
    required Look look,
  }) async {
    final looks = _looks;
    if (looks == null || _loading != null) return false;
    _loading = number;
    notifyListeners();
    try {
      await looks.load(number, name: name, look: look);
      return true;
    } on Object catch (e) {
      if (!_disposed) _refusals.add(LoadRefusal(number, cameraErrorCode(e)));
      return false;
    } finally {
      _loading = null;
      _onChange();
    }
  }

  void _sync() {
    final connection = this.connection;
    if (_disposed || connection == null) return;
    final session = connection.cameraSession;
    if (!identical(session, _session)) _attach(session);
    final looks = _looks;
    if (_visible &&
        looks != null &&
        connection.canWake &&
        (_turnsOn || connection.isAwake) &&
        state == SlotsState.idle) {
      unawaited(_read(looks));
    }
    notifyListeners();
  }

  /// A new session (or none): the slots read on the last one are gone.
  void _attach(CameraSession? session) {
    _session = session;
    _run++;
    _looks?.removeListener(_onChange);
    _looks = session?.looks;
    _looks?.addListener(_onChange);
    _state = SlotsState.idle;
    _failureCode = null;
  }

  Future<void> _read(CameraLooks looks) async {
    final run = ++_run;
    _state = SlotsState.reading;
    _failureCode = null;
    notifyListeners();
    try {
      await looks.wake();
      await looks.readSlots();
    } on Object catch (e) {
      if (_disposed || run != _run) return;
      _state = SlotsState.failed;
      _failureCode = cameraErrorCode(e);
      notifyListeners();
      return;
    }
    if (_disposed || run != _run) return;
    _state = SlotsState.ready;
    notifyListeners();
  }

  void _onChange() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    connection?.removeListener(_sync);
    store.removeListener(_onChange);
    _looks?.removeListener(_onChange);
    unawaited(_refusals.close());
    super.dispose();
  }
}
