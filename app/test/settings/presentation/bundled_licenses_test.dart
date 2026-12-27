import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grphoto/src/settings/presentation/bundled_licenses.dart';
import 'package:yaml/yaml.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the photo credits name every photo and video the app ships', () async {
    final credits = await bundledLicenses().firstWhere(
      (entry) => entry.packages.contains('Unsplash'),
    );
    final text = credits.paragraphs.map((p) => p.text).join('\n');

    // A scene's thumbnail, view and full size are one photo: `land01`.
    final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
    final scenes = manifest
        .listAssets()
        .where((asset) => asset.endsWith('.jpg') || asset.endsWith('.mov'))
        .map(
          (asset) => asset.replaceFirst(
            RegExp(r'(_(full|view|thumb))?\.(jpg|mov)$'),
            '',
          ),
        )
        .toSet();

    expect(
      scenes,
      containsAll(['assets/samples/sample01', 'assets/demo/clip']),
    );
    for (final scene in scenes) {
      expect(text, contains(scene), reason: '$scene has no credit');
    }
  });

  // A file the platform's app does not have fails the whole licenses page. The
  // tests' own bundle holds every file, so this goes by the pubspec.
  test('each license is listed where the pubspec ships its file', () {
    final pubspec =
        loadYaml(File('pubspec.yaml').readAsStringSync()) as YamlMap;
    final assets = (pubspec['flutter'] as YamlMap)['assets'] as YamlList;
    final shipped = {
      for (final asset in assets)
        if (asset is YamlMap)
          asset['path']: {...asset['platforms'] as YamlList}
        else
          asset: null,
    };
    for (final (_, file, :only) in licenseFiles) {
      expect(shipped, contains(file));
      expect(
        only?.map((platform) => platform.name.toLowerCase()).toSet(),
        shipped[file],
        reason: file,
      );
    }
  });
}
