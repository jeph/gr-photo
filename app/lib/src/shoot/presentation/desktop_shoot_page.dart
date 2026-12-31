import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:gr_camera/gr_camera.dart';
import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/connection/domain/connect_failure.dart';
import 'package:grphoto/src/connection/domain/connection_controller.dart';
import 'package:grphoto/src/connection/domain/connection_status.dart';
import 'package:grphoto/src/connection/presentation/camera_pill.dart'
    show formatBattery;
import 'package:grphoto/src/connection/presentation/desktop_not_connected.dart';
import 'package:grphoto/src/connection/presentation/storage_counts.dart';
import 'package:grphoto/src/library/domain/shot.dart';
import 'package:grphoto/src/library/presentation/library_context.dart';
import 'package:grphoto/src/library/presentation/shot_cell.dart';
import 'package:grphoto/src/library/presentation/shot_format_label.dart';
import 'package:grphoto/src/navigation/domain/desktop_navigation.dart';
import 'package:grphoto/src/settings/domain/settings.dart';
import 'package:grphoto/src/shared/scope.dart';
import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:grphoto/src/shared/widgets/desktop_button.dart';
import 'package:grphoto/src/shared/widgets/desktop_card.dart';
import 'package:grphoto/src/shared/widgets/desktop_menu.dart';
import 'package:grphoto/src/shared/widgets/desktop_pressable.dart';
import 'package:grphoto/src/shared/widgets/desktop_scaffold.dart';
import 'package:grphoto/src/shared/widgets/desktop_segmented.dart';
import 'package:grphoto/src/shared/widgets/desktop_shortcuts.dart';
import 'package:grphoto/src/shared/window/desktop_layout.dart';
import 'package:grphoto/src/shoot/domain/live_view_controller.dart';
import 'package:grphoto/src/shoot/domain/shoot_drive.dart';
import 'package:grphoto/src/shoot/domain/shoot_model.dart';
import 'package:grphoto/src/shoot/presentation/desktop_setting_stepper.dart';
import 'package:grphoto/src/shoot/presentation/live_picture.dart';
import 'package:grphoto/src/shoot/presentation/shoot_actions.dart';
import 'package:grphoto/src/shoot/presentation/shoot_format.dart';
import 'package:grphoto/src/shoot/presentation/shoot_widgets.dart';
import 'package:material_ui/material_ui.dart';

/// Shoot in the desktop window: Remote over Bluetooth, or live view with its
/// controls beside the picture.
///
/// Space is the shutter, except while the keyboard has moved the focus to
/// another control, which Space presses then. A click anywhere on the page
/// takes the focus off that control, so Space is the shutter again.
///
/// The page's model lasts as long as the window, so each time the page is
/// shown counts as a visit, which turns the camera on.
class DesktopShootPage extends StatefulWidget {
  const new({super.key});

  @override
  State<DesktopShootPage> createState() => _DesktopShootPageState();
}

class _DesktopShootPageState extends State<DesktopShootPage> {
  late final DesktopNavigation _navigation = Provided.of(context);
  late final ConnectionController _connection = Provided.of(context);
  late final ShootModel _model = ShootModel(
    connection: _connection,
    settings: Provided.of(context),
    idle: Provided.of(context),
  );

  /// The second entry takes a Space held down, which the Mac would otherwise
  /// answer with its alert sound.
  late final Map<ShortcutActivator, VoidCallback> _keys = {
    const SingleActivator(LogicalKeyboardKey.space, includeRepeats: false):
        _model.shutterKeyPressed,
    const SingleActivator(LogicalKeyboardKey.space): () {},
  };

  @override
  void initState() {
    super.initState();
    // At once, not with the next frame: live view has to stop before the
    // connection hears that nothing needs the camera's Wi-Fi.
    _navigation.addListener(_onNavigation);
    _onNavigation();
  }

  void _onNavigation() {
    final shown = _navigation.page == DesktopPage.shoot;
    if (shown && !_model.visible) _model.turnOn();
    _model.visible = shown;
  }

  @override
  void dispose() {
    _navigation.removeListener(_onNavigation);
    _model.dispose();
    super.dispose();
  }

  /// Live view says itself that joining the Wi-Fi failed.
  bool get _notConnected {
    final failure = _connection.failure;
    if (_connection.status == ConnectionStatus.bluetooth &&
        failure != null &&
        failure.kind != ConnectFailureKind.wifiDeclined) {
      return false;
    }
    return _connection.needsConnect(wifi: _model.liveView.wanted);
  }

  void _setMode(ShootMode mode) {
    _model.mode = mode;
    // As choosing the page does, after its Wi-Fi was left.
    if (mode == ShootMode.liveView &&
        _connection.status == ConnectionStatus.bluetooth) {
      _navigation.show(DesktopPage.shoot);
    }
  }

  void _connect() {
    if (!_model.supportsRemote) return _navigation.connect();
    _navigation.show(DesktopPage.shoot);
    _model.joinWifi();
  }

  void _leaveControl() {
    final focus = FocusManager.instance.primaryFocus;
    // A scope has the focus when no control has. Without it the window would
    // have none for Tab to start from.
    if (focus is! FocusScopeNode) focus?.unfocus();
  }

  @override
  Widget build(BuildContext context) => ShootRefusalToasts(
    model: _model,
    child: DesktopShortcuts(
      bindings: _keys,
      child: Listener(
        onPointerDown: (_) => _leaveControl(),
        child: ListenableBuilder(
          listenable: Listenable.merge([_model, _model.liveView, _connection]),
          builder: (context, _) => _page(context),
        ),
      ),
    ),
  );

  Widget _page(BuildContext context) {
    final l10n = context.l10n;
    final live = _model.mode == ShootMode.liveView;
    final notConnected = _notConnected;
    final Widget body;
    if (notConnected) {
      body = Center(
        child: SingleChildScrollView(
          child: DesktopNotConnected(onConnect: _connect),
        ),
      );
    } else if (live) {
      body = _LiveView(model: _model);
    } else {
      body = _Remote(model: _model);
    }
    return DesktopScaffold(
      title: l10n.cameraBarShoot,
      middle: _model.supportsRemote
          ? DesktopSegmented<ShootMode>(
              segments: [
                DesktopSegment(
                  ShootMode.remote,
                  label: l10n.shootModeRemote,
                  icon: Icons.bluetooth_rounded,
                ),
                DesktopSegment(
                  ShootMode.liveView,
                  label: l10n.shootModeLiveView,
                  icon: Icons.wifi_rounded,
                ),
              ],
              selected: _model.mode,
              onSelect: _setMode,
            )
          : null,
      actions: [
        if (_model.exposure case final exposure? when !notConnected)
          _ExposureMode(exposureLabel(l10n, exposure)),
      ],
      sidePanel: live && !notConnected ? _LivePanel(model: _model) : null,
      body: body,
    );
  }
}

/// The position of the camera's mode dial, which only the camera changes.
class _ExposureMode extends StatelessWidget {
  const new(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    return Tooltip(
      message: context.l10n.shootDesktopModeHint,
      child: Semantics(
        label: context.l10n.shootStatMode,
        value: label,
        excludeSemantics: true,
        child: Container(
          key: const Key('shoot-exposure'),
          height: 28,
          padding: const EdgeInsets.symmetric(horizontal: 11),
          decoration: BoxDecoration(
            color: c.s2,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: c.line),
          ),
          child: Center(
            widthFactor: 1,
            child: Text(
              label,
              style: GrFonts.monoStyle(context, size: 12.5, color: c.t2),
            ),
          ),
        ),
      ),
    );
  }
}

class _LiveView extends StatelessWidget {
  const new({required this.model});

  final ShootModel model;

  @override
  Widget build(BuildContext context) => Theme(
    data: viewfinderTheme(context),
    child: Material(
      color: Colors.black,
      child: Column(
        children: [
          Expanded(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Center(child: LivePicture(model: model)),
            ),
          ),
          // Kept free before the first shot, so that the picture stays where
          // it is when it comes.
          SizedBox(
            height: _TakenShots.height,
            child: _TakenShots(live: model.liveView),
          ),
        ],
      ),
    ),
  );
}

/// The shots taken since live view was opened, the newest first.
class _TakenShots extends StatelessWidget {
  const new({required this.live});

  static const _thumb = Size(81, 54);
  static const _gap = 6.0;

  /// Round the row, for a thumbnail's focus ring.
  static const _ring = 4.0;
  static const _bottom = 10.0;
  static final double height = _thumb.height + 2 * _ring + _bottom;

  final LiveViewController live;

  @override
  Widget build(BuildContext context) {
    final serial = Provided.of<LibraryContext>(context).model.serial;
    final shots = live.taken;
    if (serial == null || shots.isEmpty) return const SizedBox.shrink();
    final width = shots.length * (_thumb.width + _gap) - _gap + 2 * _ring;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16 - _ring, 0, 16, _bottom),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Flexible(
            child: SizedBox(
              width: width,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.all(_ring),
                itemCount: shots.length,
                separatorBuilder: (_, _) => const SizedBox(width: _gap),
                itemBuilder: (context, i) => _TakenShot(
                  key: ValueKey(shots[i].primary),
                  serial: serial,
                  shot: shots[i],
                  newest: i == 0,
                  onPressed: () =>
                      unawaited(viewTakenShots(context, live, index: i)),
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 200),
            child: Text(
              context.l10n.shootDesktopTaken,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: GrColors.of(context).t2),
            ),
          ),
        ],
      ),
    );
  }
}

class _TakenShot extends StatelessWidget {
  const new({
    required this.serial,
    required this.shot,
    required this.newest,
    required this.onPressed,
    super.key,
  });

  static const _radius = 5.0;

  final String serial;
  final Shot shot;
  final bool newest;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    return DesktopPressable(
      onPressed: onPressed,
      radius: _radius,
      label: context.l10n.libraryShotSemantics(
        formatLabel(context, shot.format),
        shot.primary.name,
      ),
      builder: (context, press) => Container(
        width: _TakenShots._thumb.width,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: c.s2,
          borderRadius: BorderRadius.circular(_radius),
        ),
        foregroundDecoration: BoxDecoration(
          borderRadius: BorderRadius.circular(_radius),
          border: newest ? Border.all(color: c.accent, width: 2) : null,
        ),
        child: Opacity(
          opacity: newest || press.hovered ? 1 : .72,
          child: CameraImage(
            serial: serial,
            file: shot.primary,
            size: shot.gridSize,
          ),
        ),
      ),
    );
  }
}

/// The controls beside live view: the exposure, the options and the shutter.
class _LivePanel extends StatelessWidget {
  const new({required this.model});

  final ShootModel model;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final live = model.liveView;
    final split = model.driveAndTimer;
    return DesktopSidePanel(
      footer: Column(
        children: [
          ShutterButton(
            model: model,
            size: 92,
            color: GrColors.of(context).t1,
            ringGap: 4,
            ringWidth: 2,
          ),
          const SizedBox(height: 12),
          Text(
            model.countdownEnds == null
                ? l10n.shootDesktopLiveHint
                : l10n.shootTapToCancelTimer(thisDevice),
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12, color: GrColors.of(context).t2),
          ),
        ],
      ),
      children: [
        DesktopCard(
          children: [
            for (final key in const ['av', 'tv', 'sv', 'xv'])
              DesktopSettingStepper(
                key: Key('shoot-stepper-$key'),
                live: live,
                settingKey: key,
              ),
          ],
        ),
        DesktopCard(
          children: [
            // Bluetooth is what sets both.
            if (model.supportsRemote) ...[
              DesktopOptionRow<ShootDrive>(
                key: const Key('shoot-drive'),
                title: l10n.shootDrive,
                values: ShootDrive.values,
                selected: split?.$1,
                labelOf: (drive) => drive.label(l10n),
                onSelected: model.canShoot
                    ? (drive) => unawaited(model.setDrive(drive))
                    : null,
              ),
              DesktopOptionRow<ShootTimer>(
                key: const Key('shoot-timer'),
                title: l10n.shootSelfTimer,
                values: ShootTimer.values,
                selected: split?.$2,
                labelOf: (timer) => timer.label(l10n),
                onSelected: model.canSetTimer
                    ? (timer) => unawaited(model.setTimer(timer))
                    : null,
              ),
            ],
            for (final key in [
              'meteringMode',
              'effect',
              if (model.connection.body.supports(
                CameraFeature.whiteBalanceParam,
              ))
                'WBMode',
            ])
              _option(context, key),
          ],
        ),
      ],
    );
  }

  Widget _option(BuildContext context, String key) {
    final l10n = context.l10n;
    final live = model.liveView;
    final setting = live.editableSetting(key);
    final current = live.props?.setting(key)?.current;
    return DesktopOptionRow<String>(
      key: Key('shoot-option-$key'),
      title: settingName(l10n, key),
      values: setting?.options ?? const [],
      selected: current,
      labelOf: (value) => settingLabel(l10n, key, value),
      onSelected: setting == null
          ? null
          : (value) => unawaited(changeLiveSetting(context, live, key, value)),
    );
  }
}

class _Remote extends StatelessWidget {
  const new({required this.model});

  final ShootModel model;

  static const _statSize = 18.0;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: math.max(0, box.maxHeight - 40)),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          spacing: 26,
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: _stats(context),
            ),
            ShutterButton(
              model: model,
              size: 184,
              color: GrColors.of(context).accent,
              ringGap: 6,
              ringWidth: 2,
            ),
            ShootPowerLine(model: model),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 16,
              runSpacing: 12,
              children: [_selfTimer(context), _drive(context)],
            ),
          ],
        ),
      ),
    ),
  );

  Widget _stats(BuildContext context) {
    final l10n = context.l10n;
    final c = GrColors.of(context);
    Text value(String text, Color color) => Text(
      text,
      style: GrFonts.monoStyle(
        context,
        size: _statSize,
        weight: FontWeight.w500,
        color: color,
      ),
    );
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 10,
        children: [
          for (final (label, shown) in [
            (
              l10n.shootStatMode,
              value(switch (model.exposure) {
                null => '—',
                final exposure => exposureLabel(l10n, exposure),
              }, c.accent),
            ),
            (
              l10n.shootStatShotsLeft,
              StorageCounts(
                storages: model.storages,
                lineKeyPrefix: 'shoot-stat-shots',
                soloSize: _statSize,
              ),
            ),
            (
              l10n.shootStatBattery,
              value(switch (model.battery) {
                null => '—',
                final battery => formatBattery(context, battery),
              }, c.t1),
            ),
          ])
            Expanded(
              child: _Stat(label: label, value: shown),
            ),
        ],
      ),
    );
  }

  Widget _selfTimer(BuildContext context) {
    final l10n = context.l10n;
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: l10n.shootSelfTimer,
      child: DesktopSegmented<ShootTimer>(
        segments: [
          for (final timer in ShootTimer.values)
            DesktopSegment(
              timer,
              label: timer == ShootTimer.off
                  ? l10n.liveViewTimerOff
                  : timer.label(l10n),
            ),
        ],
        selected: model.driveAndTimer?.$2,
        onSelect: model.canSetTimer
            ? (timer) => unawaited(model.setTimer(timer))
            : null,
      ),
    );
  }

  Widget _drive(BuildContext context) {
    final l10n = context.l10n;
    return DesktopMenu<ShootDrive>(
      values: ShootDrive.values,
      selected: model.driveAndTimer?.$1,
      labelOf: (drive) => drive.label(l10n),
      onSelected: model.canShoot
          ? (drive) => unawaited(model.setDrive(drive))
          : null,
      builder: (context, open) => MergeSemantics(
        child: Semantics(
          label: l10n.shootDrive,
          child: DesktopButton(
            key: const Key('shoot-drive'),
            label: driveName(l10n, model),
            icon: Icons.burst_mode_outlined,
            trailingIcon: Icons.expand_more_rounded,
            onPressed: open,
          ),
        ),
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  const new({required this.label, required this.value});

  final String label;
  final Widget value;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    return MergeSemantics(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: c.s1,
          borderRadius: BorderRadius.circular(DesktopCard.radius),
          border: Border.all(color: c.line),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 4,
          children: [
            Text(label, style: TextStyle(fontSize: 12, color: c.t2)),
            value,
          ],
        ),
      ),
    );
  }
}
