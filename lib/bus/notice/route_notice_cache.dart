import 'package:hktransports/bus/model/bus_models.dart';
import 'package:hktransports/bus/notice/citybus_remarks_service.dart';
import 'package:hktransports/bus/notice/proprietary_notice_service.dart';

/// One route's operator notices, read once and handed out again.
///
/// The route page needs the same Citybus special notice its notices tab lists,
/// and the fares tab needs the same KMB announcements the `車費詳情` card and the
/// section-fare line open with. Reading them through here lets the page ask as it
/// opens and lets a tab opened afterwards show what those requests already
/// brought back, instead of asking the operator again for lists the page is
/// already holding.
class RouteNoticeCache {
  RouteNoticeCache._();

  static final RouteNoticeCache instance = RouteNoticeCache._();

  /// How long an answer is handed out before the operator is asked again.
  ///
  /// Announcements change by the day and route remarks hardly at all, so an
  /// answer this old is still the truth; asking again on every visit would cost
  /// a request per visit to show the same words.
  static const Duration _lifetime = Duration(minutes: 10);

  final _Memory<List<ProprietaryNotice>> _kmbAnnouncements =
      _Memory<List<ProprietaryNotice>>();
  final _Memory<List<CitybusRemarkLine>?> _citybusRemarks =
      _Memory<List<CitybusRemarkLine>?>();
  final _Memory<List<ProprietaryNotice>> _citybusSpecialNotices =
      _Memory<List<ProprietaryNotice>>();
  final _Memory<List<ProprietaryNotice>> _citybusRouteNotices =
      _Memory<List<ProprietaryNotice>>();

  /// This route's KMB announcements, asked of KMB at most once per lifetime.
  ///
  /// A [refresh] read is what the notices tab's retry and the fares tab's retry
  /// use: the answer it is replacing is the one that failed, so handing it back
  /// again would only show the same error.
  Future<List<ProprietaryNotice>> kmbAnnouncements(
    RouteEntry route, {
    required bool zh,
    bool refresh = false,
  }) {
    return _kmbAnnouncements.read(
      _keyOf(route, zh),
      () =>
          const ProprietaryNoticeService().fetchKmbAnnouncements(route, zh: zh),
      refresh: refresh,
    );
  }

  /// This route's Citybus remarks, asked of Citybus at most once per lifetime.
  Future<List<CitybusRemarkLine>?> citybusRemarks(
    RouteEntry route, {
    required bool zh,
    bool refresh = false,
  }) {
    return _citybusRemarks.read(
      _keyOf(route, zh),
      () => const CitybusRemarksService().fetchRemarks(route, zh: zh),
      refresh: refresh,
    );
  }

  /// This route's Citybus special notice, asked of Citybus once per lifetime.
  ///
  /// The notice answers for both directions in one text, so the banner over the
  /// map and the notices tab read the same answer here rather than each asking.
  Future<List<ProprietaryNotice>> citybusSpecialNotices(
    RouteEntry route, {
    required bool zh,
    bool refresh = false,
  }) {
    return _citybusSpecialNotices.read(
      _keyOf(route, zh),
      () => const ProprietaryNoticeService().fetchCitybusSpecialNotices(
        route,
        zh: zh,
      ),
      refresh: refresh,
    );
  }

  /// The passenger notices Citybus keeps for this route, one read per lifetime.
  Future<List<ProprietaryNotice>> citybusRouteNotices(
    RouteEntry route, {
    required bool zh,
    bool refresh = false,
  }) {
    return _citybusRouteNotices.read(
      _keyOf(route, zh),
      () => const ProprietaryNoticeService().fetchCitybusRouteNotices(
        route,
        zh: zh,
      ),
      refresh: refresh,
    );
  }

  String _keyOf(RouteEntry route, bool zh) => '${route.key}|$zh';
}

/// Answers kept under keys, each handed out until its lifetime runs out.
class _Memory<T> {
  final Map<String, _Answer<T>> _answers = <String, _Answer<T>>{};

  Future<T> read(
    String key,
    Future<T> Function() fetch, {
    required bool refresh,
  }) {
    final _Answer<T>? held = _answers[key];
    if (!refresh && held != null && held.isFresh) return held.future;
    final Future<T> future = fetch();
    _answers[key] = _Answer<T>(future, DateTime.now());
    return future;
  }
}

class _Answer<T> {
  const _Answer(this.future, this.fetchedAt);

  final Future<T> future;
  final DateTime fetchedAt;

  bool get isFresh =>
      DateTime.now().difference(fetchedAt) < RouteNoticeCache._lifetime;
}
