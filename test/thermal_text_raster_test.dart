import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:fuel_dispenser/features/station/data/receipt_proof_raster.dart';

void main() {
  test('2x snapshot box-averages to 576 thermal dots', () {
    const int srcW = 1152;
    const int srcH = 4;
    final Uint8List src = Uint8List(srcW * srcH * 4);
    for (int i = 0; i < src.length; i += 4) {
      src[i] = 40;
      src[i + 1] = 40;
      src[i + 2] = 40;
      src[i + 3] = 255;
    }
    final ({Uint8List rgba, int width, int height}) out =
        sharpRgbaToThermalWidth(src, srcW, srcH, 576);
    expect(out.width, 576);
    expect(out.height, 2);
    expect(out.rgba[0], 40);
    expect(out.rgba[3], 255);
  });

  test('already-576 snapshots are not resampled', () {
    const int srcW = 576;
    const int srcH = 3;
    final Uint8List src = Uint8List(srcW * srcH * 4);
    src[0] = 12;
    final ({Uint8List rgba, int width, int height}) out =
        sharpRgbaToThermalWidth(src, srcW, srcH, 576);
    expect(out.width, 576);
    expect(out.height, 3);
    expect(identical(out.rgba, src), isTrue);
  });

  test('preview card width stays between 380 and 420 when space allows', () {
    expect(thermalPreviewCardWidth(500), 420);
    expect(thermalPreviewCardWidth(400), 400);
    expect(thermalPreviewCardWidth(300), 300);
  });

  test('simulator 1:1 zoom keeps physical width at 576 dots', () {
    final ({double logicalWidth, double logicalHeight, int zoom}) layout =
        thermalSimulatorLayout(
          devicePixelRatio: 1.25,
          maxLogicalWidth: 500,
          dotsHeight: 800,
        );
    expect(layout.zoom, 1);
    expect(layout.logicalWidth * 1.25, 576);
    expect(layout.logicalHeight * 1.25, 800);
  });

  test('simulator uses integer 2x zoom when 1152 device pixels fit', () {
    final ({double logicalWidth, double logicalHeight, int zoom}) layout =
        thermalSimulatorLayout(
          devicePixelRatio: 1,
          maxLogicalWidth: 1200,
          dotsHeight: 100,
        );
    expect(layout.zoom, 2);
    expect(layout.logicalWidth, 1152);
    expect(layout.logicalHeight, 200);
  });

  test('faint LCD ghost alpha is paper, opaque ink burns', () {
    final List<int> ghost = thresholdRgbaToBits(
      Uint8List.fromList(<int>[0, 0, 0, 26]),
      1,
      1,
    );
    final List<int> ink = thresholdRgbaToBits(
      Uint8List.fromList(<int>[0x1C, 0x1A, 0x17, 255]),
      1,
      1,
    );
    expect(ghost.single, 0);
    expect(ink.single, 1);
  });
}
