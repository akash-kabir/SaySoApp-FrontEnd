import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

class AudioRecordingResult {
  final Uint8List audioBytes;
  final int durationMs;
  final List<double> waveforms;

  const AudioRecordingResult({
    required this.audioBytes,
    required this.durationMs,
    required this.waveforms,
  });
}

class AudioRecordingService {
  static final AudioRecorder _recorder = AudioRecorder();
  static bool _isRecording = false;
  static DateTime? _recordStartTime;
  static Timer? _amplitudeTimer;
  static final List<double> _waveformSamples = [];

  /// Starts recording AAC audio to a temporary file, tracking live amplitudes
  static Future<bool> startRecording() async {
    try {
      final hasPerm = await _recorder.hasPermission();
      if (!hasPerm) return false;

      final tempDir = await getTemporaryDirectory();
      final filePath =
          '${tempDir.path}/sayso_voice_${DateTime.now().millisecondsSinceEpoch}.m4a';

      _waveformSamples.clear();
      _recordStartTime = DateTime.now();

      await _recorder.start(
        const RecordConfig(
          encoder: AudioEncoder.aacLc,
          numChannels: 1,
          bitRate: 32000,
          sampleRate: 24000,
        ),
        path: filePath,
      );

      _isRecording = true;

      // Sample amplitudes every 100ms for accurate waveform visualization
      _amplitudeTimer?.cancel();
      _amplitudeTimer = Timer.periodic(const Duration(milliseconds: 100), (
        _,
      ) async {
        if (!_isRecording) return;
        try {
          final amp = await _recorder.getAmplitude();
          // Current amplitude in dBFS (usually -160 to 0)
          // Normalize to 0.0 -> 1.0 range
          final currentDb = amp.current.clamp(-60.0, 0.0);
          final normalized = (currentDb + 60.0) / 60.0;
          _waveformSamples.add(normalized.clamp(0.05, 1.0));
        } catch (_) {}
      });

      return true;
    } catch (e) {
      debugPrint('⚠️ Error starting audio recording: $e');
      _isRecording = false;
      return false;
    }
  }

  /// Stops recording and returns the raw bytes, duration, and downsampled waveforms
  static Future<AudioRecordingResult?> stopRecording() async {
    _amplitudeTimer?.cancel();
    if (!_isRecording) return null;

    try {
      final path = await _recorder.stop();
      _isRecording = false;

      if (path == null) return null;
      final file = File(path);
      if (!await file.exists()) return null;

      final bytes = await file.readAsBytes();
      final durationMs = _recordStartTime != null
          ? DateTime.now().difference(_recordStartTime!).inMilliseconds
          : 0;

      // Only valid if duration >= 600ms
      if (durationMs < 600 || bytes.isEmpty) {
        try {
          await file.delete();
        } catch (_) {}
        return null;
      }

      // Downsample waveforms to ~30 uniform bars for the chat bubble
      final waveforms = _resampleWaveforms(_waveformSamples, targetCount: 30);

      // Clean up temporary recording file now that bytes are in memory
      try {
        await file.delete();
      } catch (_) {}

      return AudioRecordingResult(
        audioBytes: bytes,
        durationMs: durationMs,
        waveforms: waveforms,
      );
    } catch (e) {
      debugPrint('⚠️ Error stopping recording: $e');
      _isRecording = false;
      return null;
    }
  }

  /// Cancels recording and discards audio file
  static Future<void> cancelRecording() async {
    _amplitudeTimer?.cancel();
    if (!_isRecording) return;
    try {
      final path = await _recorder.stop();
      _isRecording = false;
      if (path != null) {
        final f = File(path);
        if (await f.exists()) await f.delete();
      }
    } catch (_) {
      _isRecording = false;
    }
  }

  /// Resamples raw waveform points into targetCount uniformly spaced points
  static List<double> _resampleWaveforms(
    List<double> raw, {
    int targetCount = 30,
  }) {
    if (raw.isEmpty) {
      return List.filled(targetCount, 0.2);
    }
    if (raw.length <= targetCount) {
      if (raw.length == 1) {
        return List<double>.filled(targetCount, raw.first);
      }
      final List<double> res = [];
      for (int i = 0; i < targetCount; i++) {
        final double pos = (i / (targetCount - 1)) * (raw.length - 1);
        final int lo = pos.floor();
        final int hi = min(pos.ceil(), raw.length - 1);
        final double t = pos - lo;
        res.add((raw[lo] * (1.0 - t)) + (raw[hi] * t));
      }
      return res;
    }

    final List<double> result = [];
    final double step = raw.length / targetCount;
    for (int i = 0; i < targetCount; i++) {
      final int start = (i * step).floor();
      final int end = min(((i + 1) * step).ceil(), raw.length);
      double maxVal = 0.05;
      for (int j = start; j < end; j++) {
        if (raw[j] > maxVal) maxVal = raw[j];
      }
      result.add(maxVal);
    }
    return result;
  }
}
