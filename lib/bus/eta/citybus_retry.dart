import 'package:hktransports/bus/eta/eta_models.dart';
import 'package:hktransports/bus/model/bus_models.dart';

/// How soon to ask Citybus again when it answered with nothing for a stop.
///
/// Citybus open data drops a stop's arrivals while it re-publishes them, and
/// the proprietary popup does the same between sessions, so a stop can come
/// back empty while a bus is still on its way. A second is short enough to
/// catch the next publication, which is what the page is waiting for.
const Duration citybusShortRetry = Duration(seconds: 1);

/// How many short retries one visit to a stop gets.
///
/// Two, and then the feed is left alone until the user's own interval comes
/// round: a stop that stays empty is a stop with no bus, and asking every
/// second would spend the whole interval on it. The count belongs to the visit,
/// so it starts again when the page or the stop on it changes.
const int citybusShortRetryLimit = 2;

/// Whether a Citybus stop that answered without a Citybus row should be asked
/// again in [citybusShortRetry] instead of waiting for the next refresh.
///
/// The rule is shared by the route page and the home tiles, so a stop can never
/// be treated differently because of where it is shown.
///
/// - Only routes that Citybus serves can answer with a Citybus row.
/// - A refresh interval at or below the retry interval already asks sooner, so
///   a second timer would only double the requests.
/// - [shortRetriesUsed] caps the retries, so a feed that stays empty falls back
///   to the user's interval instead of turning into a tight loop.
/// - The retry exists because a Citybus stop can come back empty while a bus is
///   still on its way. On a jointly operated line KMB answers every stop from
///   one request, so the page is not empty and the next cycle brings the
///   Citybus rows anyway; a row of another operator with a real departure is
///   therefore enough, and no second is spent asking again.
bool shouldRetryCitybusShortly({
  required bool routeHasCitybus,
  required Iterable<BusEta> etas,
  required int refreshSeconds,
  required int shortRetriesUsed,
}) {
  if (!routeHasCitybus) return false;
  if (shortRetriesUsed >= citybusShortRetryLimit) return false;
  if (refreshSeconds <= citybusShortRetry.inSeconds) return false;
  if (etas.any((BusEta eta) => eta.company == BusCompany.ctb)) return false;
  return !etas.any(
    (BusEta eta) => eta.company != BusCompany.ctb && eta.hasUsableEta,
  );
}

/// The Citybus company check every caller needs, kept next to the rule so a
/// caller cannot test a different thing.
bool routeServesCitybus(Iterable<BusCompany> companies) =>
    companies.contains(BusCompany.ctb);
