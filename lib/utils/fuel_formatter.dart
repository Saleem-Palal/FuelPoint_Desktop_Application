import 'package:intl/intl.dart';

import '../core/decimal_display.dart';

/// Presentation-only number formatting for fuel UI.
///
/// Never use these helpers inside models, repositories, or calculation
/// functions.
///
/// Rupees, liters, and rate are shown by cutting extra digits.
/// Nothing on screen is rounded. Storage keeps 13 places.
class FuelFormatter {
  FuelFormatter._();

  static final NumberFormat _whole = NumberFormat('#,##0', 'en_US');
  static final NumberFormat _lcdWhole = NumberFormat('0', 'en_US');
  static final NumberFormat _fieldFuel = NumberFormat(
    '0.#############',
    'en_US',
  );

  /// Whole rupees with the paisa cut off, for labels that say Rs.
  static String formatCurrency(double amount) {
    return 'Rs. ${_whole.format(_cutRupees(amount))}';
  }

  /// Whole rupees with the paisa cut off, for table cells.
  static String formatTableCurrency(double amount) {
    return _whole.format(_cutRupees(amount));
  }

  static String formatVolume(double liters) {
    return '${groupTruncatedDecimal(liters)} Ltr';
  }

  static String formatTableVolume(double liters) {
    return groupTruncatedDecimal(liters);
  }

  static String formatRate(double rate) {
    return formatAverageRate(rate);
  }

  static String formatTableRate(double rate) {
    return groupTruncatedDecimal(rate);
  }

  /// WAC / average rate for UI: two decimal digits, truncated, not rounded.
  static String formatAverageRateValue(double rate) {
    return 'Rs. ${groupTruncatedDecimal(rate)}';
  }

  static String formatAverageRate(double rate) {
    return '${formatAverageRateValue(rate)} / L';
  }

  /// Live amount with the fraction cut off. 5460.90 shows as 5460.
  static String lcdAmount(double value) {
    return _lcdWhole.format(_cutRupees(value));
  }

  /// Live dispenser rupees: whole PKR, fraction cut off, not rounded.
  static String lcdDispenserAmount(double value) {
    return lcdAmount(value);
  }

  static String lcdVolume(double value) {
    return truncateToDecimalPlaces(value, 2);
  }

  static String lcdRate(double value) {
    return lcdAverageRate(value);
  }

  /// LCD WAC / average rate: two decimal digits, truncated, not rounded.
  static String lcdAverageRate(double value) {
    return truncateToDecimalPlaces(value, 2);
  }

  /// Compact rate string for an editable text field (no grouping).
  static String fieldRate(double value) {
    if (value == 0) {
      return '';
    }
    return _fieldFuel.format(value);
  }

  /// Liters string for a text field (no grouping, up to 13 places).
  static String fieldWhole(double value) {
    if (value == 0) {
      return '';
    }
    return _fieldFuel.format(value);
  }

  /// Whole-number amount for the Amount text field, with the paisa cut off.
  static String fieldAmount(double value) {
    if (value == 0) {
      return '';
    }
    return _whole.format(_cutRupees(value));
  }

  /// Drops everything after the decimal. 10.9 stays 10.
  static int _cutRupees(double value) {
    return value.truncate();
  }

  static double parseGrouped(String text) {
    return double.tryParse(text.trim().replaceAll(',', '')) ?? 0;
  }
}
