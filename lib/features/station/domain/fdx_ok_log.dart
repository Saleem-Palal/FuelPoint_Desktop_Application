/// One persisted FDX board OK (hardware reset) press on a dispenser unit.
class FdxOkLogEntry {
  const FdxOkLogEntry({
    required this.id,
    required this.at,
    required this.unitId,
    required this.operatorId,
    required this.operatorName,
    this.shiftId,
  });

  final int id;
  final DateTime at;
  final int unitId;
  final String operatorId;
  final String operatorName;
  final int? shiftId;

  String get shiftLabel {
    final int? id = shiftId;
    if (id == null || id <= 0) {
      return '—';
    }
    return '#$id';
  }

  static FdxOkLogEntry fromRow(Map<String, Object?> row) {
    final Object? idRaw = row['id'];
    int id = 0;
    if (idRaw is int) {
      id = idRaw;
    } else if (idRaw is num) {
      id = idRaw.toInt();
    }
    final DateTime? parsed = DateTime.tryParse('${row['DATE_TIME'] ?? ''}');
    final Object? shiftRaw = row['SHIFT_ID'];
    int? shiftId;
    if (shiftRaw is int) {
      shiftId = shiftRaw > 0 ? shiftRaw : null;
    } else if (shiftRaw is num) {
      final int v = shiftRaw.toInt();
      shiftId = v > 0 ? v : null;
    }
    final String operatorId = '${row['MANAGER_ID'] ?? ''}'.trim();
    final String name = '${row['operator_name'] ?? ''}'.trim();
    return FdxOkLogEntry(
      id: id,
      at: parsed ?? DateTime.fromMillisecondsSinceEpoch(0),
      unitId: (row['UNIT_NO'] as num?)?.toInt() ?? 0,
      operatorId: operatorId.isEmpty ? 'SYSTEM' : operatorId,
      operatorName: name.isEmpty ? operatorId : name,
      shiftId: shiftId,
    );
  }
}