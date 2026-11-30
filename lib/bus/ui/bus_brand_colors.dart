import 'package:flutter/material.dart';
import 'package:hktransports/bus/model/bus_models.dart';

/// The colour each operator paints its buses.
///
/// These are the operators' own brand colours, so the bus dot, its trail and
/// any other bus marker stay recognisable and agree with each other.
const Map<BusBrand, Color> busBrandColors = <BusBrand, Color>{
  BusBrand.kmb: Color(0xFFED1D24),
  BusBrand.citybus: Color(0xFFF7DE07),
  BusBrand.cityflyer: Color(0xFFB11116),
  BusBrand.lwb: Color(0xFFF74D00),
};

/// How a bus dot is outlined.
///
/// Citybus yellow is the only brand light enough to disappear against a pale
/// map, so every dot gets a dark inner ring and every other brand a white one.
const Color busDotDarkOutline = Color(0xFF1A1A1A);
const Color busDotLightOutline = Color(0xFFFFFFFF);

/// The colour for [brand], falling back to [fallback] for operators without a
/// brand colour.
Color busColorFor(BusBrand brand, Color fallback) {
  return busBrandColors[brand] ?? fallback;
}

/// Whether a colour needs a dark outline to stay visible on a pale map.
bool needsDarkOutline(Color color) {
  return color.computeLuminance() > 0.6;
}

/// The outline that keeps a bus dot of [color] visible.
Color busDotOutline(Color color) {
  return needsDarkOutline(color) ? busDotDarkOutline : busDotLightOutline;
}
