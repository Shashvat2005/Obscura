import 'dart:async';

import 'package:flutter/services.dart';

import 'Components/folder_dialogs.dart';
import 'Components/lock_screen.dart';
import 'Helpers/auth_service.dart';
import 'services/folders.dart';
import 'services/media_files.dart';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:obscura/home.dart';

/// Top-level notifier so the app (and other widgets) can switch theme at runtime.
final ValueNotifier<ThemeMode> themeNotifier = ValueNotifier(ThemeMode.light);

/// Convenience setter that persists the choice and notifies listeners.
Future<void> setDarkModeEnabled(bool enabled) async {
  final sp = await SharedPreferences.getInstance();
  await sp.setBool('dark_mode', enabled);
  themeNotifier.value = enabled ? ThemeMode.dark : ThemeMode.light;
}

class MyApp extends StatefulWidget {
  const MyApp({
    super.key,
    this.folders,
    this.auth,
    this.chooseDirectory,
    this.media = const MediaFiles(),
  });
  final Folders? folders;
  final AuthService? auth;
  final Future<String?> Function()? chooseDirectory;
  final MediaFiles media;

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> with WidgetsBindingObserver {
  late final AuthService _auth = widget.auth ?? AuthService();
  GlobalKey<NavigatorState> _navigator = GlobalKey<NavigatorState>();
  Timer? _inactivity;
  SharedPreferences? _prefs;
  bool _enabled = false;
  bool _locked = false;
  bool _ready = false;
  bool _loadFailed = false;
  bool _configuring = false;
  int _minutes = 5;
  bool _background = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    HardwareKeyboard.instance.addHandler(_onKey);
    _loadPreferences();
  }

  Future<void> _loadPreferences() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final enabled = await _auth.isEnabled();
      if (!mounted) return;
      themeNotifier.value = prefs.getBool('dark_mode') == true
          ? ThemeMode.dark
          : ThemeMode.light;
      setState(() {
        _prefs = prefs;
        _minutes = prefs.getInt('app_lock_minutes') ?? 5;
        _background = prefs.getBool('app_lock_background') ?? true;
        _enabled = enabled;
        _locked = enabled;
        _ready = true;
        _loadFailed = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadFailed = true);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_background &&
        (state == AppLifecycleState.hidden ||
            state == AppLifecycleState.paused ||
            state == AppLifecycleState.inactive)) {
      _lock();
    }
  }

  bool _onKey(KeyEvent event) {
    _resetTimer();
    return false;
  }

  void _resetTimer() {
    _inactivity?.cancel();
    if (_enabled && !_locked && _minutes > 0) {
      _inactivity = Timer(Duration(minutes: _minutes), _lock);
    }
  }

  void _lock() {
    if (!_enabled || _locked || !mounted) return;
    _inactivity?.cancel();
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
    setState(() {
      _locked = true;
      _navigator = GlobalKey<NavigatorState>();
    });
  }

  void _unlock() {
    setState(() {
      _locked = false;
      _navigator = GlobalKey<NavigatorState>();
    });
    _resetTimer();
  }

  Future<void> _configureLock() async {
    final context = _navigator.currentContext;
    if (context == null || _configuring) return;
    _configuring = true;
    try {
      await showDialog<void>(
        context: context,
        builder: (dialog) => StatefulBuilder(
          builder: (context, refresh) => AlertDialog(
            title: const Text('Application lock'),
            content: SizedBox(
              width: 340,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SwitchListTile(
                    title: const Text('Lock when the app loses focus'),
                    value: _background,
                    onChanged: (value) async {
                      await _prefs!.setBool('app_lock_background', value);
                      _background = value;
                      if (context.mounted) refresh(() {});
                    },
                  ),
                  ListTile(
                    title: const Text('Inactivity timeout'),
                    trailing: DropdownButton<int>(
                      value: _minutes,
                      items: const [0, 1, 5, 15, 30]
                          .map(
                            (n) => DropdownMenuItem(
                              value: n,
                              child: Text(n == 0 ? 'Off' : '$n min'),
                            ),
                          )
                          .toList(),
                      onChanged: (value) async {
                        if (value == null) return;
                        await _prefs!.setInt('app_lock_minutes', value);
                        _minutes = value;
                        _resetTimer();
                        if (context.mounted) refresh(() {});
                      },
                    ),
                  ),
                  TextButton(
                    onPressed: () async {
                      try {
                        final enabled = _enabled;
                        final passcode = await FolderDialogs.password(
                          context,
                          enabled
                              ? 'Confirm current passcode'
                              : 'Set passcode (8 characters or more)',
                          allowEmpty: false,
                          confirm: !enabled,
                        );
                        if (!context.mounted || passcode == null) return;
                        final ok = enabled
                            ? await _auth.disable(passcode)
                            : await _auth.enroll(passcode);
                        if (!mounted) return;
                        if (!ok) {
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text(
                                  'Could not change application lock.',
                                ),
                              ),
                            );
                          }
                          return;
                        }
                        _enabled = !enabled;
                        _resetTimer();
                        if (_enabled) {
                          _lock();
                        } else if (context.mounted) {
                          refresh(() {});
                        }
                      } catch (_) {
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text(
                                'Application lock storage is unavailable.',
                              ),
                            ),
                          );
                        }
                      }
                    },
                    child: Text(
                      _enabled
                          ? 'Disable application lock'
                          : 'Enable application lock',
                    ),
                  ),
                  if (_enabled)
                    TextButton(onPressed: _lock, child: const Text('Lock now')),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialog),
                child: const Text('Close'),
              ),
            ],
          ),
        ),
      );
    } finally {
      _configuring = false;
    }
  }

  @override
  void dispose() {
    _inactivity?.cancel();
    HardwareKeyboard.instance.removeHandler(_onKey);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final lightTheme = ThemeData(
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color(0xFF4DB6AC),
        brightness: Brightness.light,
        primary: const Color(0xFF4DB6AC),
        secondary: const Color(0xFF80CBC4),
        surface: const Color(0xFFE0F2F1),
        tertiary: const Color.fromARGB(255, 244, 255, 254),
      ),
      useMaterial3: true,
      appBarTheme: const AppBarTheme(
        backgroundColor: Color(0xFF4DB6AC),
        foregroundColor: Colors.white,
        elevation: 0,
      ),
      tabBarTheme: TabBarThemeData(
        labelColor: const Color(0xFF00796B),
        unselectedLabelColor: Colors.grey,
        indicator: const BoxDecoration(
          border: Border(
            bottom: BorderSide(color: Color(0xFF00796B), width: 2.0),
          ),
        ),
      ),
    );

    final darkTheme = ThemeData(
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color(0xFF4DB6AC),
        tertiary: const Color.fromARGB(255, 82, 82, 82),
        brightness: Brightness.dark,
      ),
      useMaterial3: true,
      appBarTheme: AppBarTheme(
        backgroundColor: Colors.grey[900],
        foregroundColor: Colors.white,
        elevation: 0,
      ),
      tabBarTheme: TabBarThemeData(
        labelColor: Colors.teal[200],
        unselectedLabelColor: Colors.grey[400],
        indicator: BoxDecoration(
          border: Border(
            bottom: BorderSide(color: Colors.teal[200]!, width: 2.0),
          ),
        ),
      ),
      scaffoldBackgroundColor: Colors.grey[900],
    );

    return ValueListenableBuilder<ThemeMode>(
      valueListenable: themeNotifier,
      builder: (context, mode, _) {
        return MaterialApp(
          debugShowCheckedModeBanner: false,
          title: 'Obscura Gallery',
          theme: lightTheme,
          darkTheme: darkTheme,
          themeMode: mode,
          navigatorKey: _navigator,
          builder: (context, child) => Listener(
            behavior: HitTestBehavior.translucent,
            onPointerDown: (_) => _resetTimer(),
            onPointerSignal: (_) => _resetTimer(),
            child: child,
          ),
          home: !_ready
              ? Scaffold(
                  body: Center(
                    child: _loadFailed
                        ? TextButton(
                            onPressed: _loadPreferences,
                            child: const Text(
                              'Could not read application lock. Retry',
                            ),
                          )
                        : const CircularProgressIndicator(),
                  ),
                )
              : _locked
              ? LockScreen(auth: _auth, onUnlock: _unlock)
              : HomePage(
                  folders: widget.folders,
                  media: widget.media,
                  chooseDirectory: widget.chooseDirectory,
                  openLockSettings: _configureLock,
                  sessionOpen: () => mounted && !_locked,
                ),
        );
      },
    );
  }
}
