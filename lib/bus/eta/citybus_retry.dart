import 'package:hktransports/bus/eta/eta_models.dart';
import 'package:hktransports/bus/model/bus_models.dart';

/// How soon to ask Citybus again when it answered with nothing for a stop.
///
/// Citybus open data drops a stop's arrivals while it re-publishes them, and
/// the proprietary popup does the same between sessions, so a stop can come
/// back empty while a bus is still on its way. Five seconds is short enough to
/// catch the next publication and long enough not to hammer the feed.
const Duration citybusShortRetry = Duration(seconds: 5);

/// Whether a Citybus stop that answered without a Citybus row should be asked
/// again in [citybusShortRetry] instead of waiting for the next refresh.
///
/// The rule is shared by the route page and the home tiles, so a stop can never
/// be treated differently because of where it is shown.
///
/// - Only routes that Citybus serves can answer with a Citybus row.
/// - A refresh interval at or below the retry interval already asks sooner, so
///   a second timer would only double the requests.
/// - One retry per refresh: [alreadyRetried] keeps a feed that stays empty from
///   turning into a tight loop.
bool shouldRetryCitybusShortly({
  required bool routeHasCitybus,
  required Iterable<BusEta> etas,
  required int refreshSeconds,
  required bool alreadyRetried,
}) {
  if (!routeHasCitybus || alreadyRetried) return false;
  if (refreshSeconds <= citybusShortRetry.inSeconds) return false;
  return !etas.any((BusEta eta) => eta.company == BusCompany.ctb);
}

/// The Citybus company check every caller needs, kept next to the rule so a
/// caller cannot test a different thing.
bool routeServesCitybus(Iterable<BusCompany> companies) =>
    companies.contains(BusCompany.ctb);
