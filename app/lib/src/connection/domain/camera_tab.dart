/// The tabs of the camera's pages, opened over the Cameras screen.
enum CameraTab {
  /// Photos on the camera; needs its Wi-Fi.
  library,

  /// Remote over Bluetooth, or live view over Wi-Fi.
  shoot,

  /// The camera's Image Control Custom slots and the saved looks, to load
  /// into them; over Bluetooth. Only on a camera with
  /// `CameraFeature.lookSlots` (`ConnectionController.tabs`).
  looks,
}
