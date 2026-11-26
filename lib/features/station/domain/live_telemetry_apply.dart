import 'dispenser_models.dart';

/// What the Sale LCD and Confirm button do with one FDX / WebSocket frame.
class IncomingTelemetryView {
  const IncomingTelemetryView({
    required this.volumeLiters,
    required this.amountPkr,
    required this.status,
    required this.settleSale,
    required this.zeroHangup,
  });

  final double volumeLiters;
  final double amountPkr;
  final DispenserRunState status;

  /// Pumping just finished with fuel on the meter. Confirm can be offered now.
  final bool settleSale;

  /// Pumping just finished with an empty meter. Do not lock or save a sale.
  final bool zeroHangup;
}

/// Puts this frame's liters, rupees, and status on the LCD in the same step.
///
/// A finished fill is ready to confirm as soon as pumping goes idle. Nothing
/// here waits on a timer or an extra clearance flag.
IncomingTelemetryView applyIncomingTelemetry({
  required DispenserRunState previousStatus,
  required bool hadPump,
  required bool replayOfConfirmed,
  required DispenserRunState packetStatus,
  required bool statusKnown,
  required double packetLiters,
  required double packetAmountPkr,
  required String cmd,
}) {
  if (!statusKnown) {
    return IncomingTelemetryView(
      volumeLiters: packetLiters,
      amountPkr: packetAmountPkr,
      status: previousStatus,
      settleSale: false,
      zeroHangup: false,
    );
  }
  final bool saleComplete = cmd.toUpperCase() == 'SALE_COMPLETE';
  final bool dispensingToIdle =
      packetStatus == DispenserRunState.idle &&
      previousStatus != DispenserRunState.cycleComplete &&
      (previousStatus == DispenserRunState.dispensing || hadPump);
  final bool freshHangup =
      !replayOfConfirmed && (dispensingToIdle || saleComplete);
  final bool zeroHangup =
      freshHangup &&
      packetLiters.abs() < DispenserUnit.zeroVolumeEpsilon;
  final bool settleSale = freshHangup && !zeroHangup;
  final DispenserRunState status;
  if (settleSale) {
    status = DispenserRunState.cycleComplete;
  } else if (zeroHangup) {
    status = DispenserRunState.idle;
  } else {
    status = packetStatus;
  }
  return IncomingTelemetryView(
    volumeLiters: packetLiters,
    amountPkr: packetAmountPkr,
    status: status,
    settleSale: settleSale,
    zeroHangup: zeroHangup,
  );
}

/// Confirm and Print turn on when the fill is finished and the form is valid.
///
/// Vehicle, customer, and split rules are the only extra gates.
bool confirmActionEnabled({
  required bool submitting,
  required bool hangupReady,
  required bool testRun,
  required bool vehicleValid,
  required bool tenderReady,
}) {
  if (submitting || !hangupReady) {
    return false;
  }
  if (testRun) {
    return true;
  }
  return vehicleValid && tenderReady;
}
