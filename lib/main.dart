import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'db.dart';
import 'logic.dart';
import 'pages.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AppDb.init();
  if (AppDb.justSeeded) await Logic.recompute();
  runApp(const UokApp());
}

const kInk = Color(0xFF17485B);
const kPaper = Color(0xFFF2F5F7);
const kAmber = Color(0xFFB7791F);

class UokApp extends StatelessWidget {
  const UokApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'متابعة الطلاب والمقررات',
      debugShowCheckedModeBanner: false,
      locale: const Locale('ar'),
      supportedLocales: const [Locale('ar')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(seedColor: kInk, primary: kInk, secondary: kAmber),
        scaffoldBackgroundColor: kPaper,
        fontFamily: 'Segoe UI',
      ),
      home: const Shell(),
    );
  }
}

class Shell extends StatefulWidget {
  const Shell({super.key});
  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  int _i = 0;
  int _refresh = 0; // يزداد عند تغيّر البيانات ليُعاد بناء الصفحات

  void _changed() => setState(() => _refresh++);

  @override
  Widget build(BuildContext context) {
    final pages = <Widget>[
      FilesPage(key: ValueKey('f$_refresh'), onChanged: _changed),
      CoursesPage(key: ValueKey('c$_refresh')),
      RequirementsPage(key: ValueKey('r$_refresh'), onChanged: _changed),
      SharedPage(key: ValueKey('s$_refresh'), onChanged: _changed),
      GraduatesPage(key: ValueKey('g$_refresh')),
      SettingsPage(key: ValueKey('t$_refresh'), onChanged: _changed),
    ];
    const items = [
      (Icons.upload_file_outlined, Icons.upload_file, 'الملفات'),
      (Icons.menu_book_outlined, Icons.menu_book, 'المقررات'),
      (Icons.rule_outlined, Icons.rule, 'المتطلبات'),
      (Icons.share_outlined, Icons.share, 'المشتركة'),
      (Icons.school_outlined, Icons.school, 'الخريجون'),
      (Icons.settings_outlined, Icons.settings, 'الإعدادات'),
    ];
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        body: Row(
          children: [
            NavigationRail(
              selectedIndex: _i,
              onDestinationSelected: (v) => setState(() => _i = v),
              labelType: NavigationRailLabelType.all,
              backgroundColor: Colors.white,
              destinations: [
                for (final it in items)
                  NavigationRailDestination(
                    icon: Icon(it.$1),
                    selectedIcon: Icon(it.$2),
                    label: Text(it.$3),
                  ),
              ],
            ),
            const VerticalDivider(width: 1),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: pages[_i],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
