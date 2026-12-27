import 'package:flutter_test/flutter_test.dart';
import 'package:hktransports/bus/data/td_route_operators.dart';
import 'package:hktransports/bus/model/bus_models.dart';

RouteEntry _route(String number) {
  return RouteEntry(
    key: '$number+1+A+B',
    slug: number.toLowerCase(),
    route: number,
    serviceType: '1',
    companies: const <BusCompany>[BusCompany.kmb],
    orig: const Terminal(en: 'A', zh: '甲'),
    dest: const Terminal(en: 'B', zh: '乙'),
    stops: const <BusCompany, List<String>>{
      BusCompany.kmb: <String>['one', 'two'],
    },
    bound: const <BusCompany, String>{BusCompany.kmb: 'O'},
    seq: 2,
  );
}

void main() {
  setUp(() {
    TdRouteOperators.setForTesting(
      kmb: <String>{'49', '77', '101'},
      lwb: <String>{'A41', 'E33'},
    );
  });

  group('reading the stripped file', () {
    test('keeps the two numbers lists', () {
      final ({Set<String> kmb, Set<String> lwb}) operators =
          tdOperatorsFromJson('{"kmb":["1","77"],"lwb":["a41"]}');
      expect(operators.kmb, <String>{'1', '77'});
      // A number is compared as written, so the file's case does not matter.
      expect(operators.lwb, <String>{'A41'});
    });

    test('a file it cannot read names nothing', () {
      expect(tdOperatorsFromJson('nope').kmb, isEmpty);
      expect(tdOperatorsFromJson('[]').lwb, isEmpty);
      expect(tdOperatorsFromJson('{"kmb":null}').kmb, isEmpty);
    });
  });

  group('which company runs a number', () {
    test('the file answers for the numbers it names', () {
      // 77 is KMB although it looks like neither; A41 is Long Win.
      expect(TdRouteOperators.isLongWin('77'), isFalse);
      expect(TdRouteOperators.isLongWin('a41'), isTrue);
    });

    test('a number the file does not carry answers nothing', () {
      // 49E is newer than the bundled copy, and the shape rule still decides
      // there: it starts with 4, so it is KMB.
      expect(TdRouteOperators.isLongWin('49E'), isNull);
      expect(_route('49E').brandOf(BusCompany.kmb), BusBrand.kmb);
    });

    test('the file wins over the shape of the number', () {
      expect(_route('E33').brandOf(BusCompany.kmb), BusBrand.lwb);
      // Nothing in the number says KMB, and the file says so anyway.
      expect(_route('49').brandOf(BusCompany.kmb), BusBrand.kmb);
    });

    test('an answer beats the old rule where the two disagree', () {
      // No number in either network is spelled like this, so the file's answer
      // is the only one there is.
      TdRouteOperators.setForTesting(kmb: <String>{'X1'}, lwb: <String>{});
      expect(_route('X1').brandOf(BusCompany.kmb), BusBrand.kmb);
    });

    test('Citybus keeps its own Cityflyer split', () {
      final RouteEntry airport = RouteEntry(
        key: 'A11+1+A+B',
        slug: 'a11',
        route: 'A11',
        serviceType: '1',
        companies: const <BusCompany>[BusCompany.ctb],
        orig: const Terminal(en: 'A', zh: '甲'),
        dest: const Terminal(en: 'B', zh: '乙'),
        stops: const <BusCompany, List<String>>{
          BusCompany.ctb: <String>['one', 'two'],
        },
        bound: const <BusCompany, String>{BusCompany.ctb: 'O'},
        seq: 2,
      );
      expect(airport.brandOf(BusCompany.ctb), BusBrand.cityflyer);
      expect(_route('77').brandOf(BusCompany.ctb), BusBrand.citybus);
    });

    test('the shape rule answers while the file is not loaded', () {
      TdRouteOperators.setForTesting();
      expect(_route('A41').brandOf(BusCompany.kmb), BusBrand.lwb);
      expect(_route('77').brandOf(BusCompany.kmb), BusBrand.kmb);
    });
  });
}
