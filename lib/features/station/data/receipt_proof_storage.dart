import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../../../services/database_helper.dart';
import 'receipt_proof_raster.dart';

/// JPEG proofs next to the station DB (`C:\FuelPointData\receipt_proofs`).
class ReceiptProofStorage {
  ReceiptProofStorage({DatabaseHelper? db})
    : _db = db ?? DatabaseHelper.instance;

  final DatabaseHelper _db;

  static const String folderName = 'receipt_proofs';
  static const String _contrastKey = 'proof_tune_contrast_v3';
  static const String _brightnessKey = 'proof_tune_brightness_v3';
  static const String _thresholdKey = 'proof_tune_threshold_v3';
  static const String _noiseKey = 'proof_tune_noise_v3';
  static const String _ditherKey = 'proof_tune_dither_v3';
  static const String _tintKey = 'proof_tune_tint_v3';

  static String fileName({required int tokenNo, required DateTime at}) {
    final String stamp =
        '${at.year.toString().padLeft(4, '0')}'
        '${at.month.toString().padLeft(2, '0')}'
        '${at.day.toString().padLeft(2, '0')}_'
        '${at.hour.toString().padLeft(2, '0')}'
        '${at.minute.toString().padLeft(2, '0')}'
        '${at.second.toString().padLeft(2, '0')}';
    return 'proof_${tokenNo}_$stamp.jpg';
  }

  Future<ProofTune> loadTune() async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    final int dither = prefs.getInt(_ditherKey) ?? 0;
    final int tint = prefs.getInt(_tintKey) ?? 0;
    return ProofTune(
      contrast: prefs.getDouble(_contrastKey) ?? ProofTune.defaultContrast,
      brightness:
          prefs.getDouble(_brightnessKey) ?? ProofTune.defaultBrightness,
      threshold: prefs.getDouble(_thresholdKey) ?? ProofTune.defaultThreshold,
      paperNoise: prefs.getDouble(_noiseKey) ?? ProofTune.defaultPaperNoise,
      ditherMode: ThermalDitherMode
          .values[dither.clamp(0, ThermalDitherMode.values.length - 1)],
      paperTint: ThermalPaperTint
          .values[tint.clamp(0, ThermalPaperTint.values.length - 1)],
    ).clamp();
  }

  Future<void> saveTune(ProofTune tune) async {
    final ProofTune clamped = tune.clamp();
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_contrastKey, clamped.contrast);
    await prefs.setDouble(_brightnessKey, clamped.brightness);
    await prefs.setDouble(_thresholdKey, clamped.threshold);
    await prefs.setDouble(_noiseKey, clamped.paperNoise);
    await prefs.setInt(_ditherKey, clamped.ditherMode.index);
    await prefs.setInt(_tintKey, clamped.paperTint.index);
  }

  /// Writes [bytes] unchanged. Caller must pass a portrait, cropped JPEG.
  Future<String> saveJpeg({
    required int tokenNo,
    required Uint8List bytes,
    DateTime? at,
  }) async {
    final String root = await _db.dataDirectoryPath;
    final String dirPath = p.join(root, folderName);
    final String path = p.join(
      dirPath,
      fileName(tokenNo: tokenNo, at: at ?? DateTime.now()),
    );
    await Isolate.run(() {
      Directory(dirPath).createSync(recursive: true);
      File(path).writeAsBytesSync(bytes, flush: true);
    });
    return path;
  }
}
