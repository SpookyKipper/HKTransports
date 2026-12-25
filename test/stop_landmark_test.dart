import 'package:flutter_test/flutter_test.dart';
import 'package:hktransports/bus/ui/stop_landmark.dart';

void main() {
  group('the extended name of a jointly served stop', () {
    test('a name both feeds give is printed once', () {
      // 690 towards Central, stop 8: both operators call the place 新都城二期.
      expect(jointStopLandmark(citybus: '新都城二期', kmb: '新都城二期'), '新都城二期');
    });

    test('the name that says more is kept alone', () {
      // KMB adds the road the pole stands on; Citybus names the place only.
      expect(
        jointStopLandmark(citybus: '新都城二期', kmb: '佳景路 · 新都城二期'),
        '佳景路 · 新都城二期',
      );
      expect(
        jointStopLandmark(citybus: '寶康公園外 · 寶康路', kmb: '寶康公園外'),
        '寶康公園外 · 寶康路',
      );
    });

    test('two names that say different things are both shown', () {
      expect(
        jointStopLandmark(citybus: '銅鑼灣道', kmb: '高士威道 · 維多利亞公園'),
        '銅鑼灣道 • 高士威道 · 維多利亞公園',
      );
    });

    test('the comparison ignores spacing and case', () {
      expect(
        jointStopLandmark(citybus: 'Island Place', kmb: 'ISLAND PLACE'),
        'Island Place',
      );
    });

    test('a line only one operator gives keeps that line', () {
      expect(jointStopLandmark(citybus: '新都城二期', kmb: null), '新都城二期');
      expect(
        jointStopLandmark(citybus: '  ', kmb: '佳景路 · 新都城二期'),
        '佳景路 · 新都城二期',
      );
      expect(jointStopLandmark(citybus: null, kmb: null), '');
    });
  });
}
