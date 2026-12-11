import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

/// The logo, so both screens use the same asset.
class SaphireLogo extends StatelessWidget {
  const SaphireLogo({super.key, required this.size});

  final double size;

  @override
  Widget build(BuildContext context) {
    // The tile in the SVG carries its own rounded corners (218 of 1200, which is the 8 px
    // the web front end uses at 44 px), and the glyph is drawn for 44 px and down, so the
    // asset is scaled as it is instead of being clipped again at a fixed radius.
    return SvgPicture.asset(
      'assets/saphire_logo.svg',
      height: size,
      semanticsLabel: 'Saphire',
    );
  }
}
