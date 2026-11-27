/// The choices the firmware evidence leaves open in the text layer.
library;

/// One switch per behaviour of the text layer that the decompiled firmware
/// does not settle and a client could notice. Each default is what the
/// reading of the code suggests.
final class WireOptions {
  /// Keeps the sign supplied to the firmware's `/info` writer.
  const new({this.infoTvKeepsMinusSign = true});

  /// Whether `tv` in a `/info` answer keeps a minus sign for exposures
  /// longer than a second (`-30.1` for 30 s). Exactly 1 s is stored as +10
  /// and always prints `1.1`.
  ///
  /// \[unknown\] The `/info` builder `FUN_a02bd418` prints the negative
  /// number as it is (`0xa02bd71e` to `0xa02bd7d8`), unlike the formatter of
  /// `tvList` (`FUN_a03132f8`), which negates first. Whether the value the
  /// picture loader hands it is negative on a real camera was not settled
  /// (research/protocol/gr2-http-api.md §6.5, §12 item 7). The default
  /// follows the code as read.
  final bool infoTvKeepsMinusSign;
}
