import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../app/theme.dart';

/// The logo, so both screens use the same asset. The tile takes the accent the user
/// picked; the S flips to ink when white would disappear on a pale tile (story 78).
class SaphireLogo extends StatelessWidget {
  const SaphireLogo({super.key, required this.size});

  final double size;

  @override
  Widget build(BuildContext context) {
    // The tile in the SVG carries its own rounded corners (218 of 1200, which is the 8 px
    // the web front end uses at 44 px), and the glyph is drawn for 44 px and down, so the
    // asset is scaled as it is instead of being clipped again at a fixed radius.
    final t = DreamTokens.of(context);
    // 3:1 is the threshold for graphics. The asset draws the S in the paper cream, so that
    // is what stays when it clears the tile; a pale pick gets the ink instead. White is the
    // yardstick because cream sits a hair under 3:1 on the house terracotta.
    final glyph = contrastRatio(Colors.white, t.accent) >= 3
        ? DreamTokens.light.bg
        : DreamTokens.light.text;
    return SvgPicture.asset(
      'assets/saphire_logo.svg',
      height: size,
      semanticsLabel: 'Saphire',
      colorMapper: _LogoColour(t.accent, glyph),
    );
  }
}

/// Replaces the two fills the asset was drawn with: the terracotta tile and the cream S.
/// The cache keys the loader by this mapper, so the two colours are its identity.
class _LogoColour extends ColorMapper {
  const _LogoColour(this.tile, this.glyph);

  final Color tile;
  final Color glyph;

  @override
  Color substitute(
    String? id,
    String elementName,
    String attributeName,
    Color color,
  ) => switch (elementName) {
    'rect' => tile,
    'path' => glyph,
    _ => color,
  };

  @override
  bool operator ==(Object other) =>
      other is _LogoColour && other.tile == tile && other.glyph == glyph;

  @override
  int get hashCode => Object.hash(tile, glyph);
}
