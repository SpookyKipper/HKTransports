import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hktransports/bus/model/bus_models.dart';
import 'package:hktransports/bus/ui/bus_brand_colors.dart';

RouteEntry route(String number, BusCompany company) {
  return RouteEntry(
    key: '$number+1',
    slug: '$number-1',
    route: number,
    serviceType: '1',
    companies: <BusCompany>[company],
    orig: const Terminal(en: 'A', zh: '甲'),
    dest: const Terminal(en: 'B', zh: '乙'),
    stops: const <BusCompany, List<String>>{},
    bound: <BusCompany, String>{company: 'O'},
    seq: 1,
  );
}

void main() {
  group('brand', () {
    test('KMB is KMB and Citybus is Citybus', () {
      expect(route('1', BusCompany.kmb).brandOf(BusCompany.kmb), BusBrand.kmb);
      expect(
        route('1', BusCompany.ctb).brandOf(BusCompany.ctb),
        BusBrand.citybus,
      );
    });

    test('airport Citybus routes are Cityflyer', () {
      expect(
        route('A21', BusCompany.ctb).brandOf(BusCompany.ctb),
        BusBrand.cityflyer,
      );
      expect(
        route('NA29', BusCompany.ctb).brandOf(BusCompany.ctb),
        BusBrand.cityflyer,
      );
    });

    test('Long Win routes are LWB even though KMB runs them', () {
      expect(
        route('E33', BusCompany.kmb).brandOf(BusCompany.kmb),
        BusBrand.lwb,
      );
      expect(
        route('A41', BusCompany.kmb).brandOf(BusCompany.kmb),
        BusBrand.lwb,
      );
      expect(
        route('N30', BusCompany.kmb).brandOf(BusCompany.kmb),
        BusBrand.lwb,
      );
      expect(route('1', BusCompany.kmb).brandOf(BusCompany.kmb), BusBrand.kmb);
    });

    test('the label still reads the brand', () {
      expect(
        route('A21', BusCompany.ctb).companyLabel(BusCompany.ctb, 'en'),
        'Cityflyer',
      );
      expect(
        route('E33', BusCompany.kmb).companyLabel(BusCompany.kmb, 'en'),
        'LWB',
      );
      expect(
        route('1', BusCompany.kmb).companyLabel(BusCompany.kmb, 'en'),
        'KMB',
      );
      expect(
        route('1', BusCompany.ctb).companyLabel(BusCompany.ctb, 'en'),
        'Citybus',
      );
    });
  });

  group('colours', () {
    test('each brand has its own colour', () {
      expect(busBrandColors[BusBrand.kmb], const Color(0xFFED1D24));
      expect(busBrandColors[BusBrand.citybus], const Color(0xFFF7DE07));
      expect(busBrandColors[BusBrand.cityflyer], const Color(0xFFB11116));
      expect(busBrandColors[BusBrand.lwb], const Color(0xFFF74D00));
    });

    test('Citybus yellow gets a dark outline and the rest a light one', () {
      expect(
        needsDarkOutline(busBrandColors[BusBrand.citybus]!),
        isTrue,
        reason: 'Citybus yellow is too light for a white ring on a pale map',
      );
      expect(
        busDotOutline(busBrandColors[BusBrand.citybus]!),
        busDotDarkOutline,
      );
      expect(busDotOutline(busBrandColors[BusBrand.kmb]!), busDotLightOutline);
      expect(
        busDotOutline(busBrandColors[BusBrand.cityflyer]!),
        busDotLightOutline,
      );
      expect(busDotOutline(busBrandColors[BusBrand.lwb]!), busDotLightOutline);
    });

    test('an unknown brand falls back instead of drawing nothing', () {
      expect(
        busColorFor(BusBrand.other, const Color(0xFF123456)),
        const Color(0xFF123456),
      );
    });
  });
}
