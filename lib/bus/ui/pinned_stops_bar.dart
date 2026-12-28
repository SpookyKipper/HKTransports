import 'dart:async';

import 'package:flutter/material.dart';
import 'package:hktransports/bus/data/bus_repository.dart';
import 'package:hktransports/bus/eta/citybus_retry.dart';
import 'package:hktransports/bus/eta/eta_display.dart';
import 'package:hktransports/bus/eta/eta_models.dart';
import 'package:hktransports/bus/eta/eta_service.dart';
import 'package:hktransports/bus/model/bus_models.dart';
import 'package:hktransports/bus/model/route_display_name.dart';
import 'package:hktransports/bus/state/app_settings.dart';
import 'package:hktransports/bus/state/pinned_stops.dart';
import 'package:hktransports/bus/ui/fade_in.dart';
import 'package:intl/intl.dart';
import 'package:material_3_expressive/material_3_expressive.dart';
import 'package:provider/provider.dart';

class PinnedStopsHost extends StatelessWidget {
  const PinnedStopsHost({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final PinnedStopsController controller = context
        .watch<PinnedStopsController>();
    if (controller.stations.isEmpty) return child;
    final MediaQueryData media = MediaQuery.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const PinnedStopsBar(),
        Expanded(
          child: MediaQuery(
            data: media.copyWith(padding: media.padding.copyWith(top: 0)),
            child: child,
          ),
        ),
      ],
    );
  }
}

class PinnedStopsBar extends StatefulWidget {
  const PinnedStopsBar({super.key});

  @override
  State<PinnedStopsBar> createState() => _PinnedStopsBarState();
}

class _PinnedStopsBarState extends State<PinnedStopsBar> {
  PinnedStopsController? _controller;
  late EtaService _etaService;
  EtaService? _subscribedService;
  StreamSubscription<EtaStatusUpdate>? _statusSubscription;
  Timer? _timer;
  Timer? _shortRetry;
  Map<String, int> _shortRetries = <String, int>{};
  Map<String, List<BusEta>> _etas = const {};
  int _generation = 0;
  String _language = '';

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _etaService = context.read<EtaService>();
    if (!identical(_subscribedService, _etaService)) {
      _statusSubscription?.cancel();
      _subscribedService = _etaService;
      _statusSubscription = _etaService.statusUpdates.listen(_onStatusUpdate);
    }
    final AppSettings settings = context.read<AppSettings>();
    if (_language != settings.language) {
      _language = settings.language;
      _etaService.setLanguage(settings.language);
      _restart();
    }
    final PinnedStopsController next = context.read<PinnedStopsController>();
    if (_controller != next) {
      _controller?.removeListener(_handlePinsChanged);
      _controller = next;
      _controller!.addListener(_handlePinsChanged);
      _restart();
    }
  }

  void _handlePinsChanged() {
    _restart();
  }

  void _restart() {
    _timer?.cancel();
    _timer = null;
    _shortRetry?.cancel();
    _shortRetry = null;
    // The retry allowance belongs to the visit, so a different set of pins
    // starts it again instead of inheriting a spent one.
    _shortRetries = <String, int>{};
    _generation++;
    final PinnedStopsController? controller = _controller;
    if (controller == null || controller.stations.isEmpty) {
      _etas = const {};
      return;
    }
    final int generation = _generation;
    _etas = const {};
    _fetchAll(generation);
    _timer = Timer.periodic(
      Duration(seconds: context.read<AppSettings>().refreshSeconds),
      (_) => _fetchAll(generation),
    );
  }

  Future<void> _fetchAll(int generation) async {
    _shortRetry?.cancel();
    _shortRetry = null;
    final PinnedStopsController? controller = _controller;
    if (controller == null || controller.stations.isEmpty) return;
    final BusRepository repository = context.read<BusRepository>();
    final Map<String, List<BusEta>> results = {};
    final Set<String> failed = <String>{};
    await Future.wait(
      controller.stations.map((PinnedStation pin) async {
        final RouteEntry? route = repository.routeByKey(pin.routeKey);
        if (route == null ||
            pin.seq < 0 ||
            pin.seq >= route.primaryStops.length) {
          return;
        }
        try {
          results[pin.id] = await _etaService.fetchRouteStop(route, pin.seq);
        } catch (_) {
          results[pin.id] = const [];
          failed.add(pin.id);
        }
      }),
    );
    if (!mounted || generation != _generation) return;
    setState(() => _etas = results);
    _maybeRetryCitybusShortly(controller, repository, results, failed);
  }

  /// Asks Citybus again shortly when a pinned stop answered without a row.
  ///
  /// The route page, the home tiles and this bar all show stops the same way,
  /// so the decision lives in [shouldRetryCitybusShortly] and only the timer is
  /// owned here. Every pin counts its own answers, because one stop can be
  /// publishing while another is not.
  void _maybeRetryCitybusShortly(
    PinnedStopsController controller,
    BusRepository repository,
    Map<String, List<BusEta>> results,
    Set<String> failed,
  ) {
    final int refreshSeconds = context.read<AppSettings>().refreshSeconds;
    bool retry = false;
    for (final PinnedStation pin in controller.stations) {
      final List<BusEta>? etas = results[pin.id];
      if (etas == null || failed.contains(pin.id)) continue;
      final RouteEntry? route = repository.routeByKey(pin.routeKey);
      if (route == null) continue;
      if (etas.any((BusEta eta) => eta.company == BusCompany.ctb)) {
        // The feed is publishing this stop again, so its next empty answer is
        // allowed its own retry.
        _shortRetries.remove(pin.id);
        continue;
      }
      final int used = _shortRetries[pin.id] ?? 0;
      if (!shouldRetryCitybusShortly(
        routeHasCitybus: routeServesCitybus(route.companies),
        etas: etas,
        refreshSeconds: refreshSeconds,
        shortRetriesUsed: used,
      )) {
        continue;
      }
      _shortRetries[pin.id] = used + 1;
      retry = true;
    }
    if (!retry) return;
    _shortRetry = Timer(citybusShortRetry, () {
      _shortRetry = null;
      if (mounted) _fetchAll(_generation);
    });
  }

  void _onStatusUpdate(EtaStatusUpdate update) {
    if (!mounted) return;
    final PinnedStopsController? controller = _controller;
    if (controller == null || controller.stations.isEmpty) return;
    final BusRepository repository = context.read<BusRepository>();
    bool changed = false;
    final Map<String, List<BusEta>> next = Map<String, List<BusEta>>.of(_etas);
    for (final PinnedStation pin in controller.stations) {
      if (pin.seq != update.seq) continue;
      final RouteEntry? route = repository.routeByKey(pin.routeKey);
      if (route == null || route.key != update.routeKey) continue;
      final List<BusEta>? current = next[pin.id];
      if (current == null) continue;
      final List<BusEta> updated = _etaService.applyCachedStatuses(
        route,
        pin.seq,
        current,
      );
      if (identical(updated, current)) continue;
      next[pin.id] = updated;
      changed = true;
    }
    if (changed) setState(() => _etas = next);
  }

  @override
  void dispose() {
    _controller?.removeListener(_handlePinsChanged);
    _timer?.cancel();
    _shortRetry?.cancel();
    _statusSubscription?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final AppSettings settings = context.watch<AppSettings>();
    final BusRepository repository = context.watch<BusRepository>();
    final List<PinnedStation> pins = context
        .watch<PinnedStopsController>()
        .stations;
    if (pins.isEmpty) return const SizedBox.shrink();

    final List<_PinnedChipData> items = [];
    for (final PinnedStation pin in pins) {
      final RouteEntry? route = repository.routeByKey(pin.routeKey);
      if (route == null ||
          pin.seq < 0 ||
          pin.seq >= route.primaryStops.length) {
        continue;
      }
      final String stopId = route.primaryStops[pin.seq];
      final StopEntry? stop = repository.stopById(stopId);
      final List<BusEta>? etas = _etas[pin.id];
      BusEta? next;
      for (final BusEta eta in etas ?? const <BusEta>[]) {
        if (eta.eta != null || eta.remark(settings.language).isNotEmpty) {
          next = eta;
          break;
        }
      }
      items.add(
        _PinnedChipData(
          pin: pin,
          route: route,
          stopName: stop?.displayName(settings.language) ?? stopId,
          rows: etas ?? const <BusEta>[],
          eta: next,
        ),
      );
    }
    if (items.isEmpty) return const SizedBox.shrink();

    return Material(
      color: theme.colorScheme.surfaceContainerLow,
      child: SafeArea(
        bottom: false,
        child: DecoratedBox(
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(color: theme.colorScheme.outlineVariant),
            ),
          ),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Row(
              children: [
                for (int index = 0; index < items.length; index++) ...[
                  _PinnedChip(
                    item: items[index],
                    settings: settings,
                    onUnpin: () => context.read<PinnedStopsController>().remove(
                      items[index].pin,
                    ),
                  ),
                  if (index != items.length - 1) const SizedBox(width: 8),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PinnedChipData {
  const _PinnedChipData({
    required this.pin,
    required this.route,
    required this.stopName,
    required this.rows,
    required this.eta,
  });

  final PinnedStation pin;
  final RouteEntry route;
  final String stopName;

  /// Every row the stop answered with, the chip's own [eta] included: one stale
  /// distance takes the stop's with it, so the label needs them all.
  final List<BusEta> rows;
  final BusEta? eta;
}

class _PinnedChip extends StatelessWidget {
  const _PinnedChip({
    required this.item,
    required this.settings,
    required this.onUnpin,
  });

  final _PinnedChipData item;
  final AppSettings settings;
  final VoidCallback onUnpin;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final String label = _etaLabel(item, settings);
    return Container(
      width: 214,
      padding: const EdgeInsets.fromLTRB(12, 2, 4, 2),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${routeDisplayName(item.route, settings.language)} · ${item.stopName}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelLarge,
                ),
                FadeIn(
                  key: ValueKey<String>(
                    item.eta == null
                        ? 'empty|${item.pin.id}'
                        : etaDisplayKey(item.eta!),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (item.eta?.shouldShowScheduleIcon(DateTime.now()) ??
                          false)
                        Padding(
                          padding: const EdgeInsets.only(right: 4),
                          child: Icon(
                            Icons.schedule,
                            size: 14,
                            color: theme.colorScheme.primary,
                          ),
                        ),
                      Flexible(
                        child: Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: theme.colorScheme.primary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          M3EIconButton(
            tooltip: settings.text('取消釘選', 'Unpin'),
            icon: const Icon(Icons.close),
            variant: M3EIconButtonVariant.standard,
            size: M3EIconButtonSize.xs,
            inflateHitTarget: false,
            onPressed: onUnpin,
          ),
        ],
      ),
    );
  }

  String _etaLabel(_PinnedChipData item, AppSettings settings) {
    final BusEta? eta = item.eta;
    if (eta == null) return '--';
    final DateTime? time = eta.eta;
    // Whatever the page cannot place is kept to the end of the label.
    final String? trailing = trailingEtaRemark(eta, settings.language);
    final String remark = trailing == null ? eta.remark(settings.language) : '';
    // KMB's own reason for having no departure is the route page's to say; the
    // chip says `--` like any other empty board. See [compactNoDepartureLabel].
    if (time == null && eta.isNoDeparture) {
      return compactNoDepartureLabel(eta, settings.language);
    }
    if (time == null) {
      final String? proprietary = _proprietaryOnlyLabel(eta, settings);
      final String message = <String>[
        if (proprietary != null) proprietary,
        if (remark.isNotEmpty) remark,
        if (etaStatusLabel(eta, settings.language) != null)
          etaStatusLabel(eta, settings.language)!,
        if (etaDistanceLabel(item.rows, eta, settings.language) != null)
          etaDistanceLabel(item.rows, eta, settings.language)!,
        ?trailing,
      ].join(' · ');
      return message.isEmpty ? '--' : message;
    }
    final DateTime hkTime = time.toUtc().add(const Duration(hours: 8));
    final String clock =
        proprietaryClockLabel(eta) ?? DateFormat('HH:mm').format(hkTime);
    final int minutes = time.difference(DateTime.now().toUtc()).inMinutes;
    final String? wait = etaWaitLabel(eta, settings, minutes);
    final String base = switch (settings.etaFormat) {
      EtaFormat.diff => wait ?? '',
      EtaFormat.exact => clock,
      EtaFormat.mixed => wait == null ? clock : '$clock · $wait',
    };
    final String liveStatus = <String?>[
      etaStatusLabel(eta, settings.language),
      etaDistanceLabel(item.rows, eta, settings.language),
      trailing,
    ].whereType<String>().where((String value) => value.isNotEmpty).join(' · ');
    if (base.isEmpty) return liveStatus.isEmpty ? '--' : liveStatus;
    return liveStatus.isEmpty ? base : '$base · $liveStatus';
  }
}

String? _proprietaryOnlyLabel(BusEta eta, AppSettings settings) {
  final String? time = proprietaryClockLabel(eta);
  final String? minutes = etaWaitLabel(eta, settings, null);
  final String base = switch (settings.etaFormat) {
    EtaFormat.diff => minutes ?? time ?? '',
    EtaFormat.exact => time ?? minutes ?? '',
    EtaFormat.mixed => <String?>[
      time,
      minutes,
    ].whereType<String>().where((String value) => value.isNotEmpty).join('  '),
  };
  return base.isEmpty ? null : base;
}
