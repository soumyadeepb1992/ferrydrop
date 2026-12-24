String formatSize(int bytes) {
  const units = ['bytes', 'KB', 'MB', 'GB', 'TB'];
  var value = bytes.toDouble();
  var unit = 0;
  while (value >= 1000 && unit < units.length - 1) {
    value /= 1000;
    unit++;
  }
  final digits = unit > 1 && value < 100 ? 1 : 0;
  return '${value.toStringAsFixed(digits)} ${units[unit]}';
}

String formatTimeLeft(Duration left) {
  if (left < const Duration(minutes: 1)) return 'less than a minute left';
  final minutes = (left.inSeconds / 60).round();
  if (minutes < 60) return 'about $minutes min left';
  return 'about ${minutes ~/ 60} h ${minutes % 60} min left';
}

String formatFileCount(int count) => count == 1 ? '1 file' : '$count files';
