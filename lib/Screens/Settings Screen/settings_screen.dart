import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/decimal_display.dart';
import '../../core/constants.dart';
import '../../core/theme/dispensr_theme.dart';
import '../../core/widgets/app_screen_header.dart';
import '../../core/widgets/fuel_point_stat_card.dart';
import '../../core/widgets/release_notes_dialog.dart';
import '../../core/widgets/responsive_layout.dart';
import '../../features/access/presentation/master_pin_settings_card.dart';
import '../../features/shift/presentation/shift_providers.dart';
import '../../features/station/domain/dispenser_models.dart';
import '../../features/station/domain/money_format.dart';
import '../../features/station/domain/receipt_footer_settings.dart';
import '../../features/station/presentation/purchase_providers.dart';
import '../../features/station/presentation/station_providers.dart';
import '../../features/station/domain/intercom_audio_settings.dart';
import '../../features/station/presentation/intercom_audio_settings_provider.dart';
import '../../features/station/presentation/intercom_speaker_test.dart';
import '../../providers/operators_provider.dart';
import '../../providers/settings_provider.dart';
import '../../services/database_helper.dart';

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  Timer? _metricsClock;
  final ScrollController _pageScroll = ScrollController();

  @override
  void initState() {
    super.initState();
    _metricsClock = Timer.periodic(const Duration(seconds: 5), (_) {
      if (!mounted) {
        return;
      }
      unawaited(ref.read(settingsProvider.notifier).fetchDatabaseMetrics());
    });
  }

  @override
  void dispose() {
    _metricsClock?.cancel();
    _pageScroll.dispose();
    super.dispose();
  }

  Future<void> _exportBackup() async {
    final String? directory = await FilePicker.getDirectoryPath(
      dialogTitle: 'Export FuelPoint backup',
    );
    if (directory == null || !mounted) {
      return;
    }
    await ref.read(settingsProvider.notifier).createLocalBackup(directory);
  }

  Future<void> _restoreBackup() async {
    final int openCount = ref.read(shiftWorkspaceProvider).activeShift == null
        ? 0
        : 1;
    if (openCount > 0) {
      await _showMessageDialog(
        title: 'Open shift on duty',
        body:
            'Close the live OPEN shift before restoring a database snapshot. '
            'Restoring now would replace cash, stock, and sales mid-shift.',
      );
      return;
    }
    final PlatformFile? picked = await FilePicker.pickFile(
      dialogTitle: 'Restore FuelPoint database',
      type: FileType.custom,
      allowedExtensions: const <String>['db'],
    );
    if (picked == null || !mounted) {
      return;
    }
    final String? path = picked.path;
    if (path == null || path.isEmpty) {
      return;
    }
    final bool? confirmed = await _confirmRestore(path);
    if (confirmed != true || !mounted) {
      return;
    }
    final bool ok = await ref
        .read(settingsProvider.notifier)
        .restoreDatabase(path);
    if (!ok || !mounted) {
      return;
    }
    bumpHistoryRevision(ref.read(historyRevisionProvider.notifier));
    await ref.read(shiftWorkspaceProvider.notifier).reload();
    await ref.read(operatorsProvider.notifier).reload();
  }

  Future<void> _restoreFromGoogleDrive() async {
    final int openCount = ref.read(shiftWorkspaceProvider).activeShift == null
        ? 0
        : 1;
    if (openCount > 0) {
      await _showMessageDialog(
        title: 'Open shift on duty',
        body:
            'Close the live OPEN shift before restoring a Google Drive snapshot. '
            'Restoring now would replace cash, stock, and sales mid-shift.',
      );
      return;
    }
    if (ref.read(settingsProvider).account == null) {
      await _showMessageDialog(
        title: 'Google Drive not connected',
        body: 'Sign in to Google Drive first, then restore a cloud backup.',
      );
      return;
    }
    final List<GoogleDriveRemoteFile> files = await ref
        .read(settingsProvider.notifier)
        .listDriveDatabaseBackups();
    if (!mounted) {
      return;
    }
    if (files.isEmpty) {
      await _showMessageDialog(
        title: 'No Drive backups',
        body:
            'No .db snapshots were found in FuelPoint_Backups. '
            'Run Backup Database Now first.',
      );
      return;
    }
    final GoogleDriveRemoteFile? picked =
        await showDialog<GoogleDriveRemoteFile>(
          context: context,
          builder: (BuildContext context) {
            return _DriveBackupPickerDialog(files: files);
          },
        );
    if (picked == null || !mounted) {
      return;
    }
    final bool? confirmed = await _confirmRestore(
      'Google Drive / FuelPoint_Backups / ${picked.name}',
    );
    if (confirmed != true || !mounted) {
      return;
    }
    final bool ok = await ref
        .read(settingsProvider.notifier)
        .restoreFromGoogleDrive(picked);
    if (!ok || !mounted) {
      return;
    }
    bumpHistoryRevision(ref.read(historyRevisionProvider.notifier));
    await ref.read(stationControllerProvider.notifier).reloadPersistedData();
    await ref.read(purchaseControllerProvider).reload();
    await ref.read(shiftWorkspaceProvider.notifier).reload();
    await ref.read(operatorsProvider.notifier).reload();
  }

  Future<void> _eraseTables() async {
    final List<StationTableInfo> tables = await ref
        .read(settingsProvider.notifier)
        .listDatabaseTables();
    if (!mounted) {
      return;
    }
    if (tables.isEmpty) {
      await _showMessageDialog(
        title: 'No tables found',
        body: 'SQLite did not report any user tables to erase.',
      );
      return;
    }
    final Set<String>? selected = await showDialog<Set<String>>(
      context: context,
      builder: (BuildContext context) {
        return _EraseTablesDialog(
          tables: tables,
          hasOpenShift: ref.read(shiftWorkspaceProvider).activeShift != null,
        );
      },
    );
    if (selected == null || selected.isEmpty || !mounted) {
      return;
    }
    final bool ok = await ref
        .read(settingsProvider.notifier)
        .truncateSelectedTables(selected);
    if (!ok || !mounted) {
      return;
    }
    bumpHistoryRevision(ref.read(historyRevisionProvider.notifier));
    await ref.read(stationControllerProvider.notifier).reloadPersistedData();
    await ref.read(purchaseControllerProvider).reload();
    await ref.read(shiftWorkspaceProvider.notifier).reload();
    await ref.read(operatorsProvider.notifier).reload();
  }

  Future<bool?> _confirmRestore(String path) {
    return showDialog<bool>(
      context: context,
      builder: (BuildContext context) {
        final DispensrTokens tokens = DispensrTokens.of(context);
        return AlertDialog(
          backgroundColor: tokens.card,
          surfaceTintColor: tokens.card,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(tokens.radius20),
            side: BorderSide(color: tokens.line),
          ),
          title: Text(
            'Restore database',
            style: TextStyle(
              fontFamily: 'Roboto',
              fontWeight: FontWeight.w700,
              fontSize: 16,
              color: tokens.ink,
            ),
          ),
          content: SingleChildScrollView(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Text(
                'Replace the live station database with this snapshot?\n\n$path\n\n'
                'This cannot be undone. Confirm there are no OPEN shifts.',
                style: TextStyle(
                  fontFamily: 'Roboto',
                  fontSize: 13,
                  height: 1.4,
                  color: tokens.inkMuted,
                ),
              ),
            ),
          ),
          actions: <Widget>[
            DsPillButton(
              label: 'Cancel',
              variant: DsPillVariant.outline,
              compact: true,
              onPressed: () => Navigator.of(context).pop(false),
            ),
            DsPillButton(
              label: 'Restore',
              variant: DsPillVariant.danger,
              compact: true,
              icon: Icons.restore,
              onPressed: () => Navigator.of(context).pop(true),
            ),
          ],
        );
      },
    );
  }

  Future<void> _showMessageDialog({
    required String title,
    required String body,
  }) {
    return showDialog<void>(
      context: context,
      builder: (BuildContext context) {
        final DispensrTokens tokens = DispensrTokens.of(context);
        return AlertDialog(
          backgroundColor: tokens.card,
          surfaceTintColor: tokens.card,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(tokens.radius20),
            side: BorderSide(color: tokens.line),
          ),
          title: Text(
            title,
            style: TextStyle(
              fontFamily: 'Roboto',
              fontWeight: FontWeight.w700,
              fontSize: 16,
              color: tokens.ink,
            ),
          ),
          content: SingleChildScrollView(
            child: Text(
              body,
              style: TextStyle(
                fontFamily: 'Roboto',
                fontSize: 13,
                height: 1.4,
                color: tokens.inkMuted,
              ),
            ),
          ),
          actions: <Widget>[
            DsPillButton(
              label: 'OK',
              compact: true,
              onPressed: () => Navigator.of(context).pop(),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final DispensrTokens tokens = DispensrTokens.of(context);
    final SettingsState settings = ref.watch(settingsProvider);
    final ColorScheme colors = Theme.of(context).colorScheme;

    ref.listen<SettingsState>(settingsProvider, (
      SettingsState? previous,
      SettingsState next,
    ) {
      final String? error = next.errorMessage;
      if (error != null && error != previous?.errorMessage) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(error)));
      }
      final String? status = next.statusMessage;
      if (status != null && status != previous?.statusMessage) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(status)));
      }
    });

    return ColoredBox(
      color: tokens.canvas,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          const Padding(
            padding: EdgeInsets.fromLTRB(12, 12, 12, 0),
            child: AppScreenHeader(
              title: 'Settings',
              icon: Icons.settings_outlined,
            ),
          ),
          if (settings.busy || settings.loading || settings.backingUp)
            LinearProgressIndicator(
              minHeight: 3,
              backgroundColor: tokens.line,
              color: tokens.coral,
            )
          else
            const SizedBox(height: 3),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
              child: LayoutBuilder(
                builder: (BuildContext context, BoxConstraints constraints) {
                  final Widget drive = _DriveCard(
                    settings: settings,
                    enabled: !settings.busy,
                    onRestoreFromDrive: _restoreFromGoogleDrive,
                  );
                  final Widget sqlite = _SqliteCard(
                    settings: settings,
                    enabled: !settings.busy,
                    onExport: _exportBackup,
                    onRestore: _restoreBackup,
                    onCheckpoint: () {
                      unawaited(
                        ref
                            .read(settingsProvider.notifier)
                            .executeWalCheckpoint(),
                      );
                    },
                    onOptimize: () {
                      unawaited(
                        ref.read(settingsProvider.notifier).optimizeDatabase(),
                      );
                    },
                    onErase: _eraseTables,
                  );
                  final Widget audit = SizedBox(
                    height: constraints.maxHeight < 640
                        ? 360
                        : constraints.maxHeight * 0.42,
                    child: _AuditCard(settings: settings),
                  );
                  return ScrollConfiguration(
                    behavior: ScrollConfiguration.of(
                      context,
                    ).copyWith(scrollbars: false),
                    child: Scrollbar(
                      controller: _pageScroll,
                      child: SingleChildScrollView(
                        controller: _pageScroll,
                        primary: false,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            const MasterPinSettingsCard(),
                            const SizedBox(height: 10),
                            _SaleFloorCard(
                              settings: settings,
                              enabled: !settings.busy,
                            ),
                            const SizedBox(height: 10),
                            const _IntercomAudioCard(),
                            const SizedBox(height: 10),
                            _ReceiptFooterCard(
                              settings: settings,
                              enabled: !settings.busy,
                            ),
                            const SizedBox(height: 10),
                            drive,
                            const SizedBox(height: 10),
                            sqlite,
                            const SizedBox(height: 10),
                            audit,
                            const SizedBox(height: 10),
                            const _ReleaseNotesCard(),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
          if (settings.errorMessage != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
              child: Text(
                settings.errorMessage!,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: 'Roboto',
                  fontSize: 11,
                  color: colors.error,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _IntercomAudioCard extends ConsumerWidget {
  const _IntercomAudioCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final IntercomAudioSettings settings = ref.watch(
      intercomAudioSettingsProvider,
    );
    final DispensrTokens tokens = DispensrTokens.of(context);
    final IntercomAudioSettingsNotifier levels = ref.read(
      intercomAudioSettingsProvider.notifier,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _SectionCard(
          title: 'Pump',
          subtitle: 'Microphone, speaker, and hiss at the unit.',
          icon: Icons.campaign_outlined,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 4, 14, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                _IntercomSlider(
                  label: 'Microphone',
                  hint: 'How loud the helper is sent to the office.',
                  value: settings.pumpMicLevel,
                  tokens: tokens,
                  onChanged: levels.setPumpMicLevel,
                ),
                _IntercomSlider(
                  label: 'Speaker',
                  hint:
                      'Same as the walkie-talkie. 100 is full level on the pump speaker.',
                  value: settings.pumpVolume,
                  max: 150,
                  tokens: tokens,
                  onChanged: levels.setPumpVolume,
                ),
                _IntercomSlider(
                  label: 'Noise cut',
                  hint:
                      'Does not change the pump speaker. That speaker plays '
                      'your voice straight through.',
                  value: settings.pumpNoiseCut,
                  tokens: tokens,
                  onChanged: levels.setPumpNoiseCut,
                ),
                const _IntercomSpeakerTestPanel(),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        _SectionCard(
          title: 'Office',
          subtitle: 'Microphone, speaker, and hiss on this computer.',
          icon: Icons.headset_mic_outlined,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 4, 14, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                _IntercomSlider(
                  label: 'Microphone',
                  hint:
                      'Stored office level. Windows voice processing sets '
                      'how loud you are. The pump Speaker is the volume.',
                  value: settings.micLevel,
                  tokens: tokens,
                  onChanged: levels.setMicLevel,
                ),
                _IntercomSlider(
                  label: 'Speaker',
                  hint: 'How loud the helper is on this computer.',
                  value: settings.stationVolume,
                  tokens: tokens,
                  onChanged: levels.setStationVolume,
                ),
                _IntercomSlider(
                  label: 'Noise cut',
                  hint:
                      'Cuts hiss on this computer. Turn it up until the hiss '
                      'drops. Too high and quiet words drop out.',
                  value: settings.officeNoiseCut,
                  tokens: tokens,
                  onChanged: levels.setOfficeNoiseCut,
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _IntercomSpeakerTestPanel extends ConsumerWidget {
  const _IntercomSpeakerTestPanel();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final IntercomSpeakerTestState test = ref.watch(
      intercomSpeakerTestProvider,
    );
    final IntercomSpeakerTest player = ref.read(
      intercomSpeakerTestProvider.notifier,
    );
    final bool showUnit5 = ref.watch(
      settingsProvider.select((SettingsState settings) => settings.showUnit5),
    );
    final bool online = ref.watch(
      stationControllerProvider.select(
        (StationState station) => station.endpoint(test.unitId).connected,
      ),
    );
    final DispensrTokens tokens = DispensrTokens.of(context);
    final List<int> units = <int>[
      1,
      2,
      3,
      4,
      if (showUnit5 || test.unitId == 5) 5,
    ];
    final TextStyle label = TextStyle(
      fontFamily: 'Roboto',
      fontWeight: FontWeight.w600,
      fontSize: 13,
      color: tokens.ink,
    );
    final TextStyle hint = TextStyle(
      fontFamily: 'Roboto',
      fontSize: 11,
      color: tokens.inkMuted,
    );
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text('Speaker test', style: label),
          const SizedBox(height: 4),
          Text(
            'Choose WAV files, or a folder of them. With nothing chosen, '
            'Play sends a 6 second tone to that pump speaker.',
            style: hint,
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Text('Unit', style: label),
              const SizedBox(width: 12),
              DropdownButton<int>(
                value: test.unitId,
                items: <DropdownMenuItem<int>>[
                  for (final int unitId in units)
                    DropdownMenuItem<int>(
                      value: unitId,
                      child: Text(formatUnitLabel(unitId)),
                    ),
                ],
                onChanged: test.playing
                    ? null
                    : (int? unitId) {
                        if (unitId != null) {
                          player.selectUnit(unitId);
                        }
                      },
              ),
            ],
          ),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: <Widget>[
              OutlinedButton(
                onPressed: test.playing ? null : () => player.pickFiles(),
                child: const Text('Choose files'),
              ),
              OutlinedButton(
                onPressed: test.playing ? null : () => player.pickDirectory(),
                child: const Text('Choose folder'),
              ),
              if (test.files.isNotEmpty)
                TextButton(
                  onPressed: test.playing ? null : player.clearFiles,
                  child: const Text('Clear'),
                ),
            ],
          ),
          if (test.files.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                test.files.map(_speakerFileName).join(', '),
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: hint,
              ),
            ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: test.playing
                ? OutlinedButton(
                    onPressed: player.stop,
                    child: const Text('Stop'),
                  )
                : FilledButton(
                    onPressed: online ? () => player.play() : null,
                    style: FilledButton.styleFrom(
                      backgroundColor: tokens.coralPressed,
                      foregroundColor: tokens.card,
                    ),
                    child: const Text('Play'),
                  ),
          ),
          const SizedBox(height: 6),
          Text(
            online ? test.status : 'Unit ${test.unitId} is offline.',
            style: hint,
          ),
        ],
      ),
    );
  }
}

String _speakerFileName(String path) {
  final String normalized = path.replaceAll('\\', '/');
  final int slash = normalized.lastIndexOf('/');
  return slash < 0 ? normalized : normalized.substring(slash + 1);
}

class _IntercomSlider extends StatelessWidget {
  const _IntercomSlider({
    required this.label,
    required this.hint,
    required this.value,
    required this.tokens,
    required this.onChanged,
    this.max = 100,
  });

  final String label;
  final String hint;
  final int value;
  final int max;
  final DispensrTokens tokens;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(
                    fontFamily: 'Roboto',
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                    color: tokens.ink,
                  ),
                ),
              ),
              Text(
                '$value',
                style: TextStyle(
                  fontFamily: 'Roboto',
                  fontWeight: FontWeight.w700,
                  fontSize: 13,
                  color: tokens.ink,
                ),
              ),
            ],
          ),
          Slider(
            value: value.clamp(0, max).toDouble(),
            min: 0,
            max: max.toDouble(),
            divisions: max ~/ 5,
            activeColor: tokens.coralPressed,
            label: '$value',
            onChanged: (double next) => onChanged(next.round()),
          ),
          Text(
            hint,
            style: TextStyle(
              fontFamily: 'Roboto',
              fontSize: 11,
              color: tokens.inkMuted,
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionCard extends StatelessWidget {
  const _SectionCard({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.child,
    this.trailing,
    this.fillHeight = false,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final Widget child;
  final Widget? trailing;
  final bool fillHeight;

  @override
  Widget build(BuildContext context) {
    final DispensrTokens tokens = DispensrTokens.of(context);
    final Widget card = Container(
      decoration: BoxDecoration(
        color: tokens.card,
        borderRadius: BorderRadius.circular(tokens.radius20),
        border: Border.all(color: tokens.line),
        boxShadow: tokens.cardShadow,
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: fillHeight ? MainAxisSize.max : MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
            child: Row(
              children: <Widget>[
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: tokens.coral.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(tokens.radius12),
                  ),
                  child: Icon(icon, size: 18, color: tokens.coralPressed),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: 'Roboto',
                          fontWeight: FontWeight.w700,
                          fontSize: 14,
                          color: tokens.ink,
                        ),
                      ),
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: 'Roboto',
                          fontWeight: FontWeight.w500,
                          fontSize: 11,
                          color: tokens.inkMuted,
                        ),
                      ),
                    ],
                  ),
                ),
                if (trailing != null) ...<Widget>[
                  const SizedBox(width: 8),
                  Flexible(
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: trailing,
                    ),
                  ),
                ],
              ],
            ),
          ),
          Divider(height: 1, color: tokens.line),
          if (fillHeight) Expanded(child: child) else child,
        ],
      ),
    );
    return fillHeight ? SizedBox.expand(child: card) : card;
  }
}

class _ReleaseNotesCard extends StatelessWidget {
  const _ReleaseNotesCard();

  @override
  Widget build(BuildContext context) {
    return _SectionCard(
      title: 'Release notes',
      subtitle: 'FuelPoint Station OS ${AppBrand.versionLabel}',
      icon: Icons.new_releases_outlined,
      child: const Padding(
        padding: EdgeInsets.fromLTRB(14, 12, 14, 14),
        child: ReleaseNotesList(
          dense: true,
          visibleLineCount: ReleaseNotesList.settingsVisibleLines,
        ),
      ),
    );
  }
}

class _SaleFloorCard extends ConsumerStatefulWidget {
  const _SaleFloorCard({required this.settings, required this.enabled});

  final SettingsState settings;
  final bool enabled;

  @override
  ConsumerState<_SaleFloorCard> createState() => _SaleFloorCardState();
}

class _SaleFloorCardState extends ConsumerState<_SaleFloorCard> {
  static final FilteringTextInputFormatter _litersFormatter =
      FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,2}'));

  late final TextEditingController _threshold;
  late final FocusNode _thresholdFocus;

  SettingsState get settings => widget.settings;

  @override
  void initState() {
    super.initState();
    _threshold = TextEditingController(text: _thresholdLabel(settings));
    _thresholdFocus = FocusNode();
    _thresholdFocus.addListener(_onThresholdFocus);
  }

  @override
  void didUpdateWidget(covariant _SaleFloorCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (settings.lowStockThresholdLiters ==
        oldWidget.settings.lowStockThresholdLiters) {
      return;
    }
    final String next = _thresholdLabel(settings);
    if (_threshold.text != next) {
      _threshold.text = next;
    }
  }

  @override
  void dispose() {
    _thresholdFocus
      ..removeListener(_onThresholdFocus)
      ..dispose();
    _threshold.dispose();
    super.dispose();
  }

  void _onThresholdFocus() {
    if (!_thresholdFocus.hasFocus) {
      unawaited(_saveThreshold());
    }
  }

  String _thresholdLabel(SettingsState value) {
    if (value.lowStockThresholdLiters <= 0) {
      return '';
    }
    return truncateToDecimalPlaces(value.lowStockThresholdLiters, 2);
  }

  Future<void> _saveThreshold() async {
    final String raw = _threshold.text.trim().replaceAll(',', '');
    final double parsed = raw.isEmpty
        ? 0
        : (double.tryParse(raw) ?? settings.lowStockThresholdLiters);
    await ref
        .read(settingsProvider.notifier)
        .setLowStockThresholdLiters(parsed);
    if (!mounted) {
      return;
    }
    final String next = _thresholdLabel(ref.read(settingsProvider));
    if (_threshold.text != next) {
      _threshold.text = next;
    }
  }

  @override
  Widget build(BuildContext context) {
    final DispensrTokens tokens = DispensrTokens.of(context);
    return _SectionCard(
      title: 'Sale floor',
      subtitle: 'Dispenser cards and diesel tank alert.',
      icon: Icons.local_gas_station_outlined,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 8, 14, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              value: settings.showUnit5,
              activeThumbColor: tokens.good,
              onChanged: widget.enabled
                  ? (bool value) {
                      unawaited(
                        ref.read(settingsProvider.notifier).setShowUnit5(value),
                      );
                      if (!value &&
                          ref.read(selectedDispenserIndexProvider) ==
                              kOptionalDispenserUnitId) {
                        ref
                                .read(selectedDispenserIndexProvider.notifier)
                                .state =
                            1;
                      }
                    }
                  : null,
              title: Text(
                'Show Unit 5',
                style: TextStyle(
                  fontFamily: 'Roboto',
                  fontWeight: FontWeight.w600,
                  fontSize: 13,
                  color: tokens.ink,
                ),
              ),
              subtitle: Text(
                'Hidden by default. Turn on when a fifth dispenser is in service. '
                'The other units expand to fill the row when this is off.',
                style: TextStyle(
                  fontFamily: 'Roboto',
                  fontSize: 11,
                  color: tokens.inkMuted,
                ),
              ),
            ),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              value: settings.showManualKeypadUnlock,
              activeThumbColor: tokens.good,
              onChanged: widget.enabled
                  ? (bool value) {
                      unawaited(
                        ref
                            .read(settingsProvider.notifier)
                            .setShowManualKeypadUnlock(value),
                      );
                    }
                  : null,
              title: Text(
                'Show manual keypad unlock',
                style: TextStyle(
                  fontFamily: 'Roboto',
                  fontWeight: FontWeight.w600,
                  fontSize: 13,
                  color: tokens.ink,
                ),
              ),
              subtitle: Text(
                'Hidden by default. When on, Dispenser Monitor shows Unlock '
                'Keypad on each unit and Global Keypad Unlock. Unlock holds '
                'for 5 seconds, then auto-locks.',
                style: TextStyle(
                  fontFamily: 'Roboto',
                  fontSize: 11,
                  color: tokens.inkMuted,
                ),
              ),
            ),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              value: settings.showReceiptPreview,
              activeThumbColor: tokens.good,
              onChanged: widget.enabled
                  ? (bool value) {
                      unawaited(
                        ref
                            .read(settingsProvider.notifier)
                            .setShowReceiptPreview(value),
                      );
                    }
                  : null,
              title: Text(
                'Show receipt preview',
                style: TextStyle(
                  fontFamily: 'Roboto',
                  fontWeight: FontWeight.w600,
                  fontSize: 13,
                  color: tokens.ink,
                ),
              ),
              subtitle: Text(
                'Off by default. When on, Print shows a receipt preview '
                'for unit slips, pending account, second copy, edited copy, '
                'and Udhaar settlement. When off, those jobs go straight '
                'to the printer, and account proof capture hides the '
                'print preview pane.',
                style: TextStyle(
                  fontFamily: 'Roboto',
                  fontSize: 11,
                  color: tokens.inkMuted,
                ),
              ),
            ),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              value: settings.showRecentSaleEdit,
              activeThumbColor: tokens.good,
              onChanged: widget.enabled
                  ? (bool value) {
                      unawaited(
                        ref
                            .read(settingsProvider.notifier)
                            .setShowRecentSaleEdit(value),
                      );
                    }
                  : null,
              title: Text(
                'Show edit on Recent Transactions',
                style: TextStyle(
                  fontFamily: 'Roboto',
                  fontWeight: FontWeight.w600,
                  fontSize: 13,
                  color: tokens.ink,
                ),
              ),
              subtitle: Text(
                'Off by default. When on, the Sale screen table can edit a row.',
                style: TextStyle(
                  fontFamily: 'Roboto',
                  fontSize: 11,
                  color: tokens.inkMuted,
                ),
              ),
            ),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              value: settings.showShiftPeekKpis,
              activeThumbColor: tokens.good,
              onChanged: widget.enabled
                  ? (bool value) {
                      unawaited(
                        ref
                            .read(settingsProvider.notifier)
                            .setShowShiftPeekKpis(value),
                      );
                    }
                  : null,
              title: Text(
                'Show shift volume and amount cards',
                style: TextStyle(
                  fontFamily: 'Roboto',
                  fontWeight: FontWeight.w600,
                  fontSize: 13,
                  color: tokens.ink,
                ),
              ),
              subtitle: Text(
                'On by default. When off, the Sale screen hides Current Shift '
                'Total Volume Dispensed and Total Amount. Direct Sale stays '
                'in the Sale Screen header.',
                style: TextStyle(
                  fontFamily: 'Roboto',
                  fontSize: 11,
                  color: tokens.inkMuted,
                ),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Low stock alert',
              style: TextStyle(
                fontFamily: 'Roboto',
                fontWeight: FontWeight.w600,
                fontSize: 13,
                color: tokens.ink,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Warn after every sale when remaining diesel liters fall below this '
              'amount. Leave empty or 0 to turn the alert off.',
              style: TextStyle(
                fontFamily: 'Roboto',
                fontSize: 11,
                color: tokens.inkMuted,
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _threshold,
              focusNode: _thresholdFocus,
              enabled: widget.enabled,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              inputFormatters: <TextInputFormatter>[_litersFormatter],
              style: const TextStyle(fontFamily: 'Roboto', fontSize: 13),
              onEditingComplete: () {
                unawaited(_saveThreshold());
                FocusScope.of(context).unfocus();
              },
              onSubmitted: (_) {
                unawaited(_saveThreshold());
              },
              decoration: InputDecoration(
                labelText: 'Diesel tank threshold (Ltr)',
                hintText: '0 = off',
                suffixText: 'Ltr',
                isDense: true,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ReceiptFooterCard extends ConsumerWidget {
  const _ReceiptFooterCard({required this.settings, required this.enabled});

  final SettingsState settings;
  final bool enabled;

  Future<void> _openEditor(BuildContext context, WidgetRef ref) async {
    final ReceiptFooterSettings? next = await showDialog<ReceiptFooterSettings>(
      context: context,
      barrierDismissible: false,
      builder: (BuildContext context) {
        return _EditReceiptFooterDialog(initial: settings.receiptFooter);
      },
    );
    if (next == null) {
      return;
    }
    await ref.read(settingsProvider.notifier).setReceiptFooter(next);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final DispensrTokens tokens = DispensrTokens.of(context);
    final int lineCount = settings.receiptFooter.lines.length;
    return _SectionCard(
      title: 'Receipt footer',
      subtitle: 'Urdu text under the dashed line on every slip.',
      icon: Icons.receipt_long_outlined,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 8, 14, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(
              lineCount == 0
                  ? 'No footer lines yet.'
                  : '$lineCount line${lineCount == 1 ? '' : 's'} · '
                        'font ${settings.receiptFooter.fontSize.toStringAsFixed(0)} · '
                        'spacing ${settings.receiptFooter.lineHeight.toStringAsFixed(2)}',
              style: TextStyle(
                fontFamily: 'Roboto',
                fontSize: 11,
                color: tokens.inkMuted,
              ),
            ),
            const SizedBox(height: 10),
            Align(
              alignment: Alignment.centerLeft,
              child: DsPillButton(
                label: 'Edit receipt',
                icon: Icons.edit_outlined,
                compact: true,
                onPressed: enabled
                    ? () {
                        unawaited(_openEditor(context, ref));
                      }
                    : null,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _EditReceiptFooterDialog extends StatefulWidget {
  const _EditReceiptFooterDialog({required this.initial});

  final ReceiptFooterSettings initial;

  @override
  State<_EditReceiptFooterDialog> createState() =>
      _EditReceiptFooterDialogState();
}

class _EditReceiptFooterDialogState extends State<_EditReceiptFooterDialog> {
  late final TextEditingController _text;
  late double _fontSize;
  late double _lineHeight;

  @override
  void initState() {
    super.initState();
    _fontSize = widget.initial.fontSize;
    _lineHeight = widget.initial.lineHeight;
    _text = TextEditingController(text: widget.initial.encodedText);
    _text.addListener(_onTextChanged);
  }

  @override
  void dispose() {
    _text
      ..removeListener(_onTextChanged)
      ..dispose();
    super.dispose();
  }

  void _onTextChanged() {
    setState(() {});
  }

  ReceiptFooterSettings _draft() {
    return ReceiptFooterSettings(
      lines: ReceiptFooterSettings.sanitizeLines(_text.text.split('\n')),
      fontSize: _fontSize,
      lineHeight: _lineHeight,
    );
  }

  void _reset() {
    setState(() {
      _fontSize = ReceiptFooterSettings.defaultFontSize;
      _lineHeight = ReceiptFooterSettings.defaultLineHeight;
      _text.text = ReceiptFooterSettings.defaults.encodedText;
    });
  }

  @override
  Widget build(BuildContext context) {
    final DispensrTokens tokens = DispensrTokens.of(context);
    final int lineCount = _text.text
        .split('\n')
        .where((String line) => line.trim().isNotEmpty)
        .length;
    return AlertDialog(
      backgroundColor: tokens.card,
      surfaceTintColor: tokens.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(tokens.radius20),
        side: BorderSide(color: tokens.line),
      ),
      title: Text(
        'Edit receipt footer',
        style: TextStyle(
          fontFamily: 'Roboto',
          fontWeight: FontWeight.w700,
          fontSize: 16,
          color: tokens.ink,
        ),
      ),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Text(
                'The slip grows downward with more lines. '
                'Each line is capped at ${ReceiptFooterSettings.maxCharsPerLine} '
                'characters so nothing spills sideways.',
                style: TextStyle(
                  fontFamily: 'Roboto',
                  fontSize: 11,
                  color: tokens.inkMuted,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _text,
                minLines: 6,
                maxLines: null,
                keyboardType: TextInputType.multiline,
                textDirection: TextDirection.rtl,
                textAlign: TextAlign.right,
                inputFormatters: const <TextInputFormatter>[
                  ReceiptFooterInputFormatter(),
                ],
                style: TextStyle(
                  fontFamily: 'NotoNastaliqUrdu',
                  fontSize: _fontSize,
                  height: _lineHeight,
                  color: tokens.ink,
                ),
                decoration: InputDecoration(
                  isDense: true,
                  alignLabelWithHint: true,
                  labelText: 'Footer text',
                  helperText:
                      '$lineCount line${lineCount == 1 ? '' : 's'} · '
                      '${ReceiptFooterSettings.maxCharsPerLine} characters per line',
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Font size  ${_fontSize.toStringAsFixed(0)}',
                style: TextStyle(
                  fontFamily: 'Roboto',
                  fontWeight: FontWeight.w600,
                  fontSize: 13,
                  color: tokens.ink,
                ),
              ),
              Slider(
                value: _fontSize.clamp(
                  ReceiptFooterSettings.minFontSize,
                  ReceiptFooterSettings.maxFontSize,
                ),
                min: ReceiptFooterSettings.minFontSize,
                max: ReceiptFooterSettings.maxFontSize,
                divisions:
                    (ReceiptFooterSettings.maxFontSize -
                            ReceiptFooterSettings.minFontSize)
                        .round(),
                label: _fontSize.toStringAsFixed(0),
                onChanged: (double value) {
                  setState(() {
                    _fontSize = value;
                  });
                },
              ),
              Text(
                'Line spacing  ${_lineHeight.toStringAsFixed(2)}',
                style: TextStyle(
                  fontFamily: 'Roboto',
                  fontWeight: FontWeight.w600,
                  fontSize: 13,
                  color: tokens.ink,
                ),
              ),
              Slider(
                value: _lineHeight.clamp(
                  ReceiptFooterSettings.minLineHeight,
                  ReceiptFooterSettings.maxLineHeight,
                ),
                min: ReceiptFooterSettings.minLineHeight,
                max: ReceiptFooterSettings.maxLineHeight,
                divisions: 6,
                label: _lineHeight.toStringAsFixed(2),
                onChanged: (double value) {
                  setState(() {
                    _lineHeight = value;
                  });
                },
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: _reset,
                  child: const Text('Reset to default footer'),
                ),
              ),
            ],
          ),
        ),
      ),
      actions: <Widget>[
        DsPillButton(
          label: 'Cancel',
          variant: DsPillVariant.outline,
          compact: true,
          onPressed: () => Navigator.of(context).pop(),
        ),
        DsPillButton(
          label: 'Save',
          compact: true,
          icon: Icons.check,
          onPressed: () => Navigator.of(context).pop(_draft()),
        ),
      ],
    );
  }
}

class _DriveCard extends ConsumerStatefulWidget {
  const _DriveCard({
    required this.settings,
    required this.enabled,
    required this.onRestoreFromDrive,
  });

  final SettingsState settings;
  final bool enabled;
  final VoidCallback onRestoreFromDrive;

  @override
  ConsumerState<_DriveCard> createState() => _DriveCardState();
}

class _DriveCardState extends ConsumerState<_DriveCard> {
  late final TextEditingController _clientId;
  late final TextEditingController _clientSecret;
  bool _showClientId = false;
  bool _showSecret = false;

  SettingsState get settings => widget.settings;

  bool get _actionsEnabled => widget.enabled && !settings.backingUp;

  @override
  void initState() {
    super.initState();
    _clientId = TextEditingController(text: settings.oauthClientId);
    _clientSecret = TextEditingController();
  }

  @override
  void didUpdateWidget(covariant _DriveCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (settings.oauthClientId != oldWidget.settings.oauthClientId &&
        _clientId.text != settings.oauthClientId) {
      _clientId.text = settings.oauthClientId;
    }
  }

  @override
  void dispose() {
    _clientId.dispose();
    _clientSecret.dispose();
    super.dispose();
  }

  Future<void> _saveCredentials(SettingsNotifier notifier) async {
    await notifier.saveOauthCredentials(
      clientId: _clientId.text,
      clientSecret: _clientSecret.text,
    );
    if (!mounted) {
      return;
    }
    if (ref.read(settingsProvider).hasOauthSecret) {
      _clientSecret.clear();
    }
  }

  @override
  Widget build(BuildContext context) {
    final DispensrTokens tokens = DispensrTokens.of(context);
    final ColorScheme colors = Theme.of(context).colorScheme;
    final GoogleDriveAccount? account = settings.account;
    final bool connected = account != null;
    final SettingsNotifier notifier = ref.read(settingsProvider.notifier);
    final String email = account?.email ?? '';
    final String displayName = (account?.displayName ?? '').trim();
    final String statusLabel = connected
        ? 'Connected as $email'
        : 'Not Connected';
    final DateTime? lastBackupAt = settings.lastBackupAt;
    final String lastFile = (settings.lastBackupFileName ?? '').trim();

    return _SectionCard(
      title: 'Google Drive Sync & Cloud Storage',
      subtitle:
          'OAuth loopback sign-in, FuelPoint_Backups folder, and shift reports',
      icon: Icons.cloud_sync_outlined,
      trailing: DsStatusPill(
        label: connected ? 'Connected' : 'Not Connected',
        foreground: connected ? tokens.good : tokens.inkMuted,
        background: connected
            ? tokens.good.withValues(alpha: 0.12)
            : tokens.line.withValues(alpha: 0.6),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: connected
                    ? tokens.good.withValues(alpha: 0.08)
                    : tokens.canvas,
                borderRadius: BorderRadius.circular(tokens.radius12),
                border: Border.all(
                  color: connected
                      ? tokens.good.withValues(alpha: 0.35)
                      : tokens.line,
                ),
              ),
              child: Row(
                children: <Widget>[
                  _AccountAvatar(account: account),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          connected
                              ? (displayName.isEmpty ? email : displayName)
                              : 'No Google account connected',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: 'Roboto',
                            fontWeight: FontWeight.w700,
                            fontSize: 15,
                            color: tokens.ink,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          statusLabel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: 'Roboto',
                            fontSize: 12,
                            color: connected ? tokens.good : tokens.inkMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            Text(
              'OAUTH CONFIGURATION',
              style: TextStyle(
                fontFamily: 'Roboto',
                fontWeight: FontWeight.w700,
                fontSize: 9,
                letterSpacing: 0.8,
                color: colors.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Paste a Google Cloud Desktop client. Credentials stay in local '
              'station settings — never in the app installer.',
              style: TextStyle(
                fontFamily: 'Roboto',
                fontSize: 11,
                height: 1.35,
                color: tokens.inkMuted,
              ),
            ),
            const SizedBox(height: 10),
            _SecretField(
              controller: _clientId,
              label: 'Client ID',
              hint: 'xxxxx.apps.googleusercontent.com',
              obscure: !_showClientId,
              enabled: _actionsEnabled,
              onToggle: () {
                setState(() {
                  _showClientId = !_showClientId;
                });
              },
            ),
            const SizedBox(height: 8),
            _SecretField(
              controller: _clientSecret,
              label: 'Client Secret',
              hint: settings.hasOauthSecret
                  ? 'Saved on this station — enter a new secret to replace'
                  : 'GOCSPX-…',
              obscure: !_showSecret,
              enabled: _actionsEnabled,
              onToggle: () {
                setState(() {
                  _showSecret = !_showSecret;
                });
              },
            ),
            const SizedBox(height: 10),
            Align(
              alignment: Alignment.centerLeft,
              child: DsPillButton(
                label: 'Save Credentials',
                icon: Icons.save_outlined,
                variant: DsPillVariant.ink,
                onPressed: _actionsEnabled
                    ? () {
                        unawaited(_saveCredentials(notifier));
                      }
                    : null,
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: <Widget>[
                DsPillButton(
                  label: 'OAuth Sign In',
                  icon: Icons.login,
                  variant: DsPillVariant.ink,
                  onPressed: _actionsEnabled && settings.oauthConfigured
                      ? () {
                          unawaited(notifier.authenticateGoogleDrive());
                        }
                      : null,
                ),
                if (connected)
                  DsPillButton(
                    label: 'Disconnect / Sign Out',
                    icon: Icons.logout,
                    variant: DsPillVariant.outline,
                    onPressed: _actionsEnabled
                        ? () {
                            unawaited(notifier.signOutGoogleDrive());
                          }
                        : null,
                  ),
                DsPillButton(
                  label: settings.backingUp
                      ? 'Uploading…'
                      : 'Backup Database Now',
                  icon: Icons.cloud_upload_outlined,
                  onPressed: _actionsEnabled
                      ? () {
                          unawaited(notifier.uploadBackupToGoogleDrive());
                        }
                      : null,
                ),
                DsPillButton(
                  label: 'Restore from Google Drive',
                  icon: Icons.cloud_download_outlined,
                  variant: DsPillVariant.danger,
                  onPressed: _actionsEnabled && connected
                      ? widget.onRestoreFromDrive
                      : null,
                ),
                if (settings.backingUp)
                  SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.2,
                      color: tokens.coral,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Divider(color: tokens.line),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              value: settings.autoBackupOnShiftClose,
              activeThumbColor: tokens.good,
              onChanged: _actionsEnabled
                  ? (bool value) {
                      unawaited(notifier.setAutoBackupOnShiftClose(value));
                    }
                  : null,
              title: Text(
                'Auto-Backup on Shift Close',
                style: TextStyle(
                  fontFamily: 'Roboto',
                  fontWeight: FontWeight.w600,
                  fontSize: 13,
                  color: tokens.ink,
                ),
              ),
              subtitle: Text(
                'Uploads a timestamped snapshot and today’s shift reports after tally.',
                style: TextStyle(
                  fontFamily: 'Roboto',
                  fontSize: 11,
                  color: tokens.inkMuted,
                ),
              ),
            ),
            const SizedBox(height: 4),
            DropdownButtonFormField<int>(
              key: ValueKey<int>(settings.autoBackupIntervalHours),
              initialValue: settings.autoBackupIntervalHours,
              isDense: true,
              decoration: const InputDecoration(
                labelText: 'Periodic Auto-Backup Interval',
              ),
              items: <DropdownMenuItem<int>>[
                for (final int hours in BackupIntervalHours.choices)
                  DropdownMenuItem<int>(
                    value: hours,
                    child: Text(BackupIntervalHours.label(hours)),
                  ),
              ],
              onChanged: _actionsEnabled
                  ? (int? value) {
                      if (value == null) {
                        return;
                      }
                      unawaited(notifier.setAutoBackupIntervalHours(value));
                    }
                  : null,
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: tokens.canvas,
                borderRadius: BorderRadius.circular(tokens.radius12),
                border: Border.all(color: tokens.line),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  _BackupMetaRow(
                    label: 'Last Successful Backup',
                    value: lastBackupAt == null
                        ? 'Never'
                        : formatDateTime(lastBackupAt),
                  ),
                  const SizedBox(height: 8),
                  _BackupMetaRow(
                    label: 'Last Uploaded File',
                    value: lastFile.isEmpty ? '—' : lastFile,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SecretField extends StatelessWidget {
  const _SecretField({
    required this.controller,
    required this.label,
    required this.hint,
    required this.obscure,
    required this.enabled,
    required this.onToggle,
  });

  final TextEditingController controller;
  final String label;
  final String hint;
  final bool obscure;
  final bool enabled;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      enabled: enabled,
      obscureText: obscure,
      enableSuggestions: false,
      autocorrect: false,
      keyboardType: TextInputType.visiblePassword,
      style: const TextStyle(fontFamily: 'Roboto', fontSize: 13),
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        suffixIcon: IconButton(
          tooltip: obscure ? 'Show' : 'Hide',
          onPressed: onToggle,
          icon: Icon(
            obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined,
          ),
        ),
      ),
    );
  }
}

class _BackupMetaRow extends StatelessWidget {
  const _BackupMetaRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final DispensrTokens tokens = DispensrTokens.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          label,
          style: TextStyle(
            fontFamily: 'Roboto',
            fontWeight: FontWeight.w700,
            fontSize: 10,
            letterSpacing: 0.4,
            color: tokens.inkMuted,
          ),
        ),
        const SizedBox(height: 2),
        SelectableText(
          value,
          style: TextStyle(
            fontFamily: 'Roboto',
            fontWeight: FontWeight.w600,
            fontSize: 13,
            color: tokens.ink,
          ),
        ),
      ],
    );
  }
}

class _AccountAvatar extends StatelessWidget {
  const _AccountAvatar({required this.account});

  final GoogleDriveAccount? account;

  @override
  Widget build(BuildContext context) {
    final DispensrTokens tokens = DispensrTokens.of(context);
    final String? photo = account?.photoUrl;
    return CircleAvatar(
      radius: 26,
      backgroundColor: tokens.coral.withValues(alpha: 0.18),
      foregroundColor: tokens.coralPressed,
      backgroundImage: photo == null || photo.isEmpty
          ? null
          : NetworkImage(photo),
      child: photo == null || photo.isEmpty
          ? Text(
              account?.initials ?? 'G',
              style: const TextStyle(
                fontFamily: 'Roboto',
                fontWeight: FontWeight.w700,
                fontSize: 16,
              ),
            )
          : null,
    );
  }
}

class _SqliteCard extends StatelessWidget {
  const _SqliteCard({
    required this.settings,
    required this.enabled,
    required this.onExport,
    required this.onRestore,
    required this.onCheckpoint,
    required this.onOptimize,
    required this.onErase,
  });

  final SettingsState settings;
  final bool enabled;
  final VoidCallback onExport;
  final VoidCallback onRestore;
  final VoidCallback onCheckpoint;
  final VoidCallback onOptimize;
  final VoidCallback onErase;

  @override
  Widget build(BuildContext context) {
    final DispensrTokens tokens = DispensrTokens.of(context);
    final DatabaseMetrics? metrics = settings.metrics;
    final ColorScheme colors = Theme.of(context).colorScheme;

    return _SectionCard(
      title: 'Local SQLite Health',
      subtitle: 'WAL checkpoints, vacuum, USB backup, restore and erase',
      icon: Icons.storage_outlined,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(
              'DATABASE PATH',
              style: TextStyle(
                fontFamily: 'Roboto',
                fontWeight: FontWeight.w700,
                fontSize: 9,
                letterSpacing: 0.8,
                color: colors.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 4),
            SelectableText(
              metrics?.dbPath ?? 'Resolving…',
              style: TextStyle(
                fontFamily: 'Roboto',
                fontSize: 12,
                height: 1.35,
                color: tokens.ink,
              ),
            ),
            const SizedBox(height: 12),
            ExtentWrap(
              maxCrossAxisExtent: 280,
              children: <Widget>[
                FuelPointStatCard(
                  title: '.db size',
                  value: metrics?.dbSizeMbLabel ?? '—',
                  subtitle: 'Primary SQLite file',
                  icon: Icons.sd_storage_outlined,
                  badgeBackgroundColor: tokens.coral.withValues(alpha: 0.14),
                  badgeIconColor: tokens.coralPressed,
                ),
                FuelPointStatCard(
                  title: '.db-wal size',
                  value: metrics?.walSizeMbLabel ?? '—',
                  subtitle: 'Write-ahead log',
                  icon: Icons.pending_actions_outlined,
                  badgeBackgroundColor: tokens.warn.withValues(alpha: 0.16),
                  badgeIconColor: tokens.warn,
                ),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                DsPillButton(
                  label: 'Force WAL Checkpoint',
                  icon: Icons.merge_type,
                  variant: DsPillVariant.outline,
                  onPressed: enabled ? onCheckpoint : null,
                ),
                DsPillButton(
                  label: 'Optimize & Vacuum DB',
                  icon: Icons.auto_fix_high_outlined,
                  variant: DsPillVariant.ink,
                  onPressed: enabled ? onOptimize : null,
                ),
                DsPillButton(
                  label: 'Export Backup to USB / Directory',
                  icon: Icons.usb_outlined,
                  onPressed: enabled ? onExport : null,
                ),
                DsPillButton(
                  label: 'Restore Database',
                  icon: Icons.restore,
                  variant: DsPillVariant.danger,
                  onPressed: enabled ? onRestore : null,
                ),
                DsPillButton(
                  label: 'Reset / Erase Tables',
                  icon: Icons.delete_forever_outlined,
                  variant: DsPillVariant.danger,
                  onPressed: enabled ? onErase : null,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _AuditCard extends ConsumerWidget {
  const _AuditCard({required this.settings});

  final SettingsState settings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final DispensrTokens tokens = DispensrTokens.of(context);
    final String? filter = settings.actionFilter;
    return _SectionCard(
      title: 'System Audit Trail',
      subtitle: 'Station event log of operator and system actions',
      icon: Icons.fact_check_outlined,
      fillHeight: true,
      child: Column(
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
            child: DropdownButtonFormField<String>(
              key: ValueKey<String>(filter ?? ''),
              initialValue: filter ?? '',
              isExpanded: true,
              isDense: true,
              decoration: const InputDecoration(
                labelText: 'Action type',
                contentPadding: EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
              ),
              items: <DropdownMenuItem<String>>[
                const DropdownMenuItem<String>(
                  value: '',
                  child: Text(
                    'All actions',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                for (final String action in AuditActionType.filterOptions)
                  DropdownMenuItem<String>(
                    value: action,
                    child: Text(
                      action,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: (String? value) {
                unawaited(
                  ref
                      .read(settingsProvider.notifier)
                      .setAuditFilter(
                        value == null || value.isEmpty ? null : value,
                      ),
                );
              },
            ),
          ),
          Expanded(
            child: settings.auditLogs.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 24),
                      child: Text(
                        filter == null || filter.isEmpty
                            ? 'No audit events yet. Backups, WAL checkpoints, '
                                  'restores, and shift-close uploads appear here.'
                            : 'No $filter events recorded yet.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontFamily: 'Roboto',
                          color: tokens.inkMuted,
                        ),
                      ),
                    ),
                  )
                : LayoutBuilder(
                    builder:
                        (BuildContext context, BoxConstraints constraints) {
                          final double minWidth = constraints.maxWidth < 960
                              ? 960
                              : constraints.maxWidth;
                          return _TwoAxisScroll(
                            minWidth: minWidth,
                            child: DataTable(
                              headingRowHeight: 32,
                              dataRowMinHeight: 40,
                              dataRowMaxHeight: 48,
                              headingRowColor: WidgetStatePropertyAll<Color>(
                                tokens.canvas,
                              ),
                              headingTextStyle: TextStyle(
                                fontFamily: 'Roboto',
                                fontWeight: FontWeight.w700,
                                fontSize: 10,
                                letterSpacing: 0.9,
                                color: tokens.inkMuted,
                              ),
                              dataTextStyle: const TextStyle(
                                fontFamily: 'Roboto',
                                fontWeight: FontWeight.w500,
                                fontSize: 12,
                              ),
                              columns: const <DataColumn>[
                                DataColumn(label: Text('TIMESTAMP')),
                                DataColumn(label: Text('OPERATOR ID')),
                                DataColumn(label: Text('ACTION TYPE')),
                                DataColumn(label: Text('DETAILS')),
                              ],
                              rows: <DataRow>[
                                for (final AuditLogEntry row
                                    in settings.auditLogs)
                                  DataRow(
                                    cells: <DataCell>[
                                      DataCell(
                                        Text(formatDateTime(row.timestamp)),
                                      ),
                                      DataCell(
                                        Text(
                                          row.operatorId,
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ),
                                      DataCell(
                                        Text(
                                          row.actionType,
                                          style: TextStyle(
                                            fontWeight: FontWeight.w700,
                                            color: tokens.coralPressed,
                                          ),
                                        ),
                                      ),
                                      DataCell(
                                        SizedBox(
                                          width: 420,
                                          child: Text(
                                            row.details,
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                              ],
                            ),
                          );
                        },
                  ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
            child: Row(
              children: <Widget>[
                Text(
                  settings.auditTotal == 0
                      ? '0 events'
                      : 'Page ${settings.auditPage + 1} of ${settings.auditPageCount}  ·  ${settings.auditTotal} events',
                  style: TextStyle(
                    fontFamily: 'Roboto',
                    fontSize: 11,
                    color: tokens.inkMuted,
                  ),
                ),
                const Spacer(),
                DsPillButton(
                  label: 'Prev',
                  variant: DsPillVariant.outline,
                  compact: true,
                  onPressed: settings.canGoPrevAudit
                      ? () {
                          unawaited(
                            ref
                                .read(settingsProvider.notifier)
                                .goToAuditPage(settings.auditPage - 1),
                          );
                        }
                      : null,
                ),
                const SizedBox(width: 8),
                DsPillButton(
                  label: 'Next',
                  variant: DsPillVariant.outline,
                  compact: true,
                  onPressed: settings.canGoNextAudit
                      ? () {
                          unawaited(
                            ref
                                .read(settingsProvider.notifier)
                                .goToAuditPage(settings.auditPage + 1),
                          );
                        }
                      : null,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _TwoAxisScroll extends StatefulWidget {
  const _TwoAxisScroll({required this.minWidth, required this.child});

  final double minWidth;
  final Widget child;

  @override
  State<_TwoAxisScroll> createState() => _TwoAxisScrollState();
}

class _TwoAxisScrollState extends State<_TwoAxisScroll> {
  final ScrollController _vertical = ScrollController();
  final ScrollController _horizontal = ScrollController();

  @override
  void dispose() {
    _vertical.dispose();
    _horizontal.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ScrollConfiguration(
      behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
      child: Scrollbar(
        controller: _vertical,
        child: SingleChildScrollView(
          controller: _vertical,
          primary: false,
          child: Scrollbar(
            controller: _horizontal,
            notificationPredicate: (ScrollNotification notification) {
              return notification.depth == 0;
            },
            child: SingleChildScrollView(
              controller: _horizontal,
              primary: false,
              scrollDirection: Axis.horizontal,
              child: ConstrainedBox(
                constraints: BoxConstraints(minWidth: widget.minWidth),
                child: widget.child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DriveBackupPickerDialog extends StatelessWidget {
  const _DriveBackupPickerDialog({required this.files});

  final List<GoogleDriveRemoteFile> files;

  @override
  Widget build(BuildContext context) {
    final DispensrTokens tokens = DispensrTokens.of(context);
    return AlertDialog(
      backgroundColor: tokens.card,
      surfaceTintColor: tokens.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(tokens.radius20),
        side: BorderSide(color: tokens.line),
      ),
      title: Text(
        'Restore from Google Drive',
        style: TextStyle(
          fontFamily: 'Roboto',
          fontWeight: FontWeight.w700,
          fontSize: 16,
          color: tokens.ink,
        ),
      ),
      content: SizedBox(
        width: 520,
        height: (MediaQuery.sizeOf(context).height * 0.5).clamp(280.0, 460.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(
              'Choose a snapshot from FuelPoint_Backups. The live database '
              'will be replaced. Google Drive login stays on this station.',
              style: TextStyle(
                fontFamily: 'Roboto',
                fontSize: 13,
                height: 1.4,
                color: tokens.inkMuted,
              ),
            ),
            const SizedBox(height: 12),
            Expanded(
              child: Material(
                color: tokens.canvas,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(tokens.radius12),
                  side: BorderSide(color: tokens.line),
                ),
                clipBehavior: Clip.antiAlias,
                child: ListView.separated(
                  itemCount: files.length,
                  separatorBuilder: (BuildContext context, int index) {
                    return Divider(height: 1, color: tokens.line);
                  },
                  itemBuilder: (BuildContext context, int index) {
                    final GoogleDriveRemoteFile file = files[index];
                    final DateTime? modified = file.modifiedAt;
                    final int? bytes = file.sizeBytes;
                    final String subtitle = <String>[
                      if (modified != null) formatDateTime(modified),
                      if (bytes != null && bytes > 0)
                        DatabaseMetrics.formatBytesAsMb(bytes),
                    ].join('  ·  ');
                    return ListTile(
                      leading: Icon(
                        Icons.sd_storage_outlined,
                        color: tokens.coralPressed,
                      ),
                      title: Text(
                        file.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: 'Roboto',
                          fontWeight: FontWeight.w600,
                          fontSize: 13,
                          color: tokens.ink,
                        ),
                      ),
                      subtitle: subtitle.isEmpty
                          ? null
                          : Text(
                              subtitle,
                              style: TextStyle(
                                fontFamily: 'Roboto',
                                fontSize: 11,
                                color: tokens.inkMuted,
                              ),
                            ),
                      onTap: () => Navigator.of(context).pop(file),
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
      actions: <Widget>[
        DsPillButton(
          label: 'Cancel',
          variant: DsPillVariant.outline,
          compact: true,
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }
}

class _EraseTablesDialog extends StatefulWidget {
  const _EraseTablesDialog({required this.tables, required this.hasOpenShift});

  final List<StationTableInfo> tables;
  final bool hasOpenShift;

  @override
  State<_EraseTablesDialog> createState() => _EraseTablesDialogState();
}

class _EraseTablesDialogState extends State<_EraseTablesDialog> {
  late final Set<String> _selected;

  @override
  void initState() {
    super.initState();
    _selected = <String>{};
  }

  bool get _allSelected =>
      widget.tables.isNotEmpty && _selected.length == widget.tables.length;

  bool get _touchesLiveShift {
    return widget.hasOpenShift &&
        (_selected.contains(DatabaseHelper.tableShifts) ||
            _selected.contains(DatabaseHelper.tableSalesTransactions) ||
            _selected.contains(DatabaseHelper.tableOperators));
  }

  void _toggleAll() {
    setState(() {
      if (_allSelected) {
        _selected.clear();
      } else {
        _selected
          ..clear()
          ..addAll(widget.tables.map((StationTableInfo table) => table.name));
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final DispensrTokens tokens = DispensrTokens.of(context);
    return AlertDialog(
      backgroundColor: tokens.card,
      surfaceTintColor: tokens.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(tokens.radius20),
        side: BorderSide(color: tokens.line),
      ),
      title: Text(
        'Reset / erase tables',
        style: TextStyle(
          fontFamily: 'Roboto',
          fontWeight: FontWeight.w700,
          fontSize: 16,
          color: tokens.ink,
        ),
      ),
      content: SizedBox(
        width: 460,
        height: (MediaQuery.sizeOf(context).height * 0.55).clamp(320.0, 520.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(
              'Choose which SQLite tables to empty. Selected tables are '
              'truncated (all rows deleted). This cannot be undone.\n\n'
              'Google Drive Client ID, Client Secret, and the signed-in '
              'Google account are never erased.',
              style: TextStyle(
                fontFamily: 'Roboto',
                fontSize: 13,
                height: 1.4,
                color: tokens.inkMuted,
              ),
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: _toggleAll,
                child: Text(_allSelected ? 'Clear selection' : 'Select all'),
              ),
            ),
            Expanded(
              child: Material(
                color: tokens.canvas,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(tokens.radius12),
                  side: BorderSide(color: tokens.line),
                ),
                clipBehavior: Clip.antiAlias,
                child: ListView.separated(
                  itemCount: widget.tables.length,
                  separatorBuilder: (BuildContext context, int index) {
                    return Divider(height: 1, color: tokens.line);
                  },
                  itemBuilder: (BuildContext context, int index) {
                    final StationTableInfo table = widget.tables[index];
                    final bool checked = _selected.contains(table.name);
                    return CheckboxListTile(
                      value: checked,
                      dense: true,
                      controlAffinity: ListTileControlAffinity.leading,
                      activeColor: tokens.coral,
                      hoverColor: tokens.ink.withValues(alpha: 0.04),
                      title: Text(
                        table.label,
                        style: TextStyle(
                          fontFamily: 'Roboto',
                          fontWeight: FontWeight.w600,
                          fontSize: 13,
                          color: tokens.ink,
                        ),
                      ),
                      subtitle: Text(
                        '${table.name}  ·  ${table.rowCount} row${table.rowCount == 1 ? '' : 's'}',
                        style: TextStyle(
                          fontFamily: 'Roboto',
                          fontSize: 11,
                          color: tokens.inkMuted,
                        ),
                      ),
                      onChanged: (bool? value) {
                        setState(() {
                          if (value == true) {
                            _selected.add(table.name);
                          } else {
                            _selected.remove(table.name);
                          }
                        });
                      },
                    );
                  },
                ),
              ),
            ),
            if (_touchesLiveShift)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(
                  'An OPEN shift is live. Erasing shifts, sales, or operators '
                  'will drop in-progress station data.',
                  style: TextStyle(
                    fontFamily: 'Roboto',
                    fontWeight: FontWeight.w600,
                    fontSize: 12,
                    height: 1.35,
                    color: tokens.bad,
                  ),
                ),
              ),
          ],
        ),
      ),
      actions: <Widget>[
        DsPillButton(
          label: 'Cancel',
          variant: DsPillVariant.outline,
          compact: true,
          onPressed: () => Navigator.of(context).pop(),
        ),
        DsPillButton(
          label: _selected.isEmpty
              ? 'Erase tables'
              : 'Erase ${_selected.length} table${_selected.length == 1 ? '' : 's'}',
          variant: DsPillVariant.danger,
          compact: true,
          icon: Icons.delete_forever_outlined,
          onPressed: _selected.isEmpty
              ? null
              : () => Navigator.of(context).pop(Set<String>.of(_selected)),
        ),
      ],
    );
  }
}
