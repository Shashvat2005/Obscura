import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:obscura/home.dart';
import 'package:obscura/theme.dart';

/// Top-level notifier so the app (and other widgets) can switch theme at runtime.
final ValueNotifier<ThemeMode> themeNotifier = ValueNotifier(ThemeMode.light);

/// Convenience setter that persists the choice and notifies listeners.
Future<void> setDarkModeEnabled(bool enabled) async {
  final sp = await SharedPreferences.getInstance();
  await sp.setBool('dark_mode', enabled);
  themeNotifier.value = enabled ? ThemeMode.dark : ThemeMode.light;
}

class MyApp extends StatefulWidget {
  const MyApp({super.key});

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> {
  // load stored preference at startup
  @override
  void initState() {
    super.initState();
    _loadThemePreference();
  }

  Future<void> _loadThemePreference() async {
    final sp = await SharedPreferences.getInstance();
    final enabled = sp.getBool('dark_mode') ?? false;
    themeNotifier.value = enabled ? ThemeMode.dark : ThemeMode.light;
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: themeNotifier,
      builder: (context, mode, _) {
        return MaterialApp(
          debugShowCheckedModeBanner: false,
          title: 'Obscura',
          theme: buildObscuraTheme(Brightness.light),
          darkTheme: buildObscuraTheme(Brightness.dark),
          themeMode: mode,
          home: const HomePage(),
        );
      },
    );
  }
}
