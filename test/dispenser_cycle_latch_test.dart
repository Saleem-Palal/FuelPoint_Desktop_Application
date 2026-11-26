import 'package:flutter_test/flutter_test.dart';

import 'package:fuel_dispenser/features/station/domain/dispenser_models.dart';
import 'package:fuel_dispenser/features/telemetry/data/type33_decoder.dart';

void main() {
  test('latch keeps preset peak when hang-up packet is short', () {
    final ({double liters, double amountPkr}) latched =
        latchDispenserCycleTotals(
          peakLiters: 30,
          peakAmountPkr: 8010,
          lastPumpingLiters: 29.7,
          packetLiters: 29.7,
          packetAmountPkr: 7910,
          previousLiters: 30,
          previousAmountPkr: 8010,
          rate: 267,
        );
    expect(latched.liters, closeTo(30, 0.0001));
    expect(latched.amountPkr, closeTo(8010, 0.01));
  });

  test('bumpCyclePeakLiters only increases', () {
    expect(bumpCyclePeakLiters(29.7, 30), closeTo(30, 0.0001));
    expect(bumpCyclePeakLiters(30, 29.7), closeTo(30, 0.0001));
  });

  test('type33VolumeWithPeak mirrors peak latch', () {
    expect(type33VolumeWithPeak(29.7, 30), closeTo(30, 0.0001));
    expect(type33VolumeWithPeak(30.5, 30), closeTo(30.5, 0.0001));
  });

  test('30 L then 29.7 L is the same fill, not a new one', () {
    expect(
      isLitersResetForNewFill(packetLiters: 29.7, previousLiters: 30),
      isFalse,
    );
    expect(
      isLitersResetForNewFill(packetLiters: 0, previousLiters: 30),
      isTrue,
    );
    expect(
      isLitersResetForNewFill(packetLiters: 0.2, previousLiters: 30),
      isTrue,
    );
  });

  test('770 L beside the rupees for 750 L is not the sale', () {
    expect(
      saleLitersMatchAmount(liters: 750, amountPkr: 228750, rate: 305),
      isTrue,
    );
    expect(
      saleLitersMatchAmount(liters: 770, amountPkr: 228750, rate: 305),
      isFalse,
    );
    expect(
      saleLitersMatchAmount(liters: 770.01, amountPkr: 234853, rate: 305),
      isTrue,
    );
    final ({double liters, double amountPkr}) latched =
        latchDispenserCycleTotals(
          peakLiters: 750,
          peakAmountPkr: 228750,
          lastPumpingLiters: 750,
          packetLiters: 770,
          packetAmountPkr: 228750,
          previousLiters: 750,
          previousAmountPkr: 228750,
          rate: 305,
        );
    expect(latched.liters, closeTo(750, 0.0001));
    expect(latched.amountPkr, closeTo(228750, 0.01));
  });

  test('null hang-up still uses pumped window, not idle LCD replay', () {
    expect(isNullHangupCycle(lastPumpingLiters: 0, packetLiters: 0.30), isTrue);
    expect(
      isNullHangupCycle(lastPumpingLiters: 1.87, packetLiters: 1.87),
      isFalse,
    );
  });
}
