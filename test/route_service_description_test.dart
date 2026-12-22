import 'package:flutter_test/flutter_test.dart';
import 'package:hktransports/bus/ui/route_service_description.dart';

void main() {
  test(
    'keeps only the longer of the two names a jointly operated trip has',
    () {
      // 107 service type 2, read from the KMB route database and the Citybus
      // routelist for the same entry.
      expect(
        preferredRouteDescription('經海洋公園', '星期日及假日班次，經海洋公園'),
        '星期日及假日班次，經海洋公園',
      );
      expect(
        preferredRouteDescription('經彩霞道', '星期日及公眾假期早上班次，經彩霞道'),
        '星期日及公眾假期早上班次，經彩霞道',
      );
      // 101 service type 2, where KMB says more than Citybus.
      expect(preferredRouteDescription('以中環置地廣場站為尾站', '中環開出'), '以中環置地廣場站為尾站');
    },
  );

  test('serves the one name a single operator gives', () {
    expect(preferredRouteDescription('特別班由曉光街開出', ''), '特別班由曉光街開出');
    expect(preferredRouteDescription('', '晚間班次，不經海怡路'), '晚間班次，不經海怡路');
    expect(preferredRouteDescription('  ', ''), '');
    expect(preferredRouteDescription('', ''), '');
  });

  test('trims both names before comparing them', () {
    expect(preferredRouteDescription(' 經海洋公園 ', '\t經海洋公園'), '經海洋公園');
  });
}
