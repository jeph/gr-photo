/// The camera layer of GR Photo: the only code that talks to Ricoh GR cameras
/// or to the phone's Bluetooth, Wi-Fi and location service on their behalf.
/// Every exchange is reported to the environment's `TraceSink`.
///
/// The app builds one [GrCameraEnvironment] and creates sessions, pairing
/// runs and scanners from it; it never touches protocol objects itself.
library;

import 'package:gr_camera/gr_camera.dart' show GrCameraEnvironment;
import 'package:gr_camera/src/environment.dart' show GrCameraEnvironment;

export 'package:gr_protocol/gr_protocol.dart'
    show
        BleAdapterState,
        BleCaptureStatus,
        BleDriveMode,
        BleEnumValue,
        BleErrorCode,
        BleException,
        BleExposureMode,
        BleShootingMode,
        BleUserMode,
        ComputerNetwork,
        GrApiException,
        GrBatteryChange,
        GrCameraChange,
        GrCameraDirectChange,
        GrCameraOrientation,
        GrCaptureChange,
        GrChangeEvent,
        GrHttpException,
        GrImageSize,
        GrLensChange,
        GrModel,
        GrOrientationChange,
        GrPairedCamera,
        GrPairingException,
        GrPairingFailure,
        GrPairingStage,
        GrPhotoLocation,
        GrPhotoPath,
        GrProps,
        GrSessionEvent,
        GrSessionException,
        GrSessionOptions,
        GrSessionPhase,
        GrSetting,
        GrStorageChange,
        GrStorageId,
        GrStorageInfo,
        GrTransferChange,
        GrUnknownChange,
        GrUnparsedChange,
        JpegDimensions,
        LiveViewFrame,
        LocationAccess,
        LocationFix,
        LocationPermission,
        LocationRunException,
        LocationRunNotice,
        LocationRunRefusal,
        LocationSettingsPage,
        PhoneLocation,
        TraceChannel,
        TraceDirection,
        TraceEvent,
        TraceSink,
        WifiUnavailable,
        stripRicohPrefix;

export 'src/camera_features.dart' show CameraBody, CameraFeature;
export 'src/environment.dart' show GrCameraEnvironment, devicePhoneLocation;
export 'src/geotag/geotagging.dart'
    show CameraGeotagging, GeotagSettings, GeotagStatus;
export 'src/guarded_pairing.dart'
    show
        GuardedPairingException,
        GuardedPairingFailure,
        GuardedPairingRun,
        GuardedPairingStage,
        LeftoverPairingSetting;
export 'src/library/camera_file.dart' show CameraFile, FileInfo;
export 'src/library/camera_images.dart'
    show CameraImages, ImageRequest, NotAnImageException;
export 'src/library/camera_library.dart'
    show
        CameraLibrary,
        CameraListing,
        NoImageControl,
        TransferConnectionLost,
        TransferCutOff,
        TransferFailure,
        TransferHttpStatus,
        TransferOtherError,
        TransferRefused,
        TransferStalled,
        TransferWriteFailed,
        isConnectionError;
export 'src/library/disk_budget.dart' show CacheHold;
export 'src/library/listing_cache.dart'
    show CachedListing, readCachedListing, writeCachedListing;
export 'src/library/movie_cache.dart'
    show MovieCache, MovieDownload, MovieDownloadCancelled;
export 'src/library/request_queue.dart'
    show
        QueuedRequest,
        RequestCancelled,
        RequestQueue,
        RequestSignal,
        RequestTicket,
        SharedRequests;
export 'src/looks/camera_looks.dart'
    show
        CameraLooks,
        LookNotOffered,
        LookSlot,
        cameraLookName,
        lookNameMaxLength;
export 'src/looks/image_control.dart'
    show
        LookChoice,
        LookRange,
        LookValueKind,
        lookBases,
        lookBasesWith,
        lookChoices,
        lookParameters,
        lookRange;
export 'src/looks/look.dart' show Look, LookBase, LookParameter, LookSettings;
export 'src/looks/render/look_renderer.dart'
    show
        LookLut,
        LookRenderer,
        LookRerender,
        LookSourceFit,
        LookTransform,
        lookRendererFor;
export 'src/nearby.dart' show NearbyCamera, NearbyScanner;
export 'src/pairing.dart' show PairingRun, pairedDeviceName;
export 'src/platform/background_time.dart' show BackgroundTime;
export 'src/presence.dart' show CameraSighting, PresenceScanner;
export 'src/session.dart' show CameraSession, WifiConsent, WifiStopReason;
export 'src/shoot/live_view.dart' show CameraLiveView, FocusMark, FocusState;
export 'src/shoot/remote.dart' show CameraRemote;
export 'src/status.dart' show CameraStatus, CameraStorage, CameraStorageKind;
export 'src/wifi_setup.dart'
    show WifiCameraSetup, WifiSetupException, WifiSetupFailure, WifiSetupStage;
