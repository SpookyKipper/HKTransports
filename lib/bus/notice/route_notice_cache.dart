import 'package:hktransports/bus/model/bus_models.dart';
import 'package:hktransports/bus/notice/citybus_remarks_service.dart';
import 'package:hktransports/bus/notice/proprietary_notice_service.dart';

/// One route's operator notices, read once and handed out again.
///
/// The route page needs the same KMB announcements the notices tab lists, and
/// the section-fare line needs the same Citybus remarks the remarks tab lists.
/// Reading them through here lets the page ask as it opens and lets a tab opened
/// afterwards show what that request already brought back, instead of asking the
/// operator a second time for a list the page is already holding.
class RouteNoticeCache {
  RouteNoticeCache._();

  static final RouteNoticeCache instance = RouteNoticeCache._();

  /// How long an answer is handed out before the operator is asked again.
  ///
  /// Announcements change by the day and route remarks hardly at all, so an
  /// answer this old is still the truth; asking again on every visit would cost
  /// a request per visit to show the same words.
  static const Duration _lifetime = Duration(minutes: 10);

  final Map<String, _Answer<List<ProprietaryNotice>>> _kmbAnnouncements =
      <String, _Answer<List<ProprietaryNotice>>>{};
  final Map<String, _Answer<List<CitybusRemarkLine>?>> _citybusRemarks =
      <String, _Answer<List<CitybusRemarkLine>?>>{};

  /// This route's KMB announcements, asked of KMB at most once per lifetime.
  ///
  /// A [refresh] read is what the notices tab's retry uses: the answer it is
  /// replacing is the one that failed, so handing it back again would only show
  /// the same error.
  Future<List<ProprietaryNotice>> kmbAnnouncements(
    RouteEntry route, {
    required bool zh,
    bool refresh = false,
  }) {
    final String key = '${route.key}|$zh';
    final _Answer<List<ProprietaryNotice>>? held = _kmbAnnouncements[key];
    if (!refresh && held != null && held.isFresh) return held.future;
    final Future<List<ProprietaryNotice>> future =
        const ProprietaryNoticeService().fetchKmbAnnouncements(route, zh: zh);
    _kmbAnnouncements[key] = _Answer<List<ProprietaryNotice>>(
      future,
      DateTime.now(),
    );
    return future;
  }

  /// This route's Citybus remarks, asked of Citybus at most once per lifetime.
  Future<List<CitybusRemarkLine>?> citybusRemarks(
    RouteEntry route, {
    required bool zh,
    bool refresh = false,
  }) {
    final String key = '${route.key}|$zh';
    final _Answer<List<CitybusRemarkLine>?>? held = _citybusRemarks[key];
    if (!refresh && held != null && held.isFresh) return held.future;
    final Future<List<CitybusRemarkLine>?> future =
        const CitybusRemarksService().fetchRemarks(route, zh: zh);
    _citybusRemarks[key] = _Answer<List<CitybusRemarkLine>?>(
      future,
      DateTime.now(),
    );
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
