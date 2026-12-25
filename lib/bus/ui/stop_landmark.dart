import 'package:flutter/material.dart';
import 'package:hktransports/bus/citybus/citybus_routelist_reader.dart';
import 'package:hktransports/bus/citybus/citybus_routelist_service.dart';
import 'package:hktransports/bus/kmb/kmb_route_data_service.dart';
import 'package:hktransports/bus/model/bus_models.dart';

/// What separates the two extended names a jointly served pole carries.
const String _landmarkSeparator = ' • ';

/// The extended name of a stop, as one line for both operators that serve it.
///
/// KMB names the road and the place beside it — stop 11 of 690 towards Central
/// reads `寶康路 · 寶康公園外` — while Citybus names the place alone (`新都城二期`
/// at stop 8). Where one name already says everything the other does the line
/// shows that one alone: stop 8 of 690 is `新都城二期` on both feeds and must
/// not be printed twice. Where the two name the place differently the line
/// shows both, Citybus first, because the Citybus name is the one that says
/// what stands at the pole.
String jointStopLandmark({String? citybus, String? kmb}) {
  final String ctb = citybus?.trim() ?? '';
  final String own = kmb?.trim() ?? '';
  if (ctb.isEmpty) return own;
  if (own.isEmpty) return ctb;
  final String ctbKey = _nameKey(ctb);
  final String ownKey = _nameKey(own);
  if (ctbKey == ownKey) return ctb;
  // KMB's words are all in the Citybus name, so Citybus already says them.
  if (ctbKey.contains(ownKey)) return ctb;
  // Citybus' words are all in the KMB name, so KMB already says them.
  if (ownKey.contains(ctbKey)) return own;
  return '$ctb$_landmarkSeparator$own';
}

/// The extended name both feeds give the stop, in one line.
///
/// A route runs one operator alone far more often than not, and then only that
/// operator's line is loaded: the other has nothing to say here.
class StopLandmark extends StatefulWidget {
  const StopLandmark({
    super.key,
    required this.route,
    required this.stopIndex,
    required this.language,
    required this.kmbEnabled,
    required this.citybusEnabled,
  });

  final RouteEntry route;
  final int stopIndex;
  final String language;
  final bool kmbEnabled;
  final bool citybusEnabled;

  @override
  State<StopLandmark> createState() => _StopLandmarkState();
}

class _StopLandmarkState extends State<StopLandmark> {
  Future<({String? citybus, String? kmb})>? _future;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant StopLandmark oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.route.key != widget.route.key ||
        oldWidget.stopIndex != widget.stopIndex ||
        oldWidget.language != widget.language ||
        oldWidget.kmbEnabled != widget.kmbEnabled ||
        oldWidget.citybusEnabled != widget.citybusEnabled) {
      _load();
    }
  }

  void _load() {
    final bool kmb =
        widget.kmbEnabled && widget.route.companies.contains(BusCompany.kmb);
    final bool citybus =
        widget.citybusEnabled &&
        widget.route.companies.contains(BusCompany.ctb);
    if (!kmb && !citybus) {
      _future = null;
      return;
    }
    _future = _read(kmb: kmb, citybus: citybus);
  }

  Future<({String? citybus, String? kmb})> _read({
    required bool kmb,
    required bool citybus,
  }) async {
    final Future<String?> citybusLandmark = citybus
        ? _citybusLandmark()
        : Future<String?>.value();
    final Future<String?> kmbLandmark = kmb
        ? _kmbLandmark()
        : Future<String?>.value();
    return (citybus: await citybusLandmark, kmb: await kmbLandmark);
  }

  // Each feed answers on its own: one route data failing leaves the other's
  // name on the row rather than taking both away with it.

  /// Citybus keeps the place in `BUSSTOP_INFO`, one line per pole.
  Future<String?> _citybusLandmark() async {
    try {
      final CitybusStopData? data = await CitybusRoutelistService.instance
          .stopData(widget.route, widget.stopIndex, widget.language);
      final String landmark = data?.landmark?.trim() ?? '';
      return landmark.isEmpty ? null : landmark;
    } catch (_) {
      return null;
    }
  }

  /// KMB keeps the road, the nearest place and the landmark after it, as up to
  /// three lines of its own route data.
  Future<String?> _kmbLandmark() async {
    try {
      final List<String> parts = await KmbRouteDataService.instance
          .stopLocations(widget.route, widget.stopIndex, widget.language);
      return parts.isEmpty ? null : parts.join(' · ');
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final Future<({String? citybus, String? kmb})>? future = _future;
    if (future == null) return const SizedBox.shrink();
    return FutureBuilder<({String? citybus, String? kmb})>(
      future: future,
      builder:
          (
            BuildContext context,
            AsyncSnapshot<({String? citybus, String? kmb})> snapshot,
          ) {
            final ({String? citybus, String? kmb})? names = snapshot.data;
            final String line = jointStopLandmark(
              citybus: names?.citybus,
              kmb: names?.kmb,
            );
            if (line.isEmpty) return const SizedBox.shrink();
            final ThemeData theme = Theme.of(context);
            return Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                line,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            );
          },
    );
  }
}

/// A name with its spacing and case taken out, for asking whether one name says
/// everything the other one does.
String _nameKey(String name) {
  return name.replaceAll(RegExp(r'\s+'), '').toLowerCase();
}
