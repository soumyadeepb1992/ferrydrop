import 'package:material_ui/material_ui.dart';
import 'package:qr/qr.dart';

/// A QR code. It is always dark on white, because many cameras cannot read the
/// reverse.
class QrCodeView extends StatelessWidget {
  const QrCodeView({required this.data, required this.label, super.key});

  final String data;
  final String label;

  @override
  Widget build(BuildContext context) => Semantics(
    image: true,
    label: label,
    child: AspectRatio(
      aspectRatio: 1,
      child: CustomPaint(
        painter: _QrPainter(
          QrImage(QrCode(payload: QrPayload.fromString(data))),
        ),
      ),
    ),
  );
}

class _QrPainter extends CustomPainter {
  _QrPainter(this._image);

  /// The blank border that scanners need, in squares.
  static const _border = 4;

  final QrImage _image;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRRect(
      RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(12)),
      Paint()..color = const Color(0xFFFFFFFF),
    );
    final count = _image.moduleCount;
    final side = size.width / (count + 2 * _border);
    // Without smoothing there are no thin gaps between the squares.
    final dark = Paint()
      ..color = const Color(0xFF000000)
      ..isAntiAlias = false;
    for (var row = 0; row < count; row++) {
      for (var column = 0; column < count; column++) {
        if (!_image.isDark(row, column)) continue;
        canvas.drawRect(
          Rect.fromLTWH(
            (column + _border) * side,
            (row + _border) * side,
            side,
            side,
          ),
          dark,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_QrPainter old) => old._image != _image;
}
