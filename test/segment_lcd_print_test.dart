import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:fuel_dispenser/core/widgets/segment_lcd.dart';

void main() {
  testWidgets('print LCD keeps AMOUNT LITERS RATE at thermal label size', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: ColoredBox(
          color: const Color(0xFFFFFFFF),
          child: Center(
            child: SizedBox(
              width: 576,
              child: SegmentLcd.receipt(
                forPrint: true,
                lines: const <SegmentLcdLine>[
                  SegmentLcdLine(label: 'AMOUNT', value: '1366'),
                  SegmentLcdLine(label: 'LITERS', value: '5.33'),
                  SegmentLcdLine(label: 'RATE', value: '256.32'),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('AMOUNT'), findsOneWidget);
    expect(find.text('LITERS'), findsOneWidget);
    expect(find.text('RATE'), findsOneWidget);

    final Text amount = tester.widget<Text>(find.text('AMOUNT'));
    expect(amount.style?.fontFamily, 'DSEG14ClassicMini');
    expect(amount.style?.fontSize, SegmentLcd.receiptPrintLabelSize);
    expect(amount.style?.fontWeight, FontWeight.w400);
  });
}
