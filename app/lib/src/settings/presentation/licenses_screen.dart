import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/settings/presentation/package_licenses.dart';
import 'package:material_ui/material_ui.dart';

/// The packages the phone's app ships; one opens the text of its licenses.
/// Not `showLicensePage`, which one package's unreadable licenses break
/// ([loadPackageLicenses]).
class LicensesScreen extends StatefulWidget {
  const new({super.key});

  static Future<void> push(BuildContext context) => Navigator.of(context)
      .push(MaterialPageRoute<void>(builder: (_) => const LicensesScreen()));

  @override
  State<LicensesScreen> createState() => _LicensesScreenState();
}

class _LicensesScreenState extends State<LicensesScreen> {
  Map<String, List<LicenseEntry>> _licenses = const {};

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final licenses = await loadPackageLicenses();
    if (mounted) setState(() => _licenses = licenses);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = MaterialLocalizations.of(context);
    final packages = _licenses.entries.toList();
    return Scaffold(
      appBar: AppBar(title: Text(context.l10n.privacyLicensesRow)),
      body: packages.isEmpty
          ? const Center(child: CircularProgressIndicator())
          : ListView.builder(
              padding: EdgeInsets.only(
                bottom: MediaQuery.paddingOf(context).bottom,
              ),
              itemCount: packages.length,
              itemBuilder: (context, i) {
                final MapEntry(key: package, value: entries) = packages[i];
                return ListTile(
                  title: Text(package),
                  subtitle: Text(
                    l10n.licensesPackageDetailText(entries.length),
                  ),
                  onTap: () => _open(package, entries),
                );
              },
            ),
    );
  }

  void _open(String package, List<LicenseEntry> entries) =>
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (context) => Scaffold(
            appBar: AppBar(title: Text(package)),
            body: PackageLicenseText(
              entries: entries,
              padding: EdgeInsets.fromLTRB(
                22,
                8,
                22,
                24 + MediaQuery.paddingOf(context).bottom,
              ),
            ),
          ),
        ),
      );
}
