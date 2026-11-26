import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// Decode a phone-receipt JPEG and scale it for 80mm (576px) or 58mm (384px).
class ReceiptProofRaster {
  ReceiptProofRaster._();

  static const int dots80mm = 576;
  static const int dots58mm = 384;
  static const int previewWidth = 300;

  /// Landscape overlay matching the webcam 16:9 sensor and a sideways phone.
  static const double guideWidth = 480;
  static const double guideHeight = 270;

  /// Rotate the cropped landscape still to portrait. Use `270` if text is upside down.
  static const int landscapeToPortraitDegrees = 90;

  static ({int width, int height, Uint8List rgba}) prepareRgba(
    Uint8List jpeg, {
    int maxWidth = dots80mm,
  }) {
    final img.Image? decoded = img.decodeImage(jpeg);
    if (decoded == null || decoded.width <= 0 || decoded.height <= 0) {
      throw StateError('Could not decode receipt proof');
    }
    final img.Image rgba = _resizeToWidth(decoded, maxWidth);
    return (
      width: rgba.width,
      height: rgba.height,
      rgba: Uint8List.fromList(rgba.getBytes(order: img.ChannelOrder.rgba)),
    );
  }

  /// Resize a JPEG that is already cropped and dithered. Do not filter again.
  static ({int width, int height, Uint8List rgba}) preparePhotoThermal(
    Uint8List jpeg, {
    int maxWidth = dots80mm,
  }) {
    return prepareRgba(jpeg, maxWidth: maxWidth);
  }
}

/// Maps the centered framing guide onto a BoxFit.cover camera image.
({int x, int y, int width, int height}) coverCropRect({
  required int imageWidth,
  required int imageHeight,
  required double paneWidth,
  required double paneHeight,
  required double guideWidth,
  required double guideHeight,
}) {
  if (imageWidth <= 0 ||
      imageHeight <= 0 ||
      paneWidth <= 0 ||
      paneHeight <= 0) {
    return (x: 0, y: 0, width: imageWidth, height: imageHeight);
  }
  final double scale = math.max(
    paneWidth / imageWidth,
    paneHeight / imageHeight,
  );
  final double offsetX = (paneWidth - imageWidth * scale) / 2;
  final double offsetY = (paneHeight - imageHeight * scale) / 2;
  final double frameLeft = (paneWidth - guideWidth) / 2;
  final double frameTop = (paneHeight - guideHeight) / 2;
  int x = ((frameLeft - offsetX) / scale).floor();
  int y = ((frameTop - offsetY) / scale).floor();
  int width = (guideWidth / scale).ceil();
  int height = (guideHeight / scale).ceil();
  if (x < 0) {
    width += x;
    x = 0;
  }
  if (y < 0) {
    height += y;
    y = 0;
  }
  if (x + width > imageWidth) {
    width = imageWidth - x;
  }
  if (y + height > imageHeight) {
    height = imageHeight - y;
  }
  if (width < 1) {
    width = 1;
    x = x.clamp(0, imageWidth - 1);
  }
  if (height < 1) {
    height = 1;
    y = y.clamp(0, imageHeight - 1);
  }
  return (x: x, y: y, width: width, height: height);
}

/// How gray becomes black dots. Matches the Vayce thermal-printer modes.
enum ThermalDitherMode {
  atkinson,
  floydSteinberg,
  threshold;

  String get label {
    switch (this) {
      case ThermalDitherMode.atkinson:
        return 'Atkinson';
      case ThermalDitherMode.floydSteinberg:
        return 'Floyd-Steinberg';
      case ThermalDitherMode.threshold:
        return 'Threshold';
    }
  }
}

/// On-screen paper and ink. The saved print buffer stays black on white.
enum ThermalPaperTint {
  receipt,
  blueInk,
  redInk,
  blackWhite;

  String get label {
    switch (this) {
      case ThermalPaperTint.receipt:
        return 'Receipt';
      case ThermalPaperTint.blueInk:
        return 'Blue Ink';
      case ThermalPaperTint.redInk:
        return 'Red Ink';
      case ThermalPaperTint.blackWhite:
        return 'Black/White';
    }
  }

  int get paperRgb {
    switch (this) {
      case ThermalPaperTint.receipt:
        return 0xF7F5F0;
      case ThermalPaperTint.blueInk:
        return 0xF7F9FC;
      case ThermalPaperTint.redInk:
        return 0xFBF7F6;
      case ThermalPaperTint.blackWhite:
        return 0xFFFFFF;
    }
  }

  int get inkRgb {
    switch (this) {
      case ThermalPaperTint.receipt:
        return 0x241C16;
      case ThermalPaperTint.blueInk:
        return 0x1A4F8B;
      case ThermalPaperTint.redInk:
        return 0xA32030;
      case ThermalPaperTint.blackWhite:
        return 0x000000;
    }
  }
}

/// Cashier knobs for the EasyPaisa / bank proof photo.
class ProofTune {
  const ProofTune({
    this.ditherMode = ThermalDitherMode.atkinson,
    this.threshold = defaultThreshold,
    this.brightness = defaultBrightness,
    this.contrast = defaultContrast,
    this.paperNoise = defaultPaperNoise,
    this.paperTint = ThermalPaperTint.receipt,
  });

  static const double defaultThreshold = 128;
  static const double defaultBrightness = 0;
  static const double defaultContrast = 0;
  static const double defaultPaperNoise = 15;
  static const double minThreshold = 1;
  static const double maxThreshold = 255;
  static const double minBrightness = -100;
  static const double maxBrightness = 100;
  static const double minContrast = -100;
  static const double maxContrast = 100;
  static const double minPaperNoise = 0;
  static const double maxPaperNoise = 100;

  final ThermalDitherMode ditherMode;
  final double threshold;
  final double brightness;
  final double contrast;
  final double paperNoise;
  final ThermalPaperTint paperTint;

  ProofTune clamp() {
    return ProofTune(
      ditherMode: ditherMode,
      threshold: threshold.clamp(minThreshold, maxThreshold).toDouble(),
      brightness: brightness.clamp(minBrightness, maxBrightness).toDouble(),
      contrast: contrast.clamp(minContrast, maxContrast).toDouble(),
      paperNoise: paperNoise.clamp(minPaperNoise, maxPaperNoise).toDouble(),
      paperTint: paperTint,
    );
  }

  ProofTune copyWith({
    ThermalDitherMode? ditherMode,
    double? threshold,
    double? brightness,
    double? contrast,
    double? paperNoise,
    ThermalPaperTint? paperTint,
  }) {
    return ProofTune(
      ditherMode: ditherMode ?? this.ditherMode,
      threshold: threshold ?? this.threshold,
      brightness: brightness ?? this.brightness,
      contrast: contrast ?? this.contrast,
      paperNoise: paperNoise ?? this.paperNoise,
      paperTint: paperTint ?? this.paperTint,
    ).clamp();
  }
}

Uint8List processProofCaptureJob(List<Object> args) {
  return processProofCapture(
    jpeg: args[0] as Uint8List,
    paneWidth: args[1] as double,
    paneHeight: args[2] as double,
    previewWidth: args[3] as double,
    previewHeight: args[4] as double,
    guideWidth: args.length > 5
        ? args[5] as double
        : ReceiptProofRaster.guideWidth,
    guideHeight: args.length > 6
        ? args[6] as double
        : ReceiptProofRaster.guideHeight,
  );
}

ProofTune proofTuneFromJobArgs(List<Object> args) {
  return ProofTune(
    contrast: args[1] as double,
    brightness: args[2] as double,
    threshold: args[3] as double,
    paperNoise: args.length > 5
        ? args[5] as double
        : ProofTune.defaultPaperNoise,
    ditherMode: args.length > 6
        ? ThermalDitherMode.values[(args[6] as num).round().clamp(0, 2)]
        : ThermalDitherMode.atkinson,
    paperTint: args.length > 7
        ? ThermalPaperTint.values[(args[7] as num).round().clamp(0, 3)]
        : ThermalPaperTint.receipt,
  ).clamp();
}

int _jobMaxWidth(List<Object> args) {
  return args.length > 4
      ? (args[4] as double).round()
      : ReceiptProofRaster.dots80mm;
}

Uint8List rasterProofPhotoJob(List<Object> args) {
  return rasterProofPhoto(
    jpeg: args[0] as Uint8List,
    tune: proofTuneFromJobArgs(args),
    maxWidth: _jobMaxWidth(args),
  );
}

/// Save JPEG plus the tinted 1-bit PNG shown on screen.
List<Uint8List> rasterProofPrintPairJob(List<Object> args) {
  final ProofTune tune = proofTuneFromJobArgs(args);
  final Uint8List jpeg = rasterProofPhoto(
    jpeg: args[0] as Uint8List,
    tune: tune,
    maxWidth: _jobMaxWidth(args),
  );
  return <Uint8List>[jpeg, thermalDotPreviewPng(jpeg, tint: tune.paperTint)];
}

/// Spooler photo packing, recolored for the on-screen paper tint.
Uint8List thermalDotPreviewPng(
  Uint8List jpeg, {
  int maxWidth = ReceiptProofRaster.dots80mm,
  ThermalPaperTint tint = ThermalPaperTint.blackWhite,
}) {
  final ({int width, int height, Uint8List rgba}) prepared =
      ReceiptProofRaster.preparePhotoThermal(jpeg, maxWidth: maxWidth);
  return rgbaToThermalPreviewPng(
    prepared.rgba,
    prepared.width,
    prepared.height,
    mode: ThermalBitMode.photo,
    tint: tint,
  );
}

/// Turns packed thermal bits into a PNG you can inspect like burnt paper.
Uint8List thermalBitsToPreviewPng({
  required List<int> bits,
  required int width,
  required int height,
  ThermalPaperTint tint = ThermalPaperTint.receipt,
}) {
  final img.Image dots = img.Image(width: width, height: height);
  final int ink = tint.inkRgb;
  final int paper = tint.paperRgb;
  final int inkR = (ink >> 16) & 0xFF;
  final int inkG = (ink >> 8) & 0xFF;
  final int inkB = ink & 0xFF;
  final int paperR = (paper >> 16) & 0xFF;
  final int paperG = (paper >> 8) & 0xFF;
  final int paperB = paper & 0xFF;
  for (int i = 0; i < bits.length; i++) {
    final bool dot = bits[i] == 1;
    dots.setPixelRgb(
      i % width,
      i ~/ width,
      dot ? inkR : paperR,
      dot ? inkG : paperG,
      dot ? inkB : paperB,
    );
  }
  return Uint8List.fromList(img.encodePng(dots));
}

/// Same 1-bit decision the ESC/POS head makes, painted as paper and ink.
Uint8List rgbaToThermalPreviewPng(
  Uint8List rgba,
  int width,
  int height, {
  ThermalBitMode mode = ThermalBitMode.text,
  ThermalPaperTint tint = ThermalPaperTint.receipt,
}) {
  return thermalBitsToPreviewPng(
    bits: rgbaToThermalBits(rgba, width, height, mode: mode),
    width: width,
    height: height,
    tint: tint,
  );
}

Uint8List composeThermalPreviewJob(List<Object?> args) {
  return composeThermalPreviewPng(
    receiptPng: args[0]! as Uint8List,
    proofJpeg: args[1] as Uint8List?,
  );
}

/// Crop the landscape webcam JPEG to the guide, then rotate to portrait.
Uint8List processProofCapture({
  required Uint8List jpeg,
  required double paneWidth,
  required double paneHeight,
  required double previewWidth,
  required double previewHeight,
  double guideWidth = ReceiptProofRaster.guideWidth,
  double guideHeight = ReceiptProofRaster.guideHeight,
}) {
  final img.Image? decoded = img.decodeImage(jpeg);
  if (decoded == null || decoded.width <= 0 || decoded.height <= 0) {
    throw StateError('Could not decode webcam snapshot');
  }
  img.Image working = decoded;
  try {
    working = img.bakeOrientation(working);
  } catch (_) {}
  final ({double width, double height}) src = _previewMappedToImage(
    previewWidth: previewWidth,
    previewHeight: previewHeight,
    imageWidth: working.width,
    imageHeight: working.height,
  );
  final double srcW = src.width;
  final double srcH = src.height;
  final ({int x, int y, int width, int height}) previewCrop = coverCropRect(
    imageWidth: srcW.round(),
    imageHeight: srcH.round(),
    paneWidth: paneWidth,
    paneHeight: paneHeight,
    guideWidth: guideWidth,
    guideHeight: guideHeight,
  );
  final int x = (previewCrop.x * working.width / srcW).round();
  final int y = (previewCrop.y * working.height / srcH).round();
  final int width = (previewCrop.width * working.width / srcW).round();
  final int height = (previewCrop.height * working.height / srcH).round();
  final int cropX = x.clamp(0, working.width - 1);
  final int cropY = y.clamp(0, working.height - 1);
  final int cropW = width.clamp(1, working.width - cropX);
  final int cropH = height.clamp(1, working.height - cropY);
  img.Image cropped = img.copyCrop(
    working,
    x: cropX,
    y: cropY,
    width: cropW,
    height: cropH,
  );
  if (cropped.width > cropped.height) {
    cropped = img.copyRotate(
      cropped,
      angle: ReceiptProofRaster.landscapeToPortraitDegrees,
    );
  }
  return Uint8List.fromList(img.encodeJpg(cropped, quality: 92));
}

enum ThermalBitMode {
  /// Vector receipt UI: pack dark ink only. No error diffusion.
  text,

  /// Pre-processed proof JPEG: pack mid-gray dots, do not dither again.
  photo,
}

List<int> rgbaToThermalBits(
  Uint8List rgba,
  int width,
  int height, {
  ThermalBitMode mode = ThermalBitMode.text,
}) {
  switch (mode) {
    case ThermalBitMode.text:
      return thresholdRgbaToBits(rgba, width, height);
    case ThermalBitMode.photo:
      return thresholdRgbaToBits(rgba, width, height, threshold: 128);
  }
}

Float32List _lumaFromRgba(Uint8List rgba, int count) {
  final Float32List gray = Float32List(count);
  for (int i = 0, p = 0; i < count; i++, p += 4) {
    final int a = rgba[p + 3];
    if (a < 32) {
      gray[i] = 255;
      continue;
    }
    gray[i] = (rgba[p] * 0.299) + (rgba[p + 1] * 0.587) + (rgba[p + 2] * 0.114);
  }
  return gray;
}

/// Dark ink stays solid; paper stays white. No speckle from error diffusion.
List<int> thresholdRgbaToBits(
  Uint8List rgba,
  int width,
  int height, {
  double threshold = 168,
}) {
  final Float32List gray = _lumaFromRgba(rgba, width * height);
  final List<int> bits = List<int>.filled(gray.length, 0);
  for (int i = 0; i < gray.length; i++) {
    bits[i] = gray[i] < threshold ? 1 : 0;
  }
  return bits;
}

Uint8List rasterProofPhoto({
  required Uint8List jpeg,
  ProofTune tune = const ProofTune(),
  int maxWidth = ReceiptProofRaster.dots80mm,
}) {
  final img.Image? decoded = img.decodeImage(jpeg);
  if (decoded == null || decoded.width <= 0 || decoded.height <= 0) {
    throw StateError('Could not decode cropped proof');
  }
  final img.Image photo = optimizeProofPhoto(
    decoded,
    maxWidth: maxWidth,
    tune: tune.clamp(),
  );
  return Uint8List.fromList(img.encodeJpg(photo, quality: 92));
}

/// Grayscale, brightness, contrast, paper noise, then 1-bit dither.
img.Image optimizeProofPhoto(
  img.Image src, {
  int maxWidth = 576,
  ProofTune tune = const ProofTune(),
}) {
  img.Image work = src;
  try {
    work = img.bakeOrientation(work);
  } catch (_) {}
  work = img.grayscale(work);
  work = _resizeToWidth(work, maxWidth);
  final ProofTune clamped = tune.clamp();
  final Float32List luma = Float32List(work.width * work.height);
  final double contrastFactor = (100 + clamped.contrast) / 100;
  final double noiseAmp = clamped.paperNoise / 100;
  int i = 0;
  for (final img.Pixel pixel in work) {
    double value = (pixel.r.toDouble() - 128) * contrastFactor + 128;
    value += clamped.brightness;
    if (noiseAmp > 0) {
      final int x = i % work.width;
      final int y = i ~/ work.width;
      value += (_speck(x, y) - 128) * noiseAmp;
    }
    luma[i] = value;
    i++;
  }
  _ditherLuma(luma, work.width, work.height, clamped);
  for (int p = 0; p < luma.length; p++) {
    final int tone = luma[p].round().clamp(0, 255);
    work.setPixelRgb(p % work.width, p ~/ work.width, tone, tone, tone);
  }
  return work;
}

int _speck(int x, int y) {
  int n = (x * 374761393) ^ (y * 668265263);
  n = (n ^ (n >> 13)) * 1274126177;
  return n & 255;
}

void _ditherLuma(Float32List luma, int width, int height, ProofTune tune) {
  final int cut = tune.ditherMode == ThermalDitherMode.threshold
      ? tune.threshold.round()
      : 128;
  if (tune.ditherMode == ThermalDitherMode.threshold) {
    for (int i = 0; i < luma.length; i++) {
      luma[i] = luma[i] < cut ? 0 : 255;
    }
    return;
  }
  final List<List<num>> kernel = tune.ditherMode == ThermalDitherMode.atkinson
      ? const <List<num>>[
          <num>[1 / 8, 1, 0],
          <num>[1 / 8, 2, 0],
          <num>[1 / 8, -1, 1],
          <num>[1 / 8, 0, 1],
          <num>[1 / 8, 1, 1],
          <num>[1 / 8, 0, 2],
        ]
      : const <List<num>>[
          <num>[7 / 16, 1, 0],
          <num>[3 / 16, -1, 1],
          <num>[5 / 16, 0, 1],
          <num>[1 / 16, 1, 1],
        ];
  for (int y = 0; y < height; y++) {
    for (int x = 0; x < width; x++) {
      final int i = y * width + x;
      final double value = luma[i];
      final double out = value < cut ? 0 : 255;
      final double error = value - out;
      luma[i] = out;
      if (error == 0) {
        continue;
      }
      for (final List<num> tap in kernel) {
        final int nx = x + tap[1].toInt();
        final int ny = y + tap[2].toInt();
        if (nx < 0 || ny < 0 || nx >= width || ny >= height) {
          continue;
        }
        luma[ny * width + nx] += error * tap[0];
      }
    }
  }
}

/// Map the webcam preview size onto the JPEG when Windows swaps width/height.
({double width, double height}) _previewMappedToImage({
  required double previewWidth,
  required double previewHeight,
  required int imageWidth,
  required int imageHeight,
}) {
  double srcW = previewWidth > 0 ? previewWidth : imageWidth.toDouble();
  double srcH = previewHeight > 0 ? previewHeight : imageHeight.toDouble();
  if (srcW < 1 || srcH < 1 || imageWidth < 1 || imageHeight < 1) {
    return (width: imageWidth.toDouble(), height: imageHeight.toDouble());
  }
  final double previewAspect = srcW / srcH;
  final double imageAspect = imageWidth / imageHeight;
  final double swappedAspect = srcH / srcW;
  if ((swappedAspect - imageAspect).abs() + 0.02 <
      (previewAspect - imageAspect).abs()) {
    return (width: srcH, height: srcW);
  }
  return (width: srcW, height: srcH);
}

img.Image _resizeToWidth(img.Image source, int maxWidth) {
  img.Image fitted = source;
  if (source.width != maxWidth) {
    final int height = (source.height * maxWidth / source.width).round().clamp(
      1,
      8000,
    );
    fitted = img.copyResize(
      source,
      width: maxWidth,
      height: height,
      interpolation: img.Interpolation.cubic,
    );
  }
  return fitted.convert(numChannels: 4);
}

/// Fits a painted receipt to 80mm dots without bilinear smear.
///
/// 2× snapshots average each 2×2 block; other sizes use nearest-neighbour
/// so Urdu strokes stay hard edges for the 1-bit head.
({Uint8List rgba, int width, int height}) sharpRgbaToThermalWidth(
  Uint8List rgba,
  int srcW,
  int srcH,
  int destW,
) {
  if (srcW <= 0 || srcH <= 0 || destW <= 0) {
    throw StateError('Receipt snapshot is empty');
  }
  if (srcW == destW) {
    return (rgba: rgba, width: srcW, height: srcH);
  }
  if (srcW == destW * 2) {
    return (
      rgba: _boxAverageDownsample2x(rgba, srcW, srcH),
      width: destW,
      height: math.max(1, srcH ~/ 2),
    );
  }
  final int destH = (srcH * destW / srcW).round().clamp(1, 8000);
  return (
    rgba: _nearestResizeRgba(rgba, srcW, srcH, destW, destH),
    width: destW,
    height: destH,
  );
}

Uint8List _boxAverageDownsample2x(Uint8List src, int width, int height) {
  final int destW = width ~/ 2;
  final int destH = math.max(1, height ~/ 2);
  final Uint8List out = Uint8List(destW * destH * 4);
  for (int y = 0; y < destH; y++) {
    final int y0 = y * 2;
    final int y1 = math.min(y0 + 1, height - 1);
    for (int x = 0; x < destW; x++) {
      final int x0 = x * 2;
      final int x1 = math.min(x0 + 1, width - 1);
      final int i00 = (y0 * width + x0) * 4;
      final int i10 = (y0 * width + x1) * 4;
      final int i01 = (y1 * width + x0) * 4;
      final int i11 = (y1 * width + x1) * 4;
      final int di = (y * destW + x) * 4;
      for (int c = 0; c < 4; c++) {
        out[di + c] =
            ((src[i00 + c] + src[i10 + c] + src[i01 + c] + src[i11 + c]) / 4)
                .round();
      }
    }
  }
  return out;
}

Uint8List _nearestResizeRgba(
  Uint8List src,
  int srcW,
  int srcH,
  int destW,
  int destH,
) {
  final Uint8List out = Uint8List(destW * destH * 4);
  for (int y = 0; y < destH; y++) {
    final int sy = ((y * srcH) / destH).floor().clamp(0, srcH - 1);
    for (int x = 0; x < destW; x++) {
      final int sx = ((x * srcW) / destW).floor().clamp(0, srcW - 1);
      final int si = (sy * srcW + sx) * 4;
      final int di = (y * destW + x) * 4;
      out[di] = src[si];
      out[di + 1] = src[si + 1];
      out[di + 2] = src[si + 2];
      out[di + 3] = src[si + 3];
    }
  }
  return out;
}

/// Logical width of the 576-dot slip on the desktop simulator card.
double thermalPreviewCardWidth(double maxLogicalWidth) {
  if (!maxLogicalWidth.isFinite || maxLogicalWidth <= 0) {
    return 400;
  }
  if (maxLogicalWidth < 380) {
    return maxLogicalWidth;
  }
  return maxLogicalWidth.clamp(380, 420);
}

/// Sizes the 576-dot buffer so monitor pixels are integer thermal dots when they fit.
({double logicalWidth, double logicalHeight, int zoom}) thermalSimulatorLayout({
  required double devicePixelRatio,
  required double maxLogicalWidth,
  int dotsWidth = ReceiptProofRaster.dots80mm,
  required int dotsHeight,
}) {
  final double dpr = devicePixelRatio <= 0 ? 1 : devicePixelRatio;
  final double maxW = maxLogicalWidth.isFinite && maxLogicalWidth > 0
      ? maxLogicalWidth
      : dotsWidth / dpr;
  final int maxPhysical = math.max(1, (maxW * dpr).floor());
  final int zoom = maxPhysical ~/ dotsWidth;
  if (zoom >= 1) {
    return (
      logicalWidth: dotsWidth * zoom / dpr,
      logicalHeight: dotsHeight * zoom / dpr,
      zoom: zoom,
    );
  }
  final double scale = maxPhysical / dotsWidth;
  return (
    logicalWidth: maxPhysical / dpr,
    logicalHeight: dotsHeight * scale / dpr,
    zoom: 0,
  );
}

/// Builds the on-screen slip from the same 1-bit 576-dot raster the printer burns.
Uint8List composeThermalPreviewPng({
  required Uint8List receiptPng,
  Uint8List? proofJpeg,
  int maxWidth = ReceiptProofRaster.dots80mm,
}) {
  final img.Image? decoded = img.decodeImage(receiptPng);
  if (decoded == null || decoded.width <= 0) {
    throw StateError('Could not decode receipt preview');
  }
  final img.Image receipt = decoded.convert(numChannels: 4);
  final Uint8List rgba = Uint8List.fromList(
    receipt.getBytes(order: img.ChannelOrder.rgba),
  );
  final ({Uint8List rgba, int width, int height}) sharp =
      sharpRgbaToThermalWidth(
        rgba,
        receipt.width,
        receipt.height,
        maxWidth,
      );
  // [proofJpeg] stays on the isolate job signature; the captured slip
  // already includes any transfer photo that should print.
  return rgbaToThermalPreviewPng(
    sharp.rgba,
    sharp.width,
    sharp.height,
  );
}
