import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:hktransports/bus/citybus/citybus_routelist_service.dart';
import 'package:hktransports/bus/data/bus_repository.dart';
import 'package:hktransports/bus/data/route_departures.dart';
import 'package:hktransports/bus/kmb/kmb_route_list.dart';
import 'package:hktransports/bus/kmb/kmb_route_data_service.dart';
import 'package:hktransports/bus/model/bus_models.dart';
import 'package:hktransports/bus/model/route_category.dart';
import 'package:hktransports/bus/model/route_display_name.dart';
import 'package:hktransports/bus/state/app_settings.dart';
import 'package:hktransports/bus/ui/route_service_description.dart';
import 'package:hktransports/bus/ui/nlb_route_special_tag.dart';
import 'package:hktransports/bus/ui/route_name_subtitle.dart';
import 'package:hktransports/bus/ui/route_special_tag.dart';
import 'package:hktransports/bus/ui/route_number_pad.dart';
import 'package:material_3_expressive/material_3_expressive.dart';
import 'package:provider/provider.dart';

final ValueNotifier<bool> searchKeypadVisible = ValueNotifier<bool>(true);

class SearchPage extends StatefulWidget {
  const SearchPage({super.key});

  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  String _query = '';
  RouteCategory _category = RouteCategory.all;

  /// The numbers the list has opened, each with the direction it was opened in.
  final Set<String> _openDepartures = <String>{};

  /// The rows of the last search once the operators' own lists have answered,
  /// and what those answers were for.
  List<RouteDepartures>? _proprietaryGroups;
  String? _proprietaryGroupsKey;

  /// [groups] with the operators' own answers in place of the bundled list.
  ///
  /// Citybus publishes 796P towards 尖沙咀東 once, where the bundled list holds an
  /// `O` entry and an `OI` one for it, so the shape of the list is Citybus'
  /// answer. KMB answers with a route list of its own: 49E is not in the bundled
  /// list at all, X42C is missing trips, and 43 of its directions are still
  /// named after the stop the open list ends them at, so its rows are KMB's.
  /// Both answers are read asynchronously, so the rows are drawn grouped as
  /// bundled and redrawn when they arrive.
  List<RouteDepartures> _proprietaryRows(
    AppSettings settings,
    BusRepository repository,
    List<RouteEntry> results,
    List<RouteDepartures> groups,
  ) {
    final bool kmb = settings.isProprietaryEnabled(
      ProprietaryEndpoint.kmbRouteDatabase,
    );
    final bool citybus = settings.isProprietaryEnabled(
      ProprietaryEndpoint.citybusDatabase,
    );
    if (!kmb && !citybus) return groups;
    final String key =
        '$_query|${_category.name}|${settings.language}|$kmb|$citybus';
    if (key != _proprietaryGroupsKey) {
      _proprietaryGroupsKey = key;
      _proprietaryGroups = null;
      final String language = settings.language;
      final RouteCategory category = _category;
      final String query = _query;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        unawaited(
          _resolveGroups(
            repository,
            query,
            results,
            groups,
            key: key,
            language: language,
            kmb: kmb,
            citybus: citybus,
            category: category,
          ),
        );
      });
    }
    return _proprietaryGroups ?? groups;
  }

  Future<void> _resolveGroups(
    BusRepository repository,
    String query,
    List<RouteEntry> results,
    List<RouteDepartures> groups, {
    required String key,
    required String language,
    required bool kmb,
    required bool citybus,
    required RouteCategory category,
  }) async {
    List<RouteDepartures> resolved = groups;
    if (kmb) {
      final List<KmbRouteRow>? rows = await KmbRouteDataService.instance
          .routeRows();
      if (rows != null) {
        final List<RouteEntry> bundled = repository.searchRouteNumbers(query);
        final Set<String> bundledKeys = <String>{
          for (final RouteEntry route in bundled) route.key,
        };
        final List<RouteEntry> entries = kmbRouteEntries(
          query: query,
          rows: rows,
          bundled: bundled,
        );
        // A number the bundled list does not carry at all — 49E — is a route the
        // app can open by itself, so it answers to its key and its slug like the
        // rest, and the number pad offers its letters.
        repository.registerRoutes(
          entries.where((RouteEntry route) => !bundledKeys.contains(route.key)),
        );
        // KMB's own rows are the KMB rows: the bundled entries for the number
        // are not drawn beside them, except the trips KMB's file names nothing
        // for — 690 towards 中環 is the list's `01` trip beside KMB's `02` one,
        // which its file describes and leaves the `01` trip to the list.
        final Set<String> unansweredKeys = <String>{
          for (final RouteEntry route in kmbUnansweredBundled(
            bundled: results,
            rows: rows,
          ))
            route.key,
        };
        final List<RouteEntry> shown = <RouteEntry>[
          for (final RouteEntry route in results)
            if (!route.companies.contains(BusCompany.kmb) ||
                unansweredKeys.contains(route.key))
              route,
          ...entries.where(
            (RouteEntry route) => routeMatchesCategory(route, category),
          ),
        ]..sort(compareRoutes);
        resolved = groupRouteDepartures(shown);
      }
    }
    if (citybus) {
      // Citybus' own rows are the Citybus rows: the bundled entries for a number
      // are not drawn beside them. A row Citybus does not answer for — a 九巴
      // departure of a jointly operated number — is the row it already was.
      final List<RouteEntry> own = <RouteEntry>[];
      final List<RouteDepartures> unanswered = <RouteDepartures>[];
      for (final RouteDepartures group in resolved) {
        final ({List<RouteEntry> routes, String? destination}) answer =
            await CitybusRoutelistService.instance.departuresFor(
              group.routes.first,
              language,
              group.routes,
            );
        if (answer.routes.isEmpty) {
          unanswered.add(group);
          continue;
        }
        own.addAll(answer.routes);
      }
      if (own.isNotEmpty) {
        // One departure per Citybus row. A bundled departure that works part of
        // a row answers that row as well, so the same row arrives once per
        // bundled departure until it is taken out.
        final List<RouteEntry> unique = await CitybusRoutelistService.instance
            .uniqueDepartures(own, language);
        // The row opens by its slug, so the departures Citybus publishes alone —
        // 14's 10889, which the bundled list does not carry — have to answer to
        // one; see [BusDatabase.registerRoute]. A departure that leads a row
        // without being registered is a row the page cannot open.
        repository.registerRoutes(unique);
        resolved =
            <RouteDepartures>[...groupCitybusDepartures(unique), ...unanswered]
              ..sort(
                (RouteDepartures first, RouteDepartures second) =>
                    compareRoutes(first.primary, second.primary),
              );
      }
    }
    if (!mounted || key != _proprietaryGroupsKey) return;
    setState(() => _proprietaryGroups = resolved);
  }

  void _appendNumber(String value) {
    setState(() => _query += value);
  }

  void _backspaceNumber() {
    if (_query.isEmpty) return;
    setState(() => _query = _query.substring(0, _query.length - 1));
  }

  void _clearNumber() {
    if (_query.isEmpty) return;
    setState(() => _query = '');
  }

  @override
  Widget build(BuildContext context) {
    final AppSettings settings = context.watch<AppSettings>();
    final BusRepository repository = context.watch<BusRepository>();

    if (!repository.hasData) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 112),
        children: [
          Center(
            child: Text(settings.text('請先下載路線資料', 'Download route data first')),
          ),
          const SizedBox(height: 16),
          Center(
            child: M3EButton.filled(
              onPressed: () => context.push('/updateData'),
              child: Text(settings.text('下載路線資料', 'Download route data')),
            ),
          ),
        ],
      );
    }

    final List<RouteEntry> allResults = repository.searchRouteNumbers(_query);
    final List<RouteEntry> results = allResults
        .where((RouteEntry route) => routeMatchesCategory(route, _category))
        .toList();
    // One row per number and bound, with the departures listed under it: a
    // special trip is published as an entry of its own, and the reader wants the
    // number, not every departure of it.
    final List<RouteDepartures> groups = _proprietaryRows(
      settings,
      repository,
      results,
      groupRouteDepartures(results),
    );
    final double leftColumnWidth = results.fold<double>(
      routeCompactColumnWidth,
      (double width, RouteEntry route) =>
          math.max(width, routeColumnWidth(route, settings.language)),
    );
    final Set<String> possibleChars = repository.possibleRouteChars(_query);

    return ValueListenableBuilder<bool>(
      valueListenable: searchKeypadVisible,
      builder: (BuildContext context, bool keypadVisible, _) {
        return Stack(
          clipBehavior: Clip.hardEdge,
          children: [
            Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                  child: _buildNumberBar(context, settings),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 0, 8),
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (final RouteCategory category
                            in RouteCategory.values)
                          Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: ChoiceChip(
                              label: Text(category.label(settings.language)),
                              selected: _category == category,
                              onSelected: (bool selected) {
                                if (!selected) return;
                                setState(() => _category = category);
                              },
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                Expanded(
                  child: results.isEmpty
                      ? Padding(
                          padding: EdgeInsets.only(
                            bottom: keypadVisible ? 360 : 0,
                          ),
                          child: Center(
                            child: Text(
                              allResults.isEmpty
                                  ? settings.text(
                                      '沒有符合的路線',
                                      'No matching routes',
                                    )
                                  : settings.text(
                                      '此類別沒有符合的路線',
                                      'No routes in this category',
                                    ),
                            ),
                          ),
                        )
                      : ListView.separated(
                          padding: EdgeInsets.only(
                            bottom: keypadVisible ? 368 : 120,
                          ),
                          itemCount: groups.length,
                          separatorBuilder: (context, index) =>
                              const Divider(height: 1),
                          itemBuilder: (context, index) {
                            final RouteDepartures group = groups[index];
                            final RouteEntry route = group.primary;
                            final String groupKey = routeDepartureKey(route);
                            final bool open = _openDepartures.contains(
                              groupKey,
                            );
                            final Widget line = InkWell(
                              onTap: () {
                                repository.addRecent(route);
                                context.push('/route/${route.slug}');
                              },
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                  vertical: 12,
                                ),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.center,
                                  children: [
                                    SizedBox(
                                      width: leftColumnWidth,
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          FittedBox(
                                            fit: BoxFit.scaleDown,
                                            alignment: Alignment.centerLeft,
                                            child: Text(
                                              routeDisplayName(
                                                route,
                                                settings.language,
                                              ),
                                              maxLines: 1,
                                              softWrap: false,
                                              style: Theme.of(
                                                context,
                                              ).textTheme.titleLarge,
                                            ),
                                          ),
                                          Text(
                                            route.companiesLabel(
                                              settings.language,
                                            ),
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                            style: Theme.of(context)
                                                .textTheme
                                                .bodySmall
                                                ?.copyWith(
                                                  color: Theme.of(context)
                                                      .colorScheme
                                                      .onSurfaceVariant,
                                                  height: 1.1,
                                                ),
                                          ),
                                          if (route.isSpecial)
                                            Padding(
                                              padding: const EdgeInsets.only(
                                                top: 2,
                                              ),
                                              child: FittedBox(
                                                fit: BoxFit.scaleDown,
                                                alignment: Alignment.centerLeft,
                                                child: RouteSpecialTag(
                                                  label: settings.text(
                                                    '特別班',
                                                    'Special',
                                                  ),
                                                ),
                                              ),
                                            )
                                          else
                                            NlbRouteSpecialTag(
                                              route: route,
                                              language: settings.language,
                                              enabled: routeNameEnabled(
                                                route,
                                                settings,
                                              ),
                                              padding: const EdgeInsets.only(
                                                top: 2,
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Text(
                                            '${settings.text('往', 'to')} ${route.dest.get(settings.language)}',
                                          ),
                                          RouteNameSubtitle(
                                            key: ValueKey<String>(
                                              '${route.key}|${settings.language}|'
                                              '${routeNameEnabled(route, settings)}',
                                            ),
                                            route: route,
                                            text: route.orig.get(
                                              settings.language,
                                            ),
                                            language: settings.language,
                                            enabled: routeNameEnabled(
                                              route,
                                              settings,
                                            ),
                                            style: Theme.of(context)
                                                .textTheme
                                                .bodySmall
                                                ?.copyWith(
                                                  color: Theme.of(context)
                                                      .colorScheme
                                                      .onSurfaceVariant,
                                                ),
                                          ),
                                          if (group.hasVariants)
                                            // The row stands for several
                                            // departures and each of them has
                                            // its own wording, so printing one
                                            // would name the others wrongly.
                                            // The count says how many ways the
                                            // number runs, and the list under
                                            // it says which is which.
                                            Padding(
                                              padding: const EdgeInsets.only(
                                                top: 2,
                                              ),
                                              child: Text(
                                                settings.text(
                                                  '${group.routes.length}種走線',
                                                  '${group.routes.length} variants',
                                                ),
                                                style: Theme.of(context)
                                                    .textTheme
                                                    .bodySmall
                                                    ?.copyWith(
                                                      color: Theme.of(
                                                        context,
                                                      ).colorScheme.primary,
                                                      fontWeight:
                                                          FontWeight.w500,
                                                    ),
                                              ),
                                            )
                                          else
                                            RouteServiceDescription(
                                              route: route,
                                              language: settings.language,
                                              kmbEnabled: settings
                                                  .isProprietaryEnabled(
                                                    ProprietaryEndpoint
                                                        .kmbRouteDatabase,
                                                  ),
                                              citybusEnabled: settings
                                                  .isProprietaryEnabled(
                                                    ProprietaryEndpoint
                                                        .citybusDatabase,
                                                  ),
                                              fallback: '',
                                              builder:
                                                  (
                                                    BuildContext context,
                                                    String label,
                                                  ) {
                                                    if (label.isEmpty) {
                                                      return const SizedBox.shrink();
                                                    }
                                                    return Padding(
                                                      padding:
                                                          const EdgeInsets.only(
                                                            top: 2,
                                                          ),
                                                      child: Text(
                                                        label,
                                                        maxLines: 2,
                                                        overflow: TextOverflow
                                                            .ellipsis,
                                                        style: Theme.of(context)
                                                            .textTheme
                                                            .bodySmall
                                                            ?.copyWith(
                                                              color:
                                                                  Theme.of(
                                                                        context,
                                                                      )
                                                                      .colorScheme
                                                                      .primary,
                                                              fontWeight:
                                                                  FontWeight
                                                                      .w500,
                                                            ),
                                                      ),
                                                    );
                                                  },
                                            ),
                                        ],
                                      ),
                                    ),
                                    if (group.hasVariants)
                                      Padding(
                                        padding: const EdgeInsets.only(
                                          left: 4,
                                          right: 4,
                                        ),
                                        child: M3EIconButton(
                                          tooltip: settings.text(
                                            '所有班次',
                                            'All departures',
                                          ),
                                          variant:
                                              M3EIconButtonVariant.standard,
                                          onPressed: () => setState(() {
                                            if (!_openDepartures.remove(
                                              groupKey,
                                            )) {
                                              _openDepartures.add(groupKey);
                                            }
                                          }),
                                          icon: Icon(
                                            open
                                                ? Icons.expand_less
                                                : Icons.expand_more,
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            );
                            if (!group.hasVariants) return line;
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                line,
                                if (open)
                                  for (final RouteEntry departure
                                      in group.routes)
                                    _RouteDepartureLine(
                                      route: departure,
                                      settings: settings,
                                      onTap: () {
                                        repository.addRecent(departure);
                                        context.push(
                                          '/route/${departure.slug}',
                                        );
                                      },
                                    ),
                              ],
                            );
                          },
                        ),
                ),
              ],
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: IgnorePointer(
                ignoring: !keypadVisible,
                child: ExcludeFocus(
                  excluding: !keypadVisible,
                  child: ExcludeSemantics(
                    excluding: !keypadVisible,
                    child: AnimatedSlide(
                      offset: keypadVisible ? Offset.zero : const Offset(0, 1),
                      duration: const Duration(milliseconds: 260),
                      curve: Curves.easeOutCubic,
                      child: RepaintBoundary(
                        child: Container(
                          width: double.infinity,
                          color: Theme.of(
                            context,
                          ).colorScheme.surfaceContainerLow,
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 112),
                          child: RouteNumberPad(
                            possibleChars: possibleChars,
                            hasQuery: _query.isNotEmpty,
                            onCharacter: _appendNumber,
                            onBackspace: _backspaceNumber,
                            onClear: _clearNumber,
                            clearTooltip: settings.text('清除', 'Clear'),
                            backspaceTooltip: settings.text('刪除', 'Backspace'),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildNumberBar(BuildContext context, AppSettings settings) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainerHigh,
      shape: const StadiumBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        // The bar brings the keypad back and does nothing else: a second tap on
        // it leaves the keypad up, so the reader cannot lose the pad by aiming
        // at the field they are reading. Hiding it stays with the toolbar
        // button, which is the one control that says so.
        onTap: () => searchKeypadVisible.value = true,
        child: SizedBox(
          height: 56,
          child: Row(
            children: [
              const SizedBox(width: 16),
              Icon(Icons.search, color: scheme.onSurfaceVariant),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  _query.isEmpty
                      ? settings.text('路線號碼', 'Route number')
                      : _query,
                  style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                    color: _query.isEmpty
                        ? scheme.onSurfaceVariant
                        : scheme.onSurface,
                    letterSpacing: _query.isEmpty ? null : 2,
                  ),
                ),
              ),
              if (_query.isNotEmpty)
                M3EIconButton(
                  tooltip: settings.text('清除', 'Clear'),
                  variant: M3EIconButtonVariant.standard,
                  onPressed: _clearNumber,
                  icon: const Icon(Icons.close),
                ),
              const SizedBox(width: 8),
            ],
          ),
        ),
      ),
    );
  }
}

/// One departure of the number the list has open, read under its own row.
///
/// The same number in the same direction can be served from more than one
/// origin, and Citybus gives each of those a description of its own, so the line
/// says where the departure starts and what makes it special.
class _RouteDepartureLine extends StatelessWidget {
  const _RouteDepartureLine({
    required this.route,
    required this.settings,
    required this.onTap,
  });

  final RouteEntry route;
  final AppSettings settings;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(32, 8, 16, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Flexible(
                  child: Text(
                    '${settings.text('往', 'to')} ${route.dest.get(settings.language)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium,
                  ),
                ),
                if (route.isSpecial) ...[
                  const SizedBox(width: 6),
                  RouteSpecialTag(label: settings.text('特別班', 'Special')),
                ],
              ],
            ),
            RouteNameSubtitle(
              key: ValueKey<String>(
                '${route.key}|${settings.language}|'
                '${routeNameEnabled(route, settings)}',
              ),
              route: route,
              text: route.orig.get(settings.language),
              language: settings.language,
              enabled: routeNameEnabled(route, settings),
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            RouteServiceDescription(
              route: route,
              language: settings.language,
              kmbEnabled: settings.isProprietaryEnabled(
                ProprietaryEndpoint.kmbRouteDatabase,
              ),
              citybusEnabled: settings.isProprietaryEnabled(
                ProprietaryEndpoint.citybusDatabase,
              ),
              fallback: '',
              builder: (BuildContext context, String label) {
                if (label.isEmpty) return const SizedBox.shrink();
                return Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    label,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.primary,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}
