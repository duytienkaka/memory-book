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

  @override
  Widget build(BuildContext context) => NavigationBar(
    height: 65,
    backgroundColor: paper,
    indicatorColor: lavender,
    selectedIndex: index,
    onDestinationSelected: onSelect,
    destinations: const [
      NavigationDestination(
        icon: Icon(Icons.camera_alt_outlined),
        label: 'Chụp',
      ),
      NavigationDestination(icon: Icon(Icons.photo_outlined), label: 'Album'),
      NavigationDestination(
        icon: Icon(Icons.settings_outlined),
        label: 'Cài đặt',
      ),
    ],
  );
}
