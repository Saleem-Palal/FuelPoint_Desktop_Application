import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fuel_dispenser/features/station/domain/dispenser_models.dart';
import 'package:fuel_dispenser/features/station/domain/live_telemetry_apply.dart';

void main() {
  test('a dispensing frame updates the LCD in the same step', () {
    final IncomingTelemetryView live = applyIncomingTelemetry(
      previousStatus: DispenserRunState.idle,
      hadPump: false,
      replayOfConfirmed: false,
      packetStatus: DispenserRunState.dispensing,
      statusKnown: true,
      packetLiters: 19.5,
      packetAmountPkr: 5460,
      cmd: 'TELEMETRY',
    );
    expect(live.status, DispenserRunState.dispensing);
    expect(live.volumeLiters, 19.5);
    expect(live.amountPkr, 5460);
    expect(live.settleSale, isFalse);
  });

  test('Dispensing to Idle settles 20.0 L on that frame', () {
    final IncomingTelemetryView pumping = applyIncomingTelemetry(
      previousStatus: DispenserRunState.dispensing,
      hadPump: true,
      replayOfConfirmed: false,
      packetStatus: DispenserRunState.dispensing,
      statusKnown: true,
      packetLiters: 19.5,
      packetAmountPkr: 5460,
      cmd: 'TELEMETRY',
    );
    expect(pumping.settleSale, isFalse);
    expect(pumping.volumeLiters, 19.5);

    final IncomingTelemetryView idle = applyIncomingTelemetry(
      previousStatus: DispenserRunState.dispensing,
      hadPump: true,
      replayOfConfirmed: false,
      packetStatus: DispenserRunState.idle,
      statusKnown: true,
      packetLiters: 20,
      packetAmountPkr: 5600,
      cmd: 'SALE_COMPLETE',
    );
    expect(idle.settleSale, isTrue);
    expect(idle.zeroHangup, isFalse);
    expect(idle.status, DispenserRunState.cycleComplete);
    expect(idle.volumeLiters, 20);
    expect(idle.amountPkr, 5600);
  });

  test('Confirm turns on after hang-up when the form is valid', () {
    expect(
      confirmActionEnabled(
        submitting: false,
        hangupReady: true,
        testRun: false,
        vehicleValid: true,
        tenderReady: true,
      ),
      isTrue,
    );
    expect(
      confirmActionEnabled(
        submitting: false,
        hangupReady: true,
        testRun: false,
        vehicleValid: false,
        tenderReady: true,
      ),
      isFalse,
    );
    expect(
      confirmActionEnabled(
        submitting: false,
        hangupReady: false,
        testRun: false,
        vehicleValid: true,
        tenderReady: true,
      ),
      isFalse,
    );
  });

  test('the sale sheet does not show the ready-to-clear error', () {
    final String source = File(
      'lib/Screens/Sale Screen/Widgets/Services/confirm_payment_dialog.dart',
    ).readAsStringSync();
    expect(source.contains('no longer ready to clear'), isFalse);
    expect(source.contains('not ready to clear'), isFalse);
    expect(source.contains('ready to clear'), isFalse);
  });
}
