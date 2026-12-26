import 'package:gr_camera/gr_camera.dart';

/// Self-timer choices of the Shoot screen.
enum ShootTimer {
  off(null),
  twoSeconds(Duration(seconds: 2)),
  tenSeconds(Duration(seconds: 10));

  new(this.delay);

  /// Null for [off].
  final Duration? delay;
}

/// Drive modes without their self-timer, in the camera's menu order. The
/// camera combines each with a timer into one Drive Mode value (BLE
/// `B29E6DE3`, ble.md); [continuous] has no timed variant.
enum ShootDrive {
  single,
  continuous,
  bracket,
  multipleExposure,
  interval,
  intervalComposite;

  bool get hasTimer => this != continuous;

  /// The Drive Mode value for this drive with [timer]; [timer] is ignored
  /// for [continuous].
  BleDriveMode withTimer(ShootTimer timer) {
    final (off, ten, two) = switch (this) {
      single => (
        BleDriveMode.single,
        BleDriveMode.selfTimer10s,
        BleDriveMode.selfTimer2s,
      ),
      continuous => (
        BleDriveMode.continuous,
        BleDriveMode.continuous,
        BleDriveMode.continuous,
      ),
      bracket => (
        BleDriveMode.bracket,
        BleDriveMode.bracketSelfTimer10s,
        BleDriveMode.bracketSelfTimer2s,
      ),
      multipleExposure => (
        BleDriveMode.multipleExposure,
        BleDriveMode.multipleExposureSelfTimer10s,
        BleDriveMode.multipleExposureSelfTimer2s,
      ),
      interval => (
        BleDriveMode.interval,
        BleDriveMode.intervalSelfTimer10s,
        BleDriveMode.intervalSelfTimer2s,
      ),
      intervalComposite => (
        BleDriveMode.intervalComposite,
        BleDriveMode.intervalCompositeSelfTimer10s,
        BleDriveMode.intervalCompositeSelfTimer2s,
      ),
    };
    return switch (timer) {
      ShootTimer.off => off,
      ShootTimer.tenSeconds => ten,
      ShootTimer.twoSeconds => two,
    };
  }

  /// Splits a Drive Mode value; null for values outside the GR III/IV
  /// table (0-15), which other models use.
  static (ShootDrive, ShootTimer)? split(BleDriveMode? mode) {
    if (mode == null) return null;
    for (final drive in values) {
      for (final timer in ShootTimer.values) {
        if (drive.withTimer(timer) == mode) return (drive, timer);
      }
    }
    return null;
  }
}
