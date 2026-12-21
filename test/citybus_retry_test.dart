import 'package:flutter_test/flutter_test.dart';
import 'package:hktransports/bus/eta/citybus_retry.dart';
import 'package:hktransports/bus/eta/eta_models.dart';
import 'package:hktransports/bus/model/bus_models.dart';

BusEta _eta(BusCompany company) {
  return BusEta(
    company: company,
    eta: DateTime.utc(2026, 12, 1, 10),
    remarkZh: '',
    remarkEn: '',
    destZh: '',
    destEn: '',
    etaSeq: 1,
  );
}

void main() {
  group('Citybus short retry', () {
    test('a Citybus route with no Citybus row retries', () {
      expect(
        shouldRetryCitybusShortly(
          routeHasCitybus: true,
          etas: <BusEta>[_eta(BusCompany.kmb)],
          refreshSeconds: 30,
          shortRetriesUsed: 0,
        ),
        isTrue,
      );
    });

    test('no retry once the feed answered with a Citybus row', () {
      expect(
        shouldRetryCitybusShortly(
          routeHasCitybus: true,
          etas: <BusEta>[_eta(BusCompany.ctb)],
          refreshSeconds: 30,
          shortRetriesUsed: 0,
        ),
        isFalse,
      );
    });

    test('a route Citybus does not serve never retries', () {
      expect(
        shouldRetryCitybusShortly(
          routeHasCitybus: false,
          etas: <BusEta>[_eta(BusCompany.kmb)],
          refreshSeconds: 30,
          shortRetriesUsed: 0,
        ),
        isFalse,
      );
    });

    test('a refresh shorter than the retry interval never retries', () {
      expect(
        shouldRetryCitybusShortly(
          routeHasCitybus: true,
          etas: <BusEta>[_eta(BusCompany.kmb)],
          refreshSeconds: citybusShortRetry.inSeconds,
          shortRetriesUsed: 0,
        ),
        isFalse,
      );
    });

    test('one visit retries twice and then waits for the interval', () {
      expect(
        shouldRetryCitybusShortly(
          routeHasCitybus: true,
          etas: <BusEta>[_eta(BusCompany.kmb)],
          refreshSeconds: 30,
          shortRetriesUsed: 1,
        ),
        isTrue,
      );
      expect(
        shouldRetryCitybusShortly(
          routeHasCitybus: true,
          etas: <BusEta>[_eta(BusCompany.kmb)],
          refreshSeconds: 30,
          shortRetriesUsed: citybusShortRetryLimit,
        ),
        isFalse,
      );
    });

    test('the retry is a second long', () {
      expect(citybusShortRetry, const Duration(seconds: 1));
      expect(citybusShortRetryLimit, 2);
    });

    test('the same refresh only retries once', () {
      expect(
        shouldRetryCitybusShortly(
          routeHasCitybus: true,
          etas: <BusEta>[_eta(BusCompany.kmb)],
          refreshSeconds: 30,
          shortRetriesUsed: citybusShortRetryLimit,
        ),
        isFalse,
      );
    });

    test('the Citybus check reads the route companies', () {
      expect(routeServesCitybus(<BusCompany>[BusCompany.kmb]), isFalse);
      expect(
        routeServesCitybus(<BusCompany>[BusCompany.kmb, BusCompany.ctb]),
        isTrue,
      );
    });
  });
}
