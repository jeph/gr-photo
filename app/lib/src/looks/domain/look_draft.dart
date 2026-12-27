import 'package:flutter/foundation.dart';
import 'package:gr_camera/gr_camera.dart';
import 'package:grphoto/src/looks/domain/looks_model.dart';
import 'package:grphoto/src/looks/domain/looks_store.dart';
import 'package:grphoto/src/looks/domain/saved_look.dart';

/// What the look editor starts from.
@immutable
final class LookToEdit {
  /// A look that is not in the library yet.
  const new unsaved({required this.name, required this.look})
    : saved = null,
      slot = null,
      source = null;

  /// [look] is what [saved] holds.
  new saved(SavedLook this.saved, this.look)
    : name = saved.name,
      slot = null,
      source = null;

  const new _inSlot({
    required this.name,
    required this.look,
    required this.saved,
    required this.slot,
    required this.source,
  });

  /// What [slot] of [model]'s camera holds, to load back into it. [slotName]
  /// is where the look came from, should it be saved
  /// ([SavedLook.source]). Null when the slot does not hold a look.
  static LookToEdit? inSlot(
    LooksModel model,
    LookSlot slot, {
    required String slotName,
  }) {
    final look = slot.look;
    if (look == null) return null;
    final saved = model.savedLookIn(slot);
    return LookToEdit._inSlot(
      name: model.nameOf(slot),
      look: look,
      saved: saved,
      slot: slot.number,
      source: saved == null ? slotName : null,
    );
  }

  final String name;
  final Look look;

  /// The library entry to change; null adds one.
  final SavedLook? saved;

  /// The Custom slot (1–3) the look was opened from; null when it was not
  /// opened from one.
  final int? slot;

  /// [SavedLook.source] of the look once it is saved.
  final String? source;
}

/// A look while it is edited: its base image, values and name, and whether
/// they are saved.
final class LookDraft extends ChangeNotifier {
  new(this._model, LookToEdit start)
    : _startLook = start.look,
      _startName = start.name,
      _look = start.look,
      _name = start.name,
      _saved = start.saved,
      _source = start.source,
      slot = start.slot;

  LooksModel _model;

  /// The page the look is edited on. The desktop window's stays open when
  /// another camera is chosen, and gets that camera's.
  LooksModel get model => _model;
  set model(LooksModel model) {
    if (identical(model, _model)) return;
    _model = model;
    notifyListeners();
  }

  /// What the look was when it was opened or last saved.
  Look _startLook;
  String _startName;

  /// [LookToEdit.slot].
  final int? slot;

  final String? _source;
  Look _look;
  String _name;
  SavedLook? _saved;
  bool _disposed = false;

  Look get look => _look;

  String get name => _name;

  /// The library entry the look was opened from or last saved as.
  SavedLook? get saved => _saved;

  /// The look differs from its saved version, or has none.
  bool get unsaved {
    final saved = _saved;
    return saved == null ||
        saved.name != _name ||
        saved.settings != _look.settings;
  }

  /// Leaving would lose something the user did: unlike [unsaved], not so for
  /// a new look or a slot's that nobody has touched.
  bool get changed =>
      _name != _startName || _look.settings != _startLook.settings;

  List<LookBase> get bases => model.basesFor(_look);

  bool get canLoad => model.canLoad(_look);

  /// The page's camera does not offer the look's base image, so it cannot
  /// be loaded; false away from a camera.
  bool get notOffered => model.onCamera && !_look.offeredBy(model.body);

  void setBase(LookBase base) => _change(() => _look = _look.withBase(base));

  void setValue(LookParameter parameter, int value) =>
      _change(() => _look = _look.withValue(parameter, value));

  void rename(String name) => _change(() => _name = name);

  /// Stores the look as it is now under [name], as a new library entry or in
  /// place of [saved]. Throws as [LooksStore.add] and [LooksStore.update] do;
  /// the name stays changed then.
  Future<void> save(String name) async {
    rename(name);
    final look = _look;
    final data = look.toBytes();
    final SavedLook stored;
    if (_saved case final saved?) {
      stored = saved.copyWith(name: name, data: data);
      await model.store.update(stored);
    } else {
      stored = await model.store.add(name: name, data: data, source: _source);
    }
    _change(() {
      _saved = stored;
      _startLook = look;
      _startName = name;
    });
  }

  /// The editor can be gone by the time a save is on disk.
  void _change(VoidCallback change) {
    if (_disposed) return;
    change();
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
