import 'package:flutter/material.dart';

String fileExtension(String name) {
  final clean = name.split('?').first.split('#').first;
  final i = clean.lastIndexOf('.');
  return (i < 0 || i == clean.length - 1)
      ? ''
      : clean.substring(i + 1).toLowerCase();
}

class FileTypeVisual {
  final String label;
  final Color color;
  final IconData? icon;

  const FileTypeVisual(this.label, this.color, {this.icon});

  static FileTypeVisual of(String ext) {
    switch (ext.toLowerCase().trim()) {
      case 'pdf':
        return const FileTypeVisual('PDF', Color(0xFFD7263D));
      case 'doc':
      case 'docx':
      case 'rtf':
      case 'odt':
      case 'pages':
        return const FileTypeVisual('DOC', Color(0xFF2B6CB0));
      case 'xls':
      case 'xlsx':
      case 'csv':
      case 'ods':
      case 'numbers':
        return const FileTypeVisual('XLS', Color(0xFF1E8E4E));
      case 'ppt':
      case 'pptx':
      case 'key':
        return const FileTypeVisual('PPT', Color(0xFFD9622B));
      case 'zip':
      case 'rar':
      case '7z':
      case 'tar':
      case 'gz':
      case 'bz2':
        return const FileTypeVisual(
          'ZIP',
          Color(0xFF8D6E63),
          icon: Icons.folder_zip_rounded,
        );
      case 'apk':
        return const FileTypeVisual(
          'APK',
          Color(0xFF2E9E5B),
          icon: Icons.android_rounded,
        );
      case 'mp3':
      case 'm4a':
      case 'wav':
      case 'aac':
      case 'ogg':
      case 'opus':
      case 'flac':
        return const FileTypeVisual(
          'AUD',
          Color(0xFF7E57C2),
          icon: Icons.graphic_eq_rounded,
        );
      case 'txt':
      case 'log':
        return const FileTypeVisual('TXT', Color(0xFF546E7A));
      case 'md':
      case 'markdown':
        return const FileTypeVisual('MD', Color(0xFF455A64));
      case 'json':
      case 'yaml':
      case 'yml':
      case 'toml':
        return const FileTypeVisual('JSON', Color(0xFF00897B));
      case 'xml':
      case 'html':
      case 'htm':
      case 'svg':
        return const FileTypeVisual('HTML', Color(0xFFE65100));
      case 'dart':
      case 'kt':
      case 'java':
      case 'swift':
      case 'py':
      case 'js':
      case 'ts':
      case 'jsx':
      case 'tsx':
      case 'c':
      case 'cpp':
      case 'h':
      case 'hpp':
      case 'cs':
      case 'go':
      case 'rs':
      case 'rb':
      case 'php':
      case 'sh':
      case 'sql':
      case 'css':
      case 'scss':
        return const FileTypeVisual(
          'CODE',
          Color(0xFF3949AB),
          icon: Icons.code_rounded,
        );
      case 'vcf':
        return const FileTypeVisual(
          'VCF',
          Color(0xFF0288D1),
          icon: Icons.contact_page_rounded,
        );
      case 'epub':
      case 'mobi':
        return const FileTypeVisual(
          'BOOK',
          Color(0xFF6D4C41),
          icon: Icons.menu_book_rounded,
        );
      case 'ttf':
      case 'otf':
      case 'woff':
      case 'woff2':
        return const FileTypeVisual(
          'FONT',
          Color(0xFF5E35B1),
          icon: Icons.font_download_rounded,
        );
      case 'ics':
        return const FileTypeVisual(
          'ICS',
          Color(0xFFC62828),
          icon: Icons.event_rounded,
        );
      default:
        final l = ext.isEmpty ? 'FILE' : ext.toUpperCase();
        return FileTypeVisual(
          l.length > 4 ? l.substring(0, 4) : l,
          const Color(0xFF6B7780),
        );
    }
  }
}

class FileTypeBadge extends StatelessWidget {
  final String ext;
  final double size;

  const FileTypeBadge({
    super.key,
    required this.ext,
    this.size = 44,
  });

  @override
  Widget build(BuildContext context) {
    final v = FileTypeVisual.of(ext);
    final w = size * 0.82;
    return SizedBox(
      width: w,
      height: size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Positioned.fill(
            child: CustomPaint(
              painter: _PagePainter(
                v.color,
                v.icon != null ? '' : v.label,
              ),
            ),
          ),
          if (v.icon != null)
            Positioned(
              bottom: size * 0.16,
              child: Icon(
                v.icon,
                size: size * 0.40,
                color: Colors.white,
              ),
            ),
        ],
      ),
    );
  }
}

class _PagePainter extends CustomPainter {
  final Color color;
  final String label;

  _PagePainter(this.color, this.label);

  @override
  void paint(Canvas c, Size s) {
    final w = s.width;
    final h = s.height;
    final f = w * 0.34;
    final r = w * 0.12;

    final page = Path()
      ..moveTo(0, r)
      ..quadraticBezierTo(0, 0, r, 0)
      ..lineTo(w - f, 0)
      ..lineTo(w, f)
      ..lineTo(w, h - r)
      ..quadraticBezierTo(w, h, w - r, h)
      ..lineTo(r, h)
      ..quadraticBezierTo(0, h, 0, h - r)
      ..close();
    c.drawPath(page, Paint()..color = color);

    final fold = Path()
      ..moveTo(w - f, 0)
      ..lineTo(w - f, f)
      ..lineTo(w, f)
      ..close();
    c.drawPath(fold, Paint()..color = Colors.white.withValues(alpha: 0.4));

    if (label.isEmpty) return;

    final tp = TextPainter(
      text: TextSpan(
        text: label,
        style: TextStyle(
          color: Colors.white,
          fontWeight: FontWeight.w800,
          fontSize: label.length > 3 ? h * 0.20 : h * 0.25,
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout(maxWidth: w);
    tp.paint(c, Offset((w - tp.width) / 2, h * 0.58));
  }

  @override
  bool shouldRepaint(_PagePainter o) => o.color != color || o.label != label;
}
