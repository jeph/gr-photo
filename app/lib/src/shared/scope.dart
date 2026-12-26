import 'package:flutter/widgets.dart';

/// Hands [value], one of the app's models or ports, to the widgets under
/// it. The root installs one for each, above the Navigator, so dialogs and
/// pushed routes find them too.
class Provided<T> extends InheritedWidget {
  const new({required this.value, required super.child, super.key});

  final T value;

  /// The [T] installed above [context], under exactly that type. Does not
  /// subscribe [context] to anything: a widget listens to the model itself.
  /// So it may be called in `initState`, but not in `dispose`.
  static T of<T>(BuildContext context) {
    final provided = context.getInheritedWidgetOfExactType<Provided<T>>();
    assert(provided != null, 'No Provided<$T> above $context');
    return provided!.value;
  }

  @override
  bool updateShouldNotify(Provided<T> oldWidget) => value != oldWidget.value;
}
