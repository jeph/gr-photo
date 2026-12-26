// Tests of tool/check_layers.dart: `dart run tool/check_layers_test.dart`.
// The workspace root depends on no test package, so this compares results
// itself. Each case is a small lib directory and the breaks it must have.
import 'dart:io';

import 'check_layers.dart';

typedef _Case = ({String name, Map<String, String> files, String breaks});

const _placement =
    'must be in app/, demo/, shared/ or '
    '<feature>/{domain,data,presentation}/ of src/';

/// A lib directory that uses everything the rules allow.
const _clean = {
  'main.dart': '''
import 'package:flutter/widgets.dart';
import 'package:grphoto/src/app/app.dart';
import 'package:grphoto/src/demo/demo.dart';
''',
  'l10n/l10n.dart': "export 'package:grphoto/l10n/app_localizations.dart';",
  'l10n/app_localizations.dart': "import 'package:intl/intl.dart';",
  'src/app/app.dart': '''
import 'dart:io';
import 'package:grphoto/src/cameras/data/json.dart';
import 'package:grphoto/src/cameras/presentation/screen.dart';
import 'package:grphoto/src/library/domain/shot.dart';
''',
  'src/demo/demo.dart': '''
import 'package:gr_fake_camera/gr_fake_camera.dart';
import 'package:grphoto/src/app/app.dart';
''',
  'src/shared/scope.dart': "import 'package:flutter/widgets.dart';",
  'src/shared/format/size.dart': "import '../text/pad.dart';",
  // Shared files may import each other in a circle.
  'src/shared/text/pad.dart': '''
import 'dart:math';
import '../format/size.dart';
''',
  'src/shared/storage/file.dart': "import 'dart:io';",
  'src/shared/widgets/dock.dart': "import 'package:grphoto/l10n/l10n.dart';",
  'src/cameras/domain/camera.dart': '''
import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:clock/clock.dart';
import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';
import 'package:gr_camera/gr_camera.dart';
import 'package:grphoto/src/library/domain/shot.dart';
import 'package:grphoto/src/shared/format/size.dart';
import 'package:meta/meta.dart';
''',
  'src/library/domain/shot.dart': '',
  'src/cameras/data/json.dart': '''
import 'dart:io';
import 'package:grphoto/src/cameras/domain/camera.dart';
import 'package:grphoto/src/library/domain/shot.dart';
import 'package:grphoto/src/shared/storage/file.dart';
import 'package:path_provider/path_provider.dart';
import 'nested/codec.dart';
''',
  'src/cameras/data/nested/codec.dart': '',
  'src/cameras/presentation/screen.dart': '''
import 'dart:io' show File;
import 'dart:ui';
import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/cameras/domain/camera.dart';
import 'package:grphoto/src/library/presentation/grid.dart';
import 'package:grphoto/src/shared/scope.dart';
''',
  'src/library/presentation/grid.dart': '',
};

const List<_Case> _cases = [
  (name: 'clean tree', files: _clean, breaks: ''),
  (
    name: 'files outside the layers',
    files: {
      'other.dart': '',
      'src/services.dart': '',
      'src/cameras/camera.dart': '',
      'src/cameras/widgets/button.dart': '',
    },
    breaks:
        '''
lib/other.dart:1: $_placement
lib/src/cameras/camera.dart:1: $_placement
lib/src/cameras/widgets/button.dart:1: $_placement
lib/src/services.dart:1: $_placement''',
  ),
  (
    name: 'domain and what it may not import',
    files: {
      'src/a/domain/a.dart': '''
import 'dart:io' show File;
import 'dart:ui';
import 'package:flutter/services.dart';
import 'package:gr_camera/testing.dart';
import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/b/data/b.dart';
import 'package:grphoto/src/b/presentation/b.dart';
''',
      'src/b/data/b.dart': '',
      'src/b/presentation/b.dart': '',
      'l10n/l10n.dart': '',
    },
    breaks: '''
lib/src/a/domain/a.dart:1: domain may not import dart:io
lib/src/a/domain/a.dart:2: domain may not import dart:ui
lib/src/a/domain/a.dart:3: domain may not import package:flutter/services.dart
lib/src/a/domain/a.dart:4: domain may not import package:gr_camera/testing.dart
lib/src/a/domain/a.dart:5: domain may not import l10n: l10n/l10n.dart
lib/src/a/domain/a.dart:6: domain may not import b/data: src/b/data/b.dart
lib/src/a/domain/a.dart:7: domain may not import b/presentation: src/b/presentation/b.dart''',
  ),
  (
    name: 'domain and a shared file that reaches a widget library',
    files: {
      'src/a/domain/a.dart': "import 'package:grphoto/src/shared/one.dart';",
      'src/shared/one.dart': "export 'two.dart';",
      'src/shared/two.dart': '''
import 'dart:math';
import 'package:flutter/widgets.dart';
''',
    },
    breaks: '''
lib/src/a/domain/a.dart:1: domain may not import src/shared/one.dart, which reaches package:flutter/widgets.dart (lib/src/shared/two.dart:2)''',
  ),
  (
    name: 'data and what it may not import',
    files: {
      'src/a/data/a.dart': '''
import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/a/presentation/a.dart';
import 'package:grphoto/src/b/data/b.dart';
''',
      'src/a/presentation/a.dart': '',
      'src/b/data/b.dart': '',
      'l10n/l10n.dart': '',
    },
    breaks: '''
lib/src/a/data/a.dart:1: data may not import l10n: l10n/l10n.dart
lib/src/a/data/a.dart:2: data may not import a/presentation: src/a/presentation/a.dart
lib/src/a/data/a.dart:3: data may not import another feature's data (b): src/b/data/b.dart''',
  ),
  (
    name: 'presentation and what it may not import',
    files: {
      'src/a/presentation/a.dart': '''
import 'dart:io';
import 'dart:io' show File, Platform;
export 'dart:io' show File;
import '../data/a.dart';
''',
      'src/a/data/a.dart': '',
    },
    breaks: '''
lib/src/a/presentation/a.dart:1: presentation may use dart:io only as import 'dart:io' show File
lib/src/a/presentation/a.dart:2: presentation may use dart:io only as import 'dart:io' show File
lib/src/a/presentation/a.dart:3: presentation may use dart:io only as import 'dart:io' show File
lib/src/a/presentation/a.dart:4: presentation may not import a/data: src/a/data/a.dart''',
  ),
  (
    name: 'the composition roots and who imports them',
    files: {
      'main.dart': "import 'package:grphoto/src/a/domain/a.dart';",
      'src/app/app.dart':
          "import 'package:gr_fake_camera/gr_fake_camera.dart';",
      'src/demo/demo.dart': '',
      'src/a/domain/a.dart': '',
      'src/a/presentation/a.dart': "import '../../app/app.dart';",
      'src/shared/a.dart': "import 'package:grphoto/src/demo/demo.dart';",
    },
    breaks: '''
lib/main.dart:1: main.dart may import only app and demo, not src/a/domain/a.dart
lib/src/a/presentation/a.dart:1: only app, demo and main.dart may import app: src/app/app.dart
lib/src/app/app.dart:1: only demo may import gr_fake_camera
lib/src/shared/a.dart:1: only app, demo and main.dart may import demo: src/demo/demo.dart''',
  ),
  (
    name: 'a cycle between features',
    files: {
      'src/a/presentation/a.dart': '''
import 'package:grphoto/src/b/presentation/b.dart';
''',
      'src/b/presentation/b.dart': '''

import 'package:grphoto/src/c/presentation/c.dart';
''',
      'src/c/presentation/c.dart': '''
import 'package:grphoto/src/a/presentation/a.dart';
''',
      'src/d/presentation/d.dart': '''
import 'package:grphoto/src/a/presentation/a.dart';
''',
    },
    breaks: '''
cycle: a/presentation -> b/presentation -> c/presentation -> a/presentation
  a/presentation -> b/presentation
    lib/src/a/presentation/a.dart:1: imports src/b/presentation/b.dart
  b/presentation -> c/presentation
    lib/src/b/presentation/b.dart:2: imports src/c/presentation/c.dart
  c/presentation -> a/presentation
    lib/src/c/presentation/c.dart:1: imports src/a/presentation/a.dart''',
  ),
  (
    name: 'shared importing a feature',
    files: {
      'src/shared/a.dart': "import 'package:grphoto/src/a/domain/a.dart';",
      'src/a/domain/a.dart': '',
    },
    breaks: '''
lib/src/shared/a.dart:1: shared may not import a/domain: src/a/domain/a.dart''',
  ),
  (
    name: 'every form of directive',
    files: {
      'src/a/domain/a.dart': '''
// import 'dart:ui';
/* import 'dart:ui'; /* nested */ import 'dart:ui'; */
@Deprecated('import; (')
library;

import 'dart:async'
    if (dart.library.io) 'dart:io'
    if (dart.library.js_interop == 'true') "dart:js_interop"
    show Future, Stream
    hide Timer;
import 'package:flutter/'
    'widgets.dart' as w show Widget;
import '../../../../test/a.dart';

const text = """
import 'dart:ui';
""";
''',
    },
    breaks: '''
lib/src/a/domain/a.dart:7: domain may not import dart:io
lib/src/a/domain/a.dart:8: domain may not import dart:js_interop
lib/src/a/domain/a.dart:11: domain may not import package:flutter/widgets.dart
lib/src/a/domain/a.dart:13: domain may not import a file outside lib: ../../../../test/a.dart''',
  ),
];

Future<void> main() async {
  final script = File.fromUri(Platform.script.resolve('check_layers.dart'));
  final temp = Directory.systemTemp.createTempSync('check_layers_test');
  var failures = 0;
  void expect(String name, Object expected, Object actual) {
    if ('$expected' == '$actual') return;
    failures++;
    stderr.writeln('FAILED: $name\nexpected:\n$expected\nactual:\n$actual\n');
  }

  try {
    for (final (index, (:name, :files, :breaks)) in _cases.indexed) {
      final lib = _write(Directory('${temp.path}/$index/lib'), files);
      final found = findLayerBreaks(lib)
          .map((b) => b.replaceAll(lib.path, 'lib'));
      expect(name, breaks, found.join('\n'));
    }

    Future<int> run(List<String> args) async {
      final result = await Process.run('dart', ['run', script.path, ...args]);
      return result.exitCode;
    }

    expect('exit code of a clean tree', 0, await run(['${temp.path}/0/lib']));
    expect('exit code of breaks', 1, await run(['${temp.path}/1/lib']));
    expect('exit code without a directory', 2, await run([]));
    expect('exit code of a missing one', 2, await run(['${temp.path}/none']));
  } finally {
    temp.deleteSync(recursive: true);
  }
  if (failures > 0) {
    exitCode = 1;
    return;
  }
  stdout.writeln('All ${_cases.length} trees and 4 exit codes passed.');
}

/// Fills [lib] with [files], by path.
Directory _write(Directory lib, Map<String, String> files) {
  for (final MapEntry(key: path, value: source) in files.entries) {
    File('${lib.path}/$path')
      ..createSync(recursive: true)
      ..writeAsStringSync(source);
  }
  return lib;
}
