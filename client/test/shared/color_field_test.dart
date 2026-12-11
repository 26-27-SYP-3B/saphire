import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:saphire_client/shared/widgets/color_field.dart';

/// Story 78: the field must remember the hue when the picked colour loses it. Black and
/// grey have no hue in RGB, so dragging to an edge and back must not snap to red.
void main() {
  testWidgets('a drag to black and back keeps the hue', (tester) async {
    var picked = const Color(0xFF00A0FF);
    final hue = HSVColor.fromColor(picked).hue;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 300,
              child: StatefulBuilder(
                builder: (context, setState) => ColorField(
                  color: picked,
                  onChanged: (color) => setState(() => picked = color),
                  onChangeEnd: () {},
                ),
              ),
            ),
          ),
        ),
      ),
    );

    final box = tester.getRect(find.byType(ColorField));
    // The field is the top 170 px; the bottom edge is black, the top edge is the full tone.
    // The right edge keeps the saturation near 1, so only brightness and hue are in play.
    final x = box.right - 2;
    await tester.dragFrom(Offset(x, box.top + 169), const Offset(0, 1));
    await tester.pumpAndSettle();
    expect(HSVColor.fromColor(picked).value, lessThan(0.05));

    await tester.dragFrom(Offset(x, box.top + 1), const Offset(0, 1));
    await tester.pumpAndSettle();
    expect(HSVColor.fromColor(picked).hue, closeTo(hue, 1));
    expect(HSVColor.fromColor(picked).saturation, closeTo(1, 0.05));
  });
}
