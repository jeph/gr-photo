/// Something the camera tells the web API's handler task, which turns it
/// into a line on the change WebSocket
/// (`research/protocol/gr2-http-api.md` §10; message table `0xa0339200`).
sealed class ChangeEvent {
  const new();
}

/// `storage` (message `0x25004005`): a storage operation completed. The
/// still writer reports both success and failure through `0x22000101`
/// and `FUN_a02a8146`; `FUN_a02979da` case 0x19 finalizes it through
/// `FUN_a029e2d6`, then posts the notification regardless of success.
/// The web layer sets `captured` even without a changes client
/// (`FUN_a02b570c`; `research/protocol/gr2-http-api.md` §10).
final class StorageChange extends ChangeEvent {
  /// A completion, written or failed; the firmware's message carries no
  /// payload.
  const new();
}

/// `camera` (message `0x25004006`). `PROPID_3A_STATUS` has descriptor
/// message `0x20e`, which the ordinary setter posts or accumulates only
/// on a changed value. The backend maps it to `FUN_a02979da` case 0x53;
/// the complete routing/subscription/locked-flush path from the capture
/// writes to that backend remains untraced. The emulator triggers it on
/// those property changes \[inferred\]. The change poller independently
/// sends it when a watched setting changes. The event carries no focus
/// flags: the line holds the evaluated focus flags the web task samples
/// when it writes it, and worker order does not guarantee a separate
/// delivered line per transition (`FUN_a02a8978`;
/// `research/protocol/gr2-http-api.md` §10).
final class CameraChange extends ChangeEvent {
  /// A change of the focus state or a watched setting.
  const new();
}

/// `orientation` (message `0x25004008`) with the EXIF number of the new
/// `PROPID_ORIENTATION` (`FUN_a02b5738`).
final class OrientationChange extends ChangeEvent {
  /// A change to EXIF orientation [ori].
  const new(this.ori);

  /// 1, 6, 3 or 8.
  final int ori;
}

/// `battery` (message `0x25004007`); the line has no value.
final class BatteryChange extends ChangeEvent {
  /// The battery level changed.
  const new();
}
