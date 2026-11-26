import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:decimal/decimal.dart';

import '../core/security/pin_hasher.dart';
import '../features/access/domain/owner_fingerprint_gallery.dart';
import '../features/shift/domain/shift_lifecycle.dart';
import '../features/station/domain/average_rate.dart';
import '../features/station/domain/dispenser_models.dart';
import '../features/station/domain/fuel_precision.dart';

/// Singleton SQLite access for FuelPoint (`fuel_point_system.db`).
///
/// Uses `sqflite_common_ffi` + WAL so high-frequency ESP telemetry writes do
/// not lock the file. Liters and rate are TEXT at 13 fractional digits.
/// PKR amounts are whole rupees.
class DatabaseHelper {
  DatabaseHelper._init();

  static final DatabaseHelper instance = DatabaseHelper._init();

  static const String dbName = 'fuel_point_system.db';
  static const int dbVersion = 4;

  static const String tableOperators = 'managers';
  static const String tableHelpers = 'helpers';
  static const String tableCustomers = 'customers';
  static const String tableDieselStock = 'diesel_stock';
  static const String tableShifts = 'shifts';
  static const String tableSalesTransactions = 'sales_transactions';
  static const String tableTestMeterLogs = 'test_meter_logs';
  static const String tableFdxOkLogs = 'fdx_ok_logs';
  static const String tablePurchases = 'purchases';
  static const String tableUnifiedUdhaarLedger = 'unified_udhaar_ledger';
  static const String tableAuditLogs = 'audit_logs';
  static const String tableCloudBackupLogs = 'cloud_backup_logs';
  static const String tableStationSettings = 'station_settings';
  static const String tableAppSettings = 'app_settings';
  static const String tableAppSessionState = 'app_session_state';

  /// Preferred Windows data root. Falls back to app-support if unwritable.
  static const String windowsDataDirectory = r'C:\FuelPointData';

  static const String settingAutoBackupOnShiftClose =
      'auto_backup_drive_on_shift_close';
  static const String settingDriveBackupFolderId = 'drive_backup_folder_id';
  static const String settingGoogleOauthClientId = 'google_oauth_client_id';
  static const String settingGoogleOauthClientSecret =
      'google_oauth_client_secret';
  static const String settingAutoBackupIntervalHours =
      'auto_backup_interval_hours';
  static const String settingLastBackupAt = 'last_backup_at';
  static const String settingLastBackupFileName = 'last_backup_file_name';
  static const String settingLastBackupDriveFileId =
      'last_backup_drive_file_id';
  static const String settingOwnerMasterPinHash = 'owner_master_pin_hash';
  static const String defaultOwnerMasterPin = '1234';
  static const String settingOwnerAutoLockMinutes = 'owner_auto_lock_minutes';
  static const int defaultOwnerAutoLockMinutes = 5;
  static const String settingOwnerFingerprintFmd = 'owner_fingerprint_fmd';
  static const String settingOwnerFingerprintFormat =
      'owner_fingerprint_format';
  static const String settingOwnerFingerprintEnrolledAt =
      'owner_fingerprint_enrolled_at';
  static const String settingShowUnit5 = 'show_unit_5';
  static const String settingShowManualKeypadUnlock =
      'show_manual_keypad_unlock';
  static const String settingShowReceiptPreview = 'show_receipt_preview';
  static const String settingShowRecentSaleEdit = 'show_recent_sale_edit';
  static const String settingShowShiftPeekKpis = 'show_shift_peek_kpis';
  static const String settingLowStockThresholdLiters =
      'low_stock_threshold_liters';
  static const String settingReceiptFooterText = 'receipt_footer_text';
  static const String settingReceiptFooterFontSize = 'receipt_footer_font_size';
  static const String settingReceiptFooterLineHeight =
      'receipt_footer_line_height';
  static const String settingIntercomPumpVolume = 'intercom_pump_volume';
  static const String settingIntercomPumpMic = 'intercom_pump_mic';
  static const String settingIntercomPumpNoiseCut = 'intercom_pump_noise_cut';
  static const String settingIntercomStationVolume = 'intercom_station_volume';
  static const String settingIntercomMicLevel = 'intercom_mic_level';
  static const String settingIntercomOfficeNoiseCut =
      'intercom_office_noise_cut';
  static const String settingIntercomNoiseCut = 'intercom_noise_cut';

  /// Keys kept when `station_settings` is truncated so Drive OAuth survives.
  static const List<String> googleIdentitySettingKeys = <String>[
    settingGoogleOauthClientId,
    settingGoogleOauthClientSecret,
    settingDriveBackupFolderId,
  ];

  Database? _database;
  Future<Database>? _opening;
  bool _ffiReady = false;
  String? _resolvedDbPath;

  Future<Database> get database async {
    final Database? open = _database;
    if (open != null && open.isOpen) {
      return open;
    }
    return _opening ??= _openDatabase();
  }

  /// Opens `fuel_point_system.db`, creates core tables, and seeds the
  /// singleton `diesel_stock` row (`id = 1`, `Stock_amount = 0.0`).
  Future<Database> initializeStationDatabase() async {
    final Database db = await database;
    await db.insert(tableDieselStock, <String, Object?>{
      'id': 1,
      'stock_quantity': zeroFuelText,
      'Average_rate': zeroFuelText,
      'Stock_amount': 0,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
    debugPrint(
      'DatabaseHelper: schema ready; diesel_stock singleton seeded (id=1)',
    );
    return db;
  }

  Future<Database> _openDatabase() async {
    try {
      _ensureFfi();
      final String dbPath = await databasePath;
      final Database db = await databaseFactoryFfi.openDatabase(
        dbPath,
        options: OpenDatabaseOptions(
          version: dbVersion,
          onConfigure: _onConfigure,
          onCreate: _onCreate,
          onUpgrade: _onUpgrade,
          onOpen: _onOpen,
        ),
      );
      _database = db;
      return db;
    } catch (error, stack) {
      _opening = null;
      debugPrint('DatabaseHelper: failed to open $dbName: $error\n$stack');
      rethrow;
    }
  }

  void _ensureFfi() {
    if (_ffiReady) {
      return;
    }
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    _ffiReady = true;
  }

  /// Absolute path of `fuel_point_system.db` (and sibling WAL/credential files).
  Future<String> get databasePath async {
    return _resolvedDbPath ??= await _resolveDbPath();
  }

  Future<String> get dataDirectoryPath async {
    return p.dirname(await databasePath);
  }

  Future<String> _resolveDbPath() async {
    Future<String> supportPath() async {
      final Directory dir = await getApplicationSupportDirectory();
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      return p.join(dir.path, dbName);
    }

    if (!Platform.isWindows) {
      return supportPath();
    }

    try {
      final Directory preferred = Directory(windowsDataDirectory);
      if (!await preferred.exists()) {
        await preferred.create(recursive: true);
      }
      final String preferredPath = p.join(preferred.path, dbName);
      final String legacyPath = await supportPath();
      if (preferredPath != legacyPath) {
        await _migrateDbSidecars(
          fromDbPath: legacyPath,
          toDbPath: preferredPath,
        );
      }
      return preferredPath;
    } catch (error, stack) {
      debugPrint(
        'DatabaseHelper: could not use $windowsDataDirectory: $error\n$stack',
      );
      return supportPath();
    }
  }

  Future<void> _migrateDbSidecars({
    required String fromDbPath,
    required String toDbPath,
  }) async {
    final File fromDb = File(fromDbPath);
    final File toDb = File(toDbPath);
    if (!await fromDb.exists() || await toDb.exists()) {
      return;
    }
    await fromDb.copy(toDbPath);
    for (final String suffix in const <String>['-wal', '-shm']) {
      final File fromSide = File('$fromDbPath$suffix');
      if (await fromSide.exists()) {
        await fromSide.copy('$toDbPath$suffix');
      }
    }
    debugPrint('DatabaseHelper: migrated $fromDbPath -> $toDbPath');
  }

  Future<void> _onConfigure(Database db) async {
    await db.execute('PRAGMA foreign_keys = ON;');
  }

  Future<void> _onOpen(Database db) async {
    await db.execute('PRAGMA journal_mode = WAL;');
    await db.execute('PRAGMA synchronous = NORMAL;');
    await db.execute('PRAGMA busy_timeout = 5000;');
    await _createSchema(db);
    await _ensureDieselStockSchema(db);
    await _ensureFuelPrecisionSchema(db);
    await _ensureSalesTransactionDutyIds(db);
    await _ensureTestMeterLogs(db);
    await _ensureFdxOkLogs(db);
    await _ensureShiftWorkflowSchema(db);
    await _ensureSalesProofImagePath(db);
    await _ensureUnifiedProofImagePath(db);
    await _seedOwnerAccessSettings(db);
    await _purgeLegacyDemoHelpers(db);
    await _ensureLookupIndexes(db);
  }

  Future<void> _ensureLookupIndexes(Database db) async {
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_sales_transactions_unit_no '
      'ON $tableSalesTransactions (UNIT_NO)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_unified_udhaar_customer_id '
      'ON $tableUnifiedUdhaarLedger (Customer_ID)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_unified_udhaar_tkn '
      'ON $tableUnifiedUdhaarLedger (TKN)',
    );
  }

  Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    await _ensureShiftWorkflowSchema(db);
    if (oldVersion < 4) {
      await _ensureSalesProofImagePath(db);
    }
    await _ensureUnifiedProofImagePath(db);
  }

  Future<void> _onCreate(Database db, int version) async {
    await _createSchema(db);
    await _ensureShiftWorkflowSchema(db);
    await _seedOwnerAccessSettings(db);
  }

  Future<void> _createSchema(Database db) async {
    final Batch batch = db.batch();

    batch.execute('''
CREATE TABLE IF NOT EXISTS $tableOperators (
  manager_ID TEXT PRIMARY KEY,
  Manager_name TEXT NOT NULL,
  pin TEXT NOT NULL,
  fingerprint_fmd TEXT,
  fingerprint_enrolled_at TEXT
);
''');

    batch.execute('''
CREATE TABLE IF NOT EXISTS $tableHelpers (
  Helper_ID TEXT PRIMARY KEY,
  Helper_name TEXT NOT NULL,
  ASSIGNED_UNITS TEXT NOT NULL DEFAULT '[]'
);
''');

    batch.execute('''
CREATE TABLE IF NOT EXISTS $tableCustomers (
  customer_ID TEXT PRIMARY KEY,
  Customer_Name TEXT NOT NULL
);
''');

    batch.execute('''
CREATE TABLE IF NOT EXISTS $tableDieselStock (
  id INTEGER PRIMARY KEY CHECK (id = 1),
  stock_quantity TEXT NOT NULL DEFAULT '0.0000000000000',
  Average_rate TEXT NOT NULL DEFAULT '0.0000000000000',
  Stock_amount REAL NOT NULL DEFAULT 0
);
''');

    batch.execute('''
CREATE TABLE IF NOT EXISTS $tableShifts (
  SHIFT_ID INTEGER PRIMARY KEY AUTOINCREMENT,
  MANAGER TEXT NOT NULL,
  Helper TEXT,
  START_TIME TEXT NOT NULL,
  END_TIME TEXT,
  EXPECTED_CASH REAL DEFAULT 0.0,
  ACTUAL_CASH REAL DEFAULT 0.0,
  DISCREPANCY REAL DEFAULT 0.0,
  STATUS TEXT NOT NULL DEFAULT 'LIVE',
  NOTES TEXT NOT NULL DEFAULT '',
  OPENING_METERS TEXT NOT NULL DEFAULT '{}',
  CLOSING_METERS TEXT NOT NULL DEFAULT '{}',
  UDHAAR_RECOVERY_CASH REAL NOT NULL DEFAULT 0.0,
  UDHAAR_RECOVERY_ACCOUNT REAL NOT NULL DEFAULT 0.0,
  FOREIGN KEY (MANAGER) REFERENCES $tableOperators (manager_ID),
  FOREIGN KEY (Helper) REFERENCES $tableHelpers (Helper_ID)
);
''');

    batch.execute('''
CREATE TABLE IF NOT EXISTS $tableSalesTransactions (
  TOKEN TEXT PRIMARY KEY,
  DATE_TIME TEXT NOT NULL,
  UNIT_NO INTEGER NOT NULL,
  AMOUNT REAL NOT NULL,
  LITERS TEXT NOT NULL,
  RATE TEXT NOT NULL,
  OPENING_READING REAL NOT NULL,
  CLOSING_READING REAL NOT NULL,
  PAYMENT_METHOD TEXT NOT NULL,
  CASH_AMOUNT REAL NOT NULL DEFAULT 0,
  ACCOUNT_AMOUNT REAL NOT NULL DEFAULT 0,
  PENDING_ACCOUNT REAL NOT NULL DEFAULT 0,
  CUSTOMER_NAME TEXT,
  VEHICLE_NO TEXT,
  HELPER TEXT,
  Manager TEXT NOT NULL,
  SHIFT_ID INTEGER,
  MANAGER_ID TEXT,
  HELPER_ID TEXT,
  ACTIONS TEXT,
  ESP_TX_ID TEXT,
  EDITED INTEGER NOT NULL DEFAULT 0,
  IS_TEST INTEGER NOT NULL DEFAULT 0,
  DRUM_QTY INTEGER NOT NULL DEFAULT 0,
  SALE_TYPE TEXT NOT NULL DEFAULT '',
  PROOF_IMAGE_PATH TEXT,
  FOREIGN KEY (HELPER) REFERENCES $tableHelpers (Helper_ID),
  FOREIGN KEY (Manager) REFERENCES $tableOperators (manager_ID),
  FOREIGN KEY (SHIFT_ID) REFERENCES $tableShifts (SHIFT_ID),
  FOREIGN KEY (MANAGER_ID) REFERENCES $tableOperators (manager_ID),
  FOREIGN KEY (HELPER_ID) REFERENCES $tableHelpers (Helper_ID)
);
''');

    batch.execute('''
CREATE TABLE IF NOT EXISTS $tableTestMeterLogs (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  DATE_TIME TEXT NOT NULL,
  UNIT_NO INTEGER NOT NULL,
  OPENING_READING REAL NOT NULL,
  CLOSING_READING REAL NOT NULL,
  LITERS TEXT NOT NULL,
  SHIFT_ID INTEGER
);
''');

    batch.execute('''
CREATE TABLE IF NOT EXISTS $tablePurchases (
  INV_NO TEXT PRIMARY KEY,
  DATETIME TEXT NOT NULL,
  QUANTITY TEXT NOT NULL,
  RATE TEXT NOT NULL,
  AMOUNT REAL NOT NULL,
  TAFSEEL TEXT,
  Manager TEXT NOT NULL,
  FOREIGN KEY (Manager) REFERENCES $tableOperators (manager_ID)
);
''');

    batch.execute('''
CREATE TABLE IF NOT EXISTS $tableUnifiedUdhaarLedger (
  PRIMARY_KEY TEXT PRIMARY KEY,
  TYPE TEXT NOT NULL CHECK (TYPE IN ('SALE', 'SETTLEMENT')),
  TKN TEXT,
  DATE_TIME TEXT NOT NULL,
  Customer_name TEXT NOT NULL,
  Customer_ID TEXT NOT NULL,
  LITERS TEXT DEFAULT '0.0000000000000',
  RATE TEXT DEFAULT '0.0000000000000',
  AMOUNT REAL NOT NULL,
  DESCRIPTION TEXT,
  VEHICLE TEXT,
  UDHAAR REAL DEFAULT 0.0,
  PAID REAL DEFAULT 0.0,
  REMAINING REAL NOT NULL,
  Status TEXT NOT NULL DEFAULT 'Unpaid'
    CHECK (Status IN ('Unpaid', 'Partially Paid', 'Paid')),
  FOREIGN KEY (TKN) REFERENCES $tableSalesTransactions (TOKEN),
  FOREIGN KEY (Customer_ID) REFERENCES $tableCustomers (customer_ID)
);
''');
    batch.execute(
      'CREATE INDEX IF NOT EXISTS idx_unified_udhaar_customer_id '
      'ON $tableUnifiedUdhaarLedger (Customer_ID);',
    );
    batch.execute(
      'CREATE INDEX IF NOT EXISTS idx_unified_udhaar_tkn '
      'ON $tableUnifiedUdhaarLedger (TKN);',
    );

    batch.execute('''
CREATE TABLE IF NOT EXISTS $tableAuditLogs (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  timestamp TEXT NOT NULL,
  manager_ID TEXT,
  action_type TEXT NOT NULL,
  details TEXT,
  elevated_by_owner INTEGER NOT NULL DEFAULT 0
);
''');

    batch.execute(
      'CREATE INDEX IF NOT EXISTS idx_audit_logs_action '
      'ON $tableAuditLogs (action_type);',
    );
    batch.execute(
      'CREATE INDEX IF NOT EXISTS idx_audit_logs_timestamp '
      'ON $tableAuditLogs (timestamp);',
    );

    batch.execute('''
CREATE TABLE IF NOT EXISTS $tableCloudBackupLogs (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  timestamp TEXT NOT NULL,
  file_name TEXT NOT NULL,
  drive_file_id TEXT,
  status TEXT NOT NULL,
  trigger_source TEXT,
  details TEXT,
  manager_ID TEXT
);
''');
    batch.execute(
      'CREATE INDEX IF NOT EXISTS idx_cloud_backup_logs_timestamp '
      'ON $tableCloudBackupLogs (timestamp);',
    );

    batch.execute('''
CREATE TABLE IF NOT EXISTS $tableStationSettings (
  key TEXT PRIMARY KEY,
  value TEXT NOT NULL
);
''');

    batch.execute('''
CREATE TABLE IF NOT EXISTS $tableAppSettings (
  key TEXT PRIMARY KEY,
  value TEXT NOT NULL
);
''');

    batch.execute('''
CREATE TABLE IF NOT EXISTS $tableAppSessionState (
  id INTEGER PRIMARY KEY CHECK (id = 1),
  is_clean_shutdown INTEGER NOT NULL DEFAULT 1,
  last_heartbeat_at TEXT,
  unclean_exit_at TEXT
);
''');

    await batch.commit(noResult: true);
  }

  /// Adds SHIFT_ID / MANAGER_ID / HELPER_ID on existing `sales_transactions`.
  Future<void> _ensureSalesTransactionDutyIds(Database db) async {
    try {
      final List<Map<String, Object?>> cols = await db.rawQuery(
        'PRAGMA table_info($tableSalesTransactions)',
      );
      final Set<String> names = <String>{
        for (final Map<String, Object?> col in cols) '${col['name']}',
      };
      if (!names.contains('SHIFT_ID')) {
        await db.execute(
          'ALTER TABLE $tableSalesTransactions ADD COLUMN SHIFT_ID INTEGER',
        );
      }
      if (!names.contains('MANAGER_ID')) {
        await db.execute(
          'ALTER TABLE $tableSalesTransactions ADD COLUMN MANAGER_ID TEXT',
        );
        await db.execute('''
UPDATE $tableSalesTransactions
SET MANAGER_ID = Manager
WHERE MANAGER_ID IS NULL OR TRIM(MANAGER_ID) = ''
''');
      }
      if (!names.contains('HELPER_ID')) {
        await db.execute(
          'ALTER TABLE $tableSalesTransactions ADD COLUMN HELPER_ID TEXT',
        );
        await db.execute('''
UPDATE $tableSalesTransactions
SET HELPER_ID = HELPER
WHERE HELPER_ID IS NULL OR TRIM(HELPER_ID) = ''
''');
      }
      await db.execute(
        'CREATE INDEX IF NOT EXISTS idx_sales_transactions_shift_id '
        'ON $tableSalesTransactions (SHIFT_ID)',
      );
      await db.execute(
        'CREATE INDEX IF NOT EXISTS idx_sales_transactions_date_time '
        'ON $tableSalesTransactions (DATE_TIME)',
      );
      if (!names.contains('ESP_TX_ID')) {
        await db.execute(
          'ALTER TABLE $tableSalesTransactions ADD COLUMN ESP_TX_ID TEXT',
        );
      }
      await db.execute(
        'CREATE UNIQUE INDEX IF NOT EXISTS idx_sales_transactions_esp_tx_id '
        'ON $tableSalesTransactions (ESP_TX_ID) '
        "WHERE ESP_TX_ID IS NOT NULL AND TRIM(ESP_TX_ID) != ''",
      );
      if (!names.contains('CASH_AMOUNT')) {
        await db.execute(
          'ALTER TABLE $tableSalesTransactions ADD COLUMN CASH_AMOUNT REAL NOT NULL DEFAULT 0',
        );
      }
      if (!names.contains('ACCOUNT_AMOUNT')) {
        await db.execute(
          'ALTER TABLE $tableSalesTransactions ADD COLUMN ACCOUNT_AMOUNT REAL NOT NULL DEFAULT 0',
        );
      }
      if (!names.contains('EDITED')) {
        await db.execute(
          'ALTER TABLE $tableSalesTransactions ADD COLUMN EDITED INTEGER NOT NULL DEFAULT 0',
        );
      }
      if (!names.contains('IS_TEST')) {
        await db.execute(
          'ALTER TABLE $tableSalesTransactions ADD COLUMN IS_TEST INTEGER NOT NULL DEFAULT 0',
        );
      }
      if (!names.contains('PENDING_ACCOUNT')) {
        await db.execute(
          'ALTER TABLE $tableSalesTransactions ADD COLUMN PENDING_ACCOUNT REAL NOT NULL DEFAULT 0',
        );
      }
      if (!names.contains('DRUM_QTY')) {
        await db.execute(
          'ALTER TABLE $tableSalesTransactions ADD COLUMN DRUM_QTY INTEGER NOT NULL DEFAULT 0',
        );
      }
      if (!names.contains('SALE_TYPE')) {
        await db.execute(
          "ALTER TABLE $tableSalesTransactions ADD COLUMN SALE_TYPE TEXT NOT NULL DEFAULT ''",
        );
      }
      if (names.contains('BAQAYA_PKR')) {
        try {
          await db.execute(
            'ALTER TABLE $tableSalesTransactions DROP COLUMN BAQAYA_PKR',
          );
        } catch (error, stack) {
          debugPrint('Could not drop BAQAYA_PKR: $error\n$stack');
        }
      }
      await _backfillSalesTenderColumns(db);
    } catch (error, stack) {
      debugPrint(
        'DatabaseHelper._ensureSalesTransactionDutyIds failed: $error\n$stack',
      );
    }
  }

  Future<void> _ensureUnifiedProofImagePath(Database db) async {
    try {
      final List<Map<String, Object?>> cols = await db.rawQuery(
        'PRAGMA table_info($tableUnifiedUdhaarLedger)',
      );
      final Set<String> names = <String>{
        for (final Map<String, Object?> col in cols) '${col['name']}',
      };
      if (names.contains('PROOF_IMAGE_PATH')) {
        return;
      }
      await db.execute(
        'ALTER TABLE $tableUnifiedUdhaarLedger ADD COLUMN PROOF_IMAGE_PATH TEXT',
      );
    } catch (error, stack) {
      debugPrint(
        'DatabaseHelper._ensureUnifiedProofImagePath failed: $error\n$stack',
      );
    }
  }

  Future<void> _ensureSalesProofImagePath(Database db) async {
    try {
      final List<Map<String, Object?>> cols = await db.rawQuery(
        'PRAGMA table_info($tableSalesTransactions)',
      );
      final Set<String> names = <String>{
        for (final Map<String, Object?> col in cols) '${col['name']}',
      };
      if (names.contains('PROOF_IMAGE_PATH')) {
        return;
      }
      await db.execute(
        'ALTER TABLE $tableSalesTransactions ADD COLUMN PROOF_IMAGE_PATH TEXT',
      );
    } catch (error, stack) {
      debugPrint(
        'DatabaseHelper._ensureSalesProofImagePath failed: $error\n$stack',
      );
    }
  }

  /// Cash column = cash tickets + Cash Now. Account column = account remainder.
  /// Does not copy [AMOUNT] into those KPIs twice. Udhaar rows keep a stored split.
  Future<void> _backfillSalesTenderColumns(Database db) async {
    final List<Map<String, Object?>> rows = await db.query(
      tableSalesTransactions,
      columns: const <String>[
        'TOKEN',
        'PAYMENT_METHOD',
        'AMOUNT',
        'CASH_AMOUNT',
        'ACCOUNT_AMOUNT',
        'IS_TEST',
      ],
    );
    for (final Map<String, Object?> row in rows) {
      final String method = '${row['PAYMENT_METHOD'] ?? ''}'.trim();
      if (_asInt(row['IS_TEST']) != 0) {
        continue;
      }
      final int sale = roundRupees(row['AMOUNT']);
      double cash = _asDouble(row['CASH_AMOUNT']);
      double account = _asDouble(row['ACCOUNT_AMOUNT']);
      final String key = method.toLowerCase();
      double nextCash = cash;
      double nextAccount = account;
      if (key == 'udhaar') {
        continue;
      } else if (key == 'cash' && cash == 0 && account == 0) {
        nextCash = sale.toDouble();
      } else if ((key == 'bank account' || key == 'easypaisa') &&
          cash == 0 &&
          account == 0) {
        nextAccount = sale.toDouble();
      }
      if (nextCash == cash && nextAccount == account) {
        continue;
      }
      await db.update(
        tableSalesTransactions,
        <String, Object?>{
          'CASH_AMOUNT': roundRupees(nextCash),
          'ACCOUNT_AMOUNT': roundRupees(nextAccount),
        },
        where: 'TOKEN = ?',
        whereArgs: <Object>['${row['TOKEN']}'],
      );
    }
  }

  Future<void> _ensureTestMeterLogs(Database db) async {
    await db.execute('''
CREATE TABLE IF NOT EXISTS $tableTestMeterLogs (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  DATE_TIME TEXT NOT NULL,
  UNIT_NO INTEGER NOT NULL,
  OPENING_READING REAL NOT NULL,
  CLOSING_READING REAL NOT NULL,
  LITERS TEXT NOT NULL,
  SHIFT_ID INTEGER
);
''');
  }

  /// Persists FDX board OK (reset) presses from the Sale floor.
  Future<void> _ensureFdxOkLogs(Database db) async {
    await db.execute('''
CREATE TABLE IF NOT EXISTS $tableFdxOkLogs (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  DATE_TIME TEXT NOT NULL,
  UNIT_NO INTEGER NOT NULL,
  MANAGER_ID TEXT NOT NULL,
  SHIFT_ID INTEGER
);
''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_fdx_ok_logs_unit_time '
      'ON $tableFdxOkLogs (UNIT_NO, DATE_TIME);',
    );
  }

  /// LIVE status, session heartbeat, shift notes/meters, owner-elevation audit.
  Future<void> _ensureShiftWorkflowSchema(Database db) async {
    try {
      await db.execute('''
CREATE TABLE IF NOT EXISTS $tableAppSessionState (
  id INTEGER PRIMARY KEY CHECK (id = 1),
  is_clean_shutdown INTEGER NOT NULL DEFAULT 1,
  last_heartbeat_at TEXT,
  unclean_exit_at TEXT
);
''');
      await db.insert(tableAppSessionState, <String, Object?>{
        'id': 1,
        'is_clean_shutdown': 1,
      }, conflictAlgorithm: ConflictAlgorithm.ignore);

      final List<Map<String, Object?>> shiftCols = await db.rawQuery(
        'PRAGMA table_info($tableShifts)',
      );
      final Set<String> shiftNames = <String>{
        for (final Map<String, Object?> col in shiftCols) '${col['name']}',
      };
      if (!shiftNames.contains('NOTES')) {
        await db.execute(
          "ALTER TABLE $tableShifts ADD COLUMN NOTES TEXT NOT NULL DEFAULT ''",
        );
      }
      if (!shiftNames.contains('OPENING_METERS')) {
        await db.execute(
          "ALTER TABLE $tableShifts ADD COLUMN OPENING_METERS TEXT NOT NULL DEFAULT '{}'",
        );
      }
      if (!shiftNames.contains('CLOSING_METERS')) {
        await db.execute(
          "ALTER TABLE $tableShifts ADD COLUMN CLOSING_METERS TEXT NOT NULL DEFAULT '{}'",
        );
      }
      if (!shiftNames.contains('UDHAAR_RECOVERY_CASH')) {
        await db.execute(
          'ALTER TABLE $tableShifts ADD COLUMN UDHAAR_RECOVERY_CASH '
          'REAL NOT NULL DEFAULT 0.0',
        );
      }
      if (!shiftNames.contains('UDHAAR_RECOVERY_ACCOUNT')) {
        await db.execute(
          'ALTER TABLE $tableShifts ADD COLUMN UDHAAR_RECOVERY_ACCOUNT '
          'REAL NOT NULL DEFAULT 0.0',
        );
      }
      await db.execute(
        "UPDATE $tableShifts SET STATUS = 'LIVE' "
        "WHERE UPPER(TRIM(STATUS)) = 'OPEN'",
      );

      final List<Map<String, Object?>> auditCols = await db.rawQuery(
        'PRAGMA table_info($tableAuditLogs)',
      );
      final Set<String> auditNames = <String>{
        for (final Map<String, Object?> col in auditCols) '${col['name']}',
      };
      if (!auditNames.contains('elevated_by_owner')) {
        await db.execute(
          'ALTER TABLE $tableAuditLogs ADD COLUMN elevated_by_owner '
          'INTEGER NOT NULL DEFAULT 0',
        );
      }

      final List<Map<String, Object?>> helperCols = await db.rawQuery(
        'PRAGMA table_info($tableHelpers)',
      );
      final Set<String> helperNames = <String>{
        for (final Map<String, Object?> col in helperCols) '${col['name']}',
      };
      if (!helperNames.contains('ASSIGNED_UNITS')) {
        await db.execute(
          "ALTER TABLE $tableHelpers ADD COLUMN ASSIGNED_UNITS "
          "TEXT NOT NULL DEFAULT '[]'",
        );
      }

      final List<Map<String, Object?>> operatorCols = await db.rawQuery(
        'PRAGMA table_info($tableOperators)',
      );
      final Set<String> operatorNames = <String>{
        for (final Map<String, Object?> col in operatorCols) '${col['name']}',
      };
      if (!operatorNames.contains('fingerprint_fmd')) {
        await db.execute(
          'ALTER TABLE $tableOperators ADD COLUMN fingerprint_fmd TEXT',
        );
      }
      if (!operatorNames.contains('fingerprint_enrolled_at')) {
        await db.execute(
          'ALTER TABLE $tableOperators ADD COLUMN fingerprint_enrolled_at TEXT',
        );
      }
    } catch (error, stack) {
      debugPrint(
        'DatabaseHelper._ensureShiftWorkflowSchema failed: $error\n$stack',
      );
    }
  }

  /// Ensures the singleton `diesel_stock` row (`id = 1`) has
  /// `stock_quantity`, `Average_rate`, and `Stock_amount`.
  ///
  /// Existing DBs stored liters in `Stock_amount`. That volume is copied into
  /// `stock_quantity`, then `Stock_amount` becomes quantity × average rate.
  Future<void> _ensureDieselStockSchema(Database db) async {
    try {
      final List<Map<String, Object?>> cols = await db.rawQuery(
        'PRAGMA table_info($tableDieselStock)',
      );
      final Set<String> names = <String>{
        for (final Map<String, Object?> col in cols) '${col['name']}',
      };
      if (!names.contains('Average_rate')) {
        await db.execute(
          'ALTER TABLE $tableDieselStock '
          'ADD COLUMN Average_rate REAL NOT NULL DEFAULT 0.0',
        );
        names.add('Average_rate');
        await db.execute('''
UPDATE $tableDieselStock
SET Average_rate = (
  SELECT CASE
    WHEN COALESCE(SUM(QUANTITY), 0) = 0 THEN 0
    ELSE SUM(AMOUNT) / SUM(QUANTITY)
  END
  FROM $tablePurchases
  WHERE UPPER(TRIM(COALESCE(TAFSEEL, ''))) NOT LIKE 'DIP%'
)
WHERE id = 1
''');
      }
      if (!names.contains('stock_quantity')) {
        await db.execute(
          'ALTER TABLE $tableDieselStock '
          'ADD COLUMN stock_quantity REAL NOT NULL DEFAULT 0.0',
        );
        names.add('stock_quantity');
        await db.execute(
          'UPDATE $tableDieselStock SET stock_quantity = Stock_amount WHERE id = 1',
        );
        await db.execute(
          'UPDATE $tableDieselStock '
          'SET Stock_amount = stock_quantity * Average_rate WHERE id = 1',
        );
      }
      await db.insert(tableDieselStock, <String, Object?>{
        'id': 1,
        'stock_quantity': zeroFuelText,
        'Average_rate': zeroFuelText,
        'Stock_amount': 0,
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
    } catch (error, stack) {
      debugPrint(
        'DatabaseHelper._ensureDieselStockSchema failed: $error\n$stack',
      );
    }
  }

  /// Rebuilds liters/rate columns to TEXT (13-place) when an older REAL
  /// schema is still on disk. SQLite will not change affinity in place.
  Future<void> _ensureFuelPrecisionSchema(Database db) async {
    try {
      await db.execute('PRAGMA foreign_keys = OFF');
      if (!await _columnIsText(db, tableDieselStock, 'stock_quantity')) {
        await _rebuildTable(
          db,
          table: tableDieselStock,
          createSql:
              '''
CREATE TABLE ${tableDieselStock}__precision (
  id INTEGER PRIMARY KEY CHECK (id = 1),
  stock_quantity TEXT NOT NULL DEFAULT '0.0000000000000',
  Average_rate TEXT NOT NULL DEFAULT '0.0000000000000',
  Stock_amount REAL NOT NULL DEFAULT 0
)
''',
          transform: (Map<String, Object?> row) {
            final Decimal qty = parseFuel(row['stock_quantity']);
            final Decimal rate = parseFuel(row['Average_rate']);
            return <String, Object?>{
              'id': row['id'] ?? 1,
              'stock_quantity': fuelToText(qty),
              'Average_rate': fuelToText(rate),
              'Stock_amount': roundRupees(qty * rate),
            };
          },
        );
      }
      if (!await _columnIsText(db, tablePurchases, 'QUANTITY')) {
        await _rebuildTable(
          db,
          table: tablePurchases,
          createSql:
              '''
CREATE TABLE ${tablePurchases}__precision (
  INV_NO TEXT PRIMARY KEY,
  DATETIME TEXT NOT NULL,
  QUANTITY TEXT NOT NULL,
  RATE TEXT NOT NULL,
  AMOUNT REAL NOT NULL,
  TAFSEEL TEXT,
  Manager TEXT NOT NULL,
  FOREIGN KEY (Manager) REFERENCES $tableOperators (manager_ID)
)
''',
          transform: (Map<String, Object?> row) {
            return <String, Object?>{
              'INV_NO': row['INV_NO'],
              'DATETIME': row['DATETIME'],
              'QUANTITY': fuelToText(row['QUANTITY']),
              'RATE': fuelToText(row['RATE']),
              'AMOUNT': roundRupees(row['AMOUNT']),
              'TAFSEEL': row['TAFSEEL'],
              'Manager': row['Manager'],
            };
          },
        );
      }
      if (!await _columnIsText(db, tableSalesTransactions, 'LITERS')) {
        await _rebuildTable(
          db,
          table: tableSalesTransactions,
          createSql:
              '''
CREATE TABLE ${tableSalesTransactions}__precision (
  TOKEN TEXT PRIMARY KEY,
  DATE_TIME TEXT NOT NULL,
  UNIT_NO INTEGER NOT NULL,
  AMOUNT REAL NOT NULL,
  LITERS TEXT NOT NULL,
  RATE TEXT NOT NULL,
  OPENING_READING REAL NOT NULL,
  CLOSING_READING REAL NOT NULL,
  PAYMENT_METHOD TEXT NOT NULL,
  CUSTOMER_NAME TEXT,
  VEHICLE_NO TEXT,
  HELPER TEXT,
  Manager TEXT NOT NULL,
  SHIFT_ID INTEGER,
  MANAGER_ID TEXT,
  HELPER_ID TEXT,
  ACTIONS TEXT,
  FOREIGN KEY (HELPER) REFERENCES $tableHelpers (Helper_ID),
  FOREIGN KEY (Manager) REFERENCES $tableOperators (manager_ID),
  FOREIGN KEY (SHIFT_ID) REFERENCES $tableShifts (SHIFT_ID),
  FOREIGN KEY (MANAGER_ID) REFERENCES $tableOperators (manager_ID),
  FOREIGN KEY (HELPER_ID) REFERENCES $tableHelpers (Helper_ID)
)
''',
          transform: (Map<String, Object?> row) {
            return <String, Object?>{
              'TOKEN': row['TOKEN'],
              'DATE_TIME': row['DATE_TIME'],
              'UNIT_NO': row['UNIT_NO'],
              'AMOUNT': roundRupees(row['AMOUNT']),
              'LITERS': fuelToText(row['LITERS']),
              'RATE': fuelToText(row['RATE']),
              'OPENING_READING': row['OPENING_READING'],
              'CLOSING_READING': row['CLOSING_READING'],
              'PAYMENT_METHOD': row['PAYMENT_METHOD'],
              'CUSTOMER_NAME': row['CUSTOMER_NAME'],
              'VEHICLE_NO': row['VEHICLE_NO'],
              'HELPER': row['HELPER'],
              'Manager': row['Manager'],
              'SHIFT_ID': row['SHIFT_ID'],
              'MANAGER_ID': row['MANAGER_ID'],
              'HELPER_ID': row['HELPER_ID'],
              'ACTIONS': row['ACTIONS'],
            };
          },
        );
        await db.execute(
          'CREATE INDEX IF NOT EXISTS idx_sales_transactions_shift_id '
          'ON $tableSalesTransactions (SHIFT_ID)',
        );
        await db.execute(
          'CREATE INDEX IF NOT EXISTS idx_sales_transactions_date_time '
          'ON $tableSalesTransactions (DATE_TIME)',
        );
      }
      if (!await _columnIsText(db, tableUnifiedUdhaarLedger, 'LITERS')) {
        await _rebuildTable(
          db,
          table: tableUnifiedUdhaarLedger,
          createSql:
              '''
CREATE TABLE ${tableUnifiedUdhaarLedger}__precision (
  PRIMARY_KEY TEXT PRIMARY KEY,
  TYPE TEXT NOT NULL CHECK (TYPE IN ('SALE', 'SETTLEMENT')),
  TKN TEXT,
  DATE_TIME TEXT NOT NULL,
  Customer_name TEXT NOT NULL,
  Customer_ID TEXT NOT NULL,
  LITERS TEXT DEFAULT '0.0000000000000',
  RATE TEXT DEFAULT '0.0000000000000',
  AMOUNT REAL NOT NULL,
  DESCRIPTION TEXT,
  VEHICLE TEXT,
  UDHAAR REAL DEFAULT 0.0,
  PAID REAL DEFAULT 0.0,
  REMAINING REAL NOT NULL,
  Status TEXT NOT NULL DEFAULT 'Unpaid'
    CHECK (Status IN ('Unpaid', 'Partially Paid', 'Paid')),
  FOREIGN KEY (TKN) REFERENCES $tableSalesTransactions (TOKEN),
  FOREIGN KEY (Customer_ID) REFERENCES $tableCustomers (customer_ID)
)
''',
          transform: (Map<String, Object?> row) {
            return <String, Object?>{
              'PRIMARY_KEY': row['PRIMARY_KEY'],
              'TYPE': row['TYPE'],
              'TKN': row['TKN'],
              'DATE_TIME': row['DATE_TIME'],
              'Customer_name': row['Customer_name'],
              'Customer_ID': row['Customer_ID'],
              'LITERS': fuelToText(row['LITERS']),
              'RATE': fuelToText(row['RATE']),
              'AMOUNT': roundRupees(row['AMOUNT']),
              'DESCRIPTION': row['DESCRIPTION'],
              'VEHICLE': row['VEHICLE'],
              'UDHAAR': roundRupees(row['UDHAAR']),
              'PAID': roundRupees(row['PAID']),
              'REMAINING': roundRupees(row['REMAINING']),
              'Status': row['Status'],
            };
          },
        );
      }
    } catch (error, stack) {
      debugPrint(
        'DatabaseHelper._ensureFuelPrecisionSchema failed: $error\n$stack',
      );
    } finally {
      await db.execute('PRAGMA foreign_keys = ON');
    }
  }

  Future<bool> _columnIsText(Database db, String table, String column) async {
    final List<Map<String, Object?>> cols = await db.rawQuery(
      'PRAGMA table_info($table)',
    );
    for (final Map<String, Object?> col in cols) {
      if ('${col['name']}' == column) {
        return '${col['type']}'.toUpperCase() == 'TEXT';
      }
    }
    return false;
  }

  Future<void> _rebuildTable(
    Database db, {
    required String table,
    required String createSql,
    required Map<String, Object?> Function(Map<String, Object?> row) transform,
  }) async {
    final String tmp = '${table}__precision';
    await db.execute('DROP TABLE IF EXISTS $tmp');
    await db.execute(createSql);
    final List<Map<String, Object?>> rows = await db.query(table);
    if (rows.isNotEmpty) {
      final Batch batch = db.batch();
      for (final Map<String, Object?> row in rows) {
        batch.insert(tmp, transform(row));
      }
      await batch.commit(noResult: true);
    }
    await db.execute('DROP TABLE $table');
    await db.execute('ALTER TABLE $tmp RENAME TO $table');
  }

  /// Seeds SHA-256(`1234`) when `owner_master_pin_hash` is missing.
  Future<void> _seedOwnerMasterPin(Database db) async {
    try {
      final List<Map<String, Object?>> rows = await db.query(
        tableAppSettings,
        columns: const <String>['value'],
        where: 'key = ?',
        whereArgs: const <Object>[settingOwnerMasterPinHash],
        limit: 1,
      );
      final String stored = rows.isEmpty
          ? ''
          : '${rows.first['value'] ?? ''}'.trim();
      if (stored.isNotEmpty) {
        return;
      }
      await db.insert(tableAppSettings, <String, Object?>{
        'key': settingOwnerMasterPinHash,
        'value': PinHasher.hash(defaultOwnerMasterPin),
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      debugPrint(
        'DatabaseHelper: seeded default owner Master PIN hash in $tableAppSettings',
      );
    } catch (error, stack) {
      debugPrint('DatabaseHelper._seedOwnerMasterPin failed: $error\n$stack');
    }
  }

  Future<void> _seedOwnerAutoLockMinutes(Database db) async {
    try {
      final List<Map<String, Object?>> rows = await db.query(
        tableAppSettings,
        columns: const <String>['value'],
        where: 'key = ?',
        whereArgs: const <Object>[settingOwnerAutoLockMinutes],
        limit: 1,
      );
      final String stored = rows.isEmpty
          ? ''
          : '${rows.first['value'] ?? ''}'.trim();
      if (stored.isNotEmpty) {
        return;
      }
      await db.insert(tableAppSettings, <String, Object?>{
        'key': settingOwnerAutoLockMinutes,
        'value': '$defaultOwnerAutoLockMinutes',
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      debugPrint(
        'DatabaseHelper: seeded owner auto-lock minutes='
        '$defaultOwnerAutoLockMinutes',
      );
    } catch (error, stack) {
      debugPrint(
        'DatabaseHelper._seedOwnerAutoLockMinutes failed: $error\n$stack',
      );
    }
  }

  Future<void> _seedOwnerAccessSettings(Database db) async {
    await _seedOwnerMasterPin(db);
    await _seedOwnerAutoLockMinutes(db);
  }

  /// Old in-memory seed (Sajjad / Babar / Tariq / Rashid) was written into
  /// `helpers` when those IDs were assigned on a unit and a sale was committed.
  /// Strip only that exact ID+name pair so a later real helper can reuse `hlp-1`.
  Future<void> _purgeLegacyDemoHelpers(Database db) async {
    const List<({String id, String name})> demo = <({String id, String name})>[
      (id: 'hlp-1', name: 'Sajjad Ali'),
      (id: 'hlp-2', name: 'Babar Azam'),
      (id: 'hlp-3', name: 'Tariq M.'),
      (id: 'hlp-4', name: 'Rashid K.'),
    ];
    for (final ({String id, String name}) row in demo) {
      final List<Map<String, Object?>> match = await db.query(
        tableHelpers,
        columns: const <String>['Helper_ID'],
        where: 'Helper_ID = ? AND Helper_name = ?',
        whereArgs: <Object>[row.id, row.name],
        limit: 1,
      );
      if (match.isEmpty) {
        continue;
      }
      await db.update(
        tableSalesTransactions,
        const <String, Object?>{'HELPER': null},
        where: 'HELPER = ?',
        whereArgs: <Object>[row.id],
      );
      await db.update(
        tableShifts,
        const <String, Object?>{'Helper': null},
        where: 'Helper = ?',
        whereArgs: <Object>[row.id],
      );
      await db.delete(
        tableHelpers,
        where: 'Helper_ID = ? AND Helper_name = ?',
        whereArgs: <Object>[row.id, row.name],
      );
    }
  }

  /// Inserts a committed sale, upserts FK parents, and decrements stock.
  Future<void> commitSaleTransaction({
    required Map<String, Object?> sale,
    required String operatorId,
    required String operatorName,
    required String operatorPin,
    String? helperId,
    String? helperName,
    required double volumeLiters,
    String? creditCustomerId,
    String? creditCustomerName,
    String? creditShiftId,
    String? creditDescription,
    String? creditVehicle,
    double? creditAmount,
  }) async {
    try {
      final Database db = await database;
      await db.transaction((Transaction txn) async {
        await txn.insert(tableOperators, <String, Object?>{
          'manager_ID': operatorId,
          'Manager_name': operatorName,
          'pin': PinHasher.hashIfPlain(operatorPin),
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
        final String? resolvedHelperId = helperId?.trim();
        if (resolvedHelperId != null && resolvedHelperId.isNotEmpty) {
          await txn.insert(tableHelpers, <String, Object?>{
            'Helper_ID': resolvedHelperId,
            'Helper_name': helperName?.trim().isNotEmpty == true
                ? helperName!.trim()
                : resolvedHelperId,
          }, conflictAlgorithm: ConflictAlgorithm.ignore);
        }
        final Map<String, Object?> saleRow = Map<String, Object?>.from(sale)
          ..removeWhere((String _, Object? value) => value == null);
        saleRow['LITERS'] = fuelToText(saleRow['LITERS']);
        saleRow['RATE'] = fuelToText(saleRow['RATE']);
        final String espTxId = '${saleRow['ESP_TX_ID'] ?? ''}'.trim();
        if (espTxId.isNotEmpty) {
          saleRow['AMOUNT'] = parseDecimal(
            saleRow['AMOUNT'],
          ).truncate(scale: 2).toDouble();
        } else {
          saleRow['AMOUNT'] = roundRupees(saleRow['AMOUNT']);
        }
        saleRow['CASH_AMOUNT'] = roundRupees(saleRow['CASH_AMOUNT'] ?? 0);
        saleRow['ACCOUNT_AMOUNT'] = roundRupees(saleRow['ACCOUNT_AMOUNT'] ?? 0);
        saleRow['PENDING_ACCOUNT'] = roundRupees(
          saleRow['PENDING_ACCOUNT'] ?? 0,
        );
        saleRow.remove('BAQAYA_PKR');
        if (espTxId.isNotEmpty) {
          final List<Map<String, Object?>> existing = await txn.query(
            tableSalesTransactions,
            columns: <String>['TOKEN'],
            where: 'ESP_TX_ID = ?',
            whereArgs: <Object>[espTxId],
            limit: 1,
          );
          if (existing.isNotEmpty) {
            return;
          }
        }
        await txn.insert(tableSalesTransactions, saleRow);
        final String? creditId = creditCustomerId?.trim();
        final double postedCredit = creditAmount == null
            ? parseDecimal(saleRow['AMOUNT']).toDouble()
            : creditAmount;
        if (creditId != null &&
            creditId.isNotEmpty &&
            roundRupees(postedCredit) > 0) {
          final String creditName =
              (creditCustomerName ?? sale['CUSTOMER_NAME'] as String? ?? '')
                  .trim();
          await _upsertCustomerTxn(
            txn,
            id: creditId,
            name: creditName.isEmpty ? creditId : creditName,
          );
          await _insertUnifiedUdhaarTxn(
            txn,
            type: 'SALE',
            shiftId: creditShiftId ?? '',
            customerId: creditId,
            customerName: creditName.isEmpty ? creditId : creditName,
            at:
                DateTime.tryParse('${sale['DATE_TIME'] ?? ''}') ??
                DateTime.now(),
            amount: udhaarCreditRupees(
              saleAmount: parseDecimal(saleRow['AMOUNT']).toDouble(),
              cashAmount: _asDouble(saleRow['CASH_AMOUNT']),
              accountAmount:
                  _asDouble(saleRow['ACCOUNT_AMOUNT']) +
                  _asDouble(saleRow['PENDING_ACCOUNT']),
            ).toDouble(),
            token: sale['TOKEN'] as String?,
            liters: parseFuel(saleRow['LITERS']).toDouble(),
            rate: parseFuel(saleRow['RATE']).toDouble(),
            description: creditDescription ?? '',
            vehicle: creditVehicle ?? sale['VEHICLE_NO'] as String?,
          );
        }
        await _applyStockDelta(txn, parseFuel(-volumeLiters));
      });
    } catch (error, stack) {
      debugPrint('DatabaseHelper.commitSaleTransaction failed: $error\n$stack');
      rethrow;
    }
  }

  static const String _salesSelectSql =
      '''
SELECT
  s.TOKEN,
  s.DATE_TIME,
  s.UNIT_NO,
  s.AMOUNT,
  s.LITERS,
  s.RATE,
  s.OPENING_READING,
  s.CLOSING_READING,
  s.PAYMENT_METHOD,
  s.CASH_AMOUNT,
  s.ACCOUNT_AMOUNT,
  s.PENDING_ACCOUNT,
  s.CUSTOMER_NAME,
  s.VEHICLE_NO,
  s.HELPER,
  s.Manager,
  s.SHIFT_ID,
  s.MANAGER_ID,
  s.HELPER_ID,
  s.ACTIONS,
  s.ESP_TX_ID,
  s.EDITED,
  s.IS_TEST,
  s.DRUM_QTY,
  s.SALE_TYPE,
  s.PROOF_IMAGE_PATH,
  m.Manager_name AS manager_name,
  h.Helper_name AS helper_name
FROM $tableSalesTransactions s
LEFT JOIN $tableOperators m ON m.manager_ID = COALESCE(s.MANAGER_ID, s.Manager)
LEFT JOIN $tableHelpers h ON h.Helper_ID = COALESCE(s.HELPER_ID, s.HELPER)
''';

  Future<List<Map<String, Object?>>> queryRecentSales({
    int limit = 20,
    bool includeTest = false,
  }) async {
    return _querySales(limit: limit, includeTest: includeTest);
  }

  Future<List<Map<String, Object?>>> queryAllSales({
    bool includeTest = false,
  }) async {
    return _querySales(includeTest: includeTest);
  }

  /// Itemized `sales_transactions` for one shift, including untagged rows
  /// whose `DATE_TIME` falls inside that shift window.
  Future<List<Map<String, Object?>>> querySalesByShiftId(int shiftId) async {
    if (shiftId <= 0) {
      return const <Map<String, Object?>>[];
    }
    try {
      final Database db = await database;
      final List<Map<String, Object?>> shifts = await db.query(
        tableShifts,
        columns: const <String>['START_TIME', 'END_TIME'],
        where: 'SHIFT_ID = ?',
        whereArgs: <Object>[shiftId],
        limit: 1,
      );
      if (shifts.isEmpty) {
        return const <Map<String, Object?>>[];
      }
      final String start = '${shifts.first['START_TIME'] ?? ''}';
      final String end = '${shifts.first['END_TIME'] ?? ''}'.trim();
      return db.rawQuery(
        '''
$_salesSelectSql
WHERE (
  s.SHIFT_ID = ?
  OR (
    s.SHIFT_ID IS NULL
    AND datetime(s.DATE_TIME) >= datetime(?)
    AND (? = '' OR datetime(s.DATE_TIME) <= datetime(?))
  )
)
ORDER BY datetime(s.DATE_TIME) DESC, s.TOKEN DESC
''',
        <Object>[shiftId, start, end, end],
      );
    } catch (error, stack) {
      debugPrint('DatabaseHelper.querySalesByShiftId failed: $error\n$stack');
      rethrow;
    }
  }

  /// Helper-tab ledger: `sales_transactions` rows for one `helpers.Helper_ID`
  /// whose `DATE_TIME` falls on an inclusive calendar range.
  Future<List<Map<String, Object?>>> querySalesForHelper({
    required String helperId,
    required DateTime fromInclusive,
    required DateTime toInclusive,
    bool includeTest = false,
  }) async {
    final String id = helperId.trim();
    if (id.isEmpty) {
      return const <Map<String, Object?>>[];
    }
    return _querySales(
      helperId: id,
      fromInclusive: fromInclusive,
      toInclusive: toInclusive,
      includeTest: includeTest,
    );
  }

  Future<Map<String, Object?>?> querySaleByEspTxId(String espTxId) async {
    final String id = espTxId.trim();
    if (id.isEmpty) {
      return null;
    }
    try {
      final Database db = await database;
      final List<Map<String, Object?>> rows = await db.rawQuery(
        '$_salesSelectSql WHERE s.ESP_TX_ID = ? LIMIT 1',
        <Object>[id],
      );
      if (rows.isEmpty) {
        return null;
      }
      return rows.first;
    } catch (error, stack) {
      debugPrint('DatabaseHelper.querySaleByEspTxId failed: $error\n$stack');
      return null;
    }
  }

  Future<Map<String, Object?>?> querySaleByToken(String token) async {
    try {
      final Database db = await database;
      final List<Map<String, Object?>> rows = await db.rawQuery(
        '$_salesSelectSql WHERE s.TOKEN = ? LIMIT 1',
        <Object>[token],
      );
      if (rows.isEmpty) {
        return null;
      }
      return rows.first;
    } catch (error, stack) {
      debugPrint('DatabaseHelper.querySaleByToken failed: $error\n$stack');
      rethrow;
    }
  }

  Future<List<Map<String, Object?>>> _querySales({
    String? helperId,
    DateTime? fromInclusive,
    DateTime? toInclusive,
    int? shiftId,
    int? limit,
    bool includeTest = false,
  }) async {
    try {
      final Database db = await database;
      final StringBuffer sql = StringBuffer(_salesSelectSql);
      final List<Object> args = <Object>[];
      final List<String> where = <String>[];
      if (!includeTest) {
        where.add('COALESCE(s.IS_TEST, 0) = 0');
      }
      final String? resolvedHelper = helperId?.trim();
      if (resolvedHelper != null && resolvedHelper.isNotEmpty) {
        where.add('(s.HELPER_ID = ? OR s.HELPER = ?)');
        args.add(resolvedHelper);
        args.add(resolvedHelper);
      }
      if (shiftId != null && shiftId > 0) {
        where.add('s.SHIFT_ID = ?');
        args.add(shiftId);
      }
      if (fromInclusive != null) {
        final DateTime start = DateTime(
          fromInclusive.year,
          fromInclusive.month,
          fromInclusive.day,
        );
        where.add('datetime(s.DATE_TIME) >= datetime(?)');
        args.add(start.toIso8601String());
      }
      if (toInclusive != null) {
        final DateTime endExclusive = DateTime(
          toInclusive.year,
          toInclusive.month,
          toInclusive.day,
        ).add(const Duration(days: 1));
        where.add('datetime(s.DATE_TIME) < datetime(?)');
        args.add(endExclusive.toIso8601String());
      }
      if (where.isNotEmpty) {
        sql.write(' WHERE ');
        sql.write(where.join(' AND '));
      }
      sql.write(' ORDER BY datetime(s.DATE_TIME) DESC, s.TOKEN DESC');
      if (limit != null) {
        sql.write(' LIMIT ?');
        args.add(limit);
      }
      return db.rawQuery(sql.toString(), args);
    } catch (error, stack) {
      debugPrint('DatabaseHelper.querySales failed: $error\n$stack');
      rethrow;
    }
  }

  /// All Transactions window: aggregate totals plus the rows in that window.
  ///
  /// [fromInclusive] / [toInclusive] are calendar days. Pass a null [limit]
  /// to load every row in the window.
  Future<({Map<String, Object?> totals, List<Map<String, Object?>> rows})>
  querySalesLedgerWindow({
    required DateTime fromInclusive,
    required DateTime toInclusive,
    int? unitId,
    String search = '',
    int? limit,
    int offset = 0,
  }) async {
    try {
      final Database db = await database;
      final ({String clause, List<Object> args}) filter = _salesLedgerFilter(
        fromInclusive: fromInclusive,
        toInclusive: toInclusive,
        unitId: unitId,
        search: search,
      );
      return db.transaction((Transaction txn) async {
        final List<Map<String, Object?>> totals = await txn.rawQuery(
          '''
SELECT
  COUNT(*) AS row_count,
  COALESCE(SUM(CASE WHEN $_commercialSale THEN 1 ELSE 0 END), 0) AS commercial_count,
  COALESCE(SUM(CASE WHEN $_commercialSale THEN s.AMOUNT ELSE 0 END), 0) AS total_amount,
  COALESCE(SUM(CASE WHEN $_commercialSale THEN CAST(s.LITERS AS REAL) ELSE 0 END), 0) AS commercial_liters,
  COALESCE(SUM(CASE WHEN s.UNIT_NO != ? THEN CAST(s.LITERS AS REAL) ELSE 0 END), 0) AS physical_liters,
  COALESCE(SUM(CASE WHEN $_commercialSale AND LOWER(TRIM(s.PAYMENT_METHOD)) = 'udhaar' THEN MAX(0, s.AMOUNT - COALESCE(s.CASH_AMOUNT, 0) - COALESCE(s.ACCOUNT_AMOUNT, 0)) ELSE 0 END), 0) AS udhaar_amount,
  COALESCE(SUM(CASE WHEN $_commercialSale AND LOWER(TRIM(s.PAYMENT_METHOD)) = 'udhaar' THEN 1 ELSE 0 END), 0) AS udhaar_count,
  COALESCE(SUM(CASE WHEN $_commercialSale THEN COALESCE(s.ACCOUNT_AMOUNT, 0) ELSE 0 END), 0) AS account_amount
FROM $tableSalesTransactions s
WHERE ${filter.clause}
''',
          <Object>[
            kDirectSaleUnitId,
            kDirectSaleUnitId,
            kDirectSaleUnitId,
            kDirectSaleUnitId,
            kDirectSaleUnitId,
            kDirectSaleUnitId,
            kDirectSaleUnitId,
            ...filter.args,
          ],
        );
        final StringBuffer rowsSql = StringBuffer('''
$_salesSelectSql
WHERE ${filter.clause}
ORDER BY datetime(s.DATE_TIME) DESC, s.TOKEN DESC
''');
        final List<Object> rowArgs = List<Object>.from(filter.args);
        if (limit != null) {
          rowsSql.write(' LIMIT ? OFFSET ?');
          rowArgs.add(limit);
          rowArgs.add(offset < 0 ? 0 : offset);
        }
        final List<Map<String, Object?>> rows = await txn.rawQuery(
          rowsSql.toString(),
          rowArgs,
        );
        return (
          totals: totals.isEmpty ? const <String, Object?>{} : totals.first,
          rows: rows,
        );
      });
    } catch (error, stack) {
      debugPrint(
        'DatabaseHelper.querySalesLedgerWindow failed: $error\n$stack',
      );
      rethrow;
    }
  }

  static const String _commercialSale =
      'COALESCE(s.IS_TEST, 0) = 0 AND s.UNIT_NO != ?';

  /// Earliest sale matching [unitId] and [search], ignoring the date window.
  Future<DateTime?> queryOldestSaleTimestamp({
    int? unitId,
    String search = '',
  }) async {
    try {
      final Database db = await database;
      final ({List<String> where, List<Object> args}) match = _salesMatchFilter(
        unitId: unitId,
        search: search,
      );
      final StringBuffer sql = StringBuffer(
        'SELECT MIN(datetime(s.DATE_TIME)) AS oldest '
        'FROM $tableSalesTransactions s',
      );
      if (match.where.isNotEmpty) {
        sql.write(' WHERE ');
        sql.write(match.where.join(' AND '));
      }
      final List<Map<String, Object?>> rows = await db.rawQuery(
        sql.toString(),
        match.args,
      );
      if (rows.isEmpty) {
        return null;
      }
      final String raw = '${rows.first['oldest'] ?? ''}'.trim();
      if (raw.isEmpty || raw == 'null') {
        return null;
      }
      return DateTime.tryParse(raw.replaceFirst(' ', 'T'));
    } catch (error, stack) {
      debugPrint(
        'DatabaseHelper.queryOldestSaleTimestamp failed: $error\n$stack',
      );
      rethrow;
    }
  }

  ({String clause, List<Object> args}) _salesLedgerFilter({
    required DateTime fromInclusive,
    required DateTime toInclusive,
    int? unitId,
    String search = '',
  }) {
    final List<String> where = <String>[];
    final List<Object> args = <Object>[];
    final DateTime start = DateTime(
      fromInclusive.year,
      fromInclusive.month,
      fromInclusive.day,
    );
    final DateTime endExclusive = DateTime(
      toInclusive.year,
      toInclusive.month,
      toInclusive.day,
    ).add(const Duration(days: 1));
    where.add('datetime(s.DATE_TIME) >= datetime(?)');
    args.add(start.toIso8601String());
    where.add('datetime(s.DATE_TIME) < datetime(?)');
    args.add(endExclusive.toIso8601String());
    final ({List<String> where, List<Object> args}) match = _salesMatchFilter(
      unitId: unitId,
      search: search,
    );
    where.addAll(match.where);
    args.addAll(match.args);
    return (clause: where.join(' AND '), args: args);
  }

  ({List<String> where, List<Object> args}) _salesMatchFilter({
    int? unitId,
    String search = '',
  }) {
    final List<String> where = <String>[];
    final List<Object> args = <Object>[];
    if (unitId != null) {
      where.add('s.UNIT_NO = ?');
      args.add(unitId);
    }
    final String query = search.trim().toLowerCase();
    if (query.isNotEmpty) {
      final String pattern = _likeContains(query);
      where.add(
        "(LOWER(s.TOKEN) LIKE ? ESCAPE '\\' "
        "OR LOWER(IFNULL(s.CUSTOMER_NAME, '')) LIKE ? ESCAPE '\\' "
        "OR LOWER(IFNULL(s.VEHICLE_NO, '')) LIKE ? ESCAPE '\\')",
      );
      args.add(pattern);
      args.add(pattern);
      args.add(pattern);
    }
    return (where: where, args: args);
  }

  String _likeContains(String lowerQuery) {
    final String escaped = lowerQuery
        .replaceAll(r'\', r'\\')
        .replaceAll('%', r'\%')
        .replaceAll('_', r'\_');
    return '%$escaped%';
  }

  Future<void> markSaleSettled({
    required String token,
    required String actions,
  }) async {
    try {
      final Database db = await database;
      final int changed = await db.update(
        tableSalesTransactions,
        <String, Object?>{'ACTIONS': actions},
        where: 'TOKEN = ?',
        whereArgs: <Object>[token],
      );
      if (changed == 0) {
        throw StateError('No sale found for token $token');
      }
    } catch (error, stack) {
      debugPrint('DatabaseHelper.markSaleSettled failed: $error\n$stack');
      rethrow;
    }
  }

  Future<void> insertTestMeterLog({
    required int unitId,
    required DateTime at,
    required double openingMeter,
    required double closingMeter,
    required double volumeLiters,
    int? shiftId,
  }) async {
    try {
      final Database db = await database;
      await db.insert(tableTestMeterLogs, <String, Object?>{
        'DATE_TIME': at.toIso8601String(),
        'UNIT_NO': unitId,
        'OPENING_READING': openingMeter,
        'CLOSING_READING': closingMeter,
        'LITERS': fuelToText(volumeLiters),
        'SHIFT_ID': shiftId,
      });
    } catch (error, stack) {
      debugPrint('DatabaseHelper.insertTestMeterLog failed: $error\n$stack');
      rethrow;
    }
  }

  /// Records an FDX board OK press for shift-floor accountability.
  Future<void> insertFdxOkLog({
    required int unitId,
    required String operatorId,
    int? shiftId,
    DateTime? at,
  }) async {
    try {
      final Database db = await database;
      final String manager = operatorId.trim().isEmpty
          ? 'SYSTEM'
          : operatorId.trim();
      await db.insert(tableFdxOkLogs, <String, Object?>{
        'DATE_TIME': (at ?? DateTime.now()).toIso8601String(),
        'UNIT_NO': unitId,
        'MANAGER_ID': manager,
        'SHIFT_ID': shiftId != null && shiftId > 0 ? shiftId : null,
      });
    } catch (error, stack) {
      debugPrint('DatabaseHelper.insertFdxOkLog failed: $error\n$stack');
    }
  }

  /// FDX OK rows tied to one shift primary key, newest last for printed reports.
  Future<List<Map<String, Object?>>> queryFdxOkLogsByShiftId({
    required int shiftPk,
    int? unitId,
  }) async {
    try {
      final Database db = await database;
      final List<Object?> args = <Object?>[shiftPk];
      final StringBuffer where = StringBuffer('l.SHIFT_ID = ?');
      if (unitId != null && unitId > 0) {
        where.write(' AND l.UNIT_NO = ?');
        args.add(unitId);
      }
      return db.rawQuery('''
SELECT
  l.id,
  l.DATE_TIME,
  l.UNIT_NO,
  l.MANAGER_ID,
  l.SHIFT_ID,
  m.Manager_name AS operator_name
FROM $tableFdxOkLogs l
LEFT JOIN $tableOperators m ON m.manager_ID = l.MANAGER_ID
WHERE $where
ORDER BY l.DATE_TIME ASC, l.id ASC
''', args);
    } catch (error, stack) {
      debugPrint(
        'DatabaseHelper.queryFdxOkLogsByShiftId failed: $error\n$stack',
      );
      return const <Map<String, Object?>>[];
    }
  }

  /// FDX OK history for one unit, optionally bounded by local calendar days.
  Future<List<Map<String, Object?>>> queryFdxOkLogs({
    required int unitId,
    DateTime? rangeStart,
    DateTime? rangeEnd,
  }) async {
    try {
      final Database db = await database;
      final List<Object?> args = <Object?>[unitId];
      final StringBuffer where = StringBuffer('l.UNIT_NO = ?');
      if (rangeStart != null) {
        where.write(' AND l.DATE_TIME >= ?');
        args.add(rangeStart.toIso8601String());
      }
      if (rangeEnd != null) {
        where.write(' AND l.DATE_TIME <= ?');
        args.add(rangeEnd.toIso8601String());
      }
      return db.rawQuery('''
SELECT
  l.id,
  l.DATE_TIME,
  l.UNIT_NO,
  l.MANAGER_ID,
  l.SHIFT_ID,
  m.Manager_name AS operator_name
FROM $tableFdxOkLogs l
LEFT JOIN $tableOperators m ON m.manager_ID = l.MANAGER_ID
WHERE $where
ORDER BY l.DATE_TIME DESC
''', args);
    } catch (error, stack) {
      debugPrint('DatabaseHelper.queryFdxOkLogs failed: $error\n$stack');
      return const <Map<String, Object?>>[];
    }
  }

  /// Grows an unpaid fill after a false hang-up.
  ///
  /// Stock was already reduced by [previousLiters]. The extra liters are
  /// deducted here. A Pending row keeps cash at zero. Returns false when
  /// the row is not still waiting for a payment method or an old cash save.
  Future<bool> reviseOpenCashFill({
    required String token,
    required double volumeLiters,
    required double amountPkr,
    required double previousLiters,
    required double closingMeter,
  }) async {
    try {
      final Database db = await database;
      var updated = false;
      await db.transaction((Transaction txn) async {
        final int count = await txn.rawUpdate(
          'UPDATE $tableSalesTransactions SET '
          'LITERS = ?, AMOUNT = ?, CLOSING_READING = ?, '
          'CASH_AMOUNT = CASE WHEN PAYMENT_METHOD = ? THEN ? ELSE CASH_AMOUNT END '
          'WHERE TOKEN = ? AND PAYMENT_METHOD IN (?, ?) '
          'AND IFNULL(IS_TEST, 0) = 0 AND IFNULL(EDITED, 0) = 0',
          <Object>[
            fuelToText(volumeLiters),
            roundRupees(amountPkr),
            closingMeter,
            'Cash',
            roundRupees(amountPkr),
            token,
            'Cash',
            'Pending',
          ],
        );
        if (count == 0) {
          return;
        }
        updated = true;
        await _applyStockDelta(
          txn,
          parseFuel(previousLiters) - parseFuel(volumeLiters),
        );
      });
      return updated;
    } catch (error, stack) {
      debugPrint('DatabaseHelper.reviseOpenCashFill failed: $error\n$stack');
      rethrow;
    }
  }

  Future<void> updateSalesTransaction({
    required String token,
    required String? customerName,
    required String? vehicleNo,
    required String paymentMethod,
    double? cashAmount,
    double? accountAmount,
    double? pendingAccountAmount,
    bool? edited,
    int? drumQty,
    String? saleType,
    String? creditCustomerId,
    String? creditCustomerName,
    String? creditShiftId,
    String? creditDescription,
  }) async {
    try {
      final Database db = await database;
      await db.transaction((Transaction txn) async {
        final Map<String, Object?> values = <String, Object?>{
          'CUSTOMER_NAME': customerName,
          'VEHICLE_NO': vehicleNo,
          'PAYMENT_METHOD': paymentMethod,
        };
        if (cashAmount != null) {
          values['CASH_AMOUNT'] = roundRupees(cashAmount);
        }
        if (accountAmount != null) {
          values['ACCOUNT_AMOUNT'] = roundRupees(accountAmount);
        }
        if (pendingAccountAmount != null) {
          values['PENDING_ACCOUNT'] = roundRupees(pendingAccountAmount);
        }
        if (edited != null) {
          values['EDITED'] = edited ? 1 : 0;
        }
        if (drumQty != null) {
          values['DRUM_QTY'] = drumQty;
        }
        if (saleType != null) {
          values['SALE_TYPE'] = saleType;
        }
        await txn.update(
          tableSalesTransactions,
          values,
          where: 'TOKEN = ?',
          whereArgs: <Object>[token],
        );
        await _syncUdhaarSaleForPayment(
          txn,
          token: token,
          paymentMethod: paymentMethod,
          creditCustomerId: creditCustomerId,
          creditCustomerName: creditCustomerName ?? customerName,
          creditShiftId: creditShiftId,
          creditDescription: creditDescription,
          vehicleNo: vehicleNo,
        );
      });
    } catch (error, stack) {
      debugPrint(
        'DatabaseHelper.updateSalesTransaction failed: $error\n$stack',
      );
      rethrow;
    }
  }

  /// Marks a committed sale as a test. Stock already left the tank, so
  /// [volumeLiters] is not added back.
  Future<void> convertCommittedSaleToTest({
    required String token,
    required double volumeLiters,
  }) async {
    try {
      final Database db = await database;
      await db.transaction((Transaction txn) async {
        final List<Map<String, Object?>> rows = await txn.query(
          tableSalesTransactions,
          columns: const <String>['TOKEN'],
          where: 'TOKEN = ?',
          whereArgs: <Object>[token],
          limit: 1,
        );
        if (rows.isEmpty) {
          throw StateError('No sale found for token $token');
        }
        await txn.update(
          tableSalesTransactions,
          <String, Object?>{
            'PAYMENT_METHOD': 'Test',
            'CUSTOMER_NAME': 'TEST',
            'CASH_AMOUNT': 0,
            'ACCOUNT_AMOUNT': 0,
            'PENDING_ACCOUNT': 0,
            'IS_TEST': 1,
          },
          where: 'TOKEN = ?',
          whereArgs: <Object>[token],
        );
      });
    } catch (error, stack) {
      debugPrint(
        'DatabaseHelper.convertCommittedSaleToTest failed: $error\n$stack',
      );
      rethrow;
    }
  }

  Future<void> applyConfirmTender({
    required String token,
    required String paymentMethod,
    required String? customerName,
    required String? vehicleNo,
    required double cashAmount,
    required double accountAmount,
    double pendingAccountAmount = 0,
    int drumQty = 0,
    String saleType = '',
    required double saleAmount,
    required double volumeLiters,
    required double rate,
    String? creditCustomerId,
    String? creditCustomerName,
    String? creditShiftId,
    String? creditDescription,
  }) async {
    try {
      final Database db = await database;
      await db.transaction((Transaction txn) async {
        await txn.update(
          tableSalesTransactions,
          <String, Object?>{
            'PAYMENT_METHOD': paymentMethod,
            'CUSTOMER_NAME': customerName,
            'VEHICLE_NO': vehicleNo,
            'CASH_AMOUNT': roundRupees(cashAmount),
            'ACCOUNT_AMOUNT': roundRupees(accountAmount),
            'PENDING_ACCOUNT': roundRupees(pendingAccountAmount),
            'DRUM_QTY': drumQty,
            'SALE_TYPE': saleType,
          },
          where: 'TOKEN = ?',
          whereArgs: <Object>[token],
        );
        await _syncUdhaarSaleForPayment(
          txn,
          token: token,
          paymentMethod: paymentMethod,
          creditCustomerId: creditCustomerId,
          creditCustomerName: creditCustomerName ?? customerName,
          creditShiftId: creditShiftId,
          creditDescription: creditDescription,
          vehicleNo: vehicleNo,
          saleAmount: saleAmount,
          volumeLiters: volumeLiters,
          rate: rate,
        );
      });
    } catch (error, stack) {
      debugPrint('DatabaseHelper.applyConfirmTender failed: $error\n$stack');
      rethrow;
    }
  }

  /// Saves a waiting transfer. For an Udhaar ticket, an empty Udhaar slice
  /// removes the customer charge and the payment method can leave Udhaar.
  Future<void> confirmPendingAccount({
    required String token,
    required double receivedAmount,
    double? cashAmount,
    String? paymentMethod,
    bool adjustUdhaarLedger = false,
  }) async {
    try {
      final Database db = await database;
      await db.transaction((Transaction txn) async {
        final Map<String, Object?> values = <String, Object?>{
          'ACCOUNT_AMOUNT': roundRupees(receivedAmount),
          'PENDING_ACCOUNT': 0,
        };
        if (cashAmount != null) {
          values['CASH_AMOUNT'] = roundRupees(cashAmount);
        }
        final String? method = paymentMethod?.trim();
        if (method != null && method.isNotEmpty) {
          values['PAYMENT_METHOD'] = method;
        }
        final int changed = await txn.update(
          tableSalesTransactions,
          values,
          where: 'TOKEN = ?',
          whereArgs: <Object>[token],
        );
        if (changed == 0) {
          throw StateError('No sale found for token $token');
        }
        if (!adjustUdhaarLedger) {
          return;
        }
        final bool keepUdhaar =
            method != null &&
            method.toLowerCase() == PaymentMethod.udhaar.label.toLowerCase();
        await _applyUdhaarCreditAfterPendingConfirm(
          txn,
          token: token,
          keepUdhaar: keepUdhaar,
        );
      });
    } catch (error, stack) {
      debugPrint('DatabaseHelper.confirmPendingAccount failed: $error\n$stack');
      rethrow;
    }
  }

  /// Rewrites the customer charge after an Udhaar pending confirm. A zero
  /// Udhaar slice deletes the charge so it is not left on the customer.
  Future<void> _applyUdhaarCreditAfterPendingConfirm(
    Transaction txn, {
    required String token,
    required bool keepUdhaar,
  }) async {
    final List<Map<String, Object?>> existing = await txn.query(
      tableUnifiedUdhaarLedger,
      where: "TKN = ? AND TYPE = 'SALE'",
      whereArgs: <Object>[token],
    );
    if (!keepUdhaar) {
      for (final Map<String, Object?> row in existing) {
        await _deleteUnifiedSaleAndRecompute(txn, row);
      }
      return;
    }
    final List<Map<String, Object?>> sales = await txn.query(
      tableSalesTransactions,
      columns: const <String>['AMOUNT', 'CASH_AMOUNT', 'ACCOUNT_AMOUNT'],
      where: 'TOKEN = ?',
      whereArgs: <Object>[token],
      limit: 1,
    );
    if (sales.isEmpty || existing.isEmpty) {
      return;
    }
    final Map<String, Object?> sale = sales.first;
    final int credit = udhaarCreditRupees(
      saleAmount: _asDouble(sale['AMOUNT']),
      cashAmount: _asDouble(sale['CASH_AMOUNT']),
      accountAmount: _asDouble(sale['ACCOUNT_AMOUNT']),
    );
    final String customerId = '${existing.first['Customer_ID'] ?? ''}'.trim();
    if (credit <= 0) {
      for (final Map<String, Object?> row in existing) {
        await _deleteUnifiedSaleAndRecompute(txn, row);
      }
      return;
    }
    await txn.update(
      tableUnifiedUdhaarLedger,
      <String, Object?>{'AMOUNT': credit, 'UDHAAR': credit},
      where: 'PRIMARY_KEY = ?',
      whereArgs: <Object>['${existing.first['PRIMARY_KEY'] ?? ''}'],
    );
    for (final Map<String, Object?> extra in existing.skip(1)) {
      final String primaryKey = '${extra['PRIMARY_KEY'] ?? ''}';
      if (primaryKey.isEmpty) {
        continue;
      }
      await txn.delete(
        tableUnifiedUdhaarLedger,
        where: 'PRIMARY_KEY = ?',
        whereArgs: <Object>[primaryKey],
      );
    }
    if (customerId.isNotEmpty) {
      await _recomputeUnifiedRemaining(txn, customerId);
    }
  }

  Future<void> updateSaleProofImagePath({
    required String token,
    required String? path,
  }) async {
    try {
      final Database db = await database;
      final String? trimmed = path?.trim();
      final int changed = await db.update(
        tableSalesTransactions,
        <String, Object?>{
          'PROOF_IMAGE_PATH': (trimmed == null || trimmed.isEmpty)
              ? null
              : trimmed,
        },
        where: 'TOKEN = ?',
        whereArgs: <Object>[token],
      );
      if (changed == 0) {
        throw StateError('No sale found for token $token');
      }
    } catch (error, stack) {
      debugPrint(
        'DatabaseHelper.updateSaleProofImagePath failed: $error\n$stack',
      );
      rethrow;
    }
  }

  /// Sales whose payment method has not been chosen yet.
  Future<List<Map<String, Object?>>> queryPendingPaymentSales() async {
    try {
      final Database db = await database;
      return db.rawQuery(
        "$_salesSelectSql WHERE s.PAYMENT_METHOD = 'Pending' "
        'AND COALESCE(s.IS_TEST, 0) = 0 '
        'ORDER BY datetime(s.DATE_TIME) DESC, s.TOKEN DESC',
      );
    } catch (error, stack) {
      debugPrint(
        'DatabaseHelper.queryPendingPaymentSales failed: $error\n$stack',
      );
      rethrow;
    }
  }

  Future<List<Map<String, Object?>>> queryPendingAccountSales() async {
    try {
      final Database db = await database;
      return db.rawQuery(
        '$_salesSelectSql WHERE COALESCE(s.PENDING_ACCOUNT, 0) > 0 '
        'AND COALESCE(s.IS_TEST, 0) = 0 '
        'ORDER BY datetime(s.DATE_TIME) DESC, s.TOKEN DESC',
      );
    } catch (error, stack) {
      debugPrint(
        'DatabaseHelper.queryPendingAccountSales failed: $error\n$stack',
      );
      rethrow;
    }
  }

  Future<bool> saleHasUdhaarLedger(String token) async {
    try {
      final Database db = await database;
      final List<Map<String, Object?>> rows = await db.query(
        tableUnifiedUdhaarLedger,
        columns: const <String>['PRIMARY_KEY'],
        where: "TKN = ? AND TYPE = 'SALE'",
        whereArgs: <Object>[token],
        limit: 1,
      );
      return rows.isNotEmpty;
    } catch (error, stack) {
      debugPrint('DatabaseHelper.saleHasUdhaarLedger failed: $error\n$stack');
      return false;
    }
  }

  /// Current tank liters from `diesel_stock.stock_quantity`.
  Future<double> getStockAmount() async {
    try {
      final ({double quantity, double averageRate, double amount}) stock =
          await getDieselStock();
      return stock.quantity;
    } catch (error, stack) {
      debugPrint('DatabaseHelper.getStockAmount failed: $error\n$stack');
      rethrow;
    }
  }

  /// Singleton tank row: liters and WAC at 13-place TEXT; PKR is whole rupees.
  Future<({double quantity, double averageRate, double amount})>
  getDieselStock() async {
    try {
      final Database db = await database;
      final List<Map<String, Object?>> rows = await db.query(
        tableDieselStock,
        columns: const <String>[
          'stock_quantity',
          'Average_rate',
          'Stock_amount',
        ],
        where: 'id = ?',
        whereArgs: const <Object>[1],
        limit: 1,
      );
      if (rows.isEmpty) {
        await db.insert(tableDieselStock, <String, Object?>{
          'id': 1,
          'stock_quantity': zeroFuelText,
          'Average_rate': zeroFuelText,
          'Stock_amount': 0,
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
        return (quantity: 0.0, averageRate: 0.0, amount: 0.0);
      }
      return (
        quantity: _asDouble(rows.first['stock_quantity']),
        averageRate: _asDouble(rows.first['Average_rate']),
        amount: _asDouble(rows.first['Stock_amount']),
      );
    } catch (error, stack) {
      debugPrint('DatabaseHelper.getDieselStock failed: $error\n$stack');
      rethrow;
    }
  }

  /// Atomically add or subtract [deltaVolume] on `diesel_stock.id = 1`.
  ///
  /// [deltaVolume] is applied as stored — no rounding. Pass [isAddition] true
  /// for inbound purchases; false (default) for outbound sales.
  Future<void> updateStockAmount(
    double deltaVolume, {
    bool isAddition = false,
  }) async {
    try {
      final Database db = await database;
      final double signedDelta = isAddition ? deltaVolume : -deltaVolume;
      await db.transaction((Transaction txn) async {
        await _applyStockDelta(txn, parseFuel(signedDelta));
      });
    } catch (error, stack) {
      debugPrint('DatabaseHelper.updateStockAmount failed: $error\n$stack');
      rethrow;
    }
  }

  /// Replace the singleton stock row. Used by Initial Dip calibration.
  Future<void> setStockAmount(double volume) async {
    try {
      final Database db = await database;
      await db.transaction((Transaction txn) async {
        await _setStockAmount(txn, volume);
      });
    } catch (error, stack) {
      debugPrint('DatabaseHelper.setStockAmount failed: $error\n$stack');
      rethrow;
    }
  }

  /// Inserts a purchase, upserts the operator FK, and updates `diesel_stock`.
  ///
  /// WAC uses stored whole-rupee amounts:
  /// `(Stock_amount + this AMOUNT) / (stock_quantity + this QUANTITY)`.
  Future<void> commitPurchase({
    required String invNo,
    required String datetimeIso,
    required double quantity,
    required double rate,
    required double amount,
    required String operatorId,
    required String operatorName,
    required String operatorPin,
    String tafseel = '',
  }) async {
    try {
      final Decimal liters = parseFuel(quantity);
      final Decimal unitRate = parseFuel(rate);
      final int rupees = roundRupees(amount);
      final Database db = await database;
      await db.transaction((Transaction txn) async {
        await txn.insert(tableOperators, <String, Object?>{
          'manager_ID': operatorId,
          'Manager_name': operatorName,
          'pin': PinHasher.hashIfPlain(operatorPin),
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
        await txn.insert(tablePurchases, <String, Object?>{
          'INV_NO': invNo,
          'DATETIME': datetimeIso,
          'QUANTITY': fuelToText(liters),
          'RATE': fuelToText(unitRate),
          'AMOUNT': rupees,
          'TAFSEEL': tafseel.trim().isEmpty ? null : tafseel.trim(),
          'Manager': operatorId,
        });
        await _applyPurchaseToStock(
          txn,
          purchaseLiters: liters,
          purchaseAmount: Decimal.fromInt(rupees),
        );
      });
    } catch (error, stack) {
      debugPrint('DatabaseHelper.commitPurchase failed: $error\n$stack');
      rethrow;
    }
  }

  /// Corrects an existing purchase in place. [invNo] is never rewritten.
  ///
  /// Stock is delta-adjusted from the current tank (not a history replay) so
  /// later invoices and sales keep their own running WAC.
  Future<void> updatePurchase({
    required String invNo,
    required double quantity,
    required double rate,
    required double amount,
    String tafseel = '',
  }) async {
    try {
      final Decimal newLiters = parseFuel(quantity);
      final Decimal newRate = parseFuel(rate);
      final int newRupees = roundRupees(amount);
      final Database db = await database;
      await db.transaction((Transaction txn) async {
        final List<Map<String, Object?>> rows = await txn.query(
          tablePurchases,
          columns: const <String>['QUANTITY', 'AMOUNT'],
          where: 'INV_NO = ?',
          whereArgs: <Object>[invNo],
          limit: 1,
        );
        if (rows.isEmpty) {
          throw StateError('Purchase $invNo was not found');
        }
        final Decimal oldLiters = parseFuel(rows.first['QUANTITY']);
        final Decimal oldAmount = rupeesDecimal(rows.first['AMOUNT']);
        final Decimal deltaLiters = truncateFuel(newLiters - oldLiters);
        final Decimal deltaAmount = Decimal.fromInt(newRupees) - oldAmount;
        if (deltaLiters != Decimal.zero || deltaAmount != Decimal.zero) {
          final ({Decimal quantity, Decimal averageRate, Decimal amount})
          current = await _readDieselStock(txn);
          if (truncateFuel(current.quantity + deltaLiters) < Decimal.zero) {
            throw const PurchaseStockOverdrawException();
          }
          await _applyPurchaseToStock(
            txn,
            purchaseLiters: deltaLiters,
            purchaseAmount: deltaAmount,
          );
        }
        await txn.update(
          tablePurchases,
          <String, Object?>{
            'QUANTITY': fuelToText(newLiters),
            'RATE': fuelToText(newRate),
            'AMOUNT': newRupees,
            'TAFSEEL': tafseel.trim().isEmpty ? null : tafseel.trim(),
          },
          where: 'INV_NO = ?',
          whereArgs: <Object>[invNo],
        );
      });
    } catch (error, stack) {
      debugPrint('DatabaseHelper.updatePurchase failed: $error\n$stack');
      rethrow;
    }
  }

  Future<List<Map<String, Object?>>> queryPurchases({int? limit}) async {
    try {
      final Database db = await database;
      final StringBuffer sql = StringBuffer('''
SELECT
  p.INV_NO,
  p.DATETIME,
  p.QUANTITY,
  p.RATE,
  p.AMOUNT,
  p.TAFSEEL,
  p.Manager,
  m.Manager_name AS manager_name
FROM $tablePurchases p
LEFT JOIN $tableOperators m ON m.manager_ID = p.Manager
ORDER BY datetime(p.DATETIME) DESC, p.INV_NO DESC
''');
      if (limit == null) {
        return db.rawQuery(sql.toString());
      }
      sql.write(' LIMIT ?');
      return db.rawQuery(sql.toString(), <Object>[limit]);
    } catch (error, stack) {
      debugPrint('DatabaseHelper.queryPurchases failed: $error\n$stack');
      rethrow;
    }
  }

  Future<int> nextPurchaseInvoiceNo() async {
    try {
      final Database db = await database;
      final List<Map<String, Object?>> rows = await db.query(
        tablePurchases,
        columns: const <String>['INV_NO'],
      );
      int highest = 999;
      for (final Map<String, Object?> row in rows) {
        final int parsed = _invoiceNumberOf('${row['INV_NO'] ?? ''}');
        if (parsed > highest) {
          highest = parsed;
        }
      }
      return highest + 1;
    } catch (error, stack) {
      debugPrint('DatabaseHelper.nextPurchaseInvoiceNo failed: $error\n$stack');
      rethrow;
    }
  }

  Future<List<Map<String, Object?>>> queryOperators() async {
    try {
      final Database db = await database;
      return db.query(
        tableOperators,
        orderBy: 'Manager_name COLLATE NOCASE ASC',
      );
    } catch (error, stack) {
      debugPrint('DatabaseHelper.queryOperators failed: $error\n$stack');
      rethrow;
    }
  }

  Future<void> upsertOperator({
    required String operatorId,
    required String operatorName,
    required String pin,
  }) async {
    try {
      final String id = operatorId.trim();
      final String name = operatorName.trim();
      if (id.isEmpty || name.isEmpty) {
        throw ArgumentError('Operator ID and name are required');
      }
      final Database db = await database;
      final Map<String, Object?>? existing = await queryOperatorById(id);
      final Map<String, Object?> row = <String, Object?>{
        'manager_ID': id,
        'Manager_name': name,
        'pin': PinHasher.hashIfPlain(pin),
      };
      final String keptFmd =
          (existing?['fingerprint_fmd'] as String?)?.trim() ?? '';
      if (keptFmd.isNotEmpty) {
        row['fingerprint_fmd'] = keptFmd;
        final String keptAt =
            (existing?['fingerprint_enrolled_at'] as String?)?.trim() ?? '';
        if (keptAt.isNotEmpty) {
          row['fingerprint_enrolled_at'] = keptAt;
        }
      }
      await db.insert(
        tableOperators,
        row,
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    } catch (error, stack) {
      debugPrint('DatabaseHelper.upsertOperator failed: $error\n$stack');
      rethrow;
    }
  }

  /// Operators joined with the latest `OPEN` shift, if any.
  Future<List<Map<String, Object?>>> queryOperatorsWithOpenShifts() async {
    try {
      final Database db = await database;
      return db.rawQuery('''
SELECT
  m.manager_ID,
  m.Manager_name,
  m.pin,
  CASE
    WHEN m.fingerprint_fmd IS NOT NULL AND length(trim(m.fingerprint_fmd)) > 0
    THEN 1
    ELSE 0
  END AS fingerprint_enrolled,
  (
    SELECT s.SHIFT_ID
    FROM $tableShifts s
    WHERE s.MANAGER = m.manager_ID
      AND ${ShiftStatusStorage.liveAliasSql}
    ORDER BY s.SHIFT_ID DESC
    LIMIT 1
  ) AS open_shift_id
FROM $tableOperators m
ORDER BY m.Manager_name COLLATE NOCASE ASC
''');
    } catch (error, stack) {
      debugPrint(
        'DatabaseHelper.queryOperatorsWithOpenShifts failed: $error\n$stack',
      );
      rethrow;
    }
  }

  Future<Map<String, Object?>?> queryOperatorById(String operatorId) async {
    try {
      final Database db = await database;
      final List<Map<String, Object?>> rows = await db.query(
        tableOperators,
        where: 'manager_ID = ?',
        whereArgs: <Object>[operatorId.trim()],
        limit: 1,
      );
      return rows.isEmpty ? null : rows.first;
    } catch (error, stack) {
      debugPrint('DatabaseHelper.queryOperatorById failed: $error\n$stack');
      rethrow;
    }
  }

  /// Verifies [pin] against `operators.pin` (hashed or leftover plaintext).
  Future<bool> verifyOperatorPin({
    required String operatorId,
    required String pin,
  }) async {
    try {
      final Map<String, Object?>? row = await queryOperatorById(operatorId);
      if (row == null) {
        return false;
      }
      final String stored = (row['pin'] as String?)?.trim() ?? '';
      return PinHasher.matches(entered: pin, stored: stored);
    } catch (error, stack) {
      debugPrint('DatabaseHelper.verifyOperatorPin failed: $error\n$stack');
      return false;
    }
  }

  Future<double> sumPurchasesInWindow({
    required DateTime start,
    DateTime? end,
    String? operatorId,
  }) async {
    try {
      final Database db = await database;
      final List<String> where = <String>['datetime(DATETIME) >= datetime(?)'];
      final List<Object> args = <Object>[start.toIso8601String()];
      if (end != null) {
        where.add('datetime(DATETIME) <= datetime(?)');
        args.add(end.toIso8601String());
      }
      final String? operator = operatorId?.trim();
      if (operator != null && operator.isNotEmpty) {
        where.add('Manager = ?');
        args.add(operator);
      }
      final List<Map<String, Object?>> rows = await db.rawQuery(
        'SELECT COALESCE(SUM(AMOUNT), 0) AS total FROM $tablePurchases '
        'WHERE ${where.join(' AND ')}',
        args,
      );
      return _asDouble(rows.isEmpty ? 0 : rows.first['total']);
    } catch (error, stack) {
      debugPrint('DatabaseHelper.sumPurchasesInWindow failed: $error\n$stack');
      rethrow;
    }
  }

  Future<double> sumSettlementsForShift(String shiftId) async {
    try {
      final Database db = await database;
      final String prefix = '${_shiftToken(shiftId)}/';
      final List<Map<String, Object?>> rows = await db.rawQuery(
        'SELECT COALESCE(SUM(PAID), 0) AS total FROM $tableUnifiedUdhaarLedger '
        "WHERE TYPE = 'SETTLEMENT' AND PRIMARY_KEY LIKE ?",
        <Object>['$prefix%'],
      );
      return _asDouble(rows.isEmpty ? 0 : rows.first['total']);
    } catch (error, stack) {
      debugPrint(
        'DatabaseHelper.sumSettlementsForShift failed: $error\n$stack',
      );
      rethrow;
    }
  }

  Future<Map<String, Object?>?> queryOpenShiftForOperator(
    String operatorId,
  ) async {
    try {
      final Database db = await database;
      final List<Map<String, Object?>> rows = await db.query(
        tableShifts,
        columns: const <String>['SHIFT_ID', 'MANAGER', 'STATUS'],
        where: 'MANAGER = ? AND ${ShiftStatusStorage.liveSql}',
        whereArgs: <Object>[operatorId.trim()],
        orderBy: 'SHIFT_ID DESC',
        limit: 1,
      );
      return rows.isEmpty ? null : rows.first;
    } catch (error, stack) {
      debugPrint(
        'DatabaseHelper.queryOpenShiftForOperator failed: $error\n$stack',
      );
      rethrow;
    }
  }

  Future<String> nextOperatorId() async {
    try {
      final List<Map<String, Object?>> rows = await queryOperators();
      int max = 0;
      for (final Map<String, Object?> row in rows) {
        final String id = '${row['manager_ID'] ?? ''}';
        if (!id.startsWith('mgr-')) {
          continue;
        }
        final int? parsed = int.tryParse(id.substring(4));
        if (parsed != null && parsed > max) {
          max = parsed;
        }
      }
      return 'mgr-${max + 1}';
    } catch (error, stack) {
      debugPrint('DatabaseHelper.nextOperatorId failed: $error\n$stack');
      rethrow;
    }
  }

  /// Updates name always. Replaces the PIN only when [pin] is non-empty.
  Future<void> updateOperator({
    required String operatorId,
    required String operatorName,
    String? pin,
  }) async {
    try {
      final String id = operatorId.trim();
      final String name = operatorName.trim();
      if (id.isEmpty || name.isEmpty) {
        throw ArgumentError('Operator ID and name are required');
      }
      final Database db = await database;
      final Map<String, Object?> values = <String, Object?>{
        'Manager_name': name,
      };
      final String? nextPin = pin?.trim();
      if (nextPin != null && nextPin.isNotEmpty) {
        values['pin'] = PinHasher.hashIfPlain(nextPin);
      }
      final int changed = await db.update(
        tableOperators,
        values,
        where: 'manager_ID = ?',
        whereArgs: <Object>[id],
      );
      if (changed == 0) {
        throw StateError('No operator found for $id');
      }
    } catch (error, stack) {
      debugPrint('DatabaseHelper.updateOperator failed: $error\n$stack');
      rethrow;
    }
  }

  Future<String?> readOperatorFingerprintFmd(String operatorId) async {
    final Map<String, Object?>? row = await queryOperatorById(operatorId);
    final String stored = (row?['fingerprint_fmd'] as String?)?.trim() ?? '';
    return stored.isEmpty ? null : stored;
  }

  Future<void> writeOperatorFingerprint({
    required String operatorId,
    required String protectedFmd,
  }) async {
    final String id = operatorId.trim();
    final String blob = protectedFmd.trim();
    if (id.isEmpty || blob.isEmpty) {
      throw ArgumentError('Operator fingerprint template is empty.');
    }
    final Database db = await database;
    final int changed = await db.update(
      tableOperators,
      <String, Object?>{
        'fingerprint_fmd': blob,
        'fingerprint_enrolled_at': DateTime.now().toIso8601String(),
      },
      where: 'manager_ID = ?',
      whereArgs: <Object>[id],
    );
    if (changed == 0) {
      throw StateError('No operator found for $id');
    }
  }

  Future<void> clearOperatorFingerprint(String operatorId) async {
    final String id = operatorId.trim();
    final Database db = await database;
    await db.update(
      tableOperators,
      <String, Object?>{
        'fingerprint_fmd': null,
        'fingerprint_enrolled_at': null,
      },
      where: 'manager_ID = ?',
      whereArgs: <Object>[id],
    );
  }

  /// Hard-deletes a operator. Refuses if they hold an `OPEN` shift.
  Future<void> deleteOperator(String operatorId) async {
    final String id = operatorId.trim();
    if (id.isEmpty) {
      throw ArgumentError('Operator ID is required');
    }
    try {
      final Database db = await database;
      final Map<String, Object?>? row = await queryOperatorById(id);
      if (row == null) {
        throw StateError('No operator found for $id');
      }
      final Map<String, Object?>? open = await queryOpenShiftForOperator(id);
      if (open != null) {
        throw OperatorHasOpenShiftException(
          operatorId: id,
          operatorName: (row['Manager_name'] as String?)?.trim() ?? id,
          shiftId: _asInt(open['SHIFT_ID']),
        );
      }
      final int changed = await db.delete(
        tableOperators,
        where: 'manager_ID = ?',
        whereArgs: <Object>[id],
      );
      if (changed == 0) {
        throw StateError('No operator found for $id');
      }
    } on OperatorHasOpenShiftException {
      rethrow;
    } catch (error, stack) {
      debugPrint('DatabaseHelper.deleteOperator failed: $error\n$stack');
      if (_isForeignKeyError(error)) {
        throw OperatorInUseException(operatorId: id);
      }
      rethrow;
    }
  }

  static bool _isForeignKeyError(Object error) {
    final String text = error.toString().toLowerCase();
    return text.contains('foreign key') || text.contains('constraint');
  }

  static int _asInt(Object? value) {
    if (value is int) {
      return value;
    }
    if (value is num) {
      return value.round();
    }
    return int.tryParse('$value') ?? 0;
  }

  Future<List<Map<String, Object?>>> queryHelpers() async {
    try {
      final Database db = await database;
      return db.query(tableHelpers, orderBy: 'Helper_name COLLATE NOCASE ASC');
    } catch (error, stack) {
      debugPrint('DatabaseHelper.queryHelpers failed: $error\n$stack');
      rethrow;
    }
  }

  Future<void> upsertHelper({
    required String helperId,
    required String helperName,
  }) async {
    try {
      final Database db = await database;
      await db.execute(
        'INSERT INTO $tableHelpers (Helper_ID, Helper_name, ASSIGNED_UNITS) '
        "VALUES (?, ?, '[]') "
        'ON CONFLICT(Helper_ID) DO UPDATE SET Helper_name = excluded.Helper_name',
        <Object>[helperId, helperName],
      );
    } catch (error, stack) {
      debugPrint('DatabaseHelper.upsertHelper failed: $error\n$stack');
      rethrow;
    }
  }

  Future<void> persistHelperUnitAssignments({
    required Map<String, String> helperIdToUnitsJson,
  }) async {
    if (helperIdToUnitsJson.isEmpty) {
      return;
    }
    try {
      final Database db = await database;
      final Batch batch = db.batch();
      for (final MapEntry<String, String> entry
          in helperIdToUnitsJson.entries) {
        batch.update(
          tableHelpers,
          <String, Object?>{'ASSIGNED_UNITS': entry.value},
          where: 'Helper_ID = ?',
          whereArgs: <Object>[entry.key],
        );
      }
      await batch.commit(noResult: true);
    } catch (error, stack) {
      debugPrint(
        'DatabaseHelper.persistHelperUnitAssignments failed: $error\n$stack',
      );
      rethrow;
    }
  }

  static const String _shiftsSelectSql =
      '''
SELECT
  s.SHIFT_ID,
  s.MANAGER,
  s.Helper,
  s.START_TIME,
  s.END_TIME,
  s.EXPECTED_CASH,
  s.ACTUAL_CASH,
  s.DISCREPANCY,
  s.STATUS,
  s.NOTES,
  s.OPENING_METERS,
  s.CLOSING_METERS,
  s.UDHAAR_RECOVERY_CASH,
  s.UDHAAR_RECOVERY_ACCOUNT,
  m.Manager_name AS manager_name,
  h.Helper_name AS helper_name
FROM $tableShifts s
LEFT JOIN $tableOperators m ON m.manager_ID = s.MANAGER
LEFT JOIN $tableHelpers h ON h.Helper_ID = s.Helper
''';

  Future<List<Map<String, Object?>>> queryShifts() async {
    try {
      final Database db = await database;
      return db.rawQuery('$_shiftsSelectSql ORDER BY s.SHIFT_ID DESC');
    } catch (error, stack) {
      debugPrint('DatabaseHelper.queryShifts failed: $error\n$stack');
      rethrow;
    }
  }

  static const String _shiftLedgerSelectSql =
      '''
SELECT
  s.SHIFT_ID AS shift_id,
  s.MANAGER AS manager_id,
  m.Manager_name AS manager_name,
  s.START_TIME AS start_timestamp,
  s.END_TIME AS end_timestamp,
  s.STATUS AS shift_status,
  s.OPENING_METERS AS opening_meters,
  s.CLOSING_METERS AS closing_meters,
  COUNT(CASE WHEN COALESCE(t.IS_TEST, 0) = 0 THEN t.TOKEN END) AS total_transactions,
  COALESCE(SUM(CASE WHEN COALESCE(t.IS_TEST, 0) = 0 THEN t.AMOUNT ELSE 0 END), 0.0) AS total_shift_pkr,
  COALESCE(SUM(t.LITERS), 0.0) AS total_shift_liters
FROM $tableShifts s
LEFT JOIN $tableOperators m ON m.manager_ID = s.MANAGER
LEFT JOIN $tableSalesTransactions t ON (
  COALESCE(t.UNIT_NO, 0) != $kDirectSaleUnitId
  AND (
    t.SHIFT_ID = s.SHIFT_ID
    OR (
      t.SHIFT_ID IS NULL
      AND datetime(t.DATE_TIME) >= datetime(s.START_TIME)
      AND (
        s.END_TIME IS NULL
        OR TRIM(s.END_TIME) = ''
        OR datetime(t.DATE_TIME) <= datetime(s.END_TIME)
      )
    )
  )
)
GROUP BY s.SHIFT_ID, s.MANAGER, m.Manager_name, s.START_TIME, s.END_TIME, s.STATUS, s.OPENING_METERS, s.CLOSING_METERS
ORDER BY datetime(s.START_TIME) DESC
''';

  /// Shift sessions with nested sales totals (`COUNT` / `SUM` over LEFT JOIN).
  Future<List<Map<String, Object?>>> queryShiftLedgerSummaries() async {
    try {
      final Database db = await database;
      return db.rawQuery(_shiftLedgerSelectSql);
    } catch (error, stack) {
      debugPrint(
        'DatabaseHelper.queryShiftLedgerSummaries failed: $error\n$stack',
      );
      rethrow;
    }
  }

  Future<int> insertShift({
    required String operatorId,
    String? helperId,
    required String startTimeIso,
    String status = ShiftStatusStorage.live,
    double expectedCash = 0,
    double actualCash = 0,
    double discrepancy = 0,
    String? endTimeIso,
    String notes = '',
    String openingMeters = '{}',
    String closingMeters = '{}',
    double udhaarRecoveryCash = 0,
    double udhaarRecoveryAccount = 0,
    DatabaseExecutor? executor,
  }) async {
    try {
      final DatabaseExecutor db = executor ?? await database;
      return db.insert(tableShifts, <String, Object?>{
        'MANAGER': operatorId,
        'Helper': helperId,
        'START_TIME': startTimeIso,
        'END_TIME': endTimeIso,
        'EXPECTED_CASH': expectedCash,
        'ACTUAL_CASH': actualCash,
        'DISCREPANCY': discrepancy,
        'STATUS': status,
        'NOTES': notes,
        'OPENING_METERS': openingMeters,
        'CLOSING_METERS': closingMeters,
        'UDHAAR_RECOVERY_CASH': udhaarRecoveryCash,
        'UDHAAR_RECOVERY_ACCOUNT': udhaarRecoveryAccount,
      });
    } catch (error, stack) {
      debugPrint('DatabaseHelper.insertShift failed: $error\n$stack');
      rethrow;
    }
  }

  Future<void> updateShift({
    required int shiftId,
    String? helperId,
    String? endTimeIso,
    double? expectedCash,
    double? actualCash,
    double? discrepancy,
    String? status,
    String? notes,
    String? openingMeters,
    String? closingMeters,
    double? udhaarRecoveryCash,
    double? udhaarRecoveryAccount,
    DatabaseExecutor? executor,
  }) async {
    try {
      final DatabaseExecutor db = executor ?? await database;
      final Map<String, Object?> values = <String, Object?>{};
      if (helperId != null) {
        values['Helper'] = helperId;
      }
      if (endTimeIso != null) {
        values['END_TIME'] = endTimeIso;
      }
      if (expectedCash != null) {
        values['EXPECTED_CASH'] = expectedCash;
      }
      if (actualCash != null) {
        values['ACTUAL_CASH'] = actualCash;
      }
      if (discrepancy != null) {
        values['DISCREPANCY'] = discrepancy;
      }
      if (status != null) {
        values['STATUS'] = status;
      }
      if (notes != null) {
        values['NOTES'] = notes;
      }
      if (openingMeters != null) {
        values['OPENING_METERS'] = openingMeters;
      }
      if (closingMeters != null) {
        values['CLOSING_METERS'] = closingMeters;
      }
      if (udhaarRecoveryCash != null) {
        values['UDHAAR_RECOVERY_CASH'] = udhaarRecoveryCash;
      }
      if (udhaarRecoveryAccount != null) {
        values['UDHAAR_RECOVERY_ACCOUNT'] = udhaarRecoveryAccount;
      }
      if (values.isEmpty) {
        return;
      }
      final int changed = await db.update(
        tableShifts,
        values,
        where: 'SHIFT_ID = ?',
        whereArgs: <Object>[shiftId],
      );
      if (changed == 0) {
        throw StateError('No shift found for SHIFT_ID $shiftId');
      }
    } catch (error, stack) {
      debugPrint('DatabaseHelper.updateShift failed: $error\n$stack');
      rethrow;
    }
  }

  Future<T> runInTransaction<T>(
    Future<T> Function(Transaction txn) action,
  ) async {
    final Database db = await database;
    return db.transaction(action);
  }

  Future<List<Map<String, Object?>>> queryCustomers() async {
    try {
      final Database db = await database;
      return db.query(
        tableCustomers,
        orderBy: 'customer_ID COLLATE NOCASE ASC',
      );
    } catch (error, stack) {
      debugPrint('DatabaseHelper.queryCustomers failed: $error\n$stack');
      rethrow;
    }
  }

  Future<Map<String, Object?>?> queryCustomerById(String customerId) async {
    try {
      final Database db = await database;
      final List<Map<String, Object?>> rows = await db.query(
        tableCustomers,
        where: 'customer_ID = ?',
        whereArgs: <Object>[customerId],
        limit: 1,
      );
      return rows.isEmpty ? null : rows.first;
    } catch (error, stack) {
      debugPrint('DatabaseHelper.queryCustomerById failed: $error\n$stack');
      rethrow;
    }
  }

  Future<Map<String, Object?>?> queryCustomerByName(String name) async {
    try {
      final Database db = await database;
      final List<Map<String, Object?>> rows = await db.query(
        tableCustomers,
        where: 'UPPER(TRIM(Customer_Name)) = UPPER(TRIM(?))',
        whereArgs: <Object>[name],
        limit: 1,
      );
      return rows.isEmpty ? null : rows.first;
    } catch (error, stack) {
      debugPrint('DatabaseHelper.queryCustomerByName failed: $error\n$stack');
      rethrow;
    }
  }

  Future<int> nextCustomerSequence() async {
    try {
      final List<Map<String, Object?>> rows = await queryCustomers();
      int max = 0;
      for (final Map<String, Object?> row in rows) {
        final int? parsed = int.tryParse('${row['customer_ID'] ?? ''}');
        if (parsed != null && parsed > max) {
          max = parsed;
        }
      }
      return max + 1;
    } catch (error, stack) {
      debugPrint('DatabaseHelper.nextCustomerSequence failed: $error\n$stack');
      rethrow;
    }
  }

  Future<void> upsertCustomer({
    required String id,
    required String name,
  }) async {
    try {
      final Database db = await database;
      await db.transaction((Transaction txn) async {
        await _upsertCustomerTxn(txn, id: id, name: name);
      });
    } catch (error, stack) {
      debugPrint('DatabaseHelper.upsertCustomer failed: $error\n$stack');
      rethrow;
    }
  }

  Future<List<Map<String, Object?>>> queryUnifiedUdhaarLedger({
    String? customerId,
    String? shiftId,
  }) async {
    try {
      final Database db = await database;
      final String? id = customerId?.trim();
      final String prefix = shiftId == null || shiftId.trim().isEmpty
          ? ''
          : '${_shiftToken(shiftId)}/';
      if (id != null && id.isNotEmpty && prefix.isNotEmpty) {
        return db.query(
          tableUnifiedUdhaarLedger,
          where: 'Customer_ID = ? AND PRIMARY_KEY LIKE ?',
          whereArgs: <Object>[id, '$prefix%'],
          orderBy: 'datetime(DATE_TIME) ASC, PRIMARY_KEY ASC',
        );
      }
      if (id != null && id.isNotEmpty) {
        return db.query(
          tableUnifiedUdhaarLedger,
          where: 'Customer_ID = ?',
          whereArgs: <Object>[id],
          orderBy: 'datetime(DATE_TIME) ASC, PRIMARY_KEY ASC',
        );
      }
      if (prefix.isNotEmpty) {
        return db.query(
          tableUnifiedUdhaarLedger,
          where: 'PRIMARY_KEY LIKE ?',
          whereArgs: <Object>['$prefix%'],
          orderBy: 'datetime(DATE_TIME) ASC, PRIMARY_KEY ASC',
        );
      }
      return db.query(
        tableUnifiedUdhaarLedger,
        orderBy: 'datetime(DATE_TIME) ASC, PRIMARY_KEY ASC',
      );
    } catch (error, stack) {
      debugPrint(
        'DatabaseHelper.queryUnifiedUdhaarLedger failed: $error\n$stack',
      );
      rethrow;
    }
  }

  Future<double> latestUdhaarRemaining(String customerId) async {
    try {
      final Database db = await database;
      return _latestRemainingOn(db, customerId);
    } catch (error, stack) {
      debugPrint('DatabaseHelper.latestUdhaarRemaining failed: $error\n$stack');
      rethrow;
    }
  }

  Future<int> nextSettlementReceiptSeq() async {
    try {
      final Database db = await database;
      final List<Map<String, Object?>> rows = await db.rawQuery(
        'SELECT COUNT(*) AS qty FROM $tableUnifiedUdhaarLedger WHERE TYPE = ?',
        const <Object>['SETTLEMENT'],
      );
      final Object? qty = rows.isEmpty ? 0 : rows.first['qty'];
      final int count = qty is int ? qty : (qty is num ? qty.round() : 0);
      return count + 1;
    } catch (error, stack) {
      debugPrint(
        'DatabaseHelper.nextSettlementReceiptSeq failed: $error\n$stack',
      );
      rethrow;
    }
  }

  Future<Map<String, Object?>> insertUnifiedUdhaarEntry({
    required String type,
    required String shiftId,
    required String customerId,
    required String customerName,
    required DateTime at,
    required double amount,
    String? token,
    double liters = 0,
    double rate = 0,
    String description = '',
    String? vehicle,
    String proofImagePath = '',
  }) async {
    try {
      final Database db = await database;
      return db.transaction((Transaction txn) async {
        await _upsertCustomerTxn(txn, id: customerId, name: customerName);
        return _insertUnifiedUdhaarTxn(
          txn,
          type: type,
          shiftId: shiftId,
          customerId: customerId,
          customerName: customerName,
          at: at,
          amount: amount,
          token: token,
          liters: liters,
          rate: rate,
          description: description,
          vehicle: vehicle,
          proofImagePath: proofImagePath,
        );
      });
    } catch (error, stack) {
      debugPrint(
        'DatabaseHelper.insertUnifiedUdhaarEntry failed: $error\n$stack',
      );
      rethrow;
    }
  }

  Future<Map<String, Object?>> updateUnifiedUdhaarSettlement({
    required String primaryKey,
    required double amountPkr,
    required String description,
    String proofImagePath = '',
  }) async {
    try {
      final Database db = await database;
      return db.transaction((Transaction txn) async {
        final List<Map<String, Object?>> found = await txn.query(
          tableUnifiedUdhaarLedger,
          where: 'PRIMARY_KEY = ?',
          whereArgs: <Object>[primaryKey],
          limit: 1,
        );
        if (found.isEmpty) {
          throw StateError('Settlement $primaryKey was not found');
        }
        final String customerId = '${found.first['Customer_ID'] ?? ''}'.trim();
        final String proof = proofImagePath.trim();
        await txn.update(
          tableUnifiedUdhaarLedger,
          <String, Object?>{
            'AMOUNT': roundRupees(amountPkr),
            'DESCRIPTION': description.trim(),
            'PROOF_IMAGE_PATH': proof.isEmpty ? null : proof,
          },
          where: 'PRIMARY_KEY = ?',
          whereArgs: <Object>[primaryKey],
        );
        if (customerId.isNotEmpty) {
          await _recomputeUnifiedRemaining(txn, customerId);
        }
        final List<Map<String, Object?>> rows = await txn.query(
          tableUnifiedUdhaarLedger,
          where: 'PRIMARY_KEY = ?',
          whereArgs: <Object>[primaryKey],
          limit: 1,
        );
        if (rows.isEmpty) {
          throw StateError('Settlement $primaryKey was not found after save');
        }
        return rows.first;
      });
    } catch (error, stack) {
      debugPrint(
        'DatabaseHelper.updateUnifiedUdhaarSettlement failed: $error\n$stack',
      );
      rethrow;
    }
  }

  Future<void> close() async {
    try {
      final Database? db = _database;
      _database = null;
      _opening = null;
      if (db != null && db.isOpen) {
        await db.close();
      }
    } catch (error, stack) {
      debugPrint('DatabaseHelper.close failed: $error\n$stack');
      rethrow;
    }
  }

  Future<Database> reopen() async {
    await close();
    return database;
  }

  Future<({int dbBytes, int walBytes, String dbPath})>
  databaseFileMetrics() async {
    try {
      final String path = await databasePath;
      return (
        dbBytes: await _fileByteLength(path),
        walBytes: await _fileByteLength('$path-wal'),
        dbPath: path,
      );
    } catch (error, stack) {
      debugPrint('DatabaseHelper.databaseFileMetrics failed: $error\n$stack');
      rethrow;
    }
  }

  /// Writes a consistent SQLite snapshot to [destPath] without holding a
  /// long exclusive lock on the live WAL database.
  ///
  /// Prefers `VACUUM INTO` (crash-safe copy). Falls back to checkpoint +
  /// file copy when the SQLite build cannot vacuum into a new file.
  Future<File> createConsistentDatabaseCopy(String destPath) async {
    try {
      final File dest = File(destPath);
      final Directory parent = dest.parent;
      if (!await parent.exists()) {
        await parent.create(recursive: true);
      }
      if (await dest.exists()) {
        await dest.delete();
      }
      await walCheckpointTruncate();
      try {
        final Database db = await database;
        final String sqlPath = destPath
            .replaceAll('\\', '/')
            .replaceAll("'", "''");
        await db.execute("VACUUM INTO '$sqlPath'");
        if (await dest.exists() && await dest.length() > 0) {
          debugPrint('DatabaseHelper: VACUUM INTO snapshot -> $destPath');
          return dest;
        }
        throw StateError('VACUUM INTO produced an empty file.');
      } catch (vacuumError, vacuumStack) {
        debugPrint(
          'DatabaseHelper: VACUUM INTO unavailable, copying after '
          'checkpoint: $vacuumError\n$vacuumStack',
        );
        if (await dest.exists()) {
          await dest.delete();
        }
        final File source = File(await databasePath);
        await source.copy(destPath);
        return dest;
      }
    } catch (error, stack) {
      debugPrint(
        'DatabaseHelper.createConsistentDatabaseCopy failed: $error\n$stack',
      );
      rethrow;
    }
  }

  /// Merges the WAL into the main file and truncates `-wal`.
  Future<bool> walCheckpointTruncate() async {
    try {
      final Database db = await database;
      final List<Map<String, Object?>> rows = await db.rawQuery(
        'PRAGMA wal_checkpoint(TRUNCATE);',
      );
      debugPrint('DatabaseHelper: wal_checkpoint(TRUNCATE) => $rows');
      if (rows.isEmpty) {
        return true;
      }
      final Object? busy = rows.first['busy'];
      if (busy is int) {
        return busy == 0;
      }
      if (busy is num) {
        return busy.toInt() == 0;
      }
      return true;
    } catch (error, stack) {
      debugPrint('DatabaseHelper.walCheckpointTruncate failed: $error\n$stack');
      return false;
    }
  }

  /// User tables only (excludes `sqlite_*` internals).
  Future<List<({String name, int rowCount})>> listUserTables() async {
    try {
      final Database db = await database;
      final List<Map<String, Object?>> rows = await db.rawQuery(
        "SELECT name FROM sqlite_master "
        "WHERE type = 'table' AND name NOT LIKE 'sqlite_%' "
        'ORDER BY name COLLATE NOCASE ASC',
      );
      final List<({String name, int rowCount})> tables =
          <({String name, int rowCount})>[];
      for (final Map<String, Object?> row in rows) {
        final String name = '${row['name'] ?? ''}'.trim();
        if (name.isEmpty || !_isSafeSqliteIdent(name)) {
          continue;
        }
        final List<Map<String, Object?>> counted = await db.rawQuery(
          'SELECT COUNT(*) AS n FROM $name',
        );
        tables.add((name: name, rowCount: _countOf(counted)));
      }
      return tables;
    } catch (error, stack) {
      debugPrint('DatabaseHelper.listUserTables failed: $error\n$stack');
      rethrow;
    }
  }

  /// Deletes every row in [tableNames]. SQLite has no TRUNCATE; this is the
  /// equivalent (`DELETE FROM` + `sqlite_sequence` reset). Foreign keys are
  /// lifted for the wipe so selected tables can be cleared independently.
  Future<List<String>> truncateTables(Iterable<String> tableNames) async {
    try {
      final List<({String name, int rowCount})> known = await listUserTables();
      final Set<String> allowed = <String>{
        for (final ({String name, int rowCount}) table in known) table.name,
      };
      final Set<String> requested = <String>{};
      for (final String raw in tableNames) {
        final String name = raw.trim();
        if (name.isNotEmpty && allowed.contains(name)) {
          requested.add(name);
        }
      }
      if (requested.isEmpty) {
        debugPrint(
          'DatabaseHelper.truncateTables: nothing matched. '
          'requested=$tableNames allowed=$allowed',
        );
        throw ArgumentError('No valid tables were selected to erase.');
      }

      final List<String> selected = _orderedTruncateTargets(requested);
      final Database db = await database;
      await _setForeignKeys(db, enabled: false);
      try {
        await db.transaction((Transaction txn) async {
          Map<String, String> preservedGoogle = const <String, String>{};
          if (selected.contains(tableStationSettings)) {
            preservedGoogle = await _readGoogleIdentitySettingsOn(txn);
          }
          for (final String table in selected) {
            final int deleted = await txn.delete(table, where: '1');
            debugPrint('DatabaseHelper: DELETE FROM $table WHERE 1 → $deleted');
          }
          final List<Map<String, Object?>> seq = await txn.rawQuery(
            "SELECT 1 AS n FROM sqlite_master "
            "WHERE type = 'table' AND name = 'sqlite_sequence' LIMIT 1",
          );
          if (seq.isNotEmpty) {
            for (final String table in selected) {
              await txn.delete(
                'sqlite_sequence',
                where: 'name = ?',
                whereArgs: <Object>[table],
              );
            }
          }
          if (selected.contains(tableDieselStock)) {
            await txn.insert(tableDieselStock, <String, Object?>{
              'id': 1,
              'stock_quantity': zeroFuelText,
              'Average_rate': zeroFuelText,
              'Stock_amount': 0,
            }, conflictAlgorithm: ConflictAlgorithm.replace);
          }
          if (selected.contains(tableAppSettings)) {
            await txn.insert(tableAppSettings, <String, Object?>{
              'key': settingOwnerMasterPinHash,
              'value': PinHasher.hash(defaultOwnerMasterPin),
            }, conflictAlgorithm: ConflictAlgorithm.replace);
            await txn.insert(tableAppSettings, <String, Object?>{
              'key': settingOwnerAutoLockMinutes,
              'value': '$defaultOwnerAutoLockMinutes',
            }, conflictAlgorithm: ConflictAlgorithm.replace);
          }
          if (preservedGoogle.isNotEmpty) {
            await _writeGoogleIdentitySettingsOn(txn, preservedGoogle);
          }
        });
      } finally {
        await _setForeignKeys(db, enabled: true);
      }
      await walCheckpointTruncate();
      debugPrint('DatabaseHelper: truncated ${selected.join(', ')}');
      return selected;
    } catch (error, stack) {
      debugPrint('DatabaseHelper.truncateTables failed: $error\n$stack');
      rethrow;
    }
  }

  Future<void> _setForeignKeys(Database db, {required bool enabled}) async {
    await db.rawQuery('PRAGMA foreign_keys = ${enabled ? 'ON' : 'OFF'}');
    final List<Map<String, Object?>> rows = await db.rawQuery(
      'PRAGMA foreign_keys',
    );
    debugPrint(
      'DatabaseHelper: PRAGMA foreign_keys => $rows (wanted ${enabled ? 1 : 0})',
    );
  }

  List<String> _orderedTruncateTargets(Set<String> requested) {
    const List<String> childFirst = <String>[
      tableUnifiedUdhaarLedger,
      tableSalesTransactions,
      tablePurchases,
      tableShifts,
      tableHelpers,
      tableCustomers,
      tableOperators,
      tableDieselStock,
      tableStationSettings,
      tableAppSettings,
      tableAppSessionState,
      tableAuditLogs,
      tableCloudBackupLogs,
    ];
    final List<String> ordered = <String>[];
    for (final String table in childFirst) {
      if (requested.contains(table)) {
        ordered.add(table);
      }
    }
    for (final String table in requested) {
      if (!ordered.contains(table)) {
        ordered.add(table);
      }
    }
    return ordered;
  }

  static final RegExp _sqliteIdent = RegExp(r'^[A-Za-z_][A-Za-z0-9_]*$');

  static bool _isSafeSqliteIdent(String name) => _sqliteIdent.hasMatch(name);

  Future<bool> optimizeAndVacuum() async {
    try {
      final Database db = await database;
      await db.execute('PRAGMA optimize;');
      await db.execute('VACUUM;');
      debugPrint('DatabaseHelper: PRAGMA optimize + VACUUM completed');
      return true;
    } catch (error, stack) {
      debugPrint('DatabaseHelper.optimizeAndVacuum failed: $error\n$stack');
      return false;
    }
  }

  Future<int> countOpenShifts() async {
    try {
      final Database db = await database;
      final List<Map<String, Object?>> rows = await db.rawQuery(
        'SELECT COUNT(*) AS n FROM $tableShifts '
        'WHERE ${ShiftStatusStorage.blockingSql}',
      );
      if (rows.isEmpty) {
        return 0;
      }
      final Object? value = rows.first['n'];
      if (value is int) {
        return value;
      }
      if (value is num) {
        return value.toInt();
      }
      return int.tryParse('$value') ?? 0;
    } catch (error, stack) {
      debugPrint('DatabaseHelper.countOpenShifts failed: $error\n$stack');
      rethrow;
    }
  }

  Future<List<Map<String, Object?>>> queryOpenShifts() async {
    try {
      final Database db = await database;
      return db.rawQuery(
        '$_shiftsSelectSql WHERE ${ShiftStatusStorage.liveAliasSql} '
        'ORDER BY s.SHIFT_ID DESC',
      );
    } catch (error, stack) {
      debugPrint('DatabaseHelper.queryOpenShifts failed: $error\n$stack');
      rethrow;
    }
  }

  Future<AppSessionSnapshot> readAppSessionState() async {
    try {
      final Database db = await database;
      final List<Map<String, Object?>> rows = await db.query(
        tableAppSessionState,
        where: 'id = 1',
        limit: 1,
      );
      if (rows.isEmpty) {
        return AppSessionSnapshot.clean;
      }
      final Map<String, Object?> row = rows.first;
      return AppSessionSnapshot(
        isCleanShutdown: _asInt(row['is_clean_shutdown']) != 0,
        lastHeartbeatAt: DateTime.tryParse('${row['last_heartbeat_at'] ?? ''}'),
        uncleanExitAt: DateTime.tryParse('${row['unclean_exit_at'] ?? ''}'),
      );
    } catch (error, stack) {
      debugPrint('DatabaseHelper.readAppSessionState failed: $error\n$stack');
      return AppSessionSnapshot.clean;
    }
  }

  Future<void> markRuntimeUnclean() async {
    try {
      final Database db = await database;
      await db.update(tableAppSessionState, <String, Object?>{
        'is_clean_shutdown': 0,
        'last_heartbeat_at': DateTime.now().toIso8601String(),
      }, where: 'id = 1');
    } catch (error, stack) {
      debugPrint('DatabaseHelper.markRuntimeUnclean failed: $error\n$stack');
    }
  }

  Future<void> markCleanShutdown() async {
    try {
      final Database db = await database;
      await db.update(tableAppSessionState, <String, Object?>{
        'is_clean_shutdown': 1,
        'last_heartbeat_at': DateTime.now().toIso8601String(),
      }, where: 'id = 1');
    } catch (error, stack) {
      debugPrint('DatabaseHelper.markCleanShutdown failed: $error\n$stack');
    }
  }

  Future<void> touchSessionHeartbeat() async {
    try {
      final Database db = await database;
      await db.update(tableAppSessionState, <String, Object?>{
        'last_heartbeat_at': DateTime.now().toIso8601String(),
      }, where: 'id = 1');
    } catch (error, stack) {
      debugPrint('DatabaseHelper.touchSessionHeartbeat failed: $error\n$stack');
    }
  }

  /// On crash boot, stamp [unclean_exit_at] from the last heartbeat if empty.
  Future<AppSessionSnapshot> captureUncleanExitIfNeeded() async {
    try {
      final AppSessionSnapshot current = await readAppSessionState();
      if (current.isCleanShutdown) {
        return current;
      }
      if (current.uncleanExitAt != null) {
        return current;
      }
      final DateTime stamp = current.lastHeartbeatAt ?? DateTime.now();
      final Database db = await database;
      await db.update(tableAppSessionState, <String, Object?>{
        'unclean_exit_at': stamp.toIso8601String(),
      }, where: 'id = 1');
      return AppSessionSnapshot(
        isCleanShutdown: false,
        lastHeartbeatAt: current.lastHeartbeatAt,
        uncleanExitAt: stamp,
      );
    } catch (error, stack) {
      debugPrint(
        'DatabaseHelper.captureUncleanExitIfNeeded failed: $error\n$stack',
      );
      return readAppSessionState();
    }
  }

  Future<void> clearUncleanExitStamp() async {
    try {
      final Database db = await database;
      await db.update(tableAppSessionState, <String, Object?>{
        'unclean_exit_at': null,
      }, where: 'id = 1');
    } catch (error, stack) {
      debugPrint('DatabaseHelper.clearUncleanExitStamp failed: $error\n$stack');
    }
  }

  /// Operator on the live OPEN shift, or `SYSTEM` when the station is idle.
  Future<String> auditOperatorId() async {
    try {
      final List<Map<String, Object?>> open = await queryOpenShifts();
      if (open.isEmpty) {
        return 'SYSTEM';
      }
      final String id = '${open.first['MANAGER'] ?? ''}'.trim();
      return id.isEmpty ? 'SYSTEM' : id;
    } catch (error, stack) {
      debugPrint('DatabaseHelper.auditOperatorId failed: $error\n$stack');
      return 'SYSTEM';
    }
  }

  Future<int> insertCloudBackupLog({
    required String fileName,
    required String status,
    String? driveFileId,
    String triggerSource = 'MANUAL',
    String details = '',
    String? operatorId,
    DateTime? at,
  }) async {
    try {
      final Database db = await database;
      final String operator = (operatorId ?? await auditOperatorId()).trim();
      return db.insert(tableCloudBackupLogs, <String, Object?>{
        'timestamp': (at ?? DateTime.now()).toIso8601String(),
        'file_name': fileName.trim(),
        'drive_file_id': driveFileId?.trim(),
        'status': status.trim().toUpperCase(),
        'trigger_source': triggerSource.trim(),
        'details': details,
        'manager_ID': operator.isEmpty ? 'SYSTEM' : operator,
      });
    } catch (error, stack) {
      debugPrint('DatabaseHelper.insertCloudBackupLog failed: $error\n$stack');
      rethrow;
    }
  }

  Future<int> insertAuditLog({
    required String actionType,
    required String details,
    String? operatorId,
    DateTime? at,
    bool elevatedByOwner = false,
  }) async {
    try {
      final Database db = await database;
      final String operator = (operatorId ?? await auditOperatorId()).trim();
      return db.insert(tableAuditLogs, <String, Object?>{
        'timestamp': (at ?? DateTime.now()).toIso8601String(),
        'manager_ID': operator.isEmpty ? 'SYSTEM' : operator,
        'action_type': actionType.trim(),
        'details': details,
        'elevated_by_owner': elevatedByOwnerFlag(elevatedByOwner),
      });
    } catch (error, stack) {
      debugPrint('DatabaseHelper.insertAuditLog failed: $error\n$stack');
      rethrow;
    }
  }

  Future<int> countAuditLogs({String? actionFilter}) async {
    try {
      final Database db = await database;
      final String? filter = actionFilter?.trim();
      if (filter == null || filter.isEmpty) {
        final List<Map<String, Object?>> rows = await db.rawQuery(
          'SELECT COUNT(*) AS n FROM $tableAuditLogs',
        );
        return _countOf(rows);
      }
      final List<Map<String, Object?>> rows = await db.rawQuery(
        'SELECT COUNT(*) AS n FROM $tableAuditLogs WHERE action_type = ?',
        <Object>[filter],
      );
      return _countOf(rows);
    } catch (error, stack) {
      debugPrint('DatabaseHelper.countAuditLogs failed: $error\n$stack');
      rethrow;
    }
  }

  Future<List<Map<String, Object?>>> queryAuditLogs({
    String? actionFilter,
    int limit = 25,
    int offset = 0,
  }) async {
    try {
      final Database db = await database;
      final String? filter = actionFilter?.trim();
      final int safeLimit = limit < 1 ? 25 : limit;
      final int safeOffset = offset < 0 ? 0 : offset;
      if (filter == null || filter.isEmpty) {
        return db.query(
          tableAuditLogs,
          orderBy: 'datetime(timestamp) DESC, id DESC',
          limit: safeLimit,
          offset: safeOffset,
        );
      }
      return db.query(
        tableAuditLogs,
        where: 'action_type = ?',
        whereArgs: <Object>[filter],
        orderBy: 'datetime(timestamp) DESC, id DESC',
        limit: safeLimit,
        offset: safeOffset,
      );
    } catch (error, stack) {
      debugPrint('DatabaseHelper.queryAuditLogs failed: $error\n$stack');
      rethrow;
    }
  }

  Future<String?> readAppSetting(String key) async {
    try {
      final Database db = await database;
      final List<Map<String, Object?>> rows = await db.query(
        tableAppSettings,
        columns: const <String>['value'],
        where: 'key = ?',
        whereArgs: <Object>[key],
        limit: 1,
      );
      if (rows.isEmpty) {
        return null;
      }
      return '${rows.first['value'] ?? ''}';
    } catch (error, stack) {
      debugPrint('DatabaseHelper.readAppSetting failed: $error\n$stack');
      rethrow;
    }
  }

  Future<void> writeAppSetting(String key, String value) async {
    try {
      final Database db = await database;
      await db.insert(tableAppSettings, <String, Object?>{
        'key': key,
        'value': value,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    } catch (error, stack) {
      debugPrint('DatabaseHelper.writeAppSetting failed: $error\n$stack');
      rethrow;
    }
  }

  Future<String> readOwnerMasterPinHash() async {
    final Database db = await database;
    await _seedOwnerMasterPin(db);
    final String? stored = await readAppSetting(settingOwnerMasterPinHash);
    final String trimmed = stored?.trim() ?? '';
    if (trimmed.isNotEmpty) {
      return trimmed;
    }
    final String fallback = PinHasher.hash(defaultOwnerMasterPin);
    await writeAppSetting(settingOwnerMasterPinHash, fallback);
    return fallback;
  }

  Future<void> writeOwnerMasterPinHash(String hash) async {
    await writeAppSetting(settingOwnerMasterPinHash, hash.trim());
  }

  Future<int> readOwnerAutoLockMinutes() async {
    final Database db = await database;
    await _seedOwnerAutoLockMinutes(db);
    final String? stored = await readAppSetting(settingOwnerAutoLockMinutes);
    final int? parsed = int.tryParse(stored?.trim() ?? '');
    if (parsed != null && parsed >= 0) {
      return parsed;
    }
    await writeAppSetting(
      settingOwnerAutoLockMinutes,
      '$defaultOwnerAutoLockMinutes',
    );
    return defaultOwnerAutoLockMinutes;
  }

  Future<void> writeOwnerAutoLockMinutes(int minutes) async {
    final int safe = minutes < 0 ? defaultOwnerAutoLockMinutes : minutes;
    await writeAppSetting(settingOwnerAutoLockMinutes, '$safe');
  }

  Future<List<String>> readOwnerFingerprintFmds() async {
    final String? stored = await readAppSetting(settingOwnerFingerprintFmd);
    return OwnerFingerprintGallery.parse(stored);
  }

  Future<String?> readOwnerFingerprintFmd() async {
    final List<String> fingers = await readOwnerFingerprintFmds();
    if (fingers.isEmpty) {
      return null;
    }
    return fingers.first;
  }

  Future<bool> hasOwnerFingerprint() async {
    final List<String> fingers = await readOwnerFingerprintFmds();
    return fingers.isNotEmpty;
  }

  /// Adds one finger. Existing fingers stay enrolled.
  Future<int> addOwnerFingerprint({
    required String protectedFmd,
    String format = 'ANSI',
  }) async {
    final String blob = protectedFmd.trim();
    if (blob.isEmpty) {
      throw ArgumentError('Owner fingerprint template is empty.');
    }
    final List<String> fingers = await readOwnerFingerprintFmds();
    if (fingers.length >= OwnerFingerprintGallery.maxFingers) {
      throw StateError(
        'The owner already has ${OwnerFingerprintGallery.maxFingers} fingerprints enrolled.',
      );
    }
    fingers.add(blob);
    await writeAppSetting(
      settingOwnerFingerprintFmd,
      OwnerFingerprintGallery.encode(fingers),
    );
    await writeAppSetting(settingOwnerFingerprintFormat, format);
    await writeAppSetting(
      settingOwnerFingerprintEnrolledAt,
      DateTime.now().toIso8601String(),
    );
    return fingers.length;
  }

  Future<void> writeOwnerFingerprint({
    required String protectedFmd,
    String format = 'ANSI',
  }) {
    return addOwnerFingerprint(protectedFmd: protectedFmd, format: format);
  }

  Future<void> removeOwnerFingerprintAt(int index) async {
    final List<String> fingers = await readOwnerFingerprintFmds();
    if (index < 0 || index >= fingers.length) {
      return;
    }
    fingers.removeAt(index);
    if (fingers.isEmpty) {
      await clearOwnerFingerprint();
      return;
    }
    await writeAppSetting(
      settingOwnerFingerprintFmd,
      OwnerFingerprintGallery.encode(fingers),
    );
  }

  Future<void> clearOwnerFingerprint() async {
    await deleteAppSetting(settingOwnerFingerprintFmd);
    await deleteAppSetting(settingOwnerFingerprintFormat);
    await deleteAppSetting(settingOwnerFingerprintEnrolledAt);
  }

  Future<void> deleteAppSetting(String key) async {
    try {
      final Database db = await database;
      await db.delete(
        tableAppSettings,
        where: 'key = ?',
        whereArgs: <Object>[key],
      );
    } catch (error, stack) {
      debugPrint('DatabaseHelper.deleteAppSetting failed: $error\n$stack');
      rethrow;
    }
  }

  Future<String?> readSetting(String key) async {
    try {
      final Database db = await database;
      final List<Map<String, Object?>> rows = await db.query(
        tableStationSettings,
        columns: const <String>['value'],
        where: 'key = ?',
        whereArgs: <Object>[key],
        limit: 1,
      );
      if (rows.isEmpty) {
        return null;
      }
      return '${rows.first['value'] ?? ''}';
    } catch (error, stack) {
      debugPrint('DatabaseHelper.readSetting failed: $error\n$stack');
      rethrow;
    }
  }

  Future<void> writeSetting(String key, String value) async {
    try {
      final Database db = await database;
      await db.insert(tableStationSettings, <String, Object?>{
        'key': key,
        'value': value,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    } catch (error, stack) {
      debugPrint('DatabaseHelper.writeSetting failed: $error\n$stack');
      rethrow;
    }
  }

  Future<void> deleteSetting(String key) async {
    try {
      final Database db = await database;
      await db.delete(
        tableStationSettings,
        where: 'key = ?',
        whereArgs: <Object>[key],
      );
    } catch (error, stack) {
      debugPrint('DatabaseHelper.deleteSetting failed: $error\n$stack');
      rethrow;
    }
  }

  Future<Map<String, String>> snapshotGoogleIdentitySettings() async {
    try {
      final Database db = await database;
      return _readGoogleIdentitySettingsOn(db);
    } catch (error, stack) {
      debugPrint(
        'DatabaseHelper.snapshotGoogleIdentitySettings failed: $error\n$stack',
      );
      rethrow;
    }
  }

  Future<void> restoreGoogleIdentitySettings(Map<String, String> values) async {
    try {
      if (values.isEmpty) {
        return;
      }
      final Database db = await database;
      await _writeGoogleIdentitySettingsOn(db, values);
    } catch (error, stack) {
      debugPrint(
        'DatabaseHelper.restoreGoogleIdentitySettings failed: $error\n$stack',
      );
      rethrow;
    }
  }

  Future<Map<String, String>> _readGoogleIdentitySettingsOn(
    DatabaseExecutor executor,
  ) async {
    final List<String> keys = googleIdentitySettingKeys;
    if (keys.isEmpty) {
      return const <String, String>{};
    }
    final String placeholders = List<String>.filled(keys.length, '?').join(',');
    final List<Map<String, Object?>> rows = await executor.query(
      tableStationSettings,
      columns: const <String>['key', 'value'],
      where: 'key IN ($placeholders)',
      whereArgs: keys,
    );
    final Map<String, String> out = <String, String>{};
    for (final Map<String, Object?> row in rows) {
      final String key = '${row['key'] ?? ''}'.trim();
      final String value = '${row['value'] ?? ''}';
      if (key.isNotEmpty && value.trim().isNotEmpty) {
        out[key] = value;
      }
    }
    return out;
  }

  Future<void> _writeGoogleIdentitySettingsOn(
    DatabaseExecutor executor,
    Map<String, String> values,
  ) async {
    for (final MapEntry<String, String> entry in values.entries) {
      final String key = entry.key.trim();
      if (key.isEmpty) {
        continue;
      }
      await executor.insert(tableStationSettings, <String, Object?>{
        'key': key,
        'value': entry.value,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
  }

  Future<bool> isSqliteDatabaseFile(String path) async {
    try {
      final File file = File(path);
      if (!await file.exists()) {
        return false;
      }
      final RandomAccessFile raf = await file.open();
      try {
        final List<int> header = await raf.read(16);
        if (header.length < 16) {
          return false;
        }
        return String.fromCharCodes(header.sublist(0, 15)) == 'SQLite format 3';
      } finally {
        await raf.close();
      }
    } catch (error, stack) {
      debugPrint('DatabaseHelper.isSqliteDatabaseFile failed: $error\n$stack');
      return false;
    }
  }

  /// Closes SQLite, swaps in [backupFilePath], and reopens. Refuses when any
  /// shift is still `OPEN`.
  Future<void> restoreFromBackupFile(String backupFilePath) async {
    try {
      final bool valid = await isSqliteDatabaseFile(backupFilePath);
      if (!valid) {
        throw const FormatException(
          'Selected file is not a valid SQLite database.',
        );
      }
      final int openCount = await countOpenShifts();
      if (openCount > 0) {
        throw StateError(
          'Cannot restore while $openCount OPEN shift(s) exist. '
          'Close every live shift first.',
        );
      }
      final String dest = await databasePath;
      await close();
      await File(backupFilePath).copy(dest);
      await _deleteSidecars(dest);
      await database;
      debugPrint('DatabaseHelper: restored database from $backupFilePath');
    } catch (error, stack) {
      debugPrint('DatabaseHelper.restoreFromBackupFile failed: $error\n$stack');
      try {
        await database;
      } catch (reopenError, reopenStack) {
        debugPrint(
          'DatabaseHelper: reopen after failed restore: '
          '$reopenError\n$reopenStack',
        );
      }
      rethrow;
    }
  }

  Future<void> _deleteSidecars(String dbPath) async {
    for (final String suffix in const <String>['-wal', '-shm']) {
      final File side = File('$dbPath$suffix');
      if (await side.exists()) {
        await side.delete();
      }
    }
  }

  static Future<int> _fileByteLength(String path) async {
    final File file = File(path);
    if (!await file.exists()) {
      return 0;
    }
    return file.length();
  }

  static int _countOf(List<Map<String, Object?>> rows) {
    if (rows.isEmpty) {
      return 0;
    }
    final Object? value = rows.first['n'];
    if (value is int) {
      return value;
    }
    if (value is num) {
      return value.toInt();
    }
    return int.tryParse('$value') ?? 0;
  }

  Future<void> _upsertCustomerTxn(
    Transaction txn, {
    required String id,
    required String name,
  }) async {
    final String resolvedId = id.trim();
    final String resolvedName = name.trim();
    if (resolvedId.isEmpty || resolvedName.isEmpty) {
      throw ArgumentError('Customer id and name are required');
    }
    await txn.insert(tableCustomers, <String, Object?>{
      'customer_ID': resolvedId,
      'Customer_Name': resolvedName,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
    await txn.update(
      tableCustomers,
      <String, Object?>{'Customer_Name': resolvedName},
      where: 'customer_ID = ?',
      whereArgs: <Object>[resolvedId],
    );
  }

  Future<void> _syncUdhaarSaleForPayment(
    Transaction txn, {
    required String token,
    required String paymentMethod,
    String? creditCustomerId,
    String? creditCustomerName,
    String? creditShiftId,
    String? creditDescription,
    String? vehicleNo,
    double? saleAmount,
    double? volumeLiters,
    double? rate,
  }) async {
    final List<Map<String, Object?>> existing = await txn.query(
      tableUnifiedUdhaarLedger,
      where: "TKN = ? AND TYPE = 'SALE'",
      whereArgs: <Object>[token],
      limit: 1,
    );
    final bool wantUdhaar =
        paymentMethod.trim().toLowerCase() ==
        PaymentMethod.udhaar.label.toLowerCase();
    final String? creditId = creditCustomerId?.trim();
    if (!wantUdhaar || creditId == null || creditId.isEmpty) {
      if (existing.isNotEmpty) {
        await _deleteUnifiedSaleAndRecompute(txn, existing.first);
      }
      return;
    }
    final String paddedId = creditId.padLeft(2, '0');
    if (existing.isNotEmpty) {
      final String oldId = '${existing.first['Customer_ID'] ?? ''}'.trim();
      if (oldId.padLeft(2, '0') == paddedId) {
        return;
      }
      await _deleteUnifiedSaleAndRecompute(txn, existing.first);
    }
    final List<Map<String, Object?>> sales = await txn.query(
      tableSalesTransactions,
      columns: const <String>[
        'AMOUNT',
        'CASH_AMOUNT',
        'ACCOUNT_AMOUNT',
        'LITERS',
        'RATE',
        'VEHICLE_NO',
        'SHIFT_ID',
        'CUSTOMER_NAME',
      ],
      where: 'TOKEN = ?',
      whereArgs: <Object>[token],
      limit: 1,
    );
    if (sales.isEmpty) {
      return;
    }
    final Map<String, Object?> sale = sales.first;
    final String creditName =
        (creditCustomerName ?? sale['CUSTOMER_NAME'] as String? ?? '').trim();
    final String resolvedName = creditName.isEmpty ? creditId : creditName;
    String shiftId = (creditShiftId ?? '').trim();
    if (shiftId.isEmpty) {
      shiftId = '${sale['SHIFT_ID'] ?? ''}';
    }
    await _upsertCustomerTxn(txn, id: creditId, name: resolvedName);
    await _insertUnifiedUdhaarTxn(
      txn,
      type: 'SALE',
      shiftId: shiftId,
      customerId: creditId,
      customerName: resolvedName,
      at: DateTime.now(),
      amount: udhaarCreditRupees(
        saleAmount: saleAmount ?? _asDouble(sale['AMOUNT']),
        cashAmount: _asDouble(sale['CASH_AMOUNT']),
        accountAmount: _asDouble(sale['ACCOUNT_AMOUNT']),
      ).toDouble(),
      token: token,
      liters: volumeLiters ?? parseFuel(sale['LITERS']).toDouble(),
      rate: rate ?? parseFuel(sale['RATE']).toDouble(),
      description: creditDescription ?? '',
      vehicle: vehicleNo ?? sale['VEHICLE_NO'] as String?,
    );
  }

  Future<void> _deleteUnifiedSaleAndRecompute(
    Transaction txn,
    Map<String, Object?> saleRow,
  ) async {
    final String primaryKey = '${saleRow['PRIMARY_KEY'] ?? ''}';
    final String customerId = '${saleRow['Customer_ID'] ?? ''}'.trim();
    if (primaryKey.isEmpty) {
      return;
    }
    await txn.delete(
      tableUnifiedUdhaarLedger,
      where: 'PRIMARY_KEY = ?',
      whereArgs: <Object>[primaryKey],
    );
    if (customerId.isNotEmpty) {
      await _recomputeUnifiedRemaining(txn, customerId);
    }
  }

  Future<void> _recomputeUnifiedRemaining(
    Transaction txn,
    String customerId,
  ) async {
    final String resolvedId = customerId.trim().padLeft(2, '0');
    final List<Map<String, Object?>> rows = await txn.query(
      tableUnifiedUdhaarLedger,
      where: 'Customer_ID = ?',
      whereArgs: <Object>[resolvedId],
      orderBy: 'datetime(DATE_TIME) ASC, PRIMARY_KEY ASC',
    );
    int remaining = 0;
    int paidTotal = 0;
    for (final Map<String, Object?> row in rows) {
      final bool isSale = '${row['TYPE'] ?? ''}'.trim().toUpperCase() == 'SALE';
      final int amount = roundRupees(row['AMOUNT']);
      remaining = isSale ? remaining + amount : remaining - amount;
      final int thisPaid = isSale ? 0 : amount;
      paidTotal += thisPaid;
      final String status = remaining <= 0
          ? 'Paid'
          : (paidTotal > 0 ? 'Partially Paid' : 'Unpaid');
      await txn.update(
        tableUnifiedUdhaarLedger,
        <String, Object?>{
          'REMAINING': remaining,
          'Status': status,
          'UDHAAR': isSale ? amount : 0,
          'PAID': thisPaid,
        },
        where: 'PRIMARY_KEY = ?',
        whereArgs: <Object>['${row['PRIMARY_KEY'] ?? ''}'],
      );
    }
  }

  Future<Map<String, Object?>> _insertUnifiedUdhaarTxn(
    Transaction txn, {
    required String type,
    required String shiftId,
    required String customerId,
    required String customerName,
    required DateTime at,
    required double amount,
    String? token,
    double liters = 0,
    double rate = 0,
    String description = '',
    String? vehicle,
    String proofImagePath = '',
  }) async {
    final String resolvedType = type.trim().toUpperCase();
    final bool isSale = resolvedType == 'SALE';
    final String resolvedCustomerId = customerId.trim().padLeft(2, '0');
    final int rupees = roundRupees(amount);
    final int previous = roundRupees(
      await _latestRemainingOn(txn, resolvedCustomerId),
    );
    final int remaining = isSale ? previous + rupees : previous - rupees;
    final List<Map<String, Object?>> paidRows = await txn.rawQuery(
      'SELECT COALESCE(SUM(PAID), 0) AS paid FROM $tableUnifiedUdhaarLedger WHERE Customer_ID = ?',
      <Object>[resolvedCustomerId],
    );
    final int priorPaid = roundRupees(
      paidRows.isEmpty ? 0 : paidRows.first['paid'],
    );
    final int thisPaid = isSale ? 0 : rupees;
    final String status = remaining <= 0
        ? 'Paid'
        : (priorPaid + thisPaid > 0 ? 'Partially Paid' : 'Unpaid');
    final int serial = await _nextLedgerSerial(
      txn,
      shiftId: shiftId,
      customerId: resolvedCustomerId,
    );
    final String primaryKey =
        '${_shiftToken(shiftId)}/$resolvedCustomerId-${serial.toString().padLeft(2, '0')}';
    final String? tokenValue = token?.trim();
    final String? vehicleValue = vehicle?.trim();
    final Map<String, Object?> row = <String, Object?>{
      'PRIMARY_KEY': primaryKey,
      'TYPE': isSale ? 'SALE' : 'SETTLEMENT',
      'TKN': tokenValue == null || tokenValue.isEmpty ? null : tokenValue,
      'DATE_TIME': at.toIso8601String(),
      'Customer_name': customerName.trim(),
      'Customer_ID': resolvedCustomerId,
      'LITERS': isSale ? fuelToText(liters) : zeroFuelText,
      'RATE': isSale ? fuelToText(rate) : zeroFuelText,
      'AMOUNT': rupees,
      'DESCRIPTION': description.trim(),
      'VEHICLE': vehicleValue == null || vehicleValue.isEmpty
          ? null
          : vehicleValue,
      'UDHAAR': isSale ? rupees : 0,
      'PAID': thisPaid,
      'REMAINING': remaining,
      'Status': status,
      'PROOF_IMAGE_PATH': proofImagePath.trim().isEmpty
          ? null
          : proofImagePath.trim(),
    };
    await txn.insert(tableUnifiedUdhaarLedger, row);
    return row;
  }

  Future<int> _nextLedgerSerial(
    Transaction txn, {
    required String shiftId,
    required String customerId,
  }) async {
    final String prefix = '${_shiftToken(shiftId)}/$customerId-';
    final List<Map<String, Object?>> rows = await txn.query(
      tableUnifiedUdhaarLedger,
      columns: const <String>['PRIMARY_KEY'],
      where: 'PRIMARY_KEY LIKE ?',
      whereArgs: <Object>['$prefix%'],
    );
    int max = 0;
    for (final Map<String, Object?> row in rows) {
      final String key = '${row['PRIMARY_KEY'] ?? ''}';
      if (!key.startsWith(prefix)) {
        continue;
      }
      final int? parsed = int.tryParse(key.substring(prefix.length));
      if (parsed != null && parsed > max) {
        max = parsed;
      }
    }
    return max + 1;
  }

  Future<double> _latestRemainingOn(
    DatabaseExecutor executor,
    String customerId,
  ) async {
    final List<Map<String, Object?>> rows = await executor.query(
      tableUnifiedUdhaarLedger,
      columns: const <String>['REMAINING'],
      where: 'Customer_ID = ?',
      whereArgs: <Object>[customerId],
      orderBy: 'datetime(DATE_TIME) DESC, PRIMARY_KEY DESC',
      limit: 1,
    );
    if (rows.isEmpty) {
      return 0;
    }
    return _asDouble(rows.first['REMAINING']);
  }

  static String _shiftToken(String shiftId) {
    final String trimmed = shiftId.trim();
    if (trimmed.isEmpty) {
      return '0000';
    }
    return trimmed.replaceFirst(RegExp(r'^SHF-', caseSensitive: false), '');
  }

  Future<void> _applyPurchaseToStock(
    Transaction txn, {
    required Decimal purchaseLiters,
    required Decimal purchaseAmount,
  }) async {
    final ({Decimal quantity, Decimal averageRate, Decimal amount}) current =
        await _readDieselStock(txn);
    final Decimal nextQuantity = truncateFuel(
      current.quantity + purchaseLiters,
    );
    final Decimal nextRate = nextAverageRate(
      currentLiters: current.quantity,
      currentStockAmount: current.amount,
      purchaseLiters: purchaseLiters,
      purchaseAmount: purchaseAmount,
    );
    await _writeDieselStock(txn, quantity: nextQuantity, averageRate: nextRate);
  }

  Future<void> _applyStockDelta(Transaction txn, Decimal signedDelta) async {
    final ({Decimal quantity, Decimal averageRate, Decimal amount}) current =
        await _readDieselStock(txn);
    await _writeDieselStock(
      txn,
      quantity: truncateFuel(current.quantity + signedDelta),
      averageRate: current.averageRate,
    );
  }

  Future<void> _setStockAmount(Transaction txn, double volume) async {
    final ({Decimal quantity, Decimal averageRate, Decimal amount}) current =
        await _readDieselStock(txn);
    await _writeDieselStock(
      txn,
      quantity: parseFuel(volume),
      averageRate: current.averageRate,
    );
  }

  Future<({Decimal quantity, Decimal averageRate, Decimal amount})>
  _readDieselStock(Transaction txn) async {
    final List<Map<String, Object?>> rows = await txn.query(
      tableDieselStock,
      columns: const <String>['stock_quantity', 'Average_rate', 'Stock_amount'],
      where: 'id = ?',
      whereArgs: const <Object>[1],
      limit: 1,
    );
    if (rows.isEmpty) {
      return (
        quantity: Decimal.zero,
        averageRate: Decimal.zero,
        amount: Decimal.zero,
      );
    }
    return (
      quantity: parseFuel(rows.first['stock_quantity']),
      averageRate: parseFuel(rows.first['Average_rate']),
      amount: rupeesDecimal(rows.first['Stock_amount']),
    );
  }

  /// Writes the singleton row. `Stock_amount` is round(quantity × rate).
  Future<void> _writeDieselStock(
    Transaction txn, {
    required Decimal quantity,
    required Decimal averageRate,
  }) async {
    final Decimal qty = truncateFuel(quantity);
    final Decimal rate = truncateFuel(averageRate);
    final Map<String, Object?> values = <String, Object?>{
      'stock_quantity': fuelToText(qty),
      'Average_rate': fuelToText(rate),
      'Stock_amount': roundRupees(qty * rate),
    };
    final int changed = await txn.update(
      tableDieselStock,
      values,
      where: 'id = ?',
      whereArgs: const <Object>[1],
    );
    if (changed == 0) {
      await txn.insert(tableDieselStock, <String, Object?>{
        'id': 1,
        ...values,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
  }

  static int _invoiceNumberOf(String invNo) {
    final Match? match = RegExp(r'(\d+)$').firstMatch(invNo.trim());
    if (match == null) {
      return 0;
    }
    return int.tryParse(match.group(1) ?? '') ?? 0;
  }

  static double _asDouble(Object? value) {
    return storedNumberToDouble(value);
  }
}

/// Thrown when a purchase edit would push `diesel_stock` below zero.
class PurchaseStockOverdrawException implements Exception {
  const PurchaseStockOverdrawException();

  @override
  String toString() {
    return 'PurchaseStockOverdrawException';
  }
}

/// Thrown when a operator still holds an `OPEN` row in `shifts`.
class OperatorHasOpenShiftException implements Exception {
  const OperatorHasOpenShiftException({
    required this.operatorId,
    required this.operatorName,
    required this.shiftId,
  });

  final String operatorId;
  final String operatorName;
  final int shiftId;

  @override
  String toString() {
    return '$operatorName currently holds Shift #$shiftId. '
        'Close that shift before removing or inactivating this operator.';
  }
}

/// Thrown when SQLite FK rows (sales, purchases, closed shifts) still reference
/// the operator.
class OperatorInUseException implements Exception {
  const OperatorInUseException({required this.operatorId});

  final String operatorId;

  @override
  String toString() {
    return 'Operator $operatorId is referenced by historical station records '
        'and cannot be deleted.';
  }
}
