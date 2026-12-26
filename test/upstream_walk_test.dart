import 'package:flutter_test/flutter_test.dart';
import 'package:hktransports/bus/eta/bus_position_resolver.dart';
import 'package:hktransports/bus/eta/eta_models.dart';
import 'package:hktransports/bus/eta/upstream_walk.dart';
import 'package:hktransports/bus/model/bus_models.dart';

DateTime at(int hour, int minute, [int second = 0]) =>
    DateTime.utc(2026, 11, 29, hour - 8, minute, second);

/// One departure row, with a distance when the proprietary feed reports one.
BusEta row(
  DateTime? eta, {
  double? distanceKm,
  bool otherServiceBus = false,
  String? statusZh,
  bool kmbProprietary = false,
  String remarkZh = '',
  String remarkEn = '',
}) {
  return BusEta(
    company: BusCompany.kmb,
    eta: eta,
    remarkZh: remarkZh,
    remarkEn: remarkEn,
    destZh: '',
    destEn: '',
    etaSeq: 1,
    distanceKm: distanceKm,
    otherServiceBus: otherServiceBus,
    statusZh: statusZh,
    kmbProprietary: kmbProprietary,
  );
}

List<BusEta> rows(List<DateTime?> times) {
  return <BusEta>[for (final DateTime? time in times) row(time)];
}

List<BusEta> measured(DateTime time, double distanceKm) {
  return <BusEta>[row(time, distanceKm: distanceKm)];
}

/// One row of a trip the feed has not sent out yet.
BusEta pending(DateTime? eta) {
  return BusEta(
    company: BusCompany.ctb,
    eta: eta,
    remarkZh: '',
    remarkEn: '',
    destZh: '',
    destEn: '',
    etaSeq: 1,
    statusZh: '未開出',
  );
}

List<BusEta> pendingRows(List<DateTime?> times) {
  return <BusEta>[for (final DateTime? time in times) pending(time)];
}

/// The route-wide response KMB sends, keyed by the 1-based stop sequence.
///
/// [timesByIndex] is keyed by the app's 0-based route position, so a stop that
/// is missing from the feed is simply absent here too.
Map<int, List<BusEta>> routeEtas(Map<int, List<BusEta>> byIndex) {
  return <int, List<BusEta>>{
    for (final MapEntry<int, List<BusEta>> entry in byIndex.entries)
      entry.key + 1: entry.value,
  };
}

void main() {
  group('row helpers', () {
    test('a route-wide list gives its first two departure times', () {
      final StopEtaRows? compared = stopRowsFromRouteEtas(<BusEta>[
        row(at(12, 5)),
        row(at(12, 20)),
        row(at(12, 35)),
      ]);
      expect(compared?.first, at(12, 5));
      expect(compared?.second, at(12, 20));
    });

    test('a notice row is not a time', () {
      final StopEtaRows? compared = stopRowsFromRouteEtas(<BusEta>[
        row(null),
        row(at(12, 5)),
      ]);
      expect(compared?.first, at(12, 5));
      expect(compared?.second, isNull);
    });

    test('a stop with no times has nothing to compare', () {
      expect(stopRowsFromRouteEtas(<BusEta>[row(null)]), isNull);
    });

    test('a row that is a minute past still waits for its bus', () {
      // The KMB proprietary feed answers `HH:mm`, so a row the page shows as
      // `<1 分鐘` is already behind the clock while the bus is short of the stop.
      final DateTime now = at(12, 30, 40);
      expect(etaWaitsForItsBus(row(at(12, 30), distanceKm: 1.4), now), isTrue);
      expect(etaWaitsForItsBus(row(at(12, 28), distanceKm: 1.4), now), isFalse);
    });

    test('a row with no distance is read from its clock', () {
      final DateTime now = at(12, 30);
      // A feed that reports no distance for one row reports none for that bus,
      // so the clock decides: a row still ahead is a bus still coming.
      expect(etaWaitsForItsBus(row(at(12, 35)), now), isTrue);
      // A row whose minute has run out no longer waits for its bus.
      expect(etaWaitsForItsBus(row(at(12, 28)), now), isFalse);
      // Zero distance is the bus standing there, and another trip's row says
      // nothing about a bus coming here.
      expect(etaWaitsForItsBus(row(at(12, 35), distanceKm: 0), now), isFalse);
      expect(
        etaWaitsForItsBus(
          row(at(12, 35), distanceKm: 1.4, otherServiceBus: true),
          now,
        ),
        isFalse,
      );
    });

    test('a distance that cannot be this departure\'s is not read', () {
      // A stop's board answers where the bus it last saw there is, so a
      // departure still ten minutes out can come back `0 km` — the bus in
      // front. The scan then has only the row's clock to go on.
      final DateTime now = DateTime.now().toUtc();
      final BusEta staleRow = row(
        now.add(const Duration(minutes: 15)),
        distanceKm: 0,
      );
      expect(etaDistanceKm(staleRow), isNull);
      expect(etaWaitsForItsBus(staleRow, now), isTrue);
      // A bus a few streets away keeps its number.
      final BusEta onItsWay = row(
        now.add(const Duration(minutes: 15)),
        distanceKm: 1.4,
      );
      expect(etaDistanceKm(onItsWay), 1.4);
      expect(etaWaitsForItsBus(onItsWay, now), isTrue);
      // And so does one close enough that the board and the clock agree.
      final BusEta nearlyHere = row(
        now.add(const Duration(minutes: 1)),
        distanceKm: 0,
      );
      expect(etaDistanceKm(nearlyHere), 0);
      expect(etaWaitsForItsBus(nearlyHere, now), isFalse);
    });

    test('the marker reads a notice row through its distance', () {
      final BusEta notice = row(null, distanceKm: 0.4);
      expect(firstRowWithTime(<BusEta>[notice]), same(notice));
      expect(firstDepartureRow(<BusEta>[notice]), isNull);
    });
  });

  group('KMB route-wide walk', () {
    UpstreamWalk? walk(
      Map<int, List<BusEta>> byIndex, {
      required int expanded,
      Map<int, List<BusEta>>? proprietary,
      bool previousArrived = false,
      bool upstreamScan = true,
      DateTime? now,
      Map<int, List<BusEta>>? relayed,
    }) {
      final Map<int, List<BusEta>> open = routeEtas(byIndex);
      return walkKmbRoute(
        expandedIndex: expanded,
        stopCount: byIndex.length,
        expandedRows: byIndex[expanded] ?? const <BusEta>[],
        openRouteEtas: open,
        // The proprietary response is keyed 0-based, like the app.
        proprietaryRouteEtas: proprietary,
        relayedRouteEtas: relayed,
        upstreamScan: upstreamScan,
        previousArrived: previousArrived,
        previousGapMeters: 500,
        now: now,
      );
    }

    test('the origin is reported when every pair agrees', () {
      final UpstreamWalk? result = walk(<int, List<BusEta>>{
        0: rows(<DateTime?>[at(12, 1), at(12, 20)]),
        1: rows(<DateTime?>[at(12, 3), at(12, 22)]),
        2: rows(<DateTime?>[at(12, 5), at(12, 24)]),
        3: rows(<DateTime?>[at(12, 7), at(12, 26)]),
      }, expanded: 3);
      expect(result!.target.stopIndex, 0);
      expect(result.target.heldAt, isNull);
      expect(result.target.reachedBound, -1);
      // Nothing measured the bus short of the first stop, so the answer is a
      // departure the page may announce.
      expect(result.originDistanceKm, isNull);
    });

    test('the distance left to the first stop is the walk’s own reading', () {
      // The first stop's row reports the road between it and the second, which
      // is a bus that has left: the page hides that answer (see
      // [originAnswerIsUnconfirmed]).
      final UpstreamWalk? result = walk(
        <int, List<BusEta>>{
          0: rows(<DateTime?>[at(12, 1), at(12, 20)]),
          1: rows(<DateTime?>[at(12, 3), at(12, 22)]),
          2: rows(<DateTime?>[at(12, 5), at(12, 24)]),
          3: rows(<DateTime?>[at(12, 7), at(12, 26)]),
        },
        expanded: 3,
        proprietary: <int, List<BusEta>>{
          0: measured(at(12, 1), 1.2),
          3: measured(at(12, 7), 0),
        },
        now: at(12, 10),
      );
      expect(result!.originDistanceKm, 1.2);
    });

    test('a diverted route steps over the stops it does not serve', () {
      // Live 296D towards 九龍站 at 18:47: seven stops answered
      // `臨時改道暫停預報` between 唐明街公園 and 將軍澳隧道轉車站, and open data
      // answered them a row with no time. Read as the end of the walk, the stop
      // below the block was named as the next one while the bus was at the
      // origin. The block is passed over, so the pair is compared with 尚德總站.
      final UpstreamWalk? result = walk(
        <int, List<BusEta>>{
          0: rows(<DateTime?>[at(12, 1), at(12, 25)]),
          1: rows(<DateTime?>[at(12, 3), at(12, 27)]),
          2: rows(<DateTime?>[null]),
          3: rows(<DateTime?>[null]),
          4: rows(<DateTime?>[null]),
          5: rows(<DateTime?>[at(12, 20), at(12, 44)]),
        },
        expanded: 5,
        proprietary: <int, List<BusEta>>{
          2: <BusEta>[row(null, remarkZh: '臨時改道暫停預報')],
          3: <BusEta>[row(null, remarkZh: '臨時改道暫停預報')],
          4: <BusEta>[row(null, remarkZh: '臨時改道暫停預報')],
        },
      );
      expect(result!.target.stopIndex, 0);
    });

    test('without the notice the same block ends the walk', () {
      // The same response without the diversion notices: nothing is known about
      // those stops, so the walk does not step over them.
      final UpstreamWalk? result = walk(<int, List<BusEta>>{
        0: rows(<DateTime?>[at(12, 1), at(12, 25)]),
        1: rows(<DateTime?>[at(12, 3), at(12, 27)]),
        2: rows(<DateTime?>[null]),
        3: rows(<DateTime?>[null]),
        4: rows(<DateTime?>[null]),
        5: rows(<DateTime?>[at(12, 20), at(12, 44)]),
      }, expanded: 5);
      expect(result!.target.stopIndex, 5);
    });

    test('a stop whose board answered another bus proves nothing', () {
      // The stop above the viewed one lists an earlier bus with 20 m left to it
      // and, behind it, a departure fifteen minutes out reading zero: the board
      // answered with the bus it last saw there, so neither row's number can
      // place a bus. Nothing is proved reached.
      final DateTime clock = DateTime.now().toUtc();
      final UpstreamWalk? result = walk(
        <int, List<BusEta>>{
          0: rows(<DateTime?>[clock.add(const Duration(minutes: 3))]),
          1: rows(<DateTime?>[clock.add(const Duration(minutes: 6))]),
          2: <BusEta>[
            row(clock.subtract(const Duration(minutes: 2)), distanceKm: 0.02),
            row(clock.add(const Duration(minutes: 15)), distanceKm: 0),
          ],
          3: rows(<DateTime?>[clock.add(const Duration(minutes: 18))]),
        },
        expanded: 3,
        now: clock,
      );
      expect(result!.target.reachedBound, -1);
    });

    test('a stop the feed does not answer ends the walk below it', () {
      final UpstreamWalk? result = walk(<int, List<BusEta>>{
        0: rows(<DateTime?>[at(12, 1)]),
        1: rows(<DateTime?>[at(12, 3)]),
        // no entry for stop 2
        3: rows(<DateTime?>[at(12, 7)]),
      }, expanded: 3);
      expect(result!.target.stopIndex, 3);
    });

    test('a disagreeing pair keeps the stop below the break', () {
      // KMB 116: at the further stop the first row falls 159 s while the second
      // falls 657 s, so the two rows are not the same bus.
      final UpstreamWalk? result = walk(<int, List<BusEta>>{
        1: rows(<DateTime?>[at(12, 50, 48), at(13, 3, 33)]),
        2: rows(<DateTime?>[at(12, 48, 9), at(12, 52, 36)]),
      }, expanded: 2);
      expect(result!.target.stopIndex, 2);
    });

    test('a bus KMB relays is the bus the walk follows', () {
      // 690 towards 康盛花園 at 22:02, as the feeds had it. Open data answers one
      // KMB trip at stops 1 to 13 — 22:10 leaving 交易廣場 and later — while a 城巴
      // bus reaches 中環街市 through 鵝頸橋 at 22:03 to 22:08. The relayed rows are
      // that bus's clock, and the walk has to follow it: the timetable alone said
      // every one of those stops waited for a departure from the terminus with a
      // bus two stops away.
      final Map<int, List<BusEta>> open = <int, List<BusEta>>{
        0: rows(<DateTime?>[at(22, 10)]),
        1: rows(<DateTime?>[at(22, 11, 1)]),
        2: rows(<DateTime?>[at(22, 12, 47)]),
        3: rows(<DateTime?>[at(22, 14, 43)]),
        4: rows(<DateTime?>[at(22, 15, 29)]),
        5: rows(<DateTime?>[at(22, 16, 46)]),
        6: rows(<DateTime?>[at(22, 17, 58)]),
        7: rows(<DateTime?>[at(22, 19, 3)]),
        8: rows(<DateTime?>[at(22, 21, 36)]),
        9: rows(<DateTime?>[at(22, 22, 51)]),
        10: rows(<DateTime?>[at(22, 23, 58)]),
        11: rows(<DateTime?>[at(22, 27, 41)]),
        12: rows(<DateTime?>[at(22, 29, 39)]),
      };
      final Map<int, List<BusEta>> relayed = <int, List<BusEta>>{
        9: rows(<DateTime?>[at(22, 3), at(22, 22)]),
        10: rows(<DateTime?>[at(22, 6), at(22, 24)]),
        11: rows(<DateTime?>[at(22, 7), at(22, 26)]),
        12: rows(<DateTime?>[at(22, 8), at(22, 27)]),
      };
      // That bus is before 中環街市, so 中環街市 is where it calls next — not the
      // terminus twenty stops away, and not the stop the reader is looking at.
      for (final int expanded in <int>[9, 10, 11]) {
        expect(
          walk(
            open,
            expanded: expanded,
            now: at(22, 2),
            relayed: relayed,
          )!.target.stopIndex,
          9,
          reason: 'expanded $expanded',
        );
      }
      // Above it there is no nearer bus, so the terminus departure is the answer.
      expect(
        walk(
          open,
          expanded: 5,
          now: at(22, 2),
          relayed: relayed,
        )!.target.stopIndex,
        0,
      );
    });

    test('proprietary distances prove a stop the bus has passed', () {
      final UpstreamWalk? result = walk(
        <int, List<BusEta>>{
          0: rows(<DateTime?>[at(11, 50)]),
          1: rows(<DateTime?>[at(11, 55)]),
          2: rows(<DateTime?>[at(12, 0)]),
          3: rows(<DateTime?>[at(12, 5)]),
        },
        expanded: 3,
        proprietary: <int, List<BusEta>>{
          0: measured(at(11, 50), 3.0),
          1: measured(at(11, 55), 0.9),
          2: measured(at(12, 0), 0.5),
          3: measured(at(12, 5), 0.2),
        },
      );
      // The times alone say stop 0. The distance to stop 2 is shorter than the
      // distance to stop 1, so the bus has passed stop 2 and cannot be heading
      // for anything before it.
      expect(result!.target.reachedBound, 2);
      expect(result.target.stopIndex, 3);
    });

    test('the nearer stop is the answer even when the gap would pin back', () {
      final Map<int, List<BusEta>> times = <int, List<BusEta>>{
        1: rows(<DateTime?>[at(11, 55)]),
        2: rows(<DateTime?>[at(12, 0)]),
      };
      // 0.05 km is inside the 500 m leg from stop 1, which is where the distance
      // itself draws the bus: the dot is not moved.
      final UpstreamWalk? nearer = walk(
        times,
        expanded: 2,
        proprietary: <int, List<BusEta>>{
          1: measured(at(11, 55), 0.9),
          2: measured(at(12, 0), 0.05),
        },
      );
      expect(nearer!.target.stopIndex, 2);
      expect(nearer.target.heldAt, isNull);

      // More road left to stop 2 than the leg between the two stops can hold, so
      // the bus is at or behind stop 1 and the dot is drawn on it. Stop 1 is
      // where the bus is, not where it is going: the answer is stop 2, the stop
      // it calls at next, and the hold is what keeps the dot on stop 1.
      final UpstreamWalk? held = walk(
        times,
        expanded: 2,
        proprietary: <int, List<BusEta>>{
          1: measured(at(11, 55), 1.0),
          2: measured(at(12, 0), 1.4),
        },
      );
      expect(held!.target.stopIndex, 2);
      expect(held.target.heldAt, 1);
    });

    test('a distance from another trip proves nothing here', () {
      // Every row below the expanded stop came from a bus on the regular 彩明
      // trip (bus_service_type 1 on a service type 2 page), whose road runs six
      // kilometres before this page's first stop. Read as this route's own
      // column the distances fall towards the origin and claim the stops above
      // reached, which pulled the banner past the stop the ladder names.
      final UpstreamWalk? result = walk(
        <int, List<BusEta>>{
          0: <BusEta>[row(null)],
          1: rows(<DateTime?>[at(15, 16, 44)]),
          2: rows(<DateTime?>[at(15, 17, 51)]),
          3: rows(<DateTime?>[at(15, 19, 7)]),
        },
        expanded: 3,
        now: at(15, 30),
        proprietary: <int, List<BusEta>>{
          1: <BusEta>[
            row(at(15, 17, 18), distanceKm: 6.253, otherServiceBus: true),
          ],
          2: <BusEta>[
            row(at(15, 18, 25), distanceKm: 6.482, otherServiceBus: true),
          ],
          3: <BusEta>[
            row(at(15, 19, 42), distanceKm: 6.734, otherServiceBus: true),
          ],
        },
      );
      expect(result!.target.reachedBound, -1);
      expect(result.target.stopIndex, 1);
    });

    test('a stop still waiting for its bus has not been reached', () {
      // KMB 290A 特別班, stop 4 秀茂坪商場 at 14:55. The row the list follows is
      // the 15:16 departure, which is still at the origin, so every stop on the
      // way is ahead of the clock. The proprietary column read 7.0 km there and
      // 6.7, 6.5, 6.3 km above, the shape of a passed stop, because it belonged
      // to the bus at 利恒樓 eight stops on. The reached bound used to pull the
      // answer one stop past 秀明樓, the stop the ladder still had to reach.
      final UpstreamWalk? result = walk(
        <int, List<BusEta>>{
          0: <BusEta>[row(null)],
          1: rows(<DateTime?>[at(15, 16, 44), at(15, 35, 47)]),
          2: rows(<DateTime?>[at(15, 17, 51), at(15, 36, 54)]),
          3: rows(<DateTime?>[at(15, 19, 7), at(15, 38, 9)]),
        },
        expanded: 3,
        now: at(14, 55),
        proprietary: <int, List<BusEta>>{
          0: <BusEta>[row(null)],
          1: measured(at(15, 17, 18), 6.253),
          2: measured(at(15, 18, 25), 6.482),
          3: measured(at(15, 19, 42), 6.734),
        },
      );
      expect(result!.target.reachedBound, -1);
      expect(result.target.stopIndex, 1);
    });

    test('the marker reads the row that carries the distance', () {
      final UpstreamWalk? result = walk(
        <int, List<BusEta>>{
          1: rows(<DateTime?>[at(12, 1)]),
          2: rows(<DateTime?>[at(12, 3)]),
          3: rows(<DateTime?>[at(12, 5)]),
        },
        expanded: 3,
        proprietary: <int, List<BusEta>>{
          1: measured(at(12, 1), 0.4),
          2: measured(at(12, 3), 1.1),
          3: measured(at(12, 5), 1.6),
        },
      );
      expect(result!.target.stopIndex, 2);
      expect(firstRowWithTime(result.stopRows[1])?.distanceKm, 0.4);
      expect(firstRowWithTime(result.stopRows[2])?.distanceKm, 1.1);
    });

    test('the stop above holds the bus when it reports an arrival', () {
      // Stop 1 reports the bus arrived, which the list draws as `已到達`, so it
      // cannot be the stop the bus is heading for: this stop is, and the pin
      // puts the dot on stop 1.
      final UpstreamWalk? result = walk(
        <int, List<BusEta>>{
          1: rows(<DateTime?>[at(12, 1)]),
          2: rows(<DateTime?>[at(12, 3)]),
        },
        expanded: 2,
        previousArrived: true,
      );
      expect(result!.target.stopIndex, 2);
      expect(result.target.heldAt, isNotNull);
    });

    test('a stop whose row says the bus is there is not the next stop', () {
      // The bus is 20 m from stop 1 and its clock there is still ahead, which
      // the list shows as `已到達` with no distance at all. Reading the times
      // alone names stop 1, and stop 1 is where the bus already is.
      final UpstreamWalk? result = walk(
        <int, List<BusEta>>{
          1: <BusEta>[row(at(12, 2), distanceKm: 0.02, kmbProprietary: true)],
          2: rows(<DateTime?>[at(12, 4)]),
          3: rows(<DateTime?>[at(12, 6)]),
        },
        expanded: 3,
        now: at(12, 1, 30),
      );
      expect(result!.target.stopIndex, 2);
    });

    test('the expanded stop keeps the bus when its own row waits', () {
      // KMB 290A at 銀澳路·新寶城: the bus was 5 minutes and 1.4 km out while
      // 將軍澳廣場, the stop above, still reported its own earlier bus there.
      // The pin named the stop the bus had already left.
      final UpstreamWalk? result = walk(
        <int, List<BusEta>>{
          0: rows(<DateTime?>[at(12, 1), at(12, 20)]),
          1: rows(<DateTime?>[at(12, 3), at(12, 22)]),
          2: rows(<DateTime?>[at(12, 5), at(12, 24)]),
          3: rows(<DateTime?>[at(12, 9), at(12, 30)]),
        },
        expanded: 3,
        proprietary: <int, List<BusEta>>{
          2: measured(at(12, 5), 0.0),
          3: measured(at(12, 9), 1.4),
        },
        previousArrived: true,
        now: at(12, 4),
      );
      expect(result!.target.stopIndex, 3);
      expect(result.target.heldAt, isNull);
    });

    test('a row a minute out makes the expanded stop the answer', () {
      // Every pair above the stop on screen agrees, so the walk alone names the
      // origin. The row here is a minute out with 1.2 km left, which is this
      // stop's own bus rolling up to it, and the banner has to say to wave.
      final UpstreamWalk? result = walk(
        <int, List<BusEta>>{
          0: rows(<DateTime?>[at(12, 10)]),
          1: rows(<DateTime?>[at(12, 12)]),
          2: rows(<DateTime?>[at(12, 14)]),
          3: rows(<DateTime?>[at(12, 15)]),
        },
        expanded: 3,
        proprietary: <int, List<BusEta>>{3: measured(at(12, 15), 1.2)},
        now: at(12, 14, 30),
      );
      expect(result!.target.stopIndex, 3);
    });

    test('a stop above with road left holds the next call', () {
      // Live KMB 296D towards 九龍站: 香港故宮文化博物館 expanded, M+ above it
      // reading `0.4 公里` at `13:20` while this stop read `0.7 公里` at the same
      // minute. One bus, both stops still to come, and the minute has already
      // reached the clock — which the reached rule read as M+ served and pushed
      // the answer onto the expanded stop. A stop 400 m away is not a stop the
      // bus has reached, so M+ is the next one, one stop left.
      final UpstreamWalk? result = walk(
        <int, List<BusEta>>{
          11: rows(<DateTime?>[at(13, 10)]),
          12: rows(<DateTime?>[at(13, 16)]),
          13: rows(<DateTime?>[at(13, 20)]),
          14: rows(<DateTime?>[at(13, 20)]),
        },
        expanded: 14,
        proprietary: <int, List<BusEta>>{
          13: <BusEta>[
            row(at(13, 20), distanceKm: 0.4),
            row(at(13, 48), distanceKm: 5.6),
          ],
          14: <BusEta>[
            row(at(13, 20), distanceKm: 0.7),
            row(at(13, 48), distanceKm: 5.9),
          ],
        },
        now: at(13, 20, 30),
      );
      expect(result!.target.stopIndex, 13);
    });

    test('the row a stop is read through is the bus it belongs to', () {
      // The same two stops with M+'s later bus listed first: the row the walk
      // follows is the one that bus's own clock names, not the one printed
      // first, so the stop above is still the answer.
      final UpstreamWalk? result = walk(
        <int, List<BusEta>>{
          11: rows(<DateTime?>[at(13, 10)]),
          12: rows(<DateTime?>[at(13, 16)]),
          13: rows(<DateTime?>[at(13, 20)]),
          14: rows(<DateTime?>[at(13, 20)]),
        },
        expanded: 14,
        proprietary: <int, List<BusEta>>{
          13: <BusEta>[
            row(at(13, 48), distanceKm: 5.6),
            row(at(13, 20), distanceKm: 0.4),
          ],
          14: <BusEta>[
            row(at(13, 48), distanceKm: 5.9),
            row(at(13, 20), distanceKm: 0.7),
          ],
        },
        now: at(13, 19, 30),
      );
      expect(result!.target.stopIndex, 13);
    });

    test('a stop above whose bus has gone does not hold this one back', () {
      // The same two stops with M+ a minute in the past: that bus has left it,
      // and the stop on screen is the one it is where the banner should wave.
      final UpstreamWalk? result = walk(
        <int, List<BusEta>>{
          11: rows(<DateTime?>[at(13, 8)]),
          12: rows(<DateTime?>[at(13, 14)]),
          13: rows(<DateTime?>[at(13, 18)]),
          14: rows(<DateTime?>[at(13, 20)]),
        },
        expanded: 14,
        proprietary: <int, List<BusEta>>{
          13: <BusEta>[row(at(13, 18), distanceKm: 0.4)],
          14: <BusEta>[row(at(13, 20), distanceKm: 0.7)],
        },
        now: at(13, 19, 40),
      );
      expect(result!.target.stopIndex, 14);
    });

    test('a stop above keeps the answer the times walked to', () {
      // Every pair above agrees, so the times alone name the origin, and the row
      // here is a minute out: without the stop above that would be this stop's
      // own bus rolling up to it. The stop above still has 400 m to drive, so
      // the bus is short of it and this stop is not its next one.
      final UpstreamWalk? result = walk(
        <int, List<BusEta>>{
          0: rows(<DateTime?>[at(12, 10)]),
          1: rows(<DateTime?>[at(12, 12)]),
          2: rows(<DateTime?>[at(12, 14)]),
          3: rows(<DateTime?>[at(12, 15)]),
        },
        expanded: 3,
        proprietary: <int, List<BusEta>>{
          2: measured(at(12, 14), 0.4),
          3: measured(at(12, 15), 0.7),
        },
        now: at(12, 14, 30),
      );
      expect(result!.target.stopIndex, 2);
    });

    test('a nearer stop above wins over a row a minute out', () {
      // 0.5 km to the stop above and 1.5 km here: the bus is short of the stop
      // above, so this stop is not the next one even though its row is a
      // minute out. Both stops waving at once is the bug this prevents.
      final UpstreamWalk? result = walk(
        <int, List<BusEta>>{
          0: rows(<DateTime?>[at(12, 10)]),
          1: rows(<DateTime?>[at(12, 12)]),
          2: rows(<DateTime?>[at(12, 14)]),
          3: rows(<DateTime?>[at(12, 15)]),
        },
        expanded: 3,
        proprietary: <int, List<BusEta>>{
          2: measured(at(12, 14), 0.5),
          3: measured(at(12, 15), 1.5),
        },
        now: at(12, 14, 30),
      );
      expect(result!.target.stopIndex, 2);
    });

    test('the nearer stop on screen keeps its wave', () {
      // The same two rows the other way round: 0.5 km here, 1.5 km above, so
      // this stop is the one the bus is heading for.
      final UpstreamWalk? result = walk(
        <int, List<BusEta>>{
          0: rows(<DateTime?>[at(12, 10)]),
          1: rows(<DateTime?>[at(12, 12)]),
          2: rows(<DateTime?>[at(12, 14)]),
          3: rows(<DateTime?>[at(12, 15)]),
        },
        expanded: 3,
        proprietary: <int, List<BusEta>>{
          2: measured(at(12, 14), 1.5),
          3: measured(at(12, 15), 0.5),
        },
        now: at(12, 14, 30),
      );
      expect(result!.target.stopIndex, 3);
    });

    test('a row five minutes out leaves the walk to the times', () {
      // The same ladder with the bus further off: the column places nothing, so
      // the times decide, and they stop where the clock says the bus is. The
      // stop above 3 is 30 s behind `now`, so the bus has left it and 2 is the
      // stop it calls at next. KMB 290A towards 彩明 at 23:12 read 23:11:47 one
      // stop above the one it was heading for, and a walk that only compared
      // rows carried the answer past it.
      final UpstreamWalk? result = walk(
        <int, List<BusEta>>{
          0: rows(<DateTime?>[at(12, 10)]),
          1: rows(<DateTime?>[at(12, 12)]),
          2: rows(<DateTime?>[at(12, 14)]),
          3: rows(<DateTime?>[at(12, 19)]),
        },
        expanded: 3,
        proprietary: <int, List<BusEta>>{3: measured(at(12, 19), 1.2)},
        now: at(12, 14, 30),
      );
      expect(result!.target.stopIndex, 2);
    });

    test('a row that has passed cannot keep the bus coming', () {
      // The same shape, but the expanded stop's row is five minutes old, so it
      // says nothing about a bus on its way and the stop above still holds it.
      final UpstreamWalk? result = walk(
        <int, List<BusEta>>{
          0: rows(<DateTime?>[at(12, 1)]),
          1: rows(<DateTime?>[at(12, 2)]),
          2: rows(<DateTime?>[at(12, 3)]),
          3: rows(<DateTime?>[at(12, 3)]),
        },
        expanded: 3,
        proprietary: <int, List<BusEta>>{
          2: measured(at(12, 3), 0.5),
          3: measured(at(12, 3), 0.5),
        },
        previousArrived: true,
        now: at(12, 10),
      );
      expect(result!.target.stopIndex, 3);
      expect(result.target.heldAt, isNotNull);
    });

    test('the toggle off starts no walk', () {
      final UpstreamWalk? result = walk(
        <int, List<BusEta>>{
          1: rows(<DateTime?>[at(12, 1)]),
        },
        expanded: 1,
        previousArrived: true,
        upstreamScan: false,
      );
      expect(result, isNull);
    });

    test('no route-wide response means no walk', () {
      expect(
        walkKmbRoute(
          expandedIndex: 2,
          stopCount: 3,
          expandedRows: rows(<DateTime?>[at(12, 5)]),
          openRouteEtas: null,
          proprietaryRouteEtas: null,
          upstreamScan: true,
          previousArrived: false,
          previousGapMeters: null,
        ),
        isNull,
      );
    });
  });

  test('the bus standing at 19 is not announced at 24', () async {
    // KMB 290A towards 彩明 at 21:47, read at 上秀茂坪 (24), straight from the
    // proprietary feed. 秀茂坪商場 (19) reports 0 km; the stops above it climb
    // 0.375, 0.615, 0.893, 2.428 and 3.099 km; 秀茂坪邨秀樂樓 below reads
    // 5.549 km for the next bus.
    //
    // The first rows drift 46 to 170 s apart while the second rows drift 51 to
    // 97 s, so the pair control calls neighbouring stops different buses and
    // the times walk down only to 22. The zero at 19 is what settles it: the
    // bus has to call at 20 next, not at 22.
    final Map<int, List<BusEta>> open = <int, List<BusEta>>{
      18: rows(<DateTime?>[at(22, 5, 16), at(22, 22, 22)]),
      19: rows(<DateTime?>[at(21, 48, 40), at(22, 7, 7)]),
      20: rows(<DateTime?>[at(21, 49, 12), at(22, 8, 22)]),
      21: rows(<DateTime?>[at(21, 50, 11), at(22, 9, 59)]),
      22: rows(<DateTime?>[at(21, 50, 57), at(22, 12, 42)]),
      23: rows(<DateTime?>[at(21, 53, 47), at(22, 14, 43)]),
      24: rows(<DateTime?>[at(21, 55, 39), at(22, 16, 49)]),
      25: rows(<DateTime?>[at(21, 57, 47), at(22, 18, 28)]),
    };
    final Map<int, List<BusEta>> proprietary = <int, List<BusEta>>{
      18: <BusEta>[row(at(22, 5, 16), distanceKm: 5.549), row(at(22, 22, 22))],
      19: <BusEta>[row(at(21, 48, 40), distanceKm: 0), row(at(22, 7, 7))],
      20: <BusEta>[row(at(21, 49, 12), distanceKm: 0.375), row(at(22, 8, 22))],
      21: <BusEta>[row(at(21, 50, 11), distanceKm: 0.615), row(at(22, 9, 59))],
      22: <BusEta>[row(at(21, 50, 57), distanceKm: 0.893), row(at(22, 12, 42))],
      23: <BusEta>[row(at(21, 53, 47), distanceKm: 2.428), row(at(22, 14, 43))],
      24: <BusEta>[row(at(21, 55, 39), distanceKm: 3.099), row(at(22, 16, 49))],
      25: <BusEta>[row(at(21, 57, 47), distanceKm: 3.658), row(at(22, 18, 28))],
    };
    final UpstreamWalk? result = walkKmbRoute(
      expandedIndex: 24,
      stopCount: 26,
      expandedRows: open[24]!,
      openRouteEtas: routeEtas(open),
      proprietaryRouteEtas: proprietary,
      upstreamScan: true,
      previousArrived: false,
      previousGapMeters: 900,
      now: at(21, 47, 58),
    );
    expect(result!.target.stopIndex, 20);
  });

  test('the column carries the walk to the stop its bus reaches first', () async {
    // KMB 290A towards 彩明 at 22:09, read at 秀茂坪邨秀逸樓 (20), straight from
    // the proprietary feed. The bus serving this stop reads 584 m at 11, 1432 at
    // 12, 1993 at 13 and so on to 4660 at 20, while 10 reads 4240 m for the bus
    // ahead at a later clock: one ladder from 11 to 20, and 11 is where this bus
    // is.
    //
    // The rows drift apart by 60 s on every pair at 19, 20 and 21, so the times
    // alone stop on the walk's first step and name the expanded stop itself.
    final Map<int, List<BusEta>> open = <int, List<BusEta>>{
      10: rows(<DateTime?>[at(22, 25), at(22, 45)]),
      11: rows(<DateTime?>[at(22, 12), at(22, 28)]),
      12: rows(<DateTime?>[at(22, 13), at(22, 29)]),
      13: rows(<DateTime?>[at(22, 15), at(22, 31)]),
      14: rows(<DateTime?>[at(22, 17), at(22, 33)]),
      15: rows(<DateTime?>[at(22, 18), at(22, 34)]),
      16: rows(<DateTime?>[at(22, 19), at(22, 35)]),
      17: rows(<DateTime?>[at(22, 20), at(22, 36)]),
      18: rows(<DateTime?>[at(22, 24), at(22, 39)]),
      19: rows(<DateTime?>[at(22, 25), at(22, 41)]),
      20: rows(<DateTime?>[at(22, 27), at(22, 42)]),
    };
    final Map<int, List<BusEta>> proprietary = <int, List<BusEta>>{
      10: <BusEta>[row(at(22, 25), distanceKm: 4.240), row(at(22, 45))],
      11: <BusEta>[row(at(22, 12), distanceKm: 0.584), row(at(22, 28))],
      12: <BusEta>[row(at(22, 13), distanceKm: 1.432), row(at(22, 29))],
      13: <BusEta>[row(at(22, 15), distanceKm: 1.993), row(at(22, 31))],
      14: <BusEta>[row(at(22, 17), distanceKm: 2.342), row(at(22, 33))],
      15: <BusEta>[row(at(22, 18), distanceKm: 2.571), row(at(22, 34))],
      16: <BusEta>[row(at(22, 19), distanceKm: 2.823), row(at(22, 35))],
      17: <BusEta>[row(at(22, 20), distanceKm: 3.127), row(at(22, 36))],
      18: <BusEta>[row(at(22, 24), distanceKm: 3.994), row(at(22, 39))],
      19: <BusEta>[row(at(22, 25), distanceKm: 4.225), row(at(22, 41))],
      20: <BusEta>[row(at(22, 27), distanceKm: 4.660), row(at(22, 42))],
    };
    final UpstreamWalk? result = walkKmbRoute(
      expandedIndex: 20,
      stopCount: 24,
      expandedRows: open[20]!,
      openRouteEtas: routeEtas(open),
      proprietaryRouteEtas: proprietary,
      upstreamScan: true,
      previousArrived: false,
      previousGapMeters: 500,
      now: at(22, 10),
    );
    expect(result!.target.stopIndex, 11);
  });

  test('minute rows may drift a minute without splitting the bus', () async {
    // Citybus' proprietary popup answers HH:mm, so two stops rounded apart
    // look 60 s out of step when they carry the same bus.
    final Map<int, List<BusEta>> stops = <int, List<BusEta>>{
      1: rows(<DateTime?>[at(12, 1), at(12, 21)]),
      2: rows(<DateTime?>[at(12, 3), at(12, 24)]),
      3: rows(<DateTime?>[at(12, 5), at(12, 26)]),
    };
    final UpstreamWalk? lenient = await walkStopByStop(
      expandedIndex: 3,
      stopCount: 4,
      expandedRows: stops[3]!,
      fetchStop: (int index) async => stops[index],
      rowsOf: stopRowsFromRouteEtas,
      readDistances: false,
      upstreamScan: true,
      previousArrived: false,
      previousGapMeters: null,
      tolerance: minuteRowTolerance,
    );
    expect(lenient!.target.stopIndex, 1);
    final UpstreamWalk? strict = await walkStopByStop(
      expandedIndex: 3,
      stopCount: 4,
      expandedRows: stops[3]!,
      fetchStop: (int index) async => stops[index],
      rowsOf: stopRowsFromRouteEtas,
      readDistances: false,
      upstreamScan: true,
      previousArrived: false,
      previousGapMeters: null,
    );
    // One bus's clock is followed rather than two rows compared, so the pace of
    // the second row no longer splits it and both tolerances reach stop 1.
    expect(strict!.target.stopIndex, 1);
  });

  group('per-stop walk', () {
    Future<UpstreamWalk?> walk(
      Map<int, List<BusEta>> stops, {
      required int expanded,
      bool readDistances = false,
      bool previousArrived = false,
      int maxStops = maxUpstreamStops,
      List<int>? read,
      DateTime? now,
    }) {
      return walkStopByStop(
        expandedIndex: expanded,
        stopCount: stops.length,
        expandedRows: stops[expanded] ?? const <BusEta>[],
        fetchStop: (int index) async {
          read?.add(index);
          return stops[index];
        },
        rowsOf: stopRowsFromRouteEtas,
        readDistances: readDistances,
        upstreamScan: true,
        previousArrived: previousArrived,
        previousGapMeters: 500,
        now: now,
        maxStops: maxStops,
      );
    }

    /// The ladder of a trip waiting at the origin: it repeats the same clock
    /// between the two stops by the terminus, which is what stops the pair rule.
    Map<int, List<BusEta>> pendingLadder() {
      return <int, List<BusEta>>{
        0: pendingRows(<DateTime?>[at(12, 0), at(12, 30)]),
        1: pendingRows(<DateTime?>[at(12, 0), at(12, 30)]),
        2: pendingRows(<DateTime?>[at(12, 1), at(12, 31)]),
        3: pendingRows(<DateTime?>[at(12, 1), at(12, 31)]),
      };
    }

    test('a ladder that reaches the origin puts a trip there', () async {
      final List<int> read = <int>[];
      final UpstreamWalk? result = await walk(
        pendingLadder(),
        expanded: 3,
        read: read,
        // Half a minute before the departure the ladder starts with.
        now: at(11, 59, 30),
      );
      // The pairs repeat their clock, so the times alone stop at stop 2. The
      // traceback to the origin is what confirms the bus is still there.
      expect(result!.target.stopIndex, 0);
      expect(result.target.heldAt, isNull);
      expect(result.stopRows.containsKey(0), isTrue);
      expect(read, contains(0));
    });

    test('the mark alone does not put the bus at the origin', () async {
      // A ladder that breaks between stops 1 and 2, so the times alone name
      // stop 2, and a departure time that has passed: that is a bus with a
      // broken position, which left long ago and reports the timetable.
      final Map<int, List<BusEta>> stops = <int, List<BusEta>>{
        0: pendingRows(<DateTime?>[at(11, 40)]),
        1: pendingRows(<DateTime?>[at(11, 40)]),
        2: pendingRows(<DateTime?>[at(11, 50)]),
        3: pendingRows(<DateTime?>[at(11, 55)]),
      };
      final UpstreamWalk? marked = await walk(
        stops,
        expanded: 3,
        now: at(11, 39),
      );
      expect(marked!.target.stopIndex, 0);

      final UpstreamWalk? leftLongAgo = await walk(
        stops,
        expanded: 3,
        now: at(12, 20),
      );
      // The pair by the terminus repeats its clock, so the answer is the stop
      // just below that break rather than the origin.
      expect(leftLongAgo!.target.stopIndex, 1);
    });

    test('a stop the walk could not read breaks the traceback', () async {
      final Map<int, List<BusEta>> stops = pendingLadder()..remove(1);
      final UpstreamWalk? result = await walk(
        stops,
        expanded: 3,
        now: at(11, 59, 30),
      );
      // Nothing connects stop 2 to the origin, so the origin is not confirmed
      // and the answer stays where the pair of stops below the break put it.
      expect(result!.target.stopIndex, 3);
    });

    test('a running trip is not sent to the origin', () async {
      final List<int> read = <int>[];
      final UpstreamWalk? result = await walk(
        <int, List<BusEta>>{
          0: rows(<DateTime?>[at(11, 50)]),
          1: rows(<DateTime?>[at(11, 55)]),
          2: rows(<DateTime?>[at(12, 0)]),
          3: rows(<DateTime?>[at(12, 5)]),
        },
        expanded: 3,
        read: read,
        maxStops: 1,
      );
      expect(result!.target.stopIndex, 2);
      expect(read, isNot(contains(0)));
    });

    test('reads stops one at a time, upward, then stops', () async {
      final List<int> read = <int>[];
      final UpstreamWalk? result = await walk(
        <int, List<BusEta>>{
          1: rows(<DateTime?>[at(12, 1)]),
          2: rows(<DateTime?>[at(12, 3)]),
          3: rows(<DateTime?>[at(12, 5)]),
        },
        expanded: 3,
        maxStops: 2,
        read: read,
      );
      expect(result!.target.stopIndex, 1);
      expect(read, <int>[2, 1]);
    });

    test('an empty stop ends the walk', () async {
      final UpstreamWalk? result = await walk(<int, List<BusEta>>{
        2: const <BusEta>[],
        3: rows(<DateTime?>[at(12, 5)]),
      }, expanded: 3);
      expect(result!.target.stopIndex, 3);
    });

    test('the cap bounds how many stops are read', () async {
      final List<int> read = <int>[];
      final UpstreamWalk? result = await walk(
        <int, List<BusEta>>{
          for (int index = 1; index <= 5; index++)
            index: rows(<DateTime?>[at(12, index)]),
        },
        expanded: 5,
        maxStops: 2,
        read: read,
      );
      expect(read, <int>[4, 3]);
      expect(result!.target.stopIndex, 3);
    });

    test('distances lift the answer to a stop the bus has passed', () async {
      final UpstreamWalk? result = await walk(
        <int, List<BusEta>>{
          1: measured(at(12, 1), 0.2),
          2: measured(at(12, 3), 0.6),
          3: measured(at(12, 5), 0.9),
        },
        expanded: 3,
        readDistances: true,
      );
      // The times say stop 1. The bus is 0.6 km from stop 2 and 0.2 km from
      // stop 1, so it has passed stop 1 and cannot be heading for it.
      expect(result!.target.reachedBound, 1);
      expect(result.target.stopIndex, 2);
    });

    test('without distances the walk is times only', () async {
      final UpstreamWalk? result = await walk(<int, List<BusEta>>{
        1: measured(at(12, 1), 0.2),
        2: measured(at(12, 3), 0.6),
        3: measured(at(12, 5), 0.9),
      }, expanded: 3);
      expect(result!.target.stopIndex, 1);
      expect(result.target.reachedBound, -1);
    });

    test('a stop still waiting for its bus has not been reached', () async {
      // The same shape as the route-wide walk: distances that fall towards the
      // origin, but a row at each stop that is still ahead of the clock, so the
      // column belongs to another bus and proves nothing.
      final UpstreamWalk? result = await walk(
        <int, List<BusEta>>{
          1: measured(at(15, 17, 18), 6.253),
          2: measured(at(15, 18, 25), 6.482),
          3: measured(at(15, 19, 42), 6.734),
        },
        expanded: 3,
        readDistances: true,
        now: at(14, 55),
      );
      expect(result!.target.reachedBound, -1);
      expect(result.target.stopIndex, 1);
    });

    test('the stop above holds the bus when it reports an arrival', () async {
      final UpstreamWalk? result = await walk(
        <int, List<BusEta>>{
          1: rows(<DateTime?>[at(12, 1)]),
          2: rows(<DateTime?>[at(12, 3)]),
          3: rows(<DateTime?>[at(12, 5)]),
        },
        expanded: 3,
        previousArrived: true,
      );
      expect(result!.target.stopIndex, 3);
      expect(result.target.heldAt, isNotNull);
    });

    test('a Citybus stop that says arrived is not the next stop', () async {
      // The popup answers `已到達` at stop 1 while its clock there is still
      // ahead, and the stop above it is empty, so the times name stop 1. The
      // row under the banner would then read 已到達 while the banner announced
      // that same stop, so the answer is stop 2, where the bus calls next.
      final UpstreamWalk? result = await walk(
        <int, List<BusEta>>{
          1: <BusEta>[row(at(12, 2), statusZh: '已到達')],
          2: rows(<DateTime?>[at(12, 4)]),
          3: rows(<DateTime?>[at(12, 6)]),
        },
        expanded: 3,
        readDistances: true,
        now: at(12, 1),
      );
      expect(result!.target.stopIndex, 2);
      expect(result.target.heldAt, isNull);
    });

    test('a failed read ends the walk rather than inventing a stop', () async {
      final UpstreamWalk? result = await walkStopByStop(
        expandedIndex: 2,
        stopCount: 3,
        expandedRows: rows(<DateTime?>[at(12, 5)]),
        fetchStop: (int index) async => null,
        rowsOf: stopRowsFromRouteEtas,
        readDistances: false,
        upstreamScan: true,
        previousArrived: false,
        previousGapMeters: null,
      );
      expect(result!.target.stopIndex, 2);
    });
  });
}
