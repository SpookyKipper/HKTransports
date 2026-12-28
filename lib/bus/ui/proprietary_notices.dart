import 'dart:async';

import 'package:flutter/material.dart';
import 'package:hktransports/app/notice_link.dart';
import 'package:hktransports/bus/model/bus_models.dart';
import 'package:hktransports/bus/notice/bbi_service.dart';
import 'package:hktransports/bus/notice/proprietary_notice_service.dart';
import 'package:hktransports/bus/notice/route_notice_cache.dart';
import 'package:hktransports/bus/notice/route_notice_rules.dart';
import 'package:hktransports/bus/state/app_settings.dart';
import 'package:hktransports/bus/nlb/nlb_timetable_service.dart';
import 'package:hktransports/bus/ui/official_links.dart';
import 'package:material_3_expressive/material_3_expressive.dart';
import 'package:provider/provider.dart';

class ProprietaryNoticesTab extends StatelessWidget {
  const ProprietaryNoticesTab({super.key, required this.route});

  final RouteEntry route;

  @override
  Widget build(BuildContext context) {
    final AppSettings settings = context.watch<AppSettings>();
    final bool hasKmb = route.companies.contains(BusCompany.kmb);
    final bool hasCtb = route.companies.contains(BusCompany.ctb);
    final bool showNlbFareTable =
        route.companies.contains(BusCompany.nlb) &&
        settings.isProprietaryEnabled(ProprietaryEndpoint.nlbProprietaryData);
    final bool showNlbRouteNotices =
        route.companies.contains(BusCompany.nlb) &&
        settings.isProprietaryEnabled(ProprietaryEndpoint.nlbRouteNotices);
    final bool showKmbNews =
        hasKmb &&
        settings.isProprietaryEnabled(ProprietaryEndpoint.kmbAnnouncements);
    final bool showCtbSpecial =
        hasCtb &&
        settings.isProprietaryEnabled(
          ProprietaryEndpoint.citybusSpecialNotices,
        );
    final bool showCtbRouteNotices =
        hasCtb &&
        settings.isProprietaryEnabled(ProprietaryEndpoint.citybusRouteNotices);
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: [
        if (showNlbFareTable) _NlbFareTableNotice(route: route),
        if (showNlbRouteNotices)
          _AsyncNoticeSection(
            key: ValueKey<String>('nlb-route-${settings.language}'),
            title: settings.text('嶼巴路線通告', 'NLB route notices'),
            creditHost: 'www.nlb.com.hk',
            errorText: settings.text(
              '未能載入嶼巴路線通告',
              'Could not load NLB route notices',
            ),
            loader: () async {
              final List<NlbRouteNotice> notices = await NlbTimetableService
                  .instance
                  .fetchRouteNotices(route, settings.language);
              return <ProprietaryNotice>[
                for (final NlbRouteNotice notice in notices)
                  ProprietaryNotice(
                    title: notice.title,
                    date: notice.date,
                    url: notice.url,
                  ),
              ];
            },
          ),
        if (showKmbNews)
          _AsyncNoticeSection(
            key: ValueKey<String>('kmb-${settings.language}'),
            title: settings.text('九巴路線最新消息', 'KMB route news'),
            creditHost: ProprietaryNoticeService.kmbHost,
            errorText: settings.text(
              '未能載入九巴路線最新消息',
              'Could not load KMB route news',
            ),
            // The page reads these as it opens, so this list costs no request.
            // The section-fare announcement is a fare rather than a change to
            // the route, and the fares tab offers it instead.
            loader: () async => kmbNoticesWithoutFares(
              await RouteNoticeCache.instance.kmbAnnouncements(
                route,
                zh: settings.isChinese,
              ),
            ),
            retryLoader: () async => kmbNoticesWithoutFares(
              await RouteNoticeCache.instance.kmbAnnouncements(
                route,
                zh: settings.isChinese,
                refresh: true,
              ),
            ),
          ),
        if (showCtbSpecial || showCtbRouteNotices)
          _CitybusNotices(
            route: route,
            showSpecial: showCtbSpecial,
            showRouteNotices: showCtbRouteNotices,
          ),
      ],
    );
  }
}

/// What a route's own pages say about short-haul section fares.
///
/// KMB says it in an announcement, Citybus in its remarks, and NLB in the note
/// above its fare table — the one wording worth showing as it is written. Each
/// feed is read on its own, and the note under the ETA rows appears when any of
/// them says the route sells the fare.
class SectionFareInfo {
  const SectionFareInfo({this.announced = false, this.nlbAnnounced = false});

  /// Whether KMB or Citybus says the route sells section fares.
  final bool announced;

  /// Whether NLB's fare note says the route sells section fares.
  final bool nlbAnnounced;

  bool get hasSectionFare => announced || nlbAnnounced;
}

/// Reads the section-fare answer from whichever of the three feeds is on.
Future<SectionFareInfo> loadSectionFareInfo(
  RouteEntry route,
  AppSettings settings,
) async {
  bool announced = false;
  bool nlbAnnounced = false;
  if (route.companies.contains(BusCompany.kmb) &&
      settings.isProprietaryEnabled(ProprietaryEndpoint.kmbAnnouncements)) {
    try {
      announced =
          kmbSectionFareNotice(
            await RouteNoticeCache.instance.kmbAnnouncements(
              route,
              zh: settings.isChinese,
            ),
          ) !=
          null;
    } catch (_) {
      // A failed read says nothing either way, so the fare stays away.
    }
  }
  if (!announced &&
      route.companies.contains(BusCompany.ctb) &&
      settings.isProprietaryEnabled(ProprietaryEndpoint.citybusRemarks)) {
    try {
      announced = citybusAnnouncesSectionFare(
        await RouteNoticeCache.instance.citybusRemarks(
          route,
          zh: settings.isChinese,
        ),
      );
    } catch (_) {
      // Same as above.
    }
  }
  if (!announced &&
      route.companies.contains(BusCompany.nlb) &&
      settings.isProprietaryEnabled(ProprietaryEndpoint.nlbProprietaryData)) {
    try {
      nlbAnnounced =
          nlbSectionFareLine(
            (await NlbTimetableService.instance.fetchRouteData(
              route,
              settings.language,
            ))?.fareNote,
          ) !=
          null;
    } catch (_) {
      // The page is read when it opens, so a failure here means there is no
      // note to show rather than a slow one.
    }
  }
  return SectionFareInfo(announced: announced, nlbAnnounced: nlbAnnounced);
}

/// The fares and discounts a route offers, kept apart from its notices.
///
/// A fare is not a change to the route: KMB lists the fact that a line sells
/// section fares among its announcements, and both operators keep their
/// interchange discounts in a table of their own. This tab is where a reader
/// looks for either, and the notices tab is left to what the route is doing
/// today.
class RouteFaresTab extends StatefulWidget {
  const RouteFaresTab({super.key, required this.route});

  final RouteEntry route;

  @override
  State<RouteFaresTab> createState() => _RouteFaresTabState();
}

class _RouteFaresTabState extends State<RouteFaresTab> {
  /// KMB's announcement of the route's fares in detail, `96 車費詳情`.
  ProprietaryNotice? _fareDetails;

  /// KMB's announcement that the route sells section fares.
  ProprietaryNotice? _sectionFare;
  String? _loadKey;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final AppSettings settings = context.read<AppSettings>();
    final String key =
        '${settings.language}'
        '|${settings.isProprietaryEnabled(ProprietaryEndpoint.kmbAnnouncements)}';
    if (key == _loadKey) return;
    _loadKey = key;
    _fareDetails = null;
    _sectionFare = null;
    _load(settings, key);
  }

  Future<void> _load(AppSettings settings, String key) async {
    if (!settings.isProprietaryEnabled(ProprietaryEndpoint.kmbAnnouncements)) {
      return;
    }
    ProprietaryNotice? fareDetails;
    ProprietaryNotice? sectionFare;
    try {
      final List<ProprietaryNotice> notices = await RouteNoticeCache.instance
          .kmbAnnouncements(widget.route, zh: settings.isChinese);
      fareDetails = kmbFareDetailsNotice(notices);
      sectionFare = kmbSectionFareNotice(notices);
    } catch (_) {
      // A failed read leaves the cards away rather than guessing.
      return;
    }
    if (!mounted || _loadKey != key) return;
    setState(() {
      _fareDetails = fareDetails;
      _sectionFare = sectionFare;
    });
  }

  @override
  Widget build(BuildContext context) {
    final AppSettings settings = context.watch<AppSettings>();
    final ProprietaryNotice? fareDetails = _fareDetails;
    final ProprietaryNotice? sectionFare = _sectionFare;
    final bool hasKmb = widget.route.companies.contains(BusCompany.kmb);
    final bool hasCtb = widget.route.companies.contains(BusCompany.ctb);
    final bool showKmbBbi =
        hasKmb &&
        settings.isProprietaryEnabled(ProprietaryEndpoint.kmbInterchange);
    final bool showCtbBbi =
        hasCtb &&
        settings.isProprietaryEnabled(ProprietaryEndpoint.citybusInterchange);
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      children: [
        // KMB's fare list first, then the section-fare announcement, then the
        // discounts: the two announcements describe the fares themselves and the
        // interchange table is what they buy.
        if (fareDetails != null) _KmbNoticeCard(notice: fareDetails),
        if (sectionFare != null) _KmbSectionFareNotice(notice: sectionFare),
        if (showKmbBbi)
          _BbiSection(company: BusCompany.kmb, route: widget.route),
        if (showCtbBbi)
          _BbiSection(
            company: BusCompany.ctb,
            route: widget.route,
            topMargin: showKmbBbi || sectionFare != null || fareDetails != null
                ? 0
                : 12,
          ),
      ],
    );
  }
}

/// Citybus' interchange discounts, as the card a Citybus-only remarks tab
/// opens with.
class CitybusInterchangeCard extends StatelessWidget {
  const CitybusInterchangeCard({super.key, required this.route});

  final RouteEntry route;

  @override
  Widget build(BuildContext context) {
    return _BbiSection(company: BusCompany.ctb, route: route, topMargin: 0);
  }
}

/// KMB's announcement of the route's fares, as a button.
///
/// The notice is a page KMB publishes, so the card opens it. Its own title says
/// the route number and the words and nothing else — `19 車費詳情` — so the card
/// reads the app's title alone rather than that line twice.
class _KmbNoticeCard extends StatelessWidget {
  const _KmbNoticeCard({required this.notice});

  final ProprietaryNotice notice;

  @override
  Widget build(BuildContext context) {
    final AppSettings settings = context.watch<AppSettings>();
    final String title = settings.text('車費詳情', 'Fare details');
    final Uri? url = notice.url;
    return Card.filled(
      margin: const EdgeInsets.only(top: 12, bottom: 8),
      child: ListTile(
        leading: const Icon(Icons.receipt_long_outlined),
        title: Text(title),
        onTap: url == null
            ? null
            : () => openNotice(context, url: url.toString(), title: title),
      ),
    );
  }
}

/// KMB's own announcement that the route sells section fares, as a button.
///
/// The announcement is the only place KMB says it, so the button opens KMB's
/// page for it.
class _KmbSectionFareNotice extends StatelessWidget {
  const _KmbSectionFareNotice({required this.notice});

  final ProprietaryNotice notice;

  @override
  Widget build(BuildContext context) {
    final AppSettings settings = context.watch<AppSettings>();
    final String title = settings.text('短途分段收費資訊', 'Short-haul section fare');
    final Uri? url = notice.url;
    return Card.filled(
      margin: const EdgeInsets.only(top: 12, bottom: 8),
      child: ListTile(
        leading: const Icon(Icons.payments_outlined),
        title: Text(title),
        subtitle: Text(notice.title),
        // KMB publishes the announcement as a page, not as a document, so the
        // viewer must open it as one.
        onTap: url == null
            ? null
            : () => openNotice(context, url: url.toString(), title: title),
      ),
    );
  }
}

class _NlbFareTableNotice extends StatefulWidget {
  const _NlbFareTableNotice({required this.route});

  final RouteEntry route;

  @override
  State<_NlbFareTableNotice> createState() => _NlbFareTableNoticeState();
}

class _NlbFareTableNoticeState extends State<_NlbFareTableNotice> {
  Future<NlbRoutePageData?>? _future;
  String? _language;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final String language = context.read<AppSettings>().language;
    if (_language == language) return;
    _language = language;
    _load(language);
  }

  @override
  void didUpdateWidget(covariant _NlbFareTableNotice oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.route.key != widget.route.key ||
        oldWidget.route.nlbRouteId != widget.route.nlbRouteId) {
      _load(_language ?? context.read<AppSettings>().language);
    }
  }

  void _load(String language) {
    _future = NlbTimetableService.instance.fetchRouteData(
      widget.route,
      language,
    );
  }

  @override
  Widget build(BuildContext context) {
    final AppSettings settings = context.watch<AppSettings>();
    final ThemeData theme = Theme.of(context);
    final Uri uri = Uri.parse(nlbFareTableUrl(widget.route.nlbRouteId));
    final String title = settings.text('車資表', 'Fare Table');
    final Future<NlbRoutePageData?>? future = _future;
    return Card.filled(
      margin: const EdgeInsets.only(bottom: 8),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListTile(
            title: Text(title),
            onTap: () => openNotice(
              context,
              url: uri.toString(),
              title: title,
              forcePdf: true,
            ),
          ),
          if (future != null)
            FutureBuilder<NlbRoutePageData?>(
              future: future,
              builder:
                  (
                    BuildContext context,
                    AsyncSnapshot<NlbRoutePageData?> snapshot,
                  ) {
                    final String note = snapshot.data?.fareNote?.trim() ?? '';
                    if (note.isEmpty) return const SizedBox.shrink();
                    return Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                      child: Text(
                        note,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    );
                  },
            ),
        ],
      ),
    );
  }
}

class CitybusStopNotices extends StatelessWidget {
  const CitybusStopNotices({super.key, required this.stopId});

  final String stopId;

  @override
  Widget build(BuildContext context) {
    final AppSettings settings = context.watch<AppSettings>();
    if (!settings.isProprietaryEnabled(
      ProprietaryEndpoint.citybusStopNotices,
    )) {
      return const SizedBox.shrink();
    }
    return _AsyncNoticeSection(
      key: ValueKey<String>('ctb-stop-$stopId-${settings.language}'),
      title: settings.text('城巴站務通告', 'Citybus stop notices'),
      titleStyle: Theme.of(context).textTheme.titleSmall,
      creditHost: ProprietaryNoticeService.citybusHost,
      showTopDivider: true,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      errorText: settings.text(
        '未能載入城巴站務通告',
        'Could not load Citybus stop notices',
      ),
      loader: () => const ProprietaryNoticeService().fetchCitybusStopNotices(
        stopId,
        zh: settings.isChinese,
      ),
    );
  }
}

class _CitybusNotices extends StatefulWidget {
  const _CitybusNotices({
    required this.route,
    required this.showSpecial,
    required this.showRouteNotices,
  });

  final RouteEntry route;
  final bool showSpecial;
  final bool showRouteNotices;

  @override
  State<_CitybusNotices> createState() => _CitybusNoticesState();
}

class _CitybusNoticesState extends State<_CitybusNotices> {
  bool _specialHasNotices = false;
  bool _routeHasNotices = false;

  void _setSpecialHasNotices(bool value) {
    if (!mounted || _specialHasNotices == value) return;
    setState(() => _specialHasNotices = value);
  }

  void _setRouteHasNotices(bool value) {
    if (!mounted || _routeHasNotices == value) return;
    setState(() => _routeHasNotices = value);
  }

  @override
  Widget build(BuildContext context) {
    final AppSettings settings = context.watch<AppSettings>();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.showSpecial)
          _AsyncNoticeSection(
            key: ValueKey<String>('ctb-special-${settings.language}'),
            title: settings.text('城巴特別通告', 'Citybus special notices'),
            errorText: settings.text(
              '未能載入城巴特別通告',
              'Could not load Citybus special notices',
            ),
            onHasDataChanged: _setSpecialHasNotices,
            // The page reads this as it opens for the banner over the map, so
            // the section costs no request of its own.
            loader: () => RouteNoticeCache.instance.citybusSpecialNotices(
              widget.route,
              zh: settings.isChinese,
            ),
            retryLoader: () => RouteNoticeCache.instance.citybusSpecialNotices(
              widget.route,
              zh: settings.isChinese,
              refresh: true,
            ),
          ),
        if (widget.showRouteNotices)
          _AsyncNoticeSection(
            key: ValueKey<String>('ctb-route-${settings.language}'),
            title: settings.text('城巴路線乘客通告', 'Citybus route passenger notices'),
            errorText: settings.text(
              '未能載入城巴路線乘客通告',
              'Could not load Citybus route notices',
            ),
            onHasDataChanged: _setRouteHasNotices,
            loader: () => const ProprietaryNoticeService()
                .fetchCitybusRouteNotices(widget.route, zh: settings.isChinese),
          ),
        if (_specialHasNotices || _routeHasNotices)
          _CreditsLine(host: ProprietaryNoticeService.citybusHost),
      ],
    );
  }
}

class _AsyncNoticeSection extends StatefulWidget {
  const _AsyncNoticeSection({
    super.key,
    required this.title,
    required this.errorText,
    required this.loader,
    this.retryLoader,
    this.creditHost,
    this.titleStyle,
    this.showTopDivider = false,
    this.padding,
    this.onHasDataChanged,
  });

  final String title;
  final String errorText;
  final TextStyle? titleStyle;
  final Future<List<ProprietaryNotice>> Function() loader;

  /// What the retry reads, when it is not simply the loader again.
  ///
  /// A section fed from a memory hands out the answer it holds, and the answer
  /// it holds when the reader presses retry is the one that failed, so the retry
  /// asks the operator afresh instead.
  final Future<List<ProprietaryNotice>> Function()? retryLoader;
  final String? creditHost;
  final bool showTopDivider;
  final EdgeInsetsGeometry? padding;
  final ValueChanged<bool>? onHasDataChanged;

  @override
  State<_AsyncNoticeSection> createState() => _AsyncNoticeSectionState();
}

class _AsyncNoticeSectionState extends State<_AsyncNoticeSection> {
  List<ProprietaryNotice>? _notices;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool retry = false}) async {
    try {
      final List<ProprietaryNotice> notices = retry
          ? await (widget.retryLoader ?? widget.loader)()
          : await widget.loader();
      if (!mounted) return;
      setState(() {
        _notices = notices;
        _failed = false;
      });
      widget.onHasDataChanged?.call(notices.isNotEmpty);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _notices = null;
        _failed = true;
      });
      widget.onHasDataChanged?.call(false);
    }
  }

  void _retry() {
    setState(() {
      _notices = null;
      _failed = false;
    });
    _load(retry: true);
  }

  @override
  Widget build(BuildContext context) {
    if (_notices != null && _notices!.isEmpty && !_failed) {
      return const SizedBox.shrink();
    }
    final ThemeData theme = Theme.of(context);
    final Widget content = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 16, bottom: 8),
          child: Text(
            widget.title,
            style: widget.titleStyle ?? theme.textTheme.titleMedium,
          ),
        ),
        if (_failed)
          Row(
            children: [
              Icon(Icons.error_outline, color: theme.colorScheme.error),
              const SizedBox(width: 8),
              Expanded(child: Text(widget.errorText)),
              M3EButton.text(
                onPressed: _retry,
                child: Text(
                  Provider.of<AppSettings>(
                    context,
                    listen: false,
                  ).text('重試', 'Retry'),
                ),
              ),
            ],
          )
        else if (_notices == null)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: Center(child: M3ELoadingIndicator(size: 24)),
          )
        else ...[
          for (final ProprietaryNotice notice in _notices!)
            _NoticeCard(notice: notice),
          if (widget.creditHost != null) _CreditsLine(host: widget.creditHost!),
        ],
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.showTopDivider) const Divider(),
        if (widget.padding != null)
          Padding(padding: widget.padding!, child: content)
        else
          content,
      ],
    );
  }
}

String _noticeDisplayTitle(AppSettings settings, ProprietaryNotice notice) {
  return notice.title;
}

class _NoticeCard extends StatelessWidget {
  const _NoticeCard({required this.notice});

  final ProprietaryNotice notice;

  @override
  Widget build(BuildContext context) {
    final AppSettings settings = context.watch<AppSettings>();
    final bool special = notice.special;
    final String? detail = special ? null : notice.detail?.trim();
    final String meta = <String>[
      if (notice.date != null) notice.date!,
      if (detail != null && detail.isNotEmpty) detail,
    ].join('\n');
    final Uri? url = notice.url;
    final bool hasDetail = detail != null && detail.isNotEmpty;
    return Card.filled(
      margin: const EdgeInsets.only(bottom: 8),
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        title: Text(_noticeDisplayTitle(settings, notice)),
        subtitle: meta.isEmpty
            ? null
            : Text(meta, maxLines: 5, overflow: TextOverflow.ellipsis),
        trailing: !hasDetail ? null : const Icon(Icons.chevron_right),
        onTap: url != null
            ? () => openNotice(
                context,
                url: url.toString(),
                title: _noticeDisplayTitle(settings, notice),
              )
            : hasDetail
            ? () => _showNoticeDetails(context, <ProprietaryNotice>[notice])
            : null,
      ),
    );
  }
}

/// Shows one notice's own text, or the list of them the reader can open one by
/// one. [title] is what the caller calls them — a banner over the page names the
/// notices after the page's own wording rather than as 通告詳情.
void _showNoticeDetails(
  BuildContext context,
  List<ProprietaryNotice> notices, {
  String? title,
}) {
  final AppSettings settings = context.read<AppSettings>();
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (BuildContext sheetContext) {
      final ThemeData theme = Theme.of(sheetContext);
      final ColorScheme colors = theme.colorScheme;
      return SizedBox(
        height: MediaQuery.sizeOf(sheetContext).height * 0.8,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text(
                title ??
                    (notices.length == 1
                        ? notices.single.title
                        : settings.text('通告詳情', 'Notice details')),
                style: theme.textTheme.titleLarge,
              ),
            ),
            Expanded(
              child: ListView.separated(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
                itemCount: notices.length,
                separatorBuilder: (_, _) => const Divider(height: 24),
                itemBuilder: (BuildContext context, int index) {
                  final ProprietaryNotice notice = notices[index];
                  final String? detail = notice.detail?.trim();
                  final Uri? url = notice.url;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (notices.length > 1) ...[
                        Text(notice.title, style: theme.textTheme.titleMedium),
                        if (notice.date != null) ...[
                          const SizedBox(height: 4),
                          Text(
                            notice.date!,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ],
                        const SizedBox(height: 8),
                      ] else if (notice.date != null) ...[
                        Text(
                          notice.date!,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 8),
                      ],
                      if (detail != null && detail.isNotEmpty)
                        SelectableText(
                          detail,
                          style: theme.textTheme.bodyMedium,
                        ),
                      if (url != null) ...[
                        const SizedBox(height: 12),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: M3EButton.icon(
                            onPressed: () => openNotice(
                              sheetContext,
                              url: url.toString(),
                              title: notice.title,
                            ),
                            icon: const Icon(Icons.open_in_new),
                            label: Text(settings.text('開啟通告', 'Open notice')),
                          ),
                        ),
                      ],
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      );
    },
  );
}

/// A KMB notice that changes how this route runs, pinned over the page.
///
/// Citybus answers with a special-notice page of its own; KMB's equivalent is a
/// line in the ordinary announcement list with nothing to mark it out, so the
/// line is named for what it is rather than for where it came from. Only a
/// service change earns the spot: a stop relocation leaves the route running as
/// before and is still only worth its line in the notices tab.
class KmbServiceChangeBanner extends StatefulWidget {
  const KmbServiceChangeBanner({super.key, required this.route});

  final RouteEntry route;

  @override
  State<KmbServiceChangeBanner> createState() => _KmbServiceChangeBannerState();
}

class _KmbServiceChangeBannerState extends State<KmbServiceChangeBanner> {
  List<ProprietaryNotice> _notices = const <ProprietaryNotice>[];
  String? _loadKey;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final AppSettings settings = context.read<AppSettings>();
    final bool enabled =
        widget.route.companies.contains(BusCompany.kmb) &&
        settings.isProprietaryEnabled(ProprietaryEndpoint.kmbAnnouncements);
    final String key = '${settings.language}|$enabled';
    if (key == _loadKey) return;
    _loadKey = key;
    _notices = const <ProprietaryNotice>[];
    if (enabled) unawaited(_load(settings));
  }

  Future<void> _load(AppSettings settings) async {
    final String? key = _loadKey;
    try {
      final List<ProprietaryNotice> notices = kmbServiceChangeNotices(
        await RouteNoticeCache.instance.kmbAnnouncements(
          widget.route,
          zh: settings.isChinese,
        ),
      );
      if (!mounted || _loadKey != key) return;
      setState(() => _notices = notices);
    } catch (_) {
      // The notices tab reports a failed read; a banner over the page has
      // nothing to add to it, and a quiet page is what it looked like before.
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppSettings settings = context.watch<AppSettings>();
    final bool enabled =
        widget.route.companies.contains(BusCompany.kmb) &&
        settings.isProprietaryEnabled(ProprietaryEndpoint.kmbAnnouncements);
    if (!enabled || _notices.isEmpty) return const SizedBox.shrink();
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    final String title = _notices.length == 1
        ? settings.text('九巴服務調動', 'KMB service adjustments')
        : settings.text(
            '九巴服務調動 (${_notices.length})',
            'KMB service adjustments (${_notices.length})',
          );
    final ProprietaryNotice notice = _notices.first;
    final Uri? url = notice.url;
    // One notice is the page behind the banner. Several are a list the banner
    // cannot show: the reader is owed all of them, not whichever KMB happened to
    // put first, so the sheet lists each one and opens the page they choose.
    final VoidCallback? onTap = _notices.length > 1
        ? () => _showNoticeDetails(context, _notices, title: title)
        : url == null
        ? null
        : () => openNotice(context, url: url.toString(), title: notice.title);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Material(
        color: colors.secondaryContainer,
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
            child: Row(
              children: [
                Icon(
                  Icons.campaign_outlined,
                  size: 20,
                  color: colors.onSecondaryContainer,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: colors.onSecondaryContainer,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        notice.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSecondaryContainer,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(
                  Icons.chevron_right,
                  size: 20,
                  color: colors.onSecondaryContainer,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The line under the last arrival that says the route sells short-hop fares.
///
/// KMB announces it as 八達通及電子支付分段收費 among its announcements and
/// Citybus heads it 短途分段收費 inside its route remarks, so both feeds are read
/// and either one is enough. What the reader gets is the same single line,
/// because the app cannot price a hop without that operator's fare table: the
/// line warns that a fare may apply, and the two feeds agree on that much.
///
/// NLB says it in the note above its fare table — route 1 reads 所有班次均設雙程分段
/// 收費 — and that note is the line, word for word. The page is already read as it
/// opens (see `RoutePage._prefetchNlbPage`), so this only waits on a cached
/// answer and never on the fare table itself.
class SectionFareNote extends StatefulWidget {
  const SectionFareNote({super.key, required this.route});

  final RouteEntry route;

  @override
  State<SectionFareNote> createState() => _SectionFareNoteState();
}

class _SectionFareNoteState extends State<SectionFareNote> {
  SectionFareInfo _info = const SectionFareInfo();
  String? _loadKey;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final AppSettings settings = context.read<AppSettings>();
    final String key = _togglesKey(settings);
    if (key == _loadKey) return;
    _loadKey = key;
    _info = const SectionFareInfo();
    unawaited(_load(settings, key));
  }

  String _togglesKey(AppSettings settings) {
    return '${settings.language}'
        '|${settings.isProprietaryEnabled(ProprietaryEndpoint.kmbAnnouncements)}'
        '|${settings.isProprietaryEnabled(ProprietaryEndpoint.citybusRemarks)}'
        '|${settings.isProprietaryEnabled(ProprietaryEndpoint.nlbProprietaryData)}';
  }

  Future<void> _load(AppSettings settings, String key) async {
    SectionFareInfo info;
    try {
      info = await loadSectionFareInfo(widget.route, settings);
    } catch (_) {
      // A failed read says nothing either way, so the line stays away.
      return;
    }
    if (!mounted || _loadKey != key) return;
    if (info.hasSectionFare == _info.hasSectionFare) return;
    setState(() => _info = info);
  }

  @override
  Widget build(BuildContext context) {
    final AppSettings settings = context.watch<AppSettings>();
    final SectionFareInfo info = _info;
    if (!info.hasSectionFare) return const SizedBox.shrink();
    final ThemeData theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 2, bottom: 4),
      child: Text(
        // All three feeds only say that a fare may apply, so the line is the
        // app's own rather than any operator's wording.
        settings.text('留意短途分段收費', 'Short-haul section fare may be available'),
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

class CitybusSpecialNoticeBanner extends StatefulWidget {
  const CitybusSpecialNoticeBanner({super.key, required this.route});

  final RouteEntry route;

  @override
  State<CitybusSpecialNoticeBanner> createState() =>
      _CitybusSpecialNoticeBannerState();
}

class _CitybusSpecialNoticeBannerState
    extends State<CitybusSpecialNoticeBanner> {
  List<ProprietaryNotice>? _notices;
  String? _loadKey;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final AppSettings settings = context.read<AppSettings>();
    final bool enabled =
        widget.route.companies.contains(BusCompany.ctb) &&
        settings.isProprietaryEnabled(
          ProprietaryEndpoint.citybusSpecialNotices,
        );
    final String key = '${settings.language}|$enabled';
    if (key == _loadKey) return;
    _loadKey = key;
    _notices = enabled ? null : const <ProprietaryNotice>[];
    if (enabled) _load(settings.language, key);
  }

  Future<void> _load(String language, String key) async {
    try {
      // The page asks for this as it opens, so the notices tab lists the same
      // answer instead of asking Citybus for it a second time.
      final List<ProprietaryNotice> notices = await RouteNoticeCache.instance
          .citybusSpecialNotices(widget.route, zh: language != 'en');
      if (!mounted || _loadKey != key) return;
      setState(() => _notices = notices);
    } catch (_) {
      if (!mounted || _loadKey != key) return;
      setState(() => _notices = const <ProprietaryNotice>[]);
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppSettings settings = context.watch<AppSettings>();
    final bool enabled =
        widget.route.companies.contains(BusCompany.ctb) &&
        settings.isProprietaryEnabled(
          ProprietaryEndpoint.citybusSpecialNotices,
        );
    final List<ProprietaryNotice>? notices = _notices;
    if (!enabled || notices == null || notices.isEmpty) {
      return const SizedBox.shrink();
    }
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    // The notice answers for the whole route, both directions in one text, so
    // there is nothing to name beyond the label itself.
    final String title = settings.text('城巴特別通告', 'Citybus special notice');
    final ProprietaryNotice notice = notices.first;
    final Uri? url = notice.url;
    return Padding(
      // The block above brings its own 8 and the map below brings one too, so
      // this banner keeps its room above and none underneath: 8 between each
      // pair rather than 16 where two of them met.
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Material(
        color: colors.secondaryContainer,
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: url == null
              ? null
              : () => openNotice(
                  context,
                  url: url.toString(),
                  title: _noticeDisplayTitle(settings, notice),
                ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
            child: Row(
              children: [
                Icon(
                  Icons.campaign_outlined,
                  size: 20,
                  color: colors.onSecondaryContainer,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: colors.onSecondaryContainer,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(
                  Icons.chevron_right,
                  size: 20,
                  color: colors.onSecondaryContainer,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _BbiSection extends StatelessWidget {
  const _BbiSection({
    required this.company,
    required this.route,
    this.topMargin = 12,
  });

  final BusCompany company;
  final RouteEntry route;
  final double topMargin;

  @override
  Widget build(BuildContext context) {
    final AppSettings settings = context.watch<AppSettings>();
    final bool kmb = company == BusCompany.kmb;
    final String title = kmb
        ? settings.text('九巴/龍運轉乘優惠', 'KMB/LWB interchange discounts')
        : settings.text('城巴轉乘優惠', 'Citybus interchange discounts');

    return Card.filled(
      margin: EdgeInsets.only(top: topMargin, bottom: 8),
      child: ListTile(
        leading: const Icon(Icons.alt_route),
        title: Text(title),
        subtitle: Text(
          settings.text('點按查看轉乘優惠', 'Tap to view interchange discounts'),
        ),
        onTap: () => showDialog<void>(
          context: context,
          builder: (context) =>
              _BbiDialog(company: company, route: route, title: title),
        ),
      ),
    );
  }
}

class _BbiDialog extends StatefulWidget {
  const _BbiDialog({
    required this.company,
    required this.route,
    required this.title,
  });

  final BusCompany company;
  final RouteEntry route;
  final String title;

  @override
  State<_BbiDialog> createState() => _BbiDialogState();
}

class _BbiDialogState extends State<_BbiDialog> {
  BbiLeg _leg = BbiLeg.first;
  List<BbiEntry>? _entries;
  bool _failed = false;
  final TextEditingController _searchController = TextEditingController();
  String _query = '';

  @override
  void initState() {
    super.initState();
    _searchController.addListener(_onSearchTextChanged);
    _load();
  }

  @override
  void dispose() {
    _searchController.removeListener(_onSearchTextChanged);
    _searchController.dispose();
    super.dispose();
  }

  void _onSearchTextChanged() {
    final String value = _searchController.text;
    if (value == _query) return;
    setState(() => _query = value);
  }

  Future<void> _load() async {
    final BbiLeg requestedLeg = _leg;
    try {
      final AppSettings settings = context.read<AppSettings>();
      final BbiService service = const BbiService();
      final List<BbiEntry> entries = widget.company == BusCompany.kmb
          ? await service.loadKmb(
              widget.route,
              zh: settings.isChinese,
              leg: requestedLeg,
            )
          : await service.loadCitybus(
              widget.route,
              zh: settings.isChinese,
              leg: requestedLeg,
            );
      if (!mounted || requestedLeg != _leg) return;
      setState(() {
        _entries = entries;
        _failed = false;
      });
    } catch (_) {
      if (!mounted || requestedLeg != _leg) return;
      setState(() {
        _entries = null;
        _failed = true;
      });
    }
  }

  void _selectLeg(BbiLeg leg) {
    if (_leg == leg) return;
    setState(() {
      _leg = leg;
      _entries = null;
      _failed = false;
    });
    _load();
  }

  void _retry() {
    setState(() {
      _entries = null;
      _failed = false;
    });
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final AppSettings settings = context.watch<AppSettings>();
    final bool kmb = widget.company == BusCompany.kmb;
    final String host = kmb ? BbiService.kmbHost : BbiService.citybusHost;
    final ThemeData theme = Theme.of(context);
    final Color searchBackground = theme.colorScheme.surfaceContainerHighest;
    return Dialog(
      insetPadding: const EdgeInsets.all(12),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
      child: SizedBox(
        width: double.maxFinite,
        height: MediaQuery.sizeOf(context).height * 0.85,
        child: Column(
          children: [
            ListTile(
              title: Text(widget.title),
              subtitle: Text('Data from: $host'),
              trailing: M3EIconButton(
                tooltip: settings.text('關閉', 'Close'),
                variant: M3EIconButtonVariant.standard,
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: M3ESegmentedButton<BbiLeg>(
                segments: [
                  M3ESegment(
                    value: BbiLeg.first,
                    label: settings.text('本線為首程', 'First leg'),
                  ),
                  M3ESegment(
                    value: BbiLeg.second,
                    label: settings.text('本線為次程', 'Second leg'),
                  ),
                ],
                selected: {_leg},
                showSelectedIcon: false,
                onSelectionChanged: (Set<BbiLeg> selection) {
                  if (selection.isNotEmpty) _selectLeg(selection.first);
                },
              ),
            ),
            if (!_failed && _entries != null && _entries!.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: SearchBar(
                  controller: _searchController,
                  leading: const Icon(Icons.search),
                  hintText: settings.text('搜尋轉乘路線', 'Search transfer routes'),
                  backgroundColor: WidgetStatePropertyAll(searchBackground),
                  elevation: const WidgetStatePropertyAll(0),
                  shadowColor: const WidgetStatePropertyAll(Colors.transparent),
                  trailing: [
                    if (_query.isNotEmpty)
                      IconButton(
                        tooltip: settings.text('清除', 'Clear'),
                        onPressed: _searchController.clear,
                        icon: const Icon(Icons.close),
                      ),
                  ],
                ),
              ),
            const Divider(height: 1),
            Expanded(child: _content(context, settings)),
          ],
        ),
      ),
    );
  }

  Widget _content(BuildContext context, AppSettings settings) {
    if (_failed) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                settings.text('未能載入轉乘資料', 'Could not load interchange data'),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 8),
              M3EButton.text(
                onPressed: _retry,
                child: Text(settings.text('重試', 'Retry')),
              ),
            ],
          ),
        ),
      );
    }
    if (_entries == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const M3ELoadingIndicator(),
              const SizedBox(height: 12),
              Text(
                settings.text('正在載入轉乘資料', 'Loading interchange data'),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      );
    }
    final List<BbiEntry> allEntries = _entries!;
    final String query = _query.trim().toLowerCase();
    final List<BbiEntry> entries = query.isEmpty
        ? allEntries
        : allEntries.where((BbiEntry entry) {
            return entry.route.toLowerCase().contains(query) ||
                entry.destination.toLowerCase().contains(query) ||
                entry.stop.toLowerCase().contains(query);
          }).toList();
    if (entries.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            query.isEmpty
                ? settings.text('沒有適用路線', 'No routes applicable')
                : settings.text('沒有符合的轉乘路線', 'No matching transfer routes'),
            textAlign: TextAlign.center,
          ),
        ),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      itemCount: entries.length,
      itemBuilder: (context, index) {
        return _BbiCard(entry: entries[index], leg: _leg);
      },
    );
  }
}

class _BbiCard extends StatelessWidget {
  const _BbiCard({required this.entry, required this.leg});

  final BbiEntry entry;
  final BbiLeg leg;

  @override
  Widget build(BuildContext context) {
    final AppSettings settings = context.watch<AppSettings>();
    final ThemeData theme = Theme.of(context);
    return Card.filled(
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(entry.route, style: theme.textTheme.titleMedium),
                const SizedBox(width: 6),
                Text(
                  leg == BbiLeg.first
                      ? settings.text('次程', 'Second leg')
                      : settings.text('首程', 'First leg'),
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '${settings.text('往', 'to')} ${entry.destination}',
                    style: theme.textTheme.titleSmall,
                  ),
                ),
              ],
            ),
            if (entry.stop.isNotEmpty) ...[
              const SizedBox(height: 8),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.directions_bus_outlined,
                    size: 18,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 6),
                  Expanded(child: Text(entry.stop)),
                ],
              ),
            ],
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                if (entry.discount.isNotEmpty)
                  _BbiTag(icon: Icons.payments_outlined, label: entry.discount),
                if (entry.timeLimit.isNotEmpty)
                  _BbiTag(icon: Icons.schedule, label: entry.timeLimit),
                if (entry.consecutive.isNotEmpty)
                  _BbiTag(
                    icon: Icons.repeat,
                    label:
                        '${settings.text('連續', 'Consecutive')} ${entry.consecutive}',
                  ),
              ],
            ),
            if (entry.remark.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                entry.remark,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
            if (entry.detail.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                entry.detail,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _BbiTag extends StatelessWidget {
  const _BbiTag({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: theme.colorScheme.onSurfaceVariant),
          const SizedBox(width: 4),
          Flexible(child: Text(label, style: theme.textTheme.labelMedium)),
        ],
      ),
    );
  }
}

class _CreditsLine extends StatelessWidget {
  const _CreditsLine({required this.host});

  final String host;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 4),
      child: Text(
        'Data from: $host',
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}
