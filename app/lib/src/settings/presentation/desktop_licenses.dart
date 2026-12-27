import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:material_ui/material_ui.dart';

/// Everything `LicenseRegistry` lists: the licenses of each package, by
/// package name in order.
Future<Map<String, List<LicenseEntry>>> loadPackageLicenses() async {
  final byPackage = <String, List<LicenseEntry>>{};
  await for (final entry in LicenseRegistry.licenses) {
    for (final package in entry.packages) {
      (byPackage[package] ??= []).add(entry);
    }
  }
  final names = byPackage.keys.toList()
    ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  return {for (final name in names) name: byPackage[name]!};
}

/// The text of one package's licenses.
class DesktopLicenseText extends StatelessWidget {
  const new({required this.entries, required this.width, super.key});

  final List<LicenseEntry> entries;

  /// The width of the column.
  final double width;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    // Null stands for the line between two licenses.
    final paragraphs = <LicenseParagraph?>[
      for (final (i, entry) in entries.indexed) ...[
        if (i > 0) null,
        ...entry.paragraphs,
      ],
    ];
    return LayoutBuilder(
      builder: (context, constraints) => ListView.builder(
        padding: EdgeInsets.symmetric(
          horizontal: math.max(24, (constraints.maxWidth - width) / 2 + 24),
          vertical: 16,
        ),
        itemCount: paragraphs.length,
        itemBuilder: (context, i) {
          final paragraph = paragraphs[i];
          if (paragraph == null) return const Divider(height: 32);
          final centered = paragraph.indent == LicenseParagraph.centeredIndent;
          return Padding(
            padding: EdgeInsetsDirectional.only(
              start: centered ? 0 : 16.0 * paragraph.indent,
              bottom: 8,
            ),
            child: Text(
              paragraph.text,
              textAlign: centered ? TextAlign.center : null,
              style: TextStyle(fontSize: 13, height: 1.45, color: c.t2),
            ),
          );
        },
      ),
    );
  }
}
