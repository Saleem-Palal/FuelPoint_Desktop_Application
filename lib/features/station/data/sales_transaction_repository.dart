import 'package:flutter/foundation.dart';

import '../../../services/database_helper.dart';
import '../../shift/domain/shift_models.dart';
import '../domain/dispenser_models.dart';
import '../domain/fuel_precision.dart';
import 'transaction_store.dart';

/// Maps POS [SaleTransaction] rows onto `sales_transactions`.
class SalesTransactionRepository {
  SalesTransactionRepository({DatabaseHelper? db})
    : _db = db ?? DatabaseHelper.instance;

  static const String fallbackOperatorId = 'mgr-walkin';

  static String? requireLiveOperatorId(OperatorShiftRecord? shift) {
    final String? id = shift?.operatorId.trim();
    if (id == null || id.isEmpty || !shift!.isOpen) {
      return null;
    }
    return id;
  }

  final DatabaseHelper _db;

  Future<void> insertCommittedSale({
    required SaleTransaction txn,
    required String operatorId,
    required String operatorName,
    required String operatorPin,
    String? helperId,
    String? helperName,
    String? creditCustomerId,
    String? creditShiftId,
  }) async {
    final String resolvedHelperId = helperId?.trim() ?? '';
    try {
      await _db.commitSaleTransaction(
        sale: <String, Object?>{
          'TOKEN': formatLedgerToken(txn.tokenNo),
          'DATE_TIME': txn.timestamp.toIso8601String(),
          'UNIT_NO': txn.unitId,
          'AMOUNT': txn.amountPkr,
          'LITERS': txn.volumeLiters,
          'RATE': txn.rate,
          'OPENING_READING': txn.openingMeter,
          'CLOSING_READING': txn.closingMeter,
          'PAYMENT_METHOD': txn.isTest ? 'Test' : txn.payment.label,
          'CUSTOMER_NAME': txn.customerName.trim().isEmpty
              ? null
              : txn.customerName.trim(),
          'VEHICLE_NO': txn.vehicleNo.trim().isEmpty
              ? null
              : txn.vehicleNo.trim(),
          'HELPER': resolvedHelperId.isEmpty ? null : resolvedHelperId,
          'Manager': operatorId,
          'SHIFT_ID': _shiftIdValue(creditShiftId),
          'MANAGER_ID': operatorId,
          'HELPER_ID': resolvedHelperId.isEmpty ? null : resolvedHelperId,
          'ACTIONS': null,
          'ESP_TX_ID': txn.espTxId.trim().isEmpty ? null : txn.espTxId.trim(),
          'CASH_AMOUNT': txn.cashAmount,
          'ACCOUNT_AMOUNT': txn.accountAmount,
          'PENDING_ACCOUNT': txn.pendingAccountAmount,
          'EDITED': txn.edited ? 1 : 0,
          'IS_TEST': txn.isTest ? 1 : 0,
          'DRUM_QTY': txn.drumQty,
          'SALE_TYPE': txn.saleType,
          'PROOF_IMAGE_PATH': txn.proofImagePath.trim().isEmpty
              ? null
              : txn.proofImagePath.trim(),
        },
        operatorId: operatorId,
        operatorName: operatorName,
        operatorPin: operatorPin,
        helperId: resolvedHelperId.isEmpty ? null : resolvedHelperId,
        helperName: helperName,
        volumeLiters: txn.volumeLiters,
        creditCustomerId: txn.isTest ? null : creditCustomerId,
        creditCustomerName: txn.customerName,
        creditShiftId: creditShiftId,
        creditDescription: txn.fuelType,
        creditVehicle: txn.vehicleNo,
        creditAmount: udhaarCreditRupees(
          saleAmount: txn.amountPkr,
          cashAmount: txn.cashAmount,
          accountAmount: txn.accountAmount + txn.pendingAccountAmount,
        ).toDouble(),
      );
    } catch (error, stack) {
      debugPrint('SalesTransactionRepository.insert failed: $error\n$stack');
      rethrow;
    }
  }

  Future<SaleTransaction?> convertCommittedSaleToTest({
    required int tokenNo,
    required double volumeLiters,
  }) async {
    await _db.convertCommittedSaleToTest(
      token: formatLedgerToken(tokenNo),
      volumeLiters: volumeLiters,
    );
    return byToken(tokenNo);
  }

  Future<void> insertTestMeterLog({
    required int unitId,
    required DateTime at,
    required double openingMeter,
    required double closingMeter,
    required double volumeLiters,
    String? shiftId,
  }) async {
    await _db.insertTestMeterLog(
      unitId: unitId,
      at: at,
      openingMeter: openingMeter,
      closingMeter: closingMeter,
      volumeLiters: volumeLiters,
      shiftId: _shiftIdValue(shiftId),
    );
  }

  Future<List<SaleTransaction>> recent({
    int limit = 20,
    bool includeTest = false,
  }) async {
    final List<Map<String, Object?>> rows = await _db.queryRecentSales(
      limit: limit,
      includeTest: includeTest,
    );
    return rows.map(fromRow).toList();
  }

  Future<List<SaleTransaction>> all({bool includeTest = false}) async {
    final List<Map<String, Object?>> rows = await _db.queryAllSales(
      includeTest: includeTest,
    );
    return rows.map(fromRow).toList();
  }

  Future<SaleTransaction?> byToken(int tokenNo) async {
    final Map<String, Object?>? row = await _db.querySaleByToken(
      formatLedgerToken(tokenNo),
    );
    if (row == null) {
      return null;
    }
    return fromRow(row);
  }

  Future<SaleTransaction?> byEspTxId(String espTxId) async {
    final Map<String, Object?>? row = await _db.querySaleByEspTxId(espTxId);
    if (row == null) {
      return null;
    }
    return fromRow(row);
  }

  /// Tickets saved when fueling stopped, still waiting for cash, udhaar, or account.
  Future<List<SaleTransaction>> pendingPayment() async {
    final List<Map<String, Object?>> rows = await _db
        .queryPendingPaymentSales();
    return rows.map(fromRow).toList();
  }

  Future<List<SaleTransaction>> pendingAccount() async {
    final List<Map<String, Object?>> rows = await _db
        .queryPendingAccountSales();
    return rows.map(fromRow).toList();
  }

  Future<SaleTransaction?> confirmPendingAccount({
    required int tokenNo,
    required double receivedAmount,
    double? cashAmount,
    PaymentMethod? payment,
    bool adjustUdhaarLedger = false,
  }) async {
    await _db.confirmPendingAccount(
      token: formatLedgerToken(tokenNo),
      receivedAmount: receivedAmount,
      cashAmount: cashAmount,
      paymentMethod: payment?.label,
      adjustUdhaarLedger: adjustUdhaarLedger,
    );
    return byToken(tokenNo);
  }

  Future<SaleTransaction?> settleUdhaar({
    required int tokenNo,
    required double settledAmount,
    required String description,
  }) async {
    final SaleTransaction? current = await byToken(tokenNo);
    if (current == null) {
      return null;
    }
    if (current.payment != PaymentMethod.udhaar || current.udhaarSettled) {
      return null;
    }
    final DateTime settledAt = DateTime.now();
    await _db.markSaleSettled(
      token: formatLedgerToken(tokenNo),
      actions: encodeSettledActions(
        amount: settledAmount,
        at: settledAt,
        notes: description,
      ),
    );
    return current.copyWith(
      notes: _mergeNotes(current.notes, description),
      udhaarSettled: true,
      settledAmount: settledAmount,
      settledAt: settledAt,
    );
  }

  static SalesLedgerSnapshot querySnapshot(
    List<SaleTransaction> source, {
    int? unitId,
    String search = '',
    DateTime? from,
    DateTime? to,
  }) {
    final List<SaleTransaction> matched = source.where((SaleTransaction row) {
      if (unitId != null && row.unitId != unitId) {
        return false;
      }
      if (!_inRange(row.timestamp, from, to)) {
        return false;
      }
      return _saleMatchesSearch(row, search);
    }).toList();

    final List<SaleTransaction> commercial = <SaleTransaction>[
      for (final SaleTransaction row in matched)
        if (!row.isTest && !isDirectSaleUnit(row.unitId)) row,
    ];

    double totalAmount = 0;
    double totalVolume = 0;
    double udhaarAmount = 0;
    int udhaarCount = 0;
    double accountAmount = 0;
    for (final SaleTransaction row in commercial) {
      totalAmount += row.amountPkr;
      totalVolume += row.volumeLiters;
      accountAmount += row.accountAmount;
      if (row.payment == PaymentMethod.udhaar) {
        udhaarAmount += row.amountPkr;
        udhaarCount += 1;
      }
    }

    return SalesLedgerSnapshot(
      rows: matched,
      meterRows: <SaleTransaction>[
        for (final SaleTransaction row in matched)
          if (!isDirectSaleUnit(row.unitId)) row,
      ],
      totalCount: commercial.length,
      totalAmountPkr: totalAmount,
      totalVolumeLiters: totalVolume,
      udhaarAmountPkr: udhaarAmount,
      udhaarCount: udhaarCount,
      totalAccountAmountPkr: accountAmount,
    );
  }

  Future<Map<int, int>> sequencesFromHistory() async {
    final Map<int, int> nextSequence = <int, int>{
      for (final int unitId in dispenserUnitIds) unitId: 1,
      kDirectSaleUnitId: 0,
    };
    final List<SaleTransaction> rows = await all(includeTest: true);
    for (final SaleTransaction txn in rows) {
      final int issued = sequenceFromToken(txn.tokenNo, txn.unitId);
      final int fallback = isDirectSaleUnit(txn.unitId) ? 0 : 1;
      final int current = nextSequence[txn.unitId] ?? fallback;
      if (issued + 1 > current) {
        nextSequence[txn.unitId] = issued + 1;
      }
    }
    return nextSequence;
  }

  Future<bool> reviseOpenCashFill({
    required int tokenNo,
    required double volumeLiters,
    required double amountPkr,
    required double previousLiters,
    required double closingMeter,
  }) {
    return _db.reviseOpenCashFill(
      token: formatLedgerToken(tokenNo),
      volumeLiters: volumeLiters,
      amountPkr: amountPkr,
      previousLiters: previousLiters,
      closingMeter: closingMeter,
    );
  }

  Future<void> updateMetadata({
    required int tokenNo,
    required String customerName,
    required String vehicleNo,
    required PaymentMethod payment,
    double cashAmount = 0,
    double accountAmount = 0,
    double pendingAccountAmount = 0,
    bool edited = true,
    int? drumQty,
    String? saleType,
    String? creditCustomerId,
    String? creditShiftId,
    String? creditDescription,
  }) async {
    final String resolvedCustomer = customerName.trim();
    final String resolvedVehicle = vehicleNo.trim();
    await _db.updateSalesTransaction(
      token: formatLedgerToken(tokenNo),
      customerName: resolvedCustomer.isEmpty ? null : resolvedCustomer,
      vehicleNo: resolvedVehicle.isEmpty ? null : resolvedVehicle,
      paymentMethod: payment.label,
      cashAmount: cashAmount,
      accountAmount: accountAmount,
      pendingAccountAmount: pendingAccountAmount,
      edited: edited,
      drumQty: drumQty,
      saleType: saleType,
      creditCustomerId: payment == PaymentMethod.udhaar
          ? creditCustomerId
          : null,
      creditCustomerName: resolvedCustomer,
      creditShiftId: creditShiftId,
      creditDescription: creditDescription,
    );
  }

  Future<void> applyConfirmTender({
    required SaleTransaction txn,
    required PaymentMethod payment,
    required String customerName,
    required String vehicleNo,
    required double cashAmount,
    required double accountAmount,
    double pendingAccountAmount = 0,
    int drumQty = 0,
    String saleType = '',
    String? creditCustomerId,
    String? creditShiftId,
  }) async {
    final String resolvedCustomer = customerName.trim().isEmpty
        ? (payment == PaymentMethod.udhaar ? '' : 'Walk-in')
        : customerName.trim();
    final String resolvedVehicle = vehicleNo.trim();
    await _db.applyConfirmTender(
      token: formatLedgerToken(txn.tokenNo),
      paymentMethod: payment.label,
      customerName: resolvedCustomer.isEmpty ? null : resolvedCustomer,
      vehicleNo: resolvedVehicle.isEmpty ? null : resolvedVehicle,
      cashAmount: cashAmount,
      accountAmount: accountAmount,
      pendingAccountAmount: pendingAccountAmount,
      drumQty: drumQty,
      saleType: saleType,
      saleAmount: udhaarCreditRupees(
        saleAmount: txn.amountPkr,
        cashAmount: cashAmount,
        accountAmount: accountAmount + pendingAccountAmount,
      ).toDouble(),
      volumeLiters: txn.volumeLiters,
      rate: txn.rate,
      creditCustomerId: creditCustomerId,
      creditCustomerName: resolvedCustomer,
      creditShiftId: creditShiftId,
      creditDescription: txn.fuelType,
    );
  }

  static int? _shiftIdValue(String? raw) {
    return parseShiftPk(raw ?? '');
  }

  static String operatorIdFor(OperatorShiftRecord? shift) {
    final String? id = shift?.operatorId.trim();
    if (id == null || id.isEmpty) {
      return fallbackOperatorId;
    }
    return id;
  }

  static String operatorNameFor({
    required OperatorShiftRecord? shift,
    required String fallbackName,
  }) {
    final String fromShift = shift?.operatorName.trim() ?? '';
    if (fromShift.isNotEmpty) {
      return fromShift;
    }
    final String trimmed = fallbackName.trim();
    return trimmed.isEmpty ? 'Operator' : trimmed;
  }

  static String operatorPinFor({
    required List<OperatorProfile> operators,
    required String operatorId,
  }) {
    for (final OperatorProfile profile in operators) {
      if (profile.id == operatorId) {
        return profile.pin;
      }
    }
    return kDefaultOperatorPin;
  }

  static SaleTransaction fromRow(Map<String, Object?> row) {
    final double closing = _asDouble(row['CLOSING_READING']);
    final String helperName = (row['helper_name'] as String?)?.trim() ?? '';
    final String operatorName = (row['manager_name'] as String?)?.trim() ?? '';
    final _SettledActions settled = _SettledActions.parse(
      row['ACTIONS'] as String?,
    );
    return SaleTransaction(
      tokenNo: parseLedgerToken('${row['TOKEN'] ?? ''}'),
      unitId: _asInt(row['UNIT_NO']),
      fuelType: kDieselFuelType,
      amountPkr: _asDouble(row['AMOUNT']),
      volumeLiters: _asDouble(row['LITERS']),
      rate: _asDouble(row['RATE']),
      meterCount: closing.round(),
      timestamp:
          DateTime.tryParse('${row['DATE_TIME'] ?? ''}') ?? DateTime.now(),
      openingMeter: _asDouble(row['OPENING_READING']),
      closingMeter: closing,
      customerName: (row['CUSTOMER_NAME'] as String?)?.trim() ?? 'Walk-in',
      vehicleNo: (row['VEHICLE_NO'] as String?)?.trim() ?? '',
      payment: paymentMethodFromStorage(row['PAYMENT_METHOD'] as String?),
      cashierName: operatorName.isEmpty ? 'Operator' : operatorName,
      helperName: helperName,
      shiftId: shiftIdFromRow(row['SHIFT_ID']),
      notes: settled.notes,
      udhaarSettled: settled.settled,
      settledAmount: settled.amount,
      settledAt: settled.at,
      espTxId: '${row['ESP_TX_ID'] ?? ''}',
      cashAmount: _asDouble(row['CASH_AMOUNT']),
      accountAmount: _asDouble(row['ACCOUNT_AMOUNT']),
      pendingAccountAmount: _asDouble(row['PENDING_ACCOUNT']),
      edited: _asInt(row['EDITED']) != 0,
      isTest: _asInt(row['IS_TEST']) != 0,
      drumQty: _asInt(row['DRUM_QTY']),
      saleType: (row['SALE_TYPE'] as String?)?.trim() ?? '',
      proofImagePath: (row['PROOF_IMAGE_PATH'] as String?)?.trim() ?? '',
    );
  }

  Future<SaleTransaction?> setProofImagePath({
    required int tokenNo,
    required String? path,
  }) async {
    await _db.updateSaleProofImagePath(
      token: formatLedgerToken(tokenNo),
      path: path,
    );
    return byToken(tokenNo);
  }

  static String shiftIdFromRow(Object? raw) {
    if (raw == null) {
      return '';
    }
    if (raw is int) {
      return raw > 0 ? formatShiftId(raw) : '';
    }
    if (raw is num) {
      final int pk = raw.round();
      return pk > 0 ? formatShiftId(pk) : '';
    }
    final int? parsed = int.tryParse('$raw');
    if (parsed == null || parsed <= 0) {
      return '';
    }
    return formatShiftId(parsed);
  }

  static String encodeSettledActions({
    required double amount,
    required DateTime at,
    required String notes,
  }) {
    return 'SETTLED|$amount|${at.toIso8601String()}|${notes.trim()}';
  }

  static String _mergeNotes(String existing, String incoming) {
    final String left = existing.trim();
    final String right = incoming.trim();
    if (left.isEmpty) {
      return right;
    }
    if (right.isEmpty) {
      return left;
    }
    return '$left · $right';
  }

  static bool _inRange(DateTime timestamp, DateTime? from, DateTime? to) {
    if (from != null) {
      final DateTime start = DateTime(from.year, from.month, from.day);
      if (timestamp.isBefore(start)) {
        return false;
      }
    }
    if (to != null) {
      final DateTime end = DateTime(to.year, to.month, to.day, 23, 59, 59, 999);
      if (timestamp.isAfter(end)) {
        return false;
      }
    }
    return true;
  }

  static bool _saleMatchesSearch(SaleTransaction row, String raw) {
    final String query = raw.trim().toLowerCase();
    if (query.isEmpty) {
      return true;
    }
    final String tokenLabel = formatLedgerToken(row.tokenNo).toLowerCase();
    final String tokenDigits = formatTokenNo(row.tokenNo);
    if (tokenLabel.contains(query) ||
        tokenDigits.contains(query) ||
        row.tokenNo.toString().contains(query)) {
      return true;
    }
    if (row.customerName.toLowerCase().contains(query)) {
      return true;
    }
    if (row.vehicleNo.toLowerCase().contains(query)) {
      return true;
    }
    return false;
  }

  static double _asDouble(Object? value) {
    return storedNumberToDouble(value);
  }

  static int _asInt(Object? value) {
    if (value is int) {
      return value;
    }
    if (value is num) {
      return value.round();
    }
    return 0;
  }
}

class _SettledActions {
  const _SettledActions({
    required this.settled,
    required this.amount,
    required this.notes,
    this.at,
  });

  final bool settled;
  final double amount;
  final String notes;
  final DateTime? at;

  static _SettledActions parse(String? raw) {
    final String value = raw?.trim() ?? '';
    if (!value.startsWith('SETTLED|')) {
      return const _SettledActions(settled: false, amount: 0, notes: '');
    }
    final List<String> parts = value.split('|');
    final double amount = parts.length > 1
        ? (double.tryParse(parts[1]) ?? 0)
        : 0;
    final DateTime? at = parts.length > 2 ? DateTime.tryParse(parts[2]) : null;
    final String notes = parts.length > 3 ? parts.sublist(3).join('|') : '';
    return _SettledActions(settled: true, amount: amount, notes: notes, at: at);
  }
}
