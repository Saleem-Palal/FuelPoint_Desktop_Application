import 'dart:async';

import 'package:flutter/material.dart';

import '../../../../core/theme/dispensr_theme.dart';
import '../../../../core/widgets/date_range_selector.dart';
import '../../../../features/station/domain/fdx_ok_log.dart';
import '../../../../features/station/domain/money_format.dart';
import '../../../../services/database_helper.dart';

DateTimeRange todayDateRange() {
  final DateTime now = DateTime.now();
  final DateTime start = DateTime(now.year, now.month, now.day);
  final DateTime end = DateTime(now.year, now.month, now.day, 23, 59, 59, 999);
  return DateTimeRange(start: start, end: end);
}

Future<void> showFdxOkHistoryDialog(BuildContext context, {required int unitId}) {
  return showDialog<void>(
    context: context,
    builder: (BuildContext context) {
      return _FdxOkHistoryDialog(unitId: unitId);
    },
  );
}

class _FdxOkHistoryDialog extends StatefulWidget {
  const _FdxOkHistoryDialog({required this.unitId});

  final int unitId;

  @override
  State<_FdxOkHistoryDialog> createState() => _FdxOkHistoryDialogState();
}

class _FdxOkHistoryDialogState extends State<_FdxOkHistoryDialog> {
  DateTimeRange _range = todayDateRange();
  late Future<List<FdxOkLogEntry>> _load;

  @override
  void initState() {
    super.initState();
    _load = _fetch();
  }

  DateTime? get _queryStart => _range.start;

  DateTime? get _queryEnd {
    final DateTime end = _range.end;
    return DateTime(end.year, end.month, end.day, 23, 59, 59, 999);
  }

  Future<List<FdxOkLogEntry>> _fetch() {
    return DatabaseHelper.instance
        .queryFdxOkLogs(
          unitId: widget.unitId,
          rangeStart: _queryStart,
          rangeEnd: _queryEnd,
        )
        .then(
          (List<Map<String, Object?>> rows) =>
              rows.map(FdxOkLogEntry.fromRow).toList(),
        );
  }

  void _reload() {
    setState(() {
      _load = _fetch();
    });
  }

  void _onRangeChanged(DateTimeRange? picked) {
    setState(() {
      _range = picked ?? todayDateRange();
    });
    _reload();
  }

  @override
  Widget build(BuildContext context) {
    final DispensrTokens tokens = DispensrTokens.of(context);
    return AlertDialog(
      title: Text('FDX OK history — Unit ${widget.unitId}'),
      content: SizedBox(
        width: 520,
        height: 420,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Align(
              alignment: Alignment.centerLeft,
              child: DateRangeFilterButton(
                range: _range,
                emptyLabel: 'Today',
                onChanged: _onRangeChanged,
              ),
            ),
            const SizedBox(height: 10),
            Expanded(
              child: FutureBuilder<List<FdxOkLogEntry>>(
                future: _load,
                builder:
                    (
                      BuildContext context,
                      AsyncSnapshot<List<FdxOkLogEntry>> snapshot,
                    ) {
                      if (snapshot.connectionState == ConnectionState.waiting) {
                        return const Center(child: CircularProgressIndicator());
                      }
                      final List<FdxOkLogEntry> rows =
                          snapshot.data ?? const <FdxOkLogEntry>[];
                      if (rows.isEmpty) {
                        return Center(
                          child: Text(
                            'No FDX OK presses in this range.',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: tokens.inkMuted),
                          ),
                        );
                      }
                      return DecoratedBox(
                        decoration: BoxDecoration(
                          border: Border.all(color: tokens.line),
                          borderRadius: BorderRadius.circular(tokens.radius12),
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(tokens.radius12),
                          child: SingleChildScrollView(
                            child: DataTable(
                              headingRowHeight: 36,
                              dataRowMinHeight: 40,
                              dataRowMaxHeight: 48,
                              headingRowColor: WidgetStatePropertyAll<Color>(
                                tokens.canvas,
                              ),
                              headingTextStyle: TextStyle(
                                fontFamily: 'Roboto',
                                fontWeight: FontWeight.w700,
                                fontSize: 10,
                                letterSpacing: 0.8,
                                color: tokens.inkMuted,
                              ),
                              dataTextStyle: const TextStyle(
                                fontFamily: 'Roboto',
                                fontWeight: FontWeight.w500,
                                fontSize: 12,
                              ),
                              columns: const <DataColumn>[
                                DataColumn(label: Text('DATE & TIME')),
                                DataColumn(label: Text('OPERATOR')),
                                DataColumn(label: Text('SHIFT')),
                              ],
                              rows: <DataRow>[
                                for (final FdxOkLogEntry row in rows)
                                  DataRow(
                                    cells: <DataCell>[
                                      DataCell(Text(formatDateTime(row.at))),
                                      DataCell(
                                        Text(
                                          row.operatorName,
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ),
                                      DataCell(Text(row.shiftLabel)),
                                    ],
                                  ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
              ),
            ),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }
}