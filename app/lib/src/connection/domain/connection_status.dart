enum ConnectionStatus {
  /// No session (never connected, or ended by switching or forgetting the
  /// camera).
  offline,

  /// `ConnectionController.step` says which link is being set up.
  connecting,

  /// Linked over Bluetooth; the camera's Wi-Fi is not in use.
  bluetooth,

  /// The camera's Wi-Fi is up and verified.
  connected,

  /// The Bluetooth link could not be made, or was lost for good.
  failed,
}

/// The two links of a connection, in the order they come up.
enum ConnectStep { bluetooth, wifi }
