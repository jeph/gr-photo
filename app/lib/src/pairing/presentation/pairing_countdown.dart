import 'dart:async';

import 'package:clock/clock.dart';
import 'package:material_ui/material_ui.dart';

/// Builds with the whole seconds left until [until], rebuilding each
/// second; null once it passed (or when there is no [until]).
class PairingCountdown extends StatefulWidget {
  const new({required this.until, required this.builder, super.key});

  final DateTime? until;
  final Widget Function(BuildContext context, int? secondsLeft) builder;

  @override
  State<PairingCountdown> createState() => _PairingCountdownState();
}

class _PairingCountdownState extends State<PairingCountdown> {
  Timer? _tick;

  Duration? get _left {
    final until = widget.until;
    if (until == null) return null;
    final left = until.difference(clock.now());
    return left > Duration.zero ? left : null;
  }

  @override
  void initState() {
    super.initState();
    _schedule();
  }

  @override
  void didUpdateWidget(PairingCountdown oldWidget) {
    super.didUpdateWidget(oldWidget);
    _schedule();
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  void _schedule() {
    _tick?.cancel();
    _tick = null;
    final left = _left;
    if (left == null) return;
    final ms = left.inMilliseconds % 1000;
    _tick = Timer(Duration(milliseconds: ms == 0 ? 1000 : ms), () {
      if (!mounted) return;
      setState(_schedule);
    });
  }

  @override
  Widget build(BuildContext context) {
    final left = _left;
    final seconds = left == null ? null : (left.inMilliseconds / 1000).ceil();
    return widget.builder(context, seconds);
  }
}
