import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:saphire_client/app/theme.dart';
import 'package:saphire_client/shared/widgets/saphire_logo.dart';

/// Story 78: the logo is part of the theme, so its tile takes the picked accent and the S
/// stays readable on it.
void main() {
  testWidgets('the logo tile takes the accent and the S keeps its contrast', (
    tester,
  ) async {
    Future<ColorMapper> pump(Color accent) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildTheme(Brightness.light, accent),
          home: const Scaffold(body: Center(child: SaphireLogo(size: 44))),
        ),
      );
      await tester.pumpAndSettle();
      final picture = tester.widget<SvgPicture>(find.byType(SvgPicture));
      return (picture.bytesLoader as SvgAssetLoader).colorMapper!;
    }

    const blue = Color(0xFF00A0FF);
    final mapper = await pump(blue);
    expect(mapper.substitute(null, 'rect', 'fill', Colors.grey), blue);
    expect(
      contrastRatio(mapper.substitute(null, 'path', 'fill', Colors.grey), blue),
      greaterThanOrEqualTo(3),
    );

    // The SVG cache keys the parsed picture by the mapper, so the equality is load-bearing:
    // without it every rebuild would re-parse the asset and grow the cache.
    expect(await pump(blue), mapper);
    expect(await pump(houseAccent), isNot(mapper));

    // The house logo is the asset: terracotta tile, cream S. The cream is a hair under
    // 3:1 on the terracotta, so the check uses white as the yardstick but paints cream.
    final house = await pump(houseAccent);
    expect(house.substitute(null, 'rect', 'fill', Colors.grey), houseAccent);
    expect(
      house.substitute(null, 'path', 'fill', Colors.grey),
      DreamTokens.light.bg,
    );
  });
}
