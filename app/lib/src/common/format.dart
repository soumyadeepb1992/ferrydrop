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
  // In steps of five seconds until the end, so that the number does not jump
  // around with small changes in speed.
  var seconds = left.inSeconds < 1 ? 1 : left.inSeconds;
  if (seconds > 10) seconds = (seconds / 5).ceil() * 5;
  if (seconds == 1) return 'about 1 second left';
  if (seconds < 60) return 'about $seconds seconds left';
  final minutes = (seconds / 60).round();
  if (minutes < 60) return 'about $minutes min left';
  return 'about ${minutes ~/ 60} h ${minutes % 60} min left';
}

String formatFileCount(int count) => count == 1 ? '1 file' : '$count files';
