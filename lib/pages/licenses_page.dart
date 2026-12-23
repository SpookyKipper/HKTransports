import 'package:flutter/material.dart';
import 'package:hktransports/app/license_notices.dart';
import 'package:hktransports/functions/app.dart';

/// Material's licenses page, drawn from a registry this app can parse.
///
/// The notices are re-read before the page shows, because a package that
/// cannot parse its own notice file takes the page down; see
/// `license_notices.dart`.
class LicensesPage extends StatefulWidget {
  const LicensesPage({super.key});

  @override
  State<LicensesPage> createState() => _LicensesPageState();
}

class _LicensesPageState extends State<LicensesPage> {
  String? _version;
  String? _buildNumber;
  bool _noticesReady = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final List<String> values = await Future.wait(<Future<String>>[
      af.getVersion(),
      af.getBuildNumber(),
    ]);
    await installLicenseNotices();
    if (!mounted) return;
    setState(() {
      _version = values[0];
      _buildNumber = values[1];
      _noticesReady = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!_noticesReady) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    final String? version = _version == null
        ? null
        : 'Version $_version ($_buildNumber)';
    return LicensePage(
      applicationName: 'HKTransports',
      applicationVersion: version,
      applicationIcon: ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: Image.asset(
          'assets/images/logo.png',
          width: 72,
          height: 72,
          fit: BoxFit.cover,
        ),
      ),
      applicationLegalese:
          '© Spooky Kipper\nThis app is licensed under GPL-3.0',
    );
  }
}
