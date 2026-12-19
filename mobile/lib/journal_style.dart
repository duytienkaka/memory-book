import 'dart:ui' show SemanticsRole;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

const paper = Color(0xFFFFF8FC);
const cream = Color(0xFFF5EBF7);
const journalLine = Color(0xFFE7D7EB);
const cameraCanvas = Color(0xFF231428);
const cameraTile = Color(0xFF382440);
const cameraGold = Color(0xFFFF9E5D);
const cameraMuted = Color(0xFFD1BED7);
const ink = Color(0xFF341A3F);
const plum = Color(0xFF75428C);
const clay = Color(0xFFA53C54);
const muted = Color(0xFF705D79);

const lavender = Color(0xFFE9D6F2);
const driveLinked = Color(0xFF208353);

const journalSystemUi = SystemUiOverlayStyle(
  statusBarColor: Colors.transparent,
  statusBarIconBrightness: Brightness.dark,
  statusBarBrightness: Brightness.light,
  systemNavigationBarColor: cream,
  systemNavigationBarIconBrightness: Brightness.dark,
);

const cameraSystemUi = SystemUiOverlayStyle(
  statusBarColor: Colors.transparent,
  statusBarIconBrightness: Brightness.light,
  statusBarBrightness: Brightness.dark,
  systemNavigationBarColor: cameraCanvas,
  systemNavigationBarIconBrightness: Brightness.light,
);

const journalTitle = TextStyle(
  color: ink,
  fontWeight: FontWeight.w800,
  fontSize: 24,
  letterSpacing: -.65,
  height: 1.18,
);

const journalCoverColors = <String, Color>{
  'fern': Color(0xFF426655),
  'peach': Color(0xFF9E5B50),
  'lake': Color(0xFF38607A),
  'lilac': Color(0xFF726284),
  'ochre': Color(0xFF91642F),
  'cocoa': Color(0xFF61483C),
};

ThemeData journalTheme() {
  final base = ThemeData(
    scaffoldBackgroundColor: cream,
    colorScheme: ColorScheme.fromSeed(
      seedColor: plum,
      surface: paper,
      onSurface: ink,
      primary: plum,
      onPrimary: paper,
      error: clay,
    ),
  );
  final button = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(15),
  );
  final border = OutlineInputBorder(
    borderRadius: BorderRadius.circular(15),
    borderSide: const BorderSide(color: journalLine),
  );
  return base.copyWith(
    appBarTheme: const AppBarThemeData(
      backgroundColor: cream,
      foregroundColor: ink,
      surfaceTintColor: Colors.transparent,
      titleTextStyle: journalTitle,
      centerTitle: false,
      systemOverlayStyle: journalSystemUi,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(0, 48),
        shape: button,
        textStyle: const TextStyle(fontWeight: FontWeight.w700),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, 48),
        shape: button,
        side: const BorderSide(color: journalLine),
      ),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: paper,
      surfaceTintColor: Colors.transparent,
      showDragHandle: true,
      dragHandleColor: journalLine,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
    ),
    dialogTheme: const DialogThemeData(
      backgroundColor: paper,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(26)),
      ),
      titleTextStyle: journalTitle,
    ),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: cream,
      border: border,
      enabledBorder: border,
      focusedBorder: border.copyWith(
        borderSide: const BorderSide(color: plum, width: 2),
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 15, vertical: 15),
      labelStyle: const TextStyle(color: muted),
    ),
    snackBarTheme: const SnackBarThemeData(
      backgroundColor: ink,
      contentTextStyle: TextStyle(color: paper),
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(14)),
      ),
    ),
  );
}

class JournalHeading extends StatelessWidget {
  const JournalHeading(this.title, {super.key, this.subtitle, this.trailing});

  final String title;
  final String? subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: journalTitle),
            if (subtitle != null) ...[
              const SizedBox(height: 5),
              Text(
                subtitle!,
                style: const TextStyle(color: muted, height: 1.35),
              ),
            ],
          ],
        ),
      ),
      if (trailing != null) ...[const SizedBox(width: 8), trailing!],
    ],
  );
}

class JournalBookCover extends StatelessWidget {
  const JournalBookCover({
    super.key,
    required this.color,
    this.width = 44,
    this.height = 54,
  });

  final Color color;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) => Container(
    width: width,
    height: height,
    decoration: BoxDecoration(
      color: color,
      borderRadius: const BorderRadius.horizontal(
        left: Radius.circular(5),
        right: Radius.circular(9),
      ),
      boxShadow: const [
        BoxShadow(
          color: Color(0x2627352B),
          blurRadius: 9,
          offset: Offset(2, 5),
        ),
      ],
      border: const Border(bottom: BorderSide(color: journalLine, width: 3)),
    ),
    foregroundDecoration: const BoxDecoration(
      border: Border(left: BorderSide(color: Color(0x30000000), width: 6)),
      borderRadius: BorderRadius.horizontal(left: Radius.circular(5)),
    ),
    alignment: Alignment.center,
    child: Icon(Icons.auto_stories_outlined, color: paper, size: width * .46),
  );
}

class JournalEmpty extends StatelessWidget {
  const JournalEmpty({
    super.key,
    required this.icon,
    required this.title,
    this.detail,
    this.action,
    this.dark = false,
  });

  final IconData icon;
  final String title;
  final String? detail;
  final Widget? action;
  final bool dark;

  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 58,
            height: 58,
            decoration: BoxDecoration(
              color: dark ? cameraTile : paper,
              borderRadius: BorderRadius.circular(18),
            ),
            child: Icon(icon, color: dark ? cameraGold : plum, size: 27),
          ),
          const SizedBox(height: 12),
          Text(
            title,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: dark ? paper : ink,
              fontSize: 17,
              fontWeight: FontWeight.w800,
            ),
          ),
          if (detail != null) ...[
            const SizedBox(height: 4),
            Text(
              detail!,
              textAlign: TextAlign.center,
              style: TextStyle(color: dark ? cameraMuted : muted, height: 1.4),
            ),
          ],
          if (action != null) ...[const SizedBox(height: 12), action!],
        ],
      ),
    ),
  );
}

class JournalNavigation extends StatelessWidget {
  const JournalNavigation({
    super.key,
    required this.index,
    required this.onSelect,
  });

  final int index;
  final ValueChanged<int> onSelect;

  static const destinations = [
    (icon: Icons.camera_alt_outlined, label: 'Chụp'),
    (icon: Icons.image_outlined, label: 'Album'),
    (icon: Icons.settings_outlined, label: 'Cài đặt'),
  ];

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: const Color(0xFFFBF1FC),
    child: SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
        child: Semantics(
          role: SemanticsRole.tabBar,
          child: Row(
            children: [
              for (final (position, destination) in destinations.indexed)
                Expanded(
                  child: Semantics(
                    role: SemanticsRole.tab,
                    selected: position == index,
                    label: destination.label,
                    onTap: () => onSelect(position),
                    child: ExcludeSemantics(
                      child: Material(
                        color: position == index
                            ? lavender
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(24),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: () => onSelect(position),
                          child: ExcludeSemantics(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 6),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(destination.icon, color: ink, size: 23),
                                  const SizedBox(height: 3),
                                  Text(
                                    destination.label,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: ink,
                                      fontSize: 13,
                                      fontWeight: position == index
                                          ? FontWeight.w800
                                          : FontWeight.w600,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    ),
  );
}

class CaptureFlash extends CustomPainter {
  CaptureFlash(this.animation) : super(repaint: animation);

  final Animation<double> animation;

  @override
  void paint(Canvas canvas, Size size) {
    final elapsed = ((animation.value - .36) / .64).clamp(0.0, 1.0);
    final strength = 1 - Curves.easeOut.transform(elapsed);
    if (strength <= 0 || size.shortestSide < 8) return;
    final frame = RRect.fromRectAndRadius(
      (Offset.zero & size).deflate(2),
      const Radius.circular(24),
    );
    canvas.drawRRect(
      frame,
      Paint()..color = Colors.white.withValues(alpha: .19 * strength),
    );
    canvas.drawRRect(
      frame,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 10
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5)
        ..color = Colors.white.withValues(alpha: .95 * strength),
    );
    canvas.drawRRect(
      frame,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..color = Colors.white.withValues(alpha: strength),
    );
  }

  @override
  bool shouldRepaint(CaptureFlash oldDelegate) =>
      oldDelegate.animation != animation;
}
