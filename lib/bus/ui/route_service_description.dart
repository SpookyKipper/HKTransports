import 'dart:async';

import 'package:flutter/material.dart';
import 'package:hktransports/bus/citybus/citybus_routelist_service.dart';
import 'package:hktransports/bus/kmb/kmb_route_data_service.dart';
import 'package:hktransports/bus/model/bus_models.dart';

typedef RouteServiceDescriptionBuilder =
    Widget Function(BuildContext context, String label);

/// The one name to show for a special trip both operators run.
///
/// A jointly operated line is described twice: KMB names the trip it runs and
/// Citybus names the trip it runs, and for the trip they share the two names
/// say the same run in two lengths. `107` service type 2 reads
/// 「星期日及假日班次，經海洋公園」 from Citybus against 「經海洋公園」 from KMB,
/// and `606` service type 4 reads 「星期日及公眾假期早上班次，經彩霞道」 against
/// 「經彩霞道」. Stacking both repeats the trip and pushes the map down, so the
/// longer name is served and the shorter one dropped. A trip only one operator
/// describes keeps that description untouched.
String preferredRouteDescription(String kmb, String citybus) {
  final String kmbName = kmb.trim();
  final String citybusName = citybus.trim();
  if (kmbName.isEmpty) return citybusName;
  if (citybusName.isEmpty) return kmbName;
  return citybusName.length > kmbName.length ? citybusName : kmbName;
}

/// Shows the special-trip name for a route, choosing between the two operators'
/// names with [preferredRouteDescription].
///
/// Both proprietary databases answer for the same entry on a jointly operated
/// line, so reading them in one place is what lets one name be dropped instead
/// of two widgets each drawing their own line.
class RouteServiceDescription extends StatefulWidget {
  const RouteServiceDescription({
    super.key,
    required this.route,
    required this.language,
    required this.kmbEnabled,
    required this.citybusEnabled,
    required this.fallback,
    required this.builder,
  });

  final RouteEntry route;
  final String language;
  final bool kmbEnabled;
  final bool citybusEnabled;
  final String fallback;
  final RouteServiceDescriptionBuilder builder;

  @override
  State<RouteServiceDescription> createState() =>
      _RouteServiceDescriptionState();
}

/// The name of [route]'s trip, or an empty string when no source has one.
///
/// A source that is switched off, or one that does not describe this entry,
/// answers nothing, and a jointly operated line's two names are reduced to one by
/// [preferredRouteDescription]. The page line and the route page's choice of
/// departure both read it from here, so the two cannot name one trip two ways.
Future<String> routeServiceDescription(
  RouteEntry route, {
  required String language,
  required bool kmbEnabled,
  required bool citybusEnabled,
}) async {
  final (String kmbName, String citybusName) = await (
    _kmbDescription(route, language, kmbEnabled),
    _citybusDescription(route, language, citybusEnabled),
  ).wait;
  return preferredRouteDescription(kmbName, citybusName);
}

Future<String> _kmbDescription(
  RouteEntry route,
  String language,
  bool enabled,
) {
  if (!enabled || !route.companies.contains(BusCompany.kmb)) {
    return Future<String>.value('');
  }
  return _read(
    () => KmbRouteDataService.instance.serviceDescription(route, language),
  );
}

Future<String> _citybusDescription(
  RouteEntry route,
  String language,
  bool enabled,
) {
  if (!enabled ||
      !route.isSpecial ||
      !route.companies.contains(BusCompany.ctb)) {
    return Future<String>.value('');
  }
  return _read(
    () => CitybusRoutelistService.instance.specialDescription(route, language),
  );
}

Future<String> _read(Future<String?> Function() read) async {
  try {
    return ((await read()) ?? '').trim();
  } catch (error) {
    debugPrint('Unable to read a route description: $error');
    return '';
  }
}

class _RouteServiceDescriptionState extends State<RouteServiceDescription> {
  late Future<String> _future;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant RouteServiceDescription oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.route.key != widget.route.key ||
        oldWidget.language != widget.language ||
        oldWidget.kmbEnabled != widget.kmbEnabled ||
        oldWidget.citybusEnabled != widget.citybusEnabled) {
      _load();
    }
  }

  void _load() {
    _future = routeServiceDescription(
      widget.route,
      language: widget.language,
      kmbEnabled: widget.kmbEnabled,
      citybusEnabled: widget.citybusEnabled,
    );
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<String>(
      future: _future,
      builder: (BuildContext context, AsyncSnapshot<String> snapshot) {
        final String description = snapshot.data?.trim() ?? '';
        return widget.builder(
          context,
          description.isEmpty ? widget.fallback : description,
        );
      },
    );
  }
}
