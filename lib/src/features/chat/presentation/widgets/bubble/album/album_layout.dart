import 'dart:ui';

/// Pure geometry calculator for 2/3/4+ WhatsApp-style media album grids.
abstract final class AlbumLayout {
  static const double gap = 2.0;

  static ({List<Rect> cells, Size size}) compute(int count, double width) {
    if (count <= 0 || width <= 0) {
      return (cells: const <Rect>[], size: Size.zero);
    }

    final k = width / 270.0;
    if (count == 1) {
      final h = 180.0 * k;
      return (
        cells: <Rect>[Rect.fromLTWH(0, 0, width, h)],
        size: Size(width, h),
      );
    }

    if (count == 2) {
      final cellW = (width - gap) / 2;
      final h = 150.0 * k;
      return (
        cells: <Rect>[
          Rect.fromLTWH(0, 0, cellW, h),
          Rect.fromLTWH(cellW + gap, 0, cellW, h),
        ],
        size: Size(width, h),
      );
    }

    if (count == 3) {
      final leftW = (width - gap) / 2;
      final rightW = width - gap - leftW;
      final totalH = 180.0 * k;
      final halfH = (totalH - gap) / 2;
      return (
        cells: <Rect>[
          Rect.fromLTWH(0, 0, leftW, totalH),
          Rect.fromLTWH(leftW + gap, 0, rightW, halfH),
          Rect.fromLTWH(leftW + gap, halfH + gap, rightW, totalH - halfH - gap),
        ],
        size: Size(width, totalH),
      );
    }

    // 4 or more items -> 2x2 grid; extra count badge sits on cell 3.
    final cellW = (width - gap) / 2;
    final cellH = 110.0 * k;
    final totalH = cellH * 2 + gap;
    return (
      cells: <Rect>[
        Rect.fromLTWH(0, 0, cellW, cellH),
        Rect.fromLTWH(cellW + gap, 0, cellW, cellH),
        Rect.fromLTWH(0, cellH + gap, cellW, cellH),
        Rect.fromLTWH(cellW + gap, cellH + gap, cellW, cellH),
      ],
      size: Size(width, totalH),
    );
  }
}
