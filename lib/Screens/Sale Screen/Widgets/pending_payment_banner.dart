import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/dispensr_theme.dart';
import '../../../features/customer/domain/customer_models.dart';
import '../../../features/customer/presentation/customer_providers.dart';
import '../../../features/station/domain/dispenser_models.dart';
import '../../../features/station/domain/fuel_precision.dart';
import '../../../features/station/domain/money_format.dart';
import '../../../features/station/domain/sale_fulfillment.dart';
import '../../../features/station/presentation/station_providers.dart';
import 'Services/sale_tender_panel.dart';
import 'proof_capture_dialog.dart';

/// Opens the same cash / udhaar / account form used on the pump card.
///
/// The fill is already in the book. This only sets who pays and the vehicle.
Future<bool> showSetPendingPaymentDialog(
  BuildContext context,
  SaleTransaction txn,
) async {
  final bool? saved = await showDialog<bool>(
    context: context,
    builder: (BuildContext context) {
      return SetPendingPaymentDialog(txn: txn);
    },
  );
  return saved == true;
}

class PendingPaymentBanner extends ConsumerWidget {
  const PendingPaymentBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<List<SaleTransaction>> pending = ref.watch(
      pendingPaymentSalesProvider,
    );
    return pending.when(
      data: (List<SaleTransaction> rows) {
        if (rows.isEmpty) {
          return const SizedBox.shrink();
        }
        return Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Column(
            children: <Widget>[
              for (final SaleTransaction row in rows)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: _PendingPaymentCard(txn: row),
                ),
            ],
          ),
        );
      },
      loading: () => const SizedBox.shrink(),
      error: (Object error, StackTrace stack) =>
          const _PendingPaymentLoadError(),
    );
  }
}

class _PendingPaymentLoadError extends StatelessWidget {
  const _PendingPaymentLoadError();

  @override
  Widget build(BuildContext context) {
    final DispensrTokens tokens = DispensrTokens.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: tokens.bad.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(tokens.radius20),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(tokens.radius20),
            border: Border.all(color: tokens.bad.withValues(alpha: 0.55)),
          ),
          child: Text(
            'Could not load sales waiting for a payment method.',
            style: TextStyle(
              fontFamily: 'Roboto',
              fontWeight: FontWeight.w700,
              fontSize: 13,
              color: tokens.ink,
            ),
          ),
        ),
      ),
    );
  }
}

class _PendingPaymentCard extends StatelessWidget {
  const _PendingPaymentCard({required this.txn});

  final SaleTransaction txn;

  /// Lets the operator choose cash, udhaar, account, customer, and vehicle.
  Future<void> _open(BuildContext context) async {
    final bool saved = await showSetPendingPaymentDialog(context, txn);
    if (!saved || !context.mounted) {
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Payment set for ${formatTokenNo(txn.tokenNo)}')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final DispensrTokens tokens = DispensrTokens.of(context);
    return Material(
      color: tokens.warn.withValues(alpha: 0.12),
      elevation: 6,
      shadowColor: tokens.ink.withValues(alpha: 0.18),
      borderRadius: BorderRadius.circular(tokens.radius20),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(tokens.radius20),
          border: Border.all(color: tokens.warn.withValues(alpha: 0.55)),
        ),
        child: Row(
          children: <Widget>[
            Icon(Icons.hourglass_empty_rounded, color: tokens.warn, size: 22),
            const SizedBox(width: 10),
            Expanded(
              child: Wrap(
                spacing: 18,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: <Widget>[
                  _Fact(
                    label: 'Payment not chosen',
                    value: formatUnitLabel(txn.unitId),
                    tokens: tokens,
                  ),
                  _Fact(
                    label: 'Amount',
                    value: formatPkr(txn.amountPkr),
                    tokens: tokens,
                  ),
                  _Fact(
                    label: 'Liters',
                    value: formatLiters(txn.volumeLiters),
                    tokens: tokens,
                  ),
                  _Fact(
                    label: 'Time',
                    value: formatDateTime(txn.timestamp),
                    tokens: tokens,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            FilledButton(
              onPressed: () {
                unawaited(_open(context));
              },
              style: FilledButton.styleFrom(
                backgroundColor: tokens.warn,
                foregroundColor: tokens.card,
              ),
              child: const Text('Set payment'),
            ),
          ],
        ),
      ),
    );
  }
}

class _Fact extends StatelessWidget {
  const _Fact({required this.label, required this.value, required this.tokens});

  final String label;
  final String value;
  final DispensrTokens tokens;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Text(
          label,
          style: TextStyle(
            fontFamily: 'Roboto',
            fontWeight: FontWeight.w600,
            fontSize: 10,
            color: tokens.inkMuted,
          ),
        ),
        Text(
          value,
          style: TextStyle(
            fontFamily: 'Roboto',
            fontWeight: FontWeight.w700,
            fontSize: 13,
            color: tokens.ink,
          ),
        ),
      ],
    );
  }
}

class SetPendingPaymentDialog extends ConsumerStatefulWidget {
  const SetPendingPaymentDialog({super.key, required this.txn});

  final SaleTransaction txn;

  @override
  ConsumerState<SetPendingPaymentDialog> createState() =>
      _SetPendingPaymentDialogState();
}

class _SetPendingPaymentDialogState
    extends ConsumerState<SetPendingPaymentDialog> {
  final TextEditingController _customerId = TextEditingController();
  final TextEditingController _customer = TextEditingController();
  final TextEditingController _vehicle = TextEditingController();
  final TextEditingController _cashNow = TextEditingController();
  final TextEditingController _accountNow = TextEditingController();

  SaleTenderPill _pill = SaleTenderPill.cash;
  SaleAccountRail _rail = SaleAccountRail.bank;
  bool _saving = false;
  bool _syncingSplit = false;
  late String _proofPath;

  int get _saleRupees => roundRupees(widget.txn.amountPkr);

  bool get _vehicleValid => isVehicleRegistrationValid(_vehicle.text);

  CustomerProfile? _matchedCustomer() {
    final String key = normalizeCustomerIdQuery(_customerId.text);
    if (key.isEmpty) {
      return null;
    }
    return ref.read(customerIdCacheProvider)[key];
  }

  bool get _ready {
    return saleTenderReady(
      pill: _pill,
      saleRupees: _saleRupees,
      cash: readTenderRupees(_cashNow.text),
      account: readTenderRupees(_accountNow.text),
      customerMatched: _matchedCustomer() != null,
    );
  }

  PaymentMethod get _paymentMethod {
    switch (_pill) {
      case SaleTenderPill.cash:
        return PaymentMethod.cash;
      case SaleTenderPill.udhaar:
        return PaymentMethod.udhaar;
      case SaleTenderPill.account:
        return _rail == SaleAccountRail.bank
            ? PaymentMethod.bankAccount
            : PaymentMethod.easyPaisa;
    }
  }

  @override
  void initState() {
    super.initState();
    _proofPath = widget.txn.proofImagePath.trim();
    _customerId.addListener(_onCustomerIdChanged);
    _vehicle.addListener(_rebuild);
    _cashNow.addListener(_rebuild);
    _accountNow.addListener(_rebuild);
  }

  @override
  void dispose() {
    _customerId
      ..removeListener(_onCustomerIdChanged)
      ..dispose();
    _customer.dispose();
    _vehicle
      ..removeListener(_rebuild)
      ..dispose();
    _cashNow
      ..removeListener(_rebuild)
      ..dispose();
    _accountNow
      ..removeListener(_rebuild)
      ..dispose();
    super.dispose();
  }

  void _rebuild() {
    if (mounted) {
      setState(() {});
    }
  }

  void _onCustomerIdChanged() {
    final CustomerProfile? match = _matchedCustomer();
    if (match != null) {
      if (_customer.text != match.name) {
        _customer.value = TextEditingValue(
          text: match.name,
          selection: TextSelection.collapsed(offset: match.name.length),
        );
      }
    } else if (_customer.text.isNotEmpty) {
      _customer.clear();
    }
    _rebuild();
  }

  void _applyPill(SaleTenderPill next) {
    seedSaleTenderPill(
      next: next,
      saleRupees: _saleRupees,
      cash: _cashNow,
      account: _accountNow,
      setSyncing: (bool value) {
        _syncingSplit = value;
      },
    );
    _pill = next;
  }

  void _onSplitChanged(String _) {
    if (_syncingSplit) {
      _rebuild();
      return;
    }
    if (saleTenderUdhaarOverflow(
      pill: _pill,
      saleRupees: _saleRupees,
      cash: readTenderRupees(_cashNow.text),
      account: readTenderRupees(_accountNow.text),
    )) {
      setState(() {
        _pill = SaleTenderPill.account;
      });
      return;
    }
    _rebuild();
  }

  /// Opens the proof camera only when the operator asks for a picture.
  Future<void> _addProof() async {
    if (_saving) {
      return;
    }
    final SaleTransaction? withProof = await showProofCaptureDialog(
      context: context,
      txn: widget.txn.copyWith(proofImagePath: _proofPath),
    );
    if (!mounted) {
      return;
    }
    final String path = withProof?.proofImagePath.trim() ?? '';
    if (path.isEmpty) {
      return;
    }
    setState(() {
      _proofPath = path;
    });
  }

  /// Saves the chosen payment on this ticket and leaves the live pump alone.
  Future<void> _save() async {
    if (_saving || !_vehicleValid || !_ready) {
      return;
    }
    if (_pill == SaleTenderPill.udhaar && _matchedCustomer() == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter a valid customer ID')),
      );
      return;
    }
    setState(() {
      _saving = true;
    });
    final CustomerProfile? match = _matchedCustomer();
    final SaleTransaction? saved = await ref
        .read(stationControllerProvider.notifier)
        .assignParkedSalePayment(
          tokenNo: widget.txn.tokenNo,
          customerName: _pill == SaleTenderPill.udhaar
              ? (match?.name ?? '')
              : '',
          vehicleNo: persistVehicleNo(_vehicle.text),
          payment: _paymentMethod,
          customerId: _pill == SaleTenderPill.udhaar ? (match?.id ?? '') : '',
          cashNow: readTenderRupees(_cashNow.text).toDouble(),
          accountNow: readTenderRupees(_accountNow.text).toDouble(),
        );
    if (!mounted) {
      return;
    }
    if (saved == null) {
      setState(() {
        _saving = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not set the payment')),
      );
      return;
    }
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final DispensrTokens tokens = DispensrTokens.of(context);
    final bool canSave = !_saving && _vehicleValid && _ready;
    return Dialog(
      backgroundColor: tokens.card,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Text(
                  'Set payment',
                  style: TextStyle(
                    fontFamily: 'Roboto',
                    fontWeight: FontWeight.w700,
                    fontSize: 18,
                    color: tokens.ink,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '${formatUnitLabel(widget.txn.unitId)} · '
                  '${formatLiters(widget.txn.volumeLiters)} L · '
                  '${formatPkr(widget.txn.amountPkr)}',
                  style: TextStyle(
                    fontFamily: 'Roboto',
                    fontWeight: FontWeight.w500,
                    fontSize: 13,
                    color: tokens.inkMuted,
                  ),
                ),
                const SizedBox(height: 12),
                SaleTenderPanel(
                  pill: _pill,
                  rail: _rail,
                  onPill: (SaleTenderPill next) {
                    setState(() {
                      _applyPill(next);
                    });
                  },
                  onRail: (SaleAccountRail next) {
                    setState(() {
                      _rail = next;
                    });
                  },
                  customerId: _customerId,
                  customerName: _customer,
                  cash: _cashNow,
                  account: _accountNow,
                  vehicle: _vehicle,
                  saleRupees: _saleRupees,
                  onSplitChanged: _onSplitChanged,
                  showVehicleHint: !_vehicleValid,
                  enabled: !_saving,
                  footer: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      OutlinedButton(
                        onPressed: _saving ? null : _addProof,
                        child: Text(
                          _proofPath.isEmpty ? 'Add proof' : 'Proof added',
                        ),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: OutlinedButton(
                              onPressed: _saving
                                  ? null
                                  : () => Navigator.of(context).pop(false),
                              child: const Text('Cancel'),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: FilledButton(
                              onPressed: canSave ? _save : null,
                              style: FilledButton.styleFrom(
                                backgroundColor: tokens.coral,
                                foregroundColor: tokens.card,
                              ),
                              child: Text(_saving ? 'Saving' : 'Save'),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
