import 'dart:convert';

import 'fuel_precision.dart';
import 'money_format.dart';

enum DispenserRunState {
  idle,
  dispensing,
  cycleComplete,
  offline,
  rupeesPreset,
  litersPreset,
}

enum PaymentMethod { cash, udhaar, bankAccount, easyPaisa, pending }

extension PaymentMethodX on PaymentMethod {
  String get label {
    switch (this) {
      case PaymentMethod.cash:
        return 'Cash';
      case PaymentMethod.udhaar:
        return 'Udhaar';
      case PaymentMethod.bankAccount:
        return 'Bank Account';
      case PaymentMethod.easyPaisa:
        return 'EasyPaisa';
      case PaymentMethod.pending:
        return 'Pending';
    }
  }

  /// Compact ledger pill: CASH, UDHAAR, or BANK / DIGITAL.
  String get ledgerPill {
    switch (this) {
      case PaymentMethod.cash:
        return 'CASH';
      case PaymentMethod.udhaar:
        return 'UDHAAR';
      case PaymentMethod.bankAccount:
      case PaymentMethod.easyPaisa:
        return 'BANK / DIGITAL';
      case PaymentMethod.pending:
        return 'PENDING';
    }
  }

  /// Udhaar and Account (bank / EasyPaisa) print customer + station copies.
  bool get printsTwoCopies {
    switch (this) {
      case PaymentMethod.udhaar:
      case PaymentMethod.bankAccount:
      case PaymentMethod.easyPaisa:
        return true;
      case PaymentMethod.cash:
      case PaymentMethod.pending:
        return false;
    }
  }

  /// Bank / EasyPaisa, and Udhaar tickets with an Account slice, print a screenshot slip.
  bool get printsScreenshotCopy {
    switch (this) {
      case PaymentMethod.bankAccount:
      case PaymentMethod.easyPaisa:
      case PaymentMethod.udhaar:
        return true;
      case PaymentMethod.cash:
      case PaymentMethod.pending:
        return false;
    }
  }
}

/// Credit posted to the customer ledger for an Udhaar ticket.
///
/// Cash and Account slices stay on the sale. Only the remainder is Udhaar.
/// Old rows with both slices empty still credit the whole ticket.
int udhaarCreditRupees({
  required double saleAmount,
  required double cashAmount,
  double accountAmount = 0,
}) {
  final int sale = roundRupees(saleAmount);
  final int cash = roundRupees(cashAmount);
  final int account = roundRupees(accountAmount);
  final int safeCash = cash < 0 ? 0 : cash;
  final int safeAccount = account < 0 ? 0 : account;
  final int remainder = sale - safeCash - safeAccount;
  return remainder < 0 ? 0 : remainder;
}

/// Cash to hand back when Account received is above the fuel ticket.
int accountOverpayBaqaya({
  required double saleAmount,
  required double accountNow,
}) {
  final int sale = roundRupees(saleAmount);
  final int account = roundRupees(accountNow);
  if (account <= sale) {
    return 0;
  }
  return account - sale;
}

/// Tender columns on `sales_transactions`. [amountPkr] stays the ticket total
/// and is never added to Cash or Account KPIs.
({PaymentMethod payment, double cashAmount, double accountAmount})
resolveAccountSplit({
  required PaymentMethod payment,
  required double saleAmount,
  required double cashNow,
  double accountNow = 0,
}) {
  final int sale = roundRupees(saleAmount);
  switch (payment) {
    case PaymentMethod.cash:
      return (
        payment: PaymentMethod.cash,
        cashAmount: sale.toDouble(),
        accountAmount: 0,
      );
    case PaymentMethod.udhaar:
      final int cash = roundRupees(cashNow);
      final int account = roundRupees(accountNow);
      return (
        payment: PaymentMethod.udhaar,
        cashAmount: (cash < 0 ? 0 : cash).toDouble(),
        accountAmount: (account < 0 ? 0 : account).toDouble(),
      );
    case PaymentMethod.bankAccount:
    case PaymentMethod.easyPaisa:
      final int typedAccount = roundRupees(accountNow);
      if (typedAccount > sale) {
        return (
          payment: payment,
          cashAmount: 0,
          accountAmount: typedAccount.toDouble(),
        );
      }
      final int cash = roundRupees(cashNow).clamp(0, sale);
      if (cash >= sale) {
        return (
          payment: PaymentMethod.cash,
          cashAmount: sale.toDouble(),
          accountAmount: 0,
        );
      }
      return (
        payment: payment,
        cashAmount: cash.toDouble(),
        accountAmount: (sale - cash).toDouble(),
      );
    case PaymentMethod.pending:
      return (payment: PaymentMethod.pending, cashAmount: 0, accountAmount: 0);
  }
}

/// Confirm / Update on a waiting Udhaar sale. Cash, Udhaar, and Account are
/// the three slices of the ticket. An empty Udhaar slice is not charged to
/// the customer, and the ticket becomes an Account sale (or cash if nothing
/// is left on account).
({
  PaymentMethod payment,
  double cashAmount,
  double accountAmount,
  double udhaarAmount,
})
resolveUdhaarPendingConfirm({
  required double saleAmount,
  required double cashAmount,
  required double udhaarAmount,
  required double accountAmount,
}) {
  final int sale = roundRupees(saleAmount);
  int cash = roundRupees(cashAmount);
  int udhaar = roundRupees(udhaarAmount);
  int account = roundRupees(accountAmount);
  if (cash < 0) {
    cash = 0;
  }
  if (udhaar < 0) {
    udhaar = 0;
  }
  if (account < 0) {
    account = 0;
  }
  if (cash > sale) {
    cash = sale;
  }
  if (udhaar <= 0) {
    if (account > sale && cash == 0) {
      return (
        payment: PaymentMethod.bankAccount,
        cashAmount: 0,
        accountAmount: account.toDouble(),
        udhaarAmount: 0,
      );
    }
    final int credited = sale - cash;
    if (credited <= 0) {
      return (
        payment: PaymentMethod.cash,
        cashAmount: sale.toDouble(),
        accountAmount: 0,
        udhaarAmount: 0,
      );
    }
    return (
      payment: PaymentMethod.bankAccount,
      cashAmount: cash.toDouble(),
      accountAmount: credited.toDouble(),
      udhaarAmount: 0,
    );
  }
  if (cash + udhaar > sale) {
    udhaar = sale - cash;
  }
  final int accountDue = sale - cash - udhaar;
  return (
    payment: PaymentMethod.udhaar,
    cashAmount: cash.toDouble(),
    accountAmount: (accountDue < 0 ? 0 : accountDue).toDouble(),
    udhaarAmount: udhaar.toDouble(),
  );
}

/// Confirm / Update on a waiting account sale. Cash above the ticket is cut
/// down to the sale. A zero account remainder becomes a cash ticket. Account
/// received above the ticket stays as the credited Account amount.
({PaymentMethod payment, double cashAmount, double accountAmount})
resolvePendingAccountConfirm({
  required PaymentMethod payment,
  required double saleAmount,
  required double cashAmount,
  double pendingAccountAmount = 0,
}) {
  final int sale = roundRupees(saleAmount);
  final int cash = roundRupees(cashAmount).clamp(0, sale);
  final int pending = roundRupees(pendingAccountAmount);
  if (pending > sale && cash <= 0) {
    return (payment: payment, cashAmount: 0, accountAmount: pending.toDouble());
  }
  final int account = sale - cash;
  if (account <= 0) {
    return (
      payment: PaymentMethod.cash,
      cashAmount: sale.toDouble(),
      accountAmount: 0,
    );
  }
  return (
    payment: payment,
    cashAmount: cash.toDouble(),
    accountAmount: account.toDouble(),
  );
}

/// Saves Cash, Udhaar, and Account on the sale itself.
///
/// Account money is credited now. It does not wait on a second bank-proof list.
({double cashAmount, double accountAmount, double pendingAccountAmount})
accountPersistSplit({
  required PaymentMethod payment,
  required double cashAmount,
  required double accountAmount,
}) {
  switch (payment) {
    case PaymentMethod.bankAccount:
    case PaymentMethod.easyPaisa:
    case PaymentMethod.udhaar:
    case PaymentMethod.cash:
      return (
        cashAmount: cashAmount,
        accountAmount: accountAmount,
        pendingAccountAmount: 0,
      );
    case PaymentMethod.pending:
      return (cashAmount: 0, accountAmount: 0, pendingAccountAmount: 0);
  }
}

/// Edit save keeps the Account slice on the sale.
///
/// A changed amount is credited immediately. Proof is added only when the
/// operator asks for it.
({
  double cashAmount,
  double accountAmount,
  double pendingAccountAmount,
  bool clearProof,
})
editedAccountPersistSplit({
  required SaleTransaction saved,
  required PaymentMethod payment,
  required double cashAmount,
  required double accountAmount,
}) {
  final ({double cashAmount, double accountAmount, double pendingAccountAmount})
  held = accountPersistSplit(
    payment: payment,
    cashAmount: cashAmount,
    accountAmount: accountAmount,
  );
  final int oldSlice = roundRupees(
    saved.accountAmount + saved.pendingAccountAmount,
  );
  final int newSlice = roundRupees(
    held.accountAmount + held.pendingAccountAmount,
  );
  final bool accountChanged =
      oldSlice != newSlice || (newSlice > 0 && saved.payment != payment);
  if (held.pendingAccountAmount <= 0) {
    return (
      cashAmount: held.cashAmount,
      accountAmount: held.accountAmount,
      pendingAccountAmount: 0,
      clearProof: false,
    );
  }
  if (accountChanged) {
    return (
      cashAmount: held.cashAmount,
      accountAmount: 0,
      pendingAccountAmount: held.pendingAccountAmount,
      clearProof: true,
    );
  }
  if (saved.isAccountPending) {
    return (
      cashAmount: held.cashAmount,
      accountAmount: 0,
      pendingAccountAmount: held.pendingAccountAmount,
      clearProof: false,
    );
  }
  return (
    cashAmount: held.cashAmount,
    accountAmount: held.pendingAccountAmount,
    pendingAccountAmount: 0,
    clearProof: false,
  );
}

String _tenderCustomerName(String raw) {
  final String trimmed = raw.trim();
  return trimmed.isEmpty ? 'Walk-in' : trimmed;
}

/// True when Confirm should rewrite the hang-up row (payment, split,
/// customer, or vehicle changed).
bool saleTenderNeedsUpdate({
  required SaleTransaction saved,
  required PaymentMethod payment,
  required String customerName,
  required String vehicleNo,
  required double cashAmount,
  required double accountAmount,
  double pendingAccountAmount = 0,
  int drumQty = 0,
}) {
  if (saved.payment != payment) {
    return true;
  }
  if (roundRupees(saved.cashAmount) != roundRupees(cashAmount)) {
    return true;
  }
  if (roundRupees(saved.accountAmount) != roundRupees(accountAmount)) {
    return true;
  }
  if (roundRupees(saved.pendingAccountAmount) !=
      roundRupees(pendingAccountAmount)) {
    return true;
  }
  if (saved.vehicleNo.trim() != vehicleNo.trim()) {
    return true;
  }
  if (saved.drumQty != drumQty) {
    return true;
  }
  return _tenderCustomerName(saved.customerName) !=
      _tenderCustomerName(customerName);
}

/// Null when the wire status is missing or not a known token.
///
/// `-` and other garbage must not look like a hang-up. Treating them as idle
/// froze liters while amount and rate kept updating.
DispenserRunState? tryDispenserStatusFromWire(String? raw) {
  final String key = (raw ?? '').trim().toUpperCase();
  if (key.isEmpty || key == '-') {
    return null;
  }
  if (key.contains('PUMP') || key == 'DISPENSING' || key == 'ACTIVE') {
    return DispenserRunState.dispensing;
  }
  if (key.contains('LITER') && key.contains('PRESET')) {
    return DispenserRunState.litersPreset;
  }
  if ((key.contains('RUPEE') || key.contains('AMOUNT')) &&
      key.contains('PRESET')) {
    return DispenserRunState.rupeesPreset;
  }
  if (key == 'P') {
    return DispenserRunState.rupeesPreset;
  }
  if (key == 'L') {
    return DispenserRunState.litersPreset;
  }
  switch (key) {
    case 'OFFLINE':
      return DispenserRunState.offline;
    case 'CYCLE_COMPLETE':
    case 'AWAITING_PAYMENT':
      return DispenserRunState.cycleComplete;
    case 'IDLE':
    case 'ONLINE':
      return DispenserRunState.idle;
    default:
      return null;
  }
}

DispenserRunState dispenserStatusFromWire(String? raw) {
  return tryDispenserStatusFromWire(raw) ?? DispenserRunState.idle;
}

class DispenserUnit {
  const DispenserUnit({
    required this.unitId,
    required this.name,
    required this.fuelType,
    required this.status,
    required this.amountPkr,
    required this.volumeLiters,
    required this.rate,
    required this.meterCount,
    required this.keypadLocked,
    required this.lastRupees,
    required this.lastLiters,
    required this.lastTime,
    required this.lastCashier,
    this.lastCustomer = 'Walk-in',
    this.lastVehicleNo = '',
    this.lastPayment = PaymentMethod.cash,
    this.lastPacketAt,
    this.lastEspTxId = '',
    this.pendingSavedToken = 0,
    this.cycleOpeningMeter,
    this.testMode = false,
    this.testCycle = false,
  });

  final int unitId;
  final String name;
  final String fuelType;
  final DispenserRunState status;
  final double amountPkr;
  final double volumeLiters;
  final double rate;
  final double meterCount;
  final bool keypadLocked;
  final String lastRupees;
  final String lastLiters;
  final String lastTime;

  /// Operator on the latest `sales_transactions` row for this unit.
  final String lastCashier;
  final String lastCustomer;
  final String lastVehicleNo;
  final PaymentMethod lastPayment;
  final DateTime? lastPacketAt;
  final String lastEspTxId;
  final int pendingSavedToken;

  /// ESP Total Meter when this fill started. Not computed from liters.
  final double? cycleOpeningMeter;

  /// Operator armed a test fill. Volume returns to tank; not a sale.
  final bool testMode;

  /// This hang-up is a test fill (latched from [testMode] while pumping).
  final bool testCycle;

  static const double zeroVolumeEpsilon = 0.005;

  bool get isDispensing => status == DispenserRunState.dispensing;
  bool get isOffline => status == DispenserRunState.offline;
  bool get isOnline => !isOffline;
  bool get isCycleComplete => status == DispenserRunState.cycleComplete;
  bool get isZeroVolume => volumeLiters.abs() < zeroVolumeEpsilon;
  bool get canConfirmPayment => isCycleComplete && !isZeroVolume;
  bool get isTestRun => testMode || testCycle;

  String get productLabel => fuelType.toUpperCase();

  DispenserUnit copyWith({
    DispenserRunState? status,
    double? amountPkr,
    double? volumeLiters,
    double? rate,
    double? meterCount,
    bool? keypadLocked,
    String? lastRupees,
    String? lastLiters,
    String? lastTime,
    String? lastCashier,
    String? lastCustomer,
    String? lastVehicleNo,
    PaymentMethod? lastPayment,
    DateTime? lastPacketAt,
    String? lastEspTxId,
    int? pendingSavedToken,
    double? cycleOpeningMeter,
    bool? testMode,
    bool? testCycle,
    bool clearLastPacket = false,
    bool clearCycleOpeningMeter = false,
  }) {
    return DispenserUnit(
      unitId: unitId,
      name: name,
      fuelType: fuelType,
      status: status ?? this.status,
      amountPkr: amountPkr ?? this.amountPkr,
      volumeLiters: volumeLiters ?? this.volumeLiters,
      rate: rate ?? this.rate,
      meterCount: meterCount ?? this.meterCount,
      keypadLocked: keypadLocked ?? this.keypadLocked,
      lastRupees: lastRupees ?? this.lastRupees,
      lastLiters: lastLiters ?? this.lastLiters,
      lastTime: lastTime ?? this.lastTime,
      lastCashier: lastCashier ?? this.lastCashier,
      lastCustomer: lastCustomer ?? this.lastCustomer,
      lastVehicleNo: lastVehicleNo ?? this.lastVehicleNo,
      lastPayment: lastPayment ?? this.lastPayment,
      lastPacketAt: clearLastPacket
          ? null
          : (lastPacketAt ?? this.lastPacketAt),
      lastEspTxId: lastEspTxId ?? this.lastEspTxId,
      pendingSavedToken: pendingSavedToken ?? this.pendingSavedToken,
      cycleOpeningMeter: clearCycleOpeningMeter
          ? null
          : (cycleOpeningMeter ?? this.cycleOpeningMeter),
      testMode: testMode ?? this.testMode,
      testCycle: testCycle ?? this.testCycle,
    );
  }
}

class DispenserTelemetry {
  const DispenserTelemetry({
    required this.unitId,
    required this.amountPkr,
    required this.volumeLiters,
    required this.rate,
    required this.meterCount,
    required this.status,
    required this.keypadLocked,
    this.rssiDbm,
    this.pulseCount,
    this.txId = '',
    this.cmd = '',
    this.espToBoardLink,
    this.pendingTxCount,
    this.product = '',
    this.statusKnown = true,
  });

  final int unitId;
  final double amountPkr;
  final double volumeLiters;
  final double rate;
  final double meterCount;
  final DispenserRunState status;
  final bool keypadLocked;

  /// ESP32 Wi-Fi RSSI in dBm when the heartbeat includes it.
  final int? rssiDbm;

  /// Raw GPIO 14 pulse encoder ticks. Falls back to [meterCount] in the UI.
  final int? pulseCount;
  final String txId;
  final String cmd;
  final bool? espToBoardLink;
  final int? pendingTxCount;
  final String product;

  /// False when the status text was missing or not a known token.
  final bool statusKnown;

  int get encoderPulses => pulseCount ?? meterCount.round();

  bool get isNoSaleCmd {
    final String upper = cmd.toUpperCase();
    return upper == 'NO_SALE' || upper == 'ZERO_HANGUP';
  }
}

/// FDX idle Type-33 redisplays the last sale. Confirm / relay / buzzer must
/// use liters from the pumping window, not the idle LCD.
double dispenserCycleLiters({
  required double? lastPumpingLiters,
  required double packetLiters,
}) {
  return lastPumpingLiters ?? packetLiters;
}

/// A nozzle that has fallen back under 1 L is a new fill.
///
/// 30 L followed by 29.7 L is still the same fill. 30 L followed by 0.2 L
/// is the next customer.
bool isLitersResetForNewFill({
  required double packetLiters,
  required double previousLiters,
}) {
  if (previousLiters.abs() < DispenserUnit.zeroVolumeEpsilon) {
    return false;
  }
  return packetLiters.abs() < 1;
}

/// True when these liters, at this rate, are the same sale as the rupees.
///
/// Rs 228,750 at 305.00 is 750.00 L. A frame that says 770.00 L beside those
/// rupees is a bad reading and must not be saved.
bool saleLitersMatchAmount({
  required double liters,
  required double amountPkr,
  required double rate,
}) {
  if (liters.abs() < DispenserUnit.zeroVolumeEpsilon &&
      amountPkr.abs() < DispenserUnit.zeroVolumeEpsilon) {
    return true;
  }
  if (rate.abs() < DispenserUnit.zeroVolumeEpsilon) {
    return false;
  }
  final int expected = roundRupees(liters * rate);
  final int stated = roundRupees(amountPkr);
  return (expected - stated).abs() <= 1;
}

/// Highest liters seen this fill. Preset hang-ups can send a lower frame after the peak.
double bumpCyclePeakLiters(double? peak, double sample) {
  if (sample.abs() < DispenserUnit.zeroVolumeEpsilon) {
    return peak ?? sample;
  }
  if (peak == null || sample > peak + DispenserUnit.zeroVolumeEpsilon) {
    return sample;
  }
  return peak;
}

/// Highest rupees seen this fill, paired with [bumpCyclePeakLiters].
double bumpCyclePeakAmount(double? peak, double sample) {
  if (sample.abs() < DispenserUnit.zeroVolumeEpsilon) {
    return peak ?? sample;
  }
  if (peak == null || sample > peak + DispenserUnit.zeroVolumeEpsilon) {
    return sample;
  }
  return peak;
}

/// Locked sale totals after hang-up. They never drop below the honest peak.
///
/// A frame whose liters do not match its rupees cannot raise the saved sale.
({double liters, double amountPkr}) latchDispenserCycleTotals({
  required double? peakLiters,
  required double? peakAmountPkr,
  required double? lastPumpingLiters,
  required double packetLiters,
  required double packetAmountPkr,
  required double previousLiters,
  required double previousAmountPkr,
  required double rate,
}) {
  final bool packetTrusted = saleLitersMatchAmount(
    liters: packetLiters,
    amountPkr: packetAmountPkr,
    rate: rate,
  );
  final bool previousTrusted = saleLitersMatchAmount(
    liters: previousLiters,
    amountPkr: previousAmountPkr,
    rate: rate,
  );
  final double trustedPacketLiters = packetTrusted ? packetLiters : 0;
  final double trustedPacketAmount = packetTrusted ? packetAmountPkr : 0;
  final double trustedPreviousLiters = previousTrusted ? previousLiters : 0;
  double liters = dispenserCycleLiters(
    lastPumpingLiters: lastPumpingLiters,
    packetLiters: trustedPacketLiters.abs() >= DispenserUnit.zeroVolumeEpsilon
        ? trustedPacketLiters
        : trustedPreviousLiters,
  );
  if (packetTrusted) {
    liters = bumpCyclePeakLiters(liters, trustedPacketLiters);
  }
  liters = bumpCyclePeakLiters(peakLiters, liters);
  if (previousTrusted) {
    liters = bumpCyclePeakLiters(liters, previousLiters);
  }

  double amountPkr =
      trustedPacketAmount.abs() >= DispenserUnit.zeroVolumeEpsilon
      ? trustedPacketAmount
      : previousAmountPkr.abs() >= DispenserUnit.zeroVolumeEpsilon
      ? previousAmountPkr
      : liters * rate;
  amountPkr = bumpCyclePeakAmount(peakAmountPkr, amountPkr);
  amountPkr = bumpCyclePeakAmount(amountPkr, previousAmountPkr);
  if (amountPkr.abs() < DispenserUnit.zeroVolumeEpsilon &&
      liters.abs() >= DispenserUnit.zeroVolumeEpsilon) {
    amountPkr = liters * rate;
  }
  return (liters: liters, amountPkr: amountPkr);
}

bool isNullHangupCycle({
  required double? lastPumpingLiters,
  required double packetLiters,
}) {
  return dispenserCycleLiters(
        lastPumpingLiters: lastPumpingLiters,
        packetLiters: packetLiters,
      ).abs() <
      DispenserUnit.zeroVolumeEpsilon;
}

class PendingEspSale {
  const PendingEspSale({
    required this.txId,
    required this.unitId,
    required this.kind,
    required this.amountPkr,
    required this.volumeLiters,
    required this.rate,
    required this.meterCount,
    this.product = '',
  });

  final String txId;
  final int unitId;
  final String kind;
  final double amountPkr;
  final double volumeLiters;
  final double rate;
  final double meterCount;
  final String product;

  bool get isIncomplete => kind.toLowerCase().contains('incomplete');

  static PendingEspSale? tryParse(String raw) {
    try {
      final Object? decoded = jsonDecode(raw);
      if (decoded is! Map) {
        return null;
      }
      final Map<String, dynamic> map = Map<String, dynamic>.from(decoded);
      final String cmd = '${map['cmd'] ?? ''}'.toUpperCase();
      if (cmd != 'QUEUE_REPLAY' &&
          cmd != 'INTERRUPTED_TX' &&
          cmd != 'INTERRUPTED_TRANSACTION') {
        return null;
      }
      final String txId = '${map['tx_id'] ?? map['ack_tx_id'] ?? ''}'.trim();
      if (txId.isEmpty) {
        return null;
      }
      final Map<String, dynamic> tel = map['telemetry'] is Map
          ? Map<String, dynamic>.from(map['telemetry'] as Map)
          : map;
      return PendingEspSale(
        txId: txId,
        unitId: int.tryParse('${map['unit'] ?? map['unit_id'] ?? '0'}') ?? 0,
        kind: '${map['kind'] ?? map['status'] ?? 'UNSYNCED'}',
        amountPkr: _espHundredths(
          tel['amount'] ?? tel['amount_pkr'],
          tel['amount_cents'],
        ),
        volumeLiters: _espHundredths(tel['liters'], tel['liter_cents']),
        rate: _espHundredths(tel['rate'] ?? tel['rate_pkr'], tel['rate_cents']),
        meterCount: _espHundredths(
          tel['meter'] ?? tel['total_meter'],
          tel['meter_cents'],
        ),
        product: '${tel['product'] ?? ''}',
      );
    } catch (_) {
      return null;
    }
  }
}

double _espHundredths(Object? value, Object? cents) {
  return espRegisterHundredths(value, cents);
}

/// Pump register as integer hundredths, then ÷ 100.
///
/// Prefers `liter_cents`, `amount_cents`, `rate_cents`, and `meter_cents`.
/// A decimal field is chopped to 2 places. It is not rounded.
double espRegisterHundredths(Object? value, Object? cents) {
  final int? fromCents = _registerCents(cents);
  if (fromCents != null) {
    return fromCents / 100.0;
  }
  return _hundredthsFromDecimal(value);
}

int? _registerCents(Object? cents) {
  if (cents == null) {
    return null;
  }
  if (cents is int) {
    return cents;
  }
  if (cents is num && cents == cents.roundToDouble()) {
    return cents.toInt();
  }
  final String text = cents.toString().trim();
  if (text.isEmpty) {
    return null;
  }
  return int.tryParse(text);
}

double _hundredthsFromDecimal(Object? value) {
  if (value == null) {
    return 0;
  }
  final String text = value.toString().trim();
  if (text.isEmpty) {
    return 0;
  }
  final bool negative = text.startsWith('-');
  final String body = negative ? text.substring(1) : text;
  final int dot = body.indexOf('.');
  final String wholeText = dot < 0 ? body : body.substring(0, dot);
  final int whole = int.tryParse(wholeText) ?? 0;
  String frac = dot < 0 ? '' : body.substring(dot + 1);
  final StringBuffer digits = StringBuffer();
  for (int i = 0; i < frac.length; i++) {
    final int code = frac.codeUnitAt(i);
    if (code >= 48 && code <= 57) {
      digits.writeCharCode(code);
    }
  }
  frac = digits.toString();
  if (frac.length > 2) {
    frac = frac.substring(0, 2);
  }
  final int cents = whole * 100 + (int.tryParse(frac.padRight(2, '0')) ?? 0);
  final double scaled = cents / 100.0;
  return negative ? -scaled : scaled;
}

class SystemLog {
  const SystemLog({
    required this.eventType,
    required this.unitId,
    required this.timestamp,
    this.details = '',
  });

  final String eventType;
  final int unitId;
  final DateTime timestamp;
  final String details;
}

class PrintJob {
  const PrintJob({required this.transaction, required this.queuedAt});

  final SaleTransaction transaction;
  final DateTime queuedAt;
}

class SaleTransaction {
  const SaleTransaction({
    this.id,
    required this.tokenNo,
    required this.unitId,
    required this.fuelType,
    required this.amountPkr,
    required this.volumeLiters,
    required this.rate,
    required this.meterCount,
    required this.timestamp,
    this.openingMeter = 0,
    this.closingMeter = 0,
    this.customerName = 'Walk-in',
    this.vehicleNo = '',
    this.payment = PaymentMethod.cash,
    this.cashierName = 'Operator',
    this.helperName = '',
    this.shiftId = '',
    this.shiftName = 'Morning',
    this.notes = '',
    this.udhaarSettled = false,
    this.settledAmount = 0,
    this.settledAt,
    this.espTxId = '',
    this.cashAmount = 0,
    this.accountAmount = 0,
    this.pendingAccountAmount = 0,
    this.edited = false,
    this.isTest = false,
    this.drumQty = 0,
    this.saleType = '',
    this.proofImagePath = '',
  });

  final int? id;
  final int tokenNo;
  final int unitId;
  final String fuelType;
  final double amountPkr;
  final double volumeLiters;
  final double rate;
  final int meterCount;
  final DateTime timestamp;
  final double openingMeter;
  final double closingMeter;
  final String customerName;
  final String vehicleNo;
  final PaymentMethod payment;
  final String cashierName;
  final String helperName;
  final String shiftId;
  final String shiftName;
  final String notes;
  final bool udhaarSettled;
  final double settledAmount;
  final DateTime? settledAt;
  final String espTxId;
  final double cashAmount;
  final double accountAmount;
  final double pendingAccountAmount;
  final bool edited;
  final bool isTest;
  final int drumQty;
  final String saleType;
  final String proofImagePath;

  bool get isRecoveredSale {
    return saleType.toUpperCase() == 'RECOVERED' ||
        notes.toUpperCase().contains('RECOVERED');
  }

  bool get isAccountPending {
    return !isTest && pendingAccountAmount > 0;
  }

  /// Fuel is already in the book, but cash, udhaar, and account are not chosen yet.
  bool get isPaymentPending {
    return !isTest && payment == PaymentMethod.pending;
  }

  bool get isDigitalAccountPayment {
    switch (payment) {
      case PaymentMethod.bankAccount:
      case PaymentMethod.easyPaisa:
        return !isTest && accountAmount > 0;
      case PaymentMethod.cash:
      case PaymentMethod.udhaar:
      case PaymentMethod.pending:
        return false;
    }
  }

  /// Cash 1; Udhaar / Bank / EasyPaisa 2, plus screenshot when a proof file exists.
  int get thermalSlipCount {
    if (!payment.printsTwoCopies) {
      return 1;
    }
    if (payment.printsScreenshotCopy && proofImagePath.trim().isNotEmpty) {
      return 3;
    }
    return 2;
  }

  bool get needsAccountProof {
    if (isTest || proofImagePath.trim().isNotEmpty) {
      return false;
    }
    if (isAccountPending || isDigitalAccountPayment) {
      return true;
    }
    return payment == PaymentMethod.udhaar && accountAmount > 0;
  }

  double get receiptAccountAmount {
    return pendingAccountAmount > 0 ? pendingAccountAmount : accountAmount;
  }

  /// Cash back implied by Account received vs the fuel ticket. Not a DB column.
  int get receiptBaqayaPkr {
    return accountOverpayBaqaya(
      saleAmount: amountPkr,
      accountNow: receiptAccountAmount,
    );
  }

  bool get isUnsettledUdhaar {
    return payment == PaymentMethod.udhaar && !udhaarSettled;
  }

  /// ESP liters vs Closing − Opening. 13th-place noise is not a mismatch.
  bool get litersMatchMeterDelta {
    return saleLitersMatchMeter(
      liters: volumeLiters,
      openingMeter: openingMeter,
      closingMeter: closingMeter,
    );
  }

  SaleTransaction copyWith({
    int? id,
    int? tokenNo,
    int? unitId,
    String? fuelType,
    double? amountPkr,
    double? volumeLiters,
    double? rate,
    int? meterCount,
    DateTime? timestamp,
    double? openingMeter,
    double? closingMeter,
    String? customerName,
    String? vehicleNo,
    PaymentMethod? payment,
    String? cashierName,
    String? helperName,
    String? shiftId,
    String? shiftName,
    String? notes,
    bool? udhaarSettled,
    double? settledAmount,
    DateTime? settledAt,
    String? espTxId,
    double? cashAmount,
    double? accountAmount,
    double? pendingAccountAmount,
    bool? edited,
    bool? isTest,
    int? drumQty,
    String? saleType,
    String? proofImagePath,
  }) {
    return SaleTransaction(
      id: id ?? this.id,
      tokenNo: tokenNo ?? this.tokenNo,
      unitId: unitId ?? this.unitId,
      fuelType: fuelType ?? this.fuelType,
      amountPkr: amountPkr ?? this.amountPkr,
      volumeLiters: volumeLiters ?? this.volumeLiters,
      rate: rate ?? this.rate,
      meterCount: meterCount ?? this.meterCount,
      timestamp: timestamp ?? this.timestamp,
      openingMeter: openingMeter ?? this.openingMeter,
      closingMeter: closingMeter ?? this.closingMeter,
      customerName: customerName ?? this.customerName,
      vehicleNo: vehicleNo ?? this.vehicleNo,
      payment: payment ?? this.payment,
      cashierName: cashierName ?? this.cashierName,
      helperName: helperName ?? this.helperName,
      shiftId: shiftId ?? this.shiftId,
      shiftName: shiftName ?? this.shiftName,
      notes: notes ?? this.notes,
      udhaarSettled: udhaarSettled ?? this.udhaarSettled,
      settledAmount: settledAmount ?? this.settledAmount,
      settledAt: settledAt ?? this.settledAt,
      espTxId: espTxId ?? this.espTxId,
      cashAmount: cashAmount ?? this.cashAmount,
      accountAmount: accountAmount ?? this.accountAmount,
      pendingAccountAmount: pendingAccountAmount ?? this.pendingAccountAmount,
      edited: edited ?? this.edited,
      isTest: isTest ?? this.isTest,
      drumQty: drumQty ?? this.drumQty,
      saleType: saleType ?? this.saleType,
      proofImagePath: proofImagePath ?? this.proofImagePath,
    );
  }

  Map<String, Object?> toMap() {
    return <String, Object?>{
      'TOKEN': formatLedgerToken(tokenNo),
      'DATE_TIME': timestamp.toIso8601String(),
      'UNIT_NO': unitId,
      'AMOUNT': amountPkr,
      'LITERS': volumeLiters,
      'RATE': rate,
      'OPENING_READING': openingMeter,
      'CLOSING_READING': closingMeter,
      'PAYMENT_METHOD': payment.label,
      'CASH_AMOUNT': cashAmount,
      'ACCOUNT_AMOUNT': accountAmount,
      'PENDING_ACCOUNT': pendingAccountAmount,
      'CUSTOMER_NAME': customerName,
      'VEHICLE_NO': vehicleNo,
      'ESP_TX_ID': espTxId.trim().isEmpty ? null : espTxId.trim(),
      'EDITED': edited ? 1 : 0,
      'IS_TEST': isTest ? 1 : 0,
      'DRUM_QTY': drumQty,
      'SALE_TYPE': saleType,
      'PROOF_IMAGE_PATH': proofImagePath.trim().isEmpty
          ? null
          : proofImagePath.trim(),
    };
  }

  factory SaleTransaction.fromMap(Map<String, Object?> map) {
    final double closing = storedNumberToDouble(map['CLOSING_READING']);
    return SaleTransaction(
      tokenNo: parseLedgerToken('${map['TOKEN'] ?? ''}'),
      unitId: storedNumberToDouble(map['UNIT_NO']).round(),
      fuelType: kDieselFuelType,
      amountPkr: storedNumberToDouble(map['AMOUNT']),
      volumeLiters: storedNumberToDouble(map['LITERS']),
      rate: storedNumberToDouble(map['RATE']),
      meterCount: closing.round(),
      timestamp:
          DateTime.tryParse('${map['DATE_TIME'] ?? ''}') ?? DateTime.now(),
      openingMeter: storedNumberToDouble(map['OPENING_READING']),
      closingMeter: closing,
      customerName: (map['CUSTOMER_NAME'] as String?)?.trim() ?? 'Walk-in',
      vehicleNo: (map['VEHICLE_NO'] as String?)?.trim() ?? '',
      payment: paymentMethodFromStorage(map['PAYMENT_METHOD'] as String?),
      cashAmount: storedNumberToDouble(map['CASH_AMOUNT']),
      accountAmount: storedNumberToDouble(map['ACCOUNT_AMOUNT']),
      pendingAccountAmount: storedNumberToDouble(map['PENDING_ACCOUNT']),
      edited: storedNumberToDouble(map['EDITED']).round() != 0,
      isTest: storedNumberToDouble(map['IS_TEST']).round() != 0,
      drumQty: storedNumberToDouble(map['DRUM_QTY']).round(),
      saleType: (map['SALE_TYPE'] as String?)?.trim() ?? '',
      proofImagePath: (map['PROOF_IMAGE_PATH'] as String?)?.trim() ?? '',
      espTxId: '${map['ESP_TX_ID'] ?? ''}',
    );
  }
}

/// Stock replenishment row persisted in `purchase_history`.
class PurchaseTransaction {
  const PurchaseTransaction({
    this.id,
    required this.refNo,
    required this.timestamp,
    required this.supplierName,
    required this.fuelType,
    required this.weightKg,
    required this.sharahRatio,
    required this.netLiters,
    required this.ratePerLiter,
    required this.totalAmount,
    this.deductions = 0,
    this.paidAmount = 0,
    this.remainingBalance = 0,
    this.tafseel = '',
    this.user = 'Ali',
  });

  final int? id;
  final int refNo;
  final DateTime timestamp;
  final String supplierName;
  final String fuelType;
  final double weightKg;
  final double sharahRatio;
  final double netLiters;
  final double ratePerLiter;
  final double totalAmount;
  final double deductions;
  final double paidAmount;
  final double remainingBalance;
  final String tafseel;
  final String user;

  String get tafseelDisplay {
    final String note = tafseel.trim();
    if (note.isNotEmpty) {
      return note;
    }
    final String supplier = supplierName.trim();
    if (supplier.isEmpty) {
      return '—';
    }
    return supplier;
  }
}

/// Active dispenser units on the sale workspace (Unit 1 … Unit N).
const int kDispenserUnitCount = 5;

/// Hardware units on Tenda System (Unit 5 stays hidden unless Settings enables it).
const int kHardwareDispenserUnitCount = 4;

/// Optional extra unit. Hidden on the Sale screen unless enabled in Settings.
const int kOptionalDispenserUnitId = 5;

/// Manual Direct Sale Card. Not a dispenser unit; `UNIT_NO` stays INTEGER.
const int kDirectSaleUnitId = 6;

/// First Direct token (`TKN-DR-600000`). Same band as `tokenIdFor(6, 0)`.
const int kDirectSaleTokenBase = 600000;

bool isDirectSaleUnit(int unitId) => unitId == kDirectSaleUnitId;

bool isDirectSaleToken(int tokenNo) {
  return tokenNo >= kDirectSaleTokenBase &&
      tokenNo < kDirectSaleTokenBase + 100000;
}

List<int> get dispenserUnitIds =>
    List<int>.generate(kDispenserUnitCount, (int i) => i + 1);

List<int> visibleDispenserUnitIds({required bool showUnit5}) {
  if (showUnit5) {
    return dispenserUnitIds;
  }
  return dispenserUnitIds
      .where((int id) => id != kOptionalDispenserUnitId)
      .toList();
}

class UnitEndpoint {
  const UnitEndpoint({
    required this.host,
    required this.port,
    this.connected = false,
  });

  final String host;
  final int port;
  final bool connected;

  UnitEndpoint copyWith({String? host, int? port, bool? connected}) {
    return UnitEndpoint(
      host: host ?? this.host,
      port: port ?? this.port,
      connected: connected ?? this.connected,
    );
  }

  static UnitEndpoint seedFor(int unitId) {
    return UnitEndpoint(host: '192.168.0.${100 + (10 * unitId)}', port: 81);
  }
}

/// Sole station product. Purchase, sale, and LCD RATE all share this type.
const String kDieselFuelType = 'Diesel';

class StationState {
  const StationState({
    required this.units,
    required this.sequences,
    required this.recentTransactions,
    required this.endpoints,
    this.dieselAverageRate = 0,
    this.abortNotices = const <int, String>{},
  });

  final Map<int, DispenserUnit> units;
  final Map<int, int> sequences;
  final List<SaleTransaction> recentTransactions;
  final Map<int, UnitEndpoint> endpoints;

  /// Weighted-average diesel cost from Purchase. Independent of per-unit RATE.
  final double dieselAverageRate;
  final Map<int, String> abortNotices;

  String? abortNoticeFor(int unitId) => abortNotices[unitId];

  /// WebSocket to this unit's ESP is open. Packet silence is not a drop.
  bool isUnitLinkOnline(int unitId, {DateTime? now}) {
    return endpoint(unitId).connected;
  }

  UnitEndpoint endpoint(int unitId) {
    final UnitEndpoint? found = endpoints[unitId];
    if (found != null) {
      return found;
    }
    return UnitEndpoint.seedFor(unitId);
  }

  DispenserUnit unit(int unitId) {
    final DispenserUnit? found = units[unitId];
    if (found != null) {
      return found;
    }
    return StationState.seedUnit(unitId);
  }

  static DispenserUnit seedUnit(int unitId) {
    switch (unitId) {
      case 2:
        return const DispenserUnit(
          unitId: 2,
          name: 'Unit 2',
          fuelType: kDieselFuelType,
          status: DispenserRunState.idle,
          amountPkr: 0,
          volumeLiters: 0,
          rate: 150,
          meterCount: 0,
          keypadLocked: false,
          lastRupees: '',
          lastLiters: '',
          lastTime: '',
          lastCashier: '',
        );
      case 3:
        return const DispenserUnit(
          unitId: 3,
          name: 'Unit 3',
          fuelType: kDieselFuelType,
          status: DispenserRunState.idle,
          amountPkr: 0,
          volumeLiters: 0,
          rate: 200,
          meterCount: 0,
          keypadLocked: false,
          lastRupees: '',
          lastLiters: '',
          lastTime: '',
          lastCashier: '',
        );
      case 4:
        return const DispenserUnit(
          unitId: 4,
          name: 'Unit 4',
          fuelType: kDieselFuelType,
          status: DispenserRunState.idle,
          amountPkr: 0,
          volumeLiters: 0,
          rate: 150,
          meterCount: 0,
          keypadLocked: false,
          lastRupees: '',
          lastLiters: '',
          lastTime: '',
          lastCashier: '',
        );
      case 5:
        return const DispenserUnit(
          unitId: 5,
          name: 'Unit 5',
          fuelType: kDieselFuelType,
          status: DispenserRunState.idle,
          amountPkr: 0,
          volumeLiters: 0,
          rate: 200,
          meterCount: 0,
          keypadLocked: false,
          lastRupees: '',
          lastLiters: '',
          lastTime: '',
          lastCashier: '',
        );
      case 1:
      default:
        return const DispenserUnit(
          unitId: 1,
          name: 'Unit 1',
          fuelType: kDieselFuelType,
          status: DispenserRunState.idle,
          amountPkr: 0,
          volumeLiters: 0,
          rate: 200,
          meterCount: 0,
          keypadLocked: false,
          lastRupees: '',
          lastLiters: '',
          lastTime: '',
          lastCashier: '',
        );
    }
  }

  static StationState seed() {
    return StationState(
      units: <int, DispenserUnit>{
        for (final int unitId in dispenserUnitIds) unitId: seedUnit(unitId),
      },
      sequences: <int, int>{
        1: 25,
        2: 14,
        3: 8,
        4: 2,
        5: 1,
        kDirectSaleUnitId: 0,
      },
      recentTransactions: const <SaleTransaction>[],
      endpoints: <int, UnitEndpoint>{
        for (final int unitId in dispenserUnitIds)
          unitId: UnitEndpoint.seedFor(unitId),
      },
      dieselAverageRate: 0,
    );
  }

  StationState copyWith({
    Map<int, DispenserUnit>? units,
    Map<int, int>? sequences,
    List<SaleTransaction>? recentTransactions,
    Map<int, UnitEndpoint>? endpoints,
    double? dieselAverageRate,
    Map<int, String>? abortNotices,
  }) {
    return StationState(
      units: units ?? this.units,
      sequences: sequences ?? this.sequences,
      recentTransactions: recentTransactions ?? this.recentTransactions,
      endpoints: endpoints ?? this.endpoints,
      dieselAverageRate: dieselAverageRate ?? this.dieselAverageRate,
      abortNotices: abortNotices ?? this.abortNotices,
    );
  }
}

int tokenIdFor({required int unitId, required int sequence}) {
  return (unitId * 100000) + sequence;
}

int sequenceFromToken(int tokenNo, int unitId) {
  return tokenNo - (unitId * 100000);
}

String formatTokenNo(int tokenNo) {
  return tokenNo.abs().toString().padLeft(6, '0');
}

String formatLedgerToken(int tokenNo) {
  if (isDirectSaleToken(tokenNo)) {
    return 'TKN-DR-${formatTokenNo(tokenNo)}';
  }
  return 'TKN-${formatTokenNo(tokenNo)}';
}

class ScreenshotCopyFacts {
  const ScreenshotCopyFacts({
    required this.tokenLabel,
    required this.customerName,
    required this.accountAmountPkr,
    required this.operatorName,
    this.dateLabel = '',
    this.timeLabel = '',
  });

  factory ScreenshotCopyFacts.fromSale(SaleTransaction txn) {
    final double account = txn.pendingAccountAmount > 0.004
        ? txn.pendingAccountAmount
        : txn.accountAmount;
    final String name = txn.customerName.trim();
    final String operator = txn.cashierName.trim();
    return ScreenshotCopyFacts(
      tokenLabel: formatLedgerToken(txn.tokenNo),
      customerName: name.isEmpty ? 'Walk-in' : name,
      accountAmountPkr: account,
      operatorName: operator.isEmpty ? 'Operator' : operator,
      dateLabel: formatDateOnly(txn.timestamp),
      timeLabel: formatClock(txn.timestamp),
    );
  }

  final String tokenLabel;
  final String customerName;
  final double accountAmountPkr;
  final String operatorName;
  final String dateLabel;
  final String timeLabel;
}

int parseLedgerToken(String raw) {
  final String digits = raw.replaceAll(RegExp(r'[^0-9]'), '');
  return int.tryParse(digits) ?? 0;
}

PaymentMethod paymentMethodFromStorage(String? raw) {
  switch ((raw ?? '').trim().toLowerCase()) {
    case 'udhaar':
      return PaymentMethod.udhaar;
    case 'bank account':
    case 'bankaccount':
    case 'bank / digital':
    case 'bank':
      return PaymentMethod.bankAccount;
    case 'easypaisa':
      return PaymentMethod.easyPaisa;
    case 'pending':
      return PaymentMethod.pending;
    default:
      return PaymentMethod.cash;
  }
}

String formatUnitLabel(int unitId) {
  if (isDirectSaleUnit(unitId)) {
    return 'Direct';
  }
  return 'Unit ${unitId.toString().padLeft(2, '0')}';
}

/// Sale-table UNIT cell: pumps stay `01`…`05`; Direct is `Direct`.
String formatSaleUnitColumn(int unitId) {
  if (isDirectSaleUnit(unitId)) {
    return 'Direct';
  }
  return unitId.toString().padLeft(2, '0');
}

String displayCustomerName(String name) {
  final String trimmed = name.trim();
  if (trimmed.isEmpty || trimmed.toLowerCase() == 'walk-in') {
    return '—';
  }
  return trimmed;
}

String displayVehicleNo(String vehicleNo) {
  final String trimmed = vehicleNo.trim();
  if (trimmed.isEmpty) {
    return '—';
  }
  return trimmed;
}

String displaySaleFulfillment({
  required String vehicleNo,
  required int drumQty,
}) {
  final String plate = displayVehicleNo(vehicleNo);
  if (drumQty > 0) {
    final String drums = '$drumQty ${drumQty == 1 ? 'drum' : 'drums'}';
    if (plate == '—') {
      return drums;
    }
    return '$plate · $drums';
  }
  return plate;
}
