/// Upload metadata staged with the encrypted file.
Map<String, dynamic> fileFields(String name, int size) => {
  'media_type': 'file',
  'file_name': name,
  'file_size': size,
};

Map<String, dynamic> voiceFields(int durationMs, List<double> waveforms) => {
  'media_type': 'audio',
  'duration_ms': durationMs,
  'waveforms': waveforms,
};
