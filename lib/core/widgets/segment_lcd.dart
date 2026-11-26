import 'package:flutter/material.dart';

/// One labelled row on a 7/14-segment pump LCD.
class SegmentLcdLine {
  const SegmentLcdLine({
    required this.label,
    required this.value,
    this.placeholder,
    this.valueSize,
  });

  final String label;
  final String value;

  /// Unlit 7-segment mask painted behind [value], e.g. `88888888`.
  final String? placeholder;

  /// Overrides the panel value size for this row only.
  final double? valueSize;
}

/// Shared pump LCD. Callers pass glass color, sizes, and layout — do not fork
/// a second LCD widget per screen.
class SegmentLcd extends StatelessWidget {
  const SegmentLcd({
    super.key,
    required this.lines,
    this.digitWidth = 0,
    this.labelSize = 13,
    this.valueSize = 22,
    this.labelWeight = FontWeight.w700,
    this.glass = sageGlass,
    this.frame = inkFrame,
    this.active = inkFrame,
    this.ghost = const Color(0x2E1C1A17),
    this.valueUnlit,
    this.rule = const Color(0x40211C1A),
    this.bezelWidth = 3,
    this.frameRadius = 8,
    this.glassRadius = 3,
    this.glassPadding = const EdgeInsets.fromLTRB(8, 6, 8, 6),
    this.dividerAfterFirst = true,
    this.emphasizeFirst = true,
    this.expand = false,
    this.showSideNub = false,
    this.labelStroke = false,
    this.gapBeforeLast = 0,
    this.valueWeight = FontWeight.w400,
    this.labelGap = 8,
    this.tightValues = false,
    this.dropShadow = true,
    this.showGhost = true,
    this.scaleLabels = true,
    this.labelFontFamily = 'DSEG14ClassicMini',
    this.strokeWidth = 0,
    this.dividerGap = 3,
    this.dividerInset = 0,
  });

  static const String saleAmountMask = '8888888888';
  static const String saleFuelMask = '888888.88';
  static const String saleMeterMask = '88888888.888';

  /// Pump-head type. Receipt LCD uses these same sizes.
  /// Amount is sized for a full 10-digit whole-PKR figure on the glass.
  static const double dispenserLabelSize = 11;
  static const double dispenserValueSize = 36;
  static const double dispenserAmountSize = 36;
  static const double dispenserLitersSize = 42;
  static const double dispenserRateSize = 20;

  static double? _dispenserValueSize(String label) {
    switch (label.toUpperCase()) {
      case 'AMOUNT':
        return dispenserAmountSize;
      case 'LITERS':
        return dispenserLitersSize;
      case 'RATE':
        return dispenserRateSize;
      default:
        return null;
    }
  }

  static String _salePlaceholder(String label) {
    if (label.toUpperCase() == 'AMOUNT') {
      return saleAmountMask;
    }
    return saleFuelMask;
  }

  static List<SegmentLcdLine> _saleReadoutLines(List<SegmentLcdLine> lines) {
    return <SegmentLcdLine>[
      for (final SegmentLcdLine line in lines)
        SegmentLcdLine(
          label: line.label,
          value: line.value,
          placeholder: line.placeholder ?? _salePlaceholder(line.label),
          valueSize: line.valueSize ?? _dispenserValueSize(line.label),
        ),
    ];
  }

  /// Purchase stock LCDs — sage glass, compact, AMOUNT rule.
  factory SegmentLcd.purchase({
    Key? key,
    required List<SegmentLcdLine> lines,
    double labelSize = 13,
    double valueSize = 22,
    int digitWidth = 8,
    FontWeight labelWeight = FontWeight.w300,
  }) {
    return SegmentLcd(
      key: key,
      lines: lines,
      digitWidth: digitWidth,
      labelSize: labelSize,
      valueSize: valueSize,
      labelWeight: labelWeight,
      glass: sageGlass,
      bezelWidth: 3,
      dividerAfterFirst: true,
      emphasizeFirst: true,
      expand: true,
      labelStroke: true,
    );
  }

  /// Sale dispenser head — amber glass, fills the nozzle slot.
  factory SegmentLcd.dispenser({
    Key? key,
    required List<SegmentLcdLine> lines,
    bool offline = false,
  }) {
    return SegmentLcd(
      key: key,
      lines: _saleReadoutLines(lines),
      digitWidth: 0,
      labelSize: dispenserLabelSize,
      valueSize: dispenserValueSize,
      labelWeight: FontWeight.w400,
      glass: offlineAmber(offline),
      active: offlineActive(offline),
      ghost: offlineGhost(offline),
      valueUnlit: offlineUnlitDigits(offline),
      bezelWidth: 6,
      frameRadius: 8,
      glassRadius: 2,
      glassPadding: const EdgeInsets.all(8),
      dividerAfterFirst: true,
      emphasizeFirst: true,
      expand: true,
      showSideNub: true,
    );
  }

  /// Sale total-meter strip under the pump LCD.
  factory SegmentLcd.meter({
    Key? key,
    required List<SegmentLcdLine> lines,
    bool offline = false,
  }) {
    return SegmentLcd(
      key: key,
      lines: <SegmentLcdLine>[
        for (final SegmentLcdLine line in lines)
          SegmentLcdLine(
            label: line.label,
            value: line.value,
            placeholder: line.placeholder ?? saleMeterMask,
            valueSize: line.valueSize,
          ),
      ],
      digitWidth: 0,
      labelSize: 8,
      valueSize: 39.9,
      valueWeight: FontWeight.w700,
      labelWeight: FontWeight.w400,
      labelGap: 3,
      tightValues: true,
      glass: offlineAmber(offline),
      active: offlineActive(offline),
      ghost: offlineGhost(offline),
      valueUnlit: offlineUnlitDigits(offline),
      bezelWidth: 4,
      frameRadius: 8,
      glassRadius: 2,
      glassPadding: const EdgeInsets.fromLTRB(4, 0, 4, 0),
      dividerAfterFirst: false,
      emphasizeFirst: false,
      expand: true,
    );
  }

  /// Same 14-segment face as the pump LCD, sized for the 576-dot head.
  static const double receiptPrintLabelSize = 22;

  static const double receiptAmountSize = 46;
  static const double receiptLitersSize = 54;
  static const double receiptRateSize = 26;

  static double? _receiptValueSize(String label) {
    switch (label.toUpperCase()) {
      case 'AMOUNT':
        return receiptAmountSize;
      case 'LITERS':
        return receiptLitersSize;
      case 'RATE':
        return receiptRateSize;
      default:
        return null;
    }
  }

  static List<SegmentLcdLine> _receiptReadoutLines(List<SegmentLcdLine> lines) {
    return <SegmentLcdLine>[
      for (final SegmentLcdLine line in lines)
        SegmentLcdLine(
          label: line.label,
          value: line.value,
          placeholder: line.placeholder ?? _salePlaceholder(line.label),
          valueSize: line.valueSize ?? _receiptValueSize(line.label),
        ),
    ];
  }

  /// Thermal receipt LCD block.
  ///
  /// [forPrint] uses a rounded stroke box and black digits so the 1-bit
  /// head does not fill the panel, and AMOUNT sits clear of the divider.
  factory SegmentLcd.receipt({
    Key? key,
    required List<SegmentLcdLine> lines,
    bool forPrint = false,
  }) {
    return SegmentLcd(
      key: key,
      lines: forPrint ? _receiptReadoutLines(lines) : _saleReadoutLines(lines),
      digitWidth: 0,
      labelSize: forPrint ? receiptPrintLabelSize : dispenserLabelSize,
      valueSize: dispenserValueSize,
      labelWeight: FontWeight.w400,
      labelFontFamily: 'DSEG14ClassicMini',
      glass: forPrint ? const Color(0xFFFFFFFF) : amberGlass,
      ghost: forPrint ? const Color(0x00000000) : const Color(0x14000000),
      valueUnlit: forPrint ? const Color(0x00000000) : null,
      rule: forPrint ? inkFrame : const Color(0x40211C1A),
      bezelWidth: forPrint ? 0 : 5,
      strokeWidth: forPrint ? 3.5 : 0,
      frameRadius: forPrint ? 16 : 8,
      glassRadius: forPrint ? 12 : 2,
      glassPadding: forPrint
          ? const EdgeInsets.fromLTRB(12, 10, 12, 10)
          : const EdgeInsets.fromLTRB(10, 8, 10, 8),
      dividerAfterFirst: true,
      dividerGap: forPrint ? 14 : 3,
      dividerInset: forPrint ? 10 : 0,
      emphasizeFirst: true,
      gapBeforeLast: forPrint ? 12 : 8,
      dropShadow: !forPrint,
      showGhost: !forPrint,
      scaleLabels: !forPrint,
    );
  }

  static const Color sageGlass = Color(0xFF9EA98A);
  static const Color amberGlass = Color(0xFFFA9500);
  static const Color inkFrame = Color(0xFF1C1A17);

  static Color offlineAmber(bool offline) {
    if (!offline) {
      return amberGlass;
    }
    return Color.lerp(amberGlass, inkFrame, 0.45) ?? amberGlass;
  }

  static Color offlineActive(bool offline) {
    if (!offline) {
      return inkFrame;
    }
    return inkFrame.withValues(alpha: 0.35);
  }

  static Color offlineGhost(bool offline) {
    if (!offline) {
      return const Color(0x14000000);
    }
    return inkFrame.withValues(alpha: 0.06);
  }

  static Color offlineUnlitDigits(bool offline) {
    if (!offline) {
      return const Color(0x1A000000);
    }
    return inkFrame.withValues(alpha: 0.08);
  }

  final List<SegmentLcdLine> lines;
  final int digitWidth;
  final double labelSize;
  final double valueSize;
  final FontWeight labelWeight;
  final Color glass;
  final Color frame;
  final Color active;
  final Color ghost;
  final Color? valueUnlit;
  final Color rule;
  final double bezelWidth;
  final double frameRadius;
  final double glassRadius;
  final EdgeInsets glassPadding;
  final bool dividerAfterFirst;
  final bool emphasizeFirst;
  final bool expand;
  final bool showSideNub;
  final bool labelStroke;
  final double gapBeforeLast;
  final FontWeight valueWeight;
  final double labelGap;
  final bool tightValues;
  final bool dropShadow;
  final bool showGhost;
  final bool scaleLabels;
  final String labelFontFamily;
  final double strokeWidth;
  final double dividerGap;
  final double dividerInset;

  @override
  Widget build(BuildContext context) {
    final Widget rows = Column(
      mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
      mainAxisAlignment: expand
          ? (lines.length == 1
                ? MainAxisAlignment.center
                : MainAxisAlignment.spaceEvenly)
          : MainAxisAlignment.center,
      children: <Widget>[
        for (int i = 0; i < lines.length; i++) ...<Widget>[
          if (i == 1 && dividerAfterFirst)
            Padding(
              padding: EdgeInsets.fromLTRB(
                dividerInset,
                dividerGap,
                dividerInset,
                dividerGap,
              ),
              child: Divider(
                height: strokeWidth > 0 ? 3 : 1,
                thickness: strokeWidth > 0 ? 2.5 : 1,
                color: rule,
              ),
            )
          else if (i > 0 && !expand)
            const SizedBox(height: 2),
          if (i == lines.length - 1 && gapBeforeLast > 0)
            SizedBox(height: gapBeforeLast),
          _SegmentLcdRow(
            label: lines[i].label,
            value: lines[i].value,
            placeholder: lines[i].placeholder,
            digitWidth: digitWidth,
            labelSize: labelSize,
            valueSize:
                lines[i].valueSize ??
                (emphasizeFirst && i == 0
                    ? valueSize
                    : (emphasizeFirst ? valueSize * 0.86 : valueSize)),
            labelWeight: labelWeight,
            valueWeight: valueWeight,
            labelGap: labelGap,
            tightValues: tightValues,
            active: active,
            ghost: ghost,
            valueUnlit: valueUnlit ?? ghost,
            labelStroke: labelStroke,
            showGhost: showGhost,
            scaleLabels: scaleLabels,
            labelFontFamily: labelFontFamily,
          ),
        ],
      ],
    );

    final List<BoxShadow> shadows = dropShadow
        ? const <BoxShadow>[
            BoxShadow(
              color: Color(0x3D000000),
              blurRadius: 6,
              offset: Offset(0, 2),
            ),
          ]
        : const <BoxShadow>[];

    final Widget panel;
    if (strokeWidth > 0) {
      final double innerRadius = (frameRadius - strokeWidth).clamp(
        0.0,
        frameRadius,
      );
      panel = Container(
        decoration: BoxDecoration(
          color: glass,
          borderRadius: BorderRadius.circular(frameRadius),
          border: Border.all(color: frame, width: strokeWidth),
          boxShadow: shadows,
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(innerRadius),
          child: Padding(padding: glassPadding, child: rows),
        ),
      );
    } else {
      panel = Container(
        decoration: BoxDecoration(
          color: frame,
          borderRadius: BorderRadius.circular(frameRadius),
          boxShadow: shadows,
        ),
        padding: EdgeInsets.all(bezelWidth),
        child: Container(
          width: double.infinity,
          height: expand ? double.infinity : null,
          padding: glassPadding,
          decoration: BoxDecoration(
            color: glass,
            borderRadius: BorderRadius.circular(glassRadius),
          ),
          child: rows,
        ),
      );
    }

    final Widget body = expand ? SizedBox.expand(child: panel) : panel;
    if (!showSideNub) {
      return body;
    }
    return Stack(
      clipBehavior: Clip.none,
      children: <Widget>[
        Positioned.fill(child: body),
        Positioned(
          right: -5,
          top: 18,
          child: Container(
            width: 8,
            height: 36,
            decoration: BoxDecoration(
              color: frame,
              borderRadius: const BorderRadius.horizontal(
                right: Radius.circular(5),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _SegmentLcdRow extends StatelessWidget {
  const _SegmentLcdRow({
    required this.label,
    required this.value,
    required this.placeholder,
    required this.digitWidth,
    required this.labelSize,
    required this.valueSize,
    required this.labelWeight,
    required this.valueWeight,
    required this.labelGap,
    required this.tightValues,
    required this.active,
    required this.ghost,
    required this.valueUnlit,
    required this.labelStroke,
    required this.showGhost,
    required this.scaleLabels,
    required this.labelFontFamily,
  });

  final String label;
  final String value;
  final String? placeholder;
  final int digitWidth;
  final double labelSize;
  final double valueSize;
  final FontWeight labelWeight;
  final FontWeight valueWeight;
  final double labelGap;
  final bool tightValues;
  final Color active;
  final Color ghost;
  final Color valueUnlit;
  final bool labelStroke;
  final bool showGhost;
  final bool scaleLabels;
  final String labelFontFamily;

  String get _liveDigits {
    if (digitWidth > 0) {
      return value.padLeft(digitWidth);
    }
    return value;
  }

  String get _unlitMask {
    final String? mask = placeholder;
    if (mask != null && mask.isNotEmpty) {
      return mask;
    }
    return _liveDigits.replaceAll(RegExp(r'[0-9 ]'), '8');
  }

  @override
  Widget build(BuildContext context) {
    final TextStyle labelStyle = TextStyle(
      fontFamily: labelFontFamily,
      fontWeight: labelWeight,
      fontSize: labelSize,
      height: 1.05,
      letterSpacing: labelFontFamily == 'Roboto' ? 0.4 : 0,
      color: active,
    );
    final TextStyle valueStyle = TextStyle(
      fontFamily: 'DSEG7Classic',
      fontWeight: valueWeight,
      fontSize: valueSize,
      height: tightValues ? 0.86 : 1.0,
      color: active,
    );
    const TextHeightBehavior tightHeight = TextHeightBehavior(
      applyHeightToFirstAscent: false,
      applyHeightToLastDescent: false,
    );
    final String labelGhost = List<String>.filled(label.length, '~').join();
    final String live = _liveDigits;
    final String unlit = _unlitMask;

    Widget labels = Stack(
      clipBehavior: Clip.none,
      children: <Widget>[
        if (showGhost)
          Text(labelGhost, style: labelStyle.copyWith(color: ghost)),
        if (labelStroke)
          Transform.translate(
            offset: const Offset(0.55, 0),
            child: Text(label, style: labelStyle),
          ),
        Text(label, style: labelStyle),
      ],
    );
    if (scaleLabels) {
      labels = FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: labels,
      );
    }

    Widget values = Stack(
      clipBehavior: Clip.none,
      alignment: Alignment.centerRight,
      children: <Widget>[
        if (showGhost)
          Text(
            unlit,
            textAlign: TextAlign.right,
            maxLines: 1,
            textHeightBehavior: tightValues ? tightHeight : null,
            style: valueStyle.copyWith(color: valueUnlit),
          ),
        Text(
          live,
          textAlign: TextAlign.right,
          maxLines: 1,
          textHeightBehavior: tightValues ? tightHeight : null,
          style: valueStyle,
        ),
      ],
    );
    values = FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerRight,
      clipBehavior: Clip.none,
      child: values,
    );

    return Row(
      children: <Widget>[
        Flexible(flex: 0, child: labels),
        SizedBox(width: labelGap),
        Expanded(child: values),
      ],
    );
  }
}
