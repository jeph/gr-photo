// The app is split into features, each with a domain, data and presentation
// layer, around a composition root. This reads the import and export
// directives of every file in the app's lib directory and fails when:
// - a file is outside main.dart, l10n/, src/app/, src/demo/, src/shared/ and
//   src/<feature>/{domain,data,presentation}/;
// - domain imports anything but the few platform-free libraries below, a
//   domain, or a shared file that itself, and through every shared file it
//   reaches, keeps to the same list;
// - data imports presentation, translations or another feature's data;
// - presentation imports data, or more of dart:io than `show File`;
// - shared or l10n imports a feature;
// - anything but app/, demo/ and main.dart imports app/ or demo/, main.dart
//   imports any other file, or anything but demo/ imports the simulated
//   camera;
// - the imports between the layers of the features form a cycle.
//
// Every directory in src/ other than app, demo and shared is a feature.
import 'dart:collection';
import 'dart:io';

const _usage = 'usage: dart run tool/check_layers.dart <lib directory>';

/// The app's own package, as its files import each other.
const _package = 'package:grphoto/';

const _fakeCamera = 'package:gr_fake_camera/';

/// What domain may import from outside the app: these libraries, and any
/// library of [_domainPackages].
const _domainLibraries = {
  'dart:async',
  'dart:collection',
  'dart:convert',
  'dart:math',
  'dart:typed_data',
  'package:flutter/foundation.dart',
  'package:gr_camera/gr_camera.dart',
};
const _domainPackages = [
  'package:clock/',
  'package:collection/',
  'package:meta/',
];

void main(List<String> args) {
  if (args.length != 1) {
    stderr.writeln(_usage);
    exitCode = 2;
    return;
  }
  final lib = Directory(args.single);
  if (!Directory('${lib.path}/src').existsSync()) {
    stderr.writeln('${lib.path} has no src directory\n$_usage');
    exitCode = 2;
    return;
  }
  final breaks = findLayerBreaks(lib);
  if (breaks.isEmpty) return;
  stderr
    ..writeln("the app's layers may not be bypassed (tool/check_layers.dart):")
    ..writeAll(breaks, '\n')
    ..writeln();
  exitCode = 1;
}

/// Every break of the layer rules in [lib], each starting with `file:line:`
/// except a cycle, which lists the imports that form it.
List<String> findLayerBreaks(Directory lib) {
  final root = lib.path.replaceFirst(RegExp(r'/+$'), '');
  final files = SplayTreeMap<String, List<_Import>>();
  for (final entity in Directory(root).listSync(recursive: true)) {
    if (entity is! File || !entity.path.endsWith('.dart')) continue;
    final path = entity.path.substring(root.length + 1);
    files[path] = _DirectiveReader(path, entity.readAsStringSync()).read();
  }
  return _LayerCheck(root, files).run();
}

enum _Area {
  main('main.dart'),
  l10n('l10n'),
  app('app'),
  demo('demo'),
  shared('shared'),
  domain('domain'),
  data('data'),
  presentation('presentation'),
  misplaced('a file outside the layers');

  new(this.label);

  final String label;

  bool get isRoot => this == app || this == demo;
}

/// Where a file of the app belongs: its area and, in a layer, its feature.
typedef _Place = ({_Area area, String? feature});

/// The place of the file at [path], relative to the lib directory.
_Place _placeOf(String path) => switch (path.split('/')) {
  ['main.dart'] => (area: .main, feature: null),
  ['l10n', _, ...] => (area: .l10n, feature: null),
  ['src', 'app', _, ...] => (area: .app, feature: null),
  ['src', 'demo', _, ...] => (area: .demo, feature: null),
  ['src', 'shared', _, ...] => (area: .shared, feature: null),
  ['src', final feature, 'domain', _, ...] => (area: .domain, feature: feature),
  ['src', final feature, 'data', _, ...] => (area: .data, feature: feature),
  ['src', final feature, 'presentation', _, ...] => (
    area: .presentation,
    feature: feature,
  ),
  _ => (area: .misplaced, feature: null),
};

/// One library named by an import or export; a conditional import names
/// several.
final class _Import {
  new({
    required this.line,
    required this.uri,
    required this.path,
    required this.showsOnlyFile,
  });

  final int line;

  /// The library as the directive writes it.
  final String uri;

  /// The file relative to the lib directory, or null for a library outside it.
  final String? path;

  /// Whether this is an import (not an export) with `show File` alone.
  final bool showsOnlyFile;
}

final class _LayerCheck {
  new(this._root, this._files);

  final String _root;
  final Map<String, List<_Import>> _files;

  /// What keeps a shared file out of domain, or null, by path.
  final Map<String, String?> _domainObstacles = {};

  List<String> run() {
    final breaks = <String>[];
    for (final MapEntry(key: path, value: imports) in _files.entries) {
      final from = _placeOf(path);
      if (from.area == .misplaced) {
        breaks.add(
          '$_root/$path:1: must be in app/, demo/, shared/ or '
          '<feature>/{domain,data,presentation}/ of src/',
        );
      }
      for (final import in imports) {
        final rule = _brokenRule(from, import);
        if (rule != null) breaks.add('$_root/$path:${import.line}: $rule');
      }
    }
    return breaks..addAll(_cycles());
  }

  /// The rule that [import] breaks in a file at [from], or null.
  String? _brokenRule(_Place from, _Import import) {
    final _Import(:uri, :path) = import;
    if (uri.startsWith(_fakeCamera) && from.area != .demo) {
      return 'only demo may import gr_fake_camera';
    }
    if (from.area.isRoot) return null;
    if (path == null) return _brokenLibraryRule(from.area, import);

    final to = _placeOf(path);
    if (from.area == .main) {
      return to.area.isRoot
          ? null
          : 'main.dart may import only app and demo, not $path';
    }
    if (to.area.isRoot || to.area == .main) {
      return 'only app, demo and main.dart may import ${to.area.label}: $path';
    }
    final allowed = switch (from.area) {
      .shared || .l10n => to.area == .shared || to.area == .l10n,
      .domain => to.area == .domain || to.area == .shared,
      .data =>
        to.area == .domain ||
            to.area == .shared ||
            (to.area == .data && to.feature == from.feature),
      .presentation => switch (to.area) {
        .domain || .shared || .l10n || .presentation => true,
        _ => false,
      },
      _ => true,
    };
    if (!allowed) {
      final what = switch (to) {
        (area: .data, :final feature) when from.area == .data =>
          "another feature's data ($feature)",
        (:final area, feature: null) => area.label,
        (:final area, :final feature?) => '$feature/${area.label}',
      };
      return '${from.area.label} may not import $what: $path';
    }
    if (from.area == .domain && to.area == .shared) {
      final obstacle = _domainObstacles.putIfAbsent(
        path,
        () => _domainObstacle(path),
      );
      if (obstacle != null) {
        return 'domain may not import $path, which reaches $obstacle';
      }
    }
    return null;
  }

  /// The rule that importing a library from outside the app breaks in [area].
  String? _brokenLibraryRule(_Area area, _Import import) {
    final uri = import.uri;
    if (!uri.startsWith('dart:') && !uri.startsWith('package:')) {
      return '${area.label} may not import a file outside $_root: $uri';
    }
    if (area == .domain && !_isDomainLibrary(uri)) {
      return 'domain may not import $uri';
    }
    if (area == .presentation && uri == 'dart:io' && !import.showsOnlyFile) {
      return "presentation may use dart:io only as import 'dart:io' show File";
    }
    return null;
  }

  static bool _isDomainLibrary(String uri) =>
      _domainLibraries.contains(uri) || _domainPackages.any(uri.startsWith);

  /// The nearest import that the shared file [start], or a shared file it
  /// reaches, has and domain may not, with the file and line it is on.
  String? _domainObstacle(String start) {
    final seen = {start};
    final queue = Queue.of([start]);
    while (queue.isNotEmpty) {
      final file = queue.removeFirst();
      for (final import in _files[file] ?? const <_Import>[]) {
        final path = import.path;
        final area = path == null ? null : _placeOf(path).area;
        if (area == .shared) {
          if (seen.add(path!)) queue.add(path);
          continue;
        }
        if (area == .domain || _isDomainLibrary(import.uri)) continue;
        return '${path ?? import.uri} ($_root/$file:${import.line})';
      }
    }
    return null;
  }

  /// The shortest loop through each `<feature>/<layer>` that is on one and
  /// not in a loop already listed.
  List<String> _cycles() {
    // The imports from one layer to another, by importing, then imported one.
    final edges = SplayTreeMap<String, SplayTreeMap<String, List<String>>>();
    for (final MapEntry(key: path, value: imports) in _files.entries) {
      final from = _node(path);
      if (from == null) continue;
      for (final import in imports) {
        final to = import.path == null ? null : _node(import.path!);
        if (to == null || to == from) continue;
        edges
            .putIfAbsent(from, SplayTreeMap.new)
            .putIfAbsent(to, () => [])
            .add('$_root/$path:${import.line}: imports ${import.path}');
      }
    }

    final listed = <String>{};
    final cycles = <String>[];
    for (final node in edges.keys) {
      if (listed.contains(node)) continue;
      final loop = _shortestLoop(node, edges);
      if (loop == null) continue;
      listed.addAll(loop);
      final lines = ['cycle: ${loop.join(' -> ')}'];
      for (var i = 0; i + 1 < loop.length; i++) {
        lines.add('  ${loop[i]} -> ${loop[i + 1]}');
        for (final import in edges[loop[i]]![loop[i + 1]]!) {
          lines.add('    $import');
        }
      }
      cycles.add(lines.join('\n'));
    }
    return cycles;
  }

  static String? _node(String path) {
    final (:area, :feature) = _placeOf(path);
    return feature == null ? null : '$feature/${area.label}';
  }

  /// The shortest way along [edges] from [start] back to it, both ends
  /// included, or null.
  static List<String>? _shortestLoop(
    String start,
    Map<String, Map<String, List<String>>> edges,
  ) {
    final cameFrom = <String, String>{};
    final queue = Queue.of([start]);
    while (queue.isNotEmpty) {
      final node = queue.removeFirst();
      for (final next in edges[node]?.keys ?? const <String>[]) {
        if (next == start) {
          final loop = [start];
          for (var at = node; at != start; at = cameFrom[at]!) {
            loop.add(at);
          }
          loop.add(start);
          return loop.reversed.toList();
        }
        if (cameFrom.containsKey(next)) continue;
        cameFrom[next] = node;
        queue.add(next);
      }
    }
    return null;
  }
}

/// Reads the directives at the top of a Dart file, up to its first
/// declaration.
final class _DirectiveReader {
  new(this._path, this._text);

  /// The file, relative to the lib directory.
  final String _path;
  final String _text;
  int _at = 0;

  static final _blank = RegExp(r'(?:\s+|//[^\n]*|#![^\n]*)+');
  static final _commentMark = RegExp(r'/\*|\*/');
  static final _token = RegExp(
    r"""r?(?:'{3}[\s\S]*?'{3}|"{3}[\s\S]*?"{3}|'(?:\\.|[^'\\\n])*'|"(?:\\.|[^"\\\n])*")|[\w$]+|[\s\S]""",
  );
  static final _string = RegExp(r"""^r?('{3}|"{3}|'|")([\s\S]*)\1$""");
  static final _scheme = RegExp(r'^[a-zA-Z][\w+.-]*:');

  List<_Import> read() {
    final imports = <_Import>[];
    while (true) {
      switch (_next()?.text) {
        case '@':
          _skipAnnotation();
        case 'library' || 'part':
          _statement();
        case 'import':
          imports.addAll(_imports(_statement(), isExport: false));
        case 'export':
          imports.addAll(_imports(_statement(), isExport: true));
        default:
          return imports;
      }
    }
  }

  /// The libraries named by the directive made of [tokens].
  Iterable<_Import> _imports(
    List<_Token> tokens, {
    required bool isExport,
  }) sync* {
    final uris = <({int offset, String uri})>[];
    Set<String>? shown;
    var i = 0;
    while (i < tokens.length) {
      final token = tokens[i++];
      final string = _string.firstMatch(token.text);
      if (string != null) {
        // Adjacent strings are one.
        final uri = StringBuffer(string[2]!);
        while (i < tokens.length) {
          final more = _string.firstMatch(tokens[i].text);
          if (more == null) break;
          uri.write(more[2]);
          i++;
        }
        uris.add((offset: token.offset, uri: '$uri'));
      } else if (token.text == '(') {
        // The condition of a conditional import, which may hold a string.
        while (i < tokens.length && tokens[i++].text != ')') {}
      } else if (token.text == 'show') {
        final names = <String>{};
        do {
          if (i < tokens.length) names.add(tokens[i++].text);
        } while (i < tokens.length && tokens[i++].text == ',');
        // The token after the names starts the next combinator.
        if (i < tokens.length) i--;
        shown = shown?.intersection(names) ?? names;
      }
    }
    final onlyFile = !isExport && shown?.length == 1 && shown!.contains('File');
    for (final (:offset, :uri) in uris) {
      yield _Import(
        line: '\n'.allMatches(_text.substring(0, offset)).length + 1,
        uri: uri,
        path: _resolve(uri),
        showsOnlyFile: onlyFile,
      );
    }
  }

  /// The file that [uri] names, relative to the lib directory, or null when
  /// it is outside it.
  String? _resolve(String uri) {
    final List<String> segments;
    final String relative;
    if (uri.startsWith(_package)) {
      segments = [];
      relative = uri.substring(_package.length);
    } else if (uri.startsWith('/') || uri.startsWith(_scheme)) {
      return null;
    } else {
      segments = _path.split('/')..removeLast();
      relative = uri;
    }
    for (final segment in relative.split('/')) {
      if (segment == '.') continue;
      if (segment != '..') {
        segments.add(segment);
      } else if (segments.isEmpty) {
        return null;
      } else {
        segments.removeLast();
      }
    }
    return segments.join('/');
  }

  /// The tokens up to the next `;`, moving past it.
  List<_Token> _statement() {
    final tokens = <_Token>[];
    for (var t = _next(); t != null && t.text != ';'; t = _next()) {
      tokens.add(t);
    }
    return tokens;
  }

  /// Moves past an annotation's name and arguments, after its `@`.
  void _skipAnnotation() {
    _next();
    while (_peek() == '.') {
      _next();
      _next();
    }
    if (_peek() == '<') _skipBrackets('<', '>');
    if (_peek() == '(') _skipBrackets('(', ')');
  }

  void _skipBrackets(String open, String close) {
    var depth = 0;
    do {
      final text = _next()?.text;
      if (text == null) return;
      if (text == open) depth++;
      if (text == close) depth--;
    } while (depth > 0);
  }

  String? _peek() {
    final at = _at;
    final token = _next();
    _at = at;
    return token?.text;
  }

  /// The next token that is not white space or a comment, or null at the end.
  _Token? _next() {
    while (true) {
      final blank = _blank.matchAsPrefix(_text, _at);
      if (blank != null) {
        _at = blank.end;
      } else if (_text.startsWith('/*', _at)) {
        _skipBlockComment();
      } else {
        break;
      }
    }
    final match = _token.matchAsPrefix(_text, _at);
    if (match == null) return null;
    _at = match.end;
    return (offset: match.start, text: match[0]!);
  }

  /// Moves past a block comment, which may hold others.
  void _skipBlockComment() {
    var depth = 0;
    for (final mark in _commentMark.allMatches(_text, _at)) {
      depth += mark[0] == '/*' ? 1 : -1;
      if (depth > 0) continue;
      _at = mark.end;
      return;
    }
    _at = _text.length;
  }
}

typedef _Token = ({int offset, String text});
