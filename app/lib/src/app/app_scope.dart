import 'package:flutter/widgets.dart';
import 'package:grphoto/src/app/app_models.dart';
import 'package:grphoto/src/debug_log/domain/debug_log.dart';
import 'package:grphoto/src/map/data/platform_map_network.dart';
import 'package:grphoto/src/map/domain/map_network.dart';
import 'package:grphoto/src/shared/app_info.dart';
import 'package:grphoto/src/shared/scope.dart';
import 'package:grphoto/src/updates/domain/app_updates.dart';
import 'package:grphoto/src/updates/presentation/update_screen.dart';

/// Installs each of [models] for [Provided.of].
class AppScope extends StatelessWidget {
  const new({required this.models, required this.child, super.key});

  final AppModels models;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final services = models.services;
    var scope = child;
    void provide<T>(T value) => scope = Provided<T>(value: value, child: scope);
    provide(services.camera);
    provide(services.media);
    provide(services.background);
    provide(
      AppInfo(clientName: services.clientName, version: services.appVersion),
    );
    provide(models.settings);
    provide(models.downloadAlbum);
    provide(models.cameras);
    provide(models.forgetCamera);
    provide(models.connection);
    provide(models.idle);
    provide<DebugLog>(models.debugLog);
    provide(models.looks);
    provide(models.geotag);
    provide(models.downloads);
    provide(models.library);
    provide(models.routes);
    if (services.desktopWindow case final window?) {
      provide(window);
      provide(models.desktopNavigation);
    }
    provide<MapNetwork>(const PlatformMapNetwork());
    // Null in the other builds, whose code then leaves the updater out.
    provide<AppUpdates?>(offersUpdates ? models.updates : null);
    return scope;
  }
}
