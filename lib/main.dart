import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'screens/home_screen.dart';
import 'screens/settings_screen.dart';
import 'services/model_registry.dart';
import 'services/nvidia_api_service.dart';
import 'services/api_provider.dart';
import 'services/key_ring.dart';
import 'theme/app_theme.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final prefs = await SharedPreferences.getInstance();
  for (final p in ApiProvider.values) {
    await KeyRing.of(p).init(prefs);
  }
  if (prefs.getBool('api_provider_migrated') != true) {
    await prefs.setString('api_provider', ApiProvider.inferway.name);
    await prefs.setString(
      'inferway_selected_model',
      NvidiaApiService.defaultModel,
    );
    await prefs.setBool('api_provider_migrated', true);
  }
  // Each provider keeps its own cached model list and refresh status.
  await Future.wait([
    for (final provider in ApiProvider.values)
      ModelRegistry.forProvider(provider).init(prefs),
  ]);
  runApp(NvidiaChatApp(prefs: prefs));
}

class NvidiaChatApp extends StatefulWidget {
  final SharedPreferences prefs;
  const NvidiaChatApp({super.key, required this.prefs});

  @override
  State<NvidiaChatApp> createState() => _NvidiaChatAppState();
}

class _NvidiaChatAppState extends State<NvidiaChatApp> {
  bool _isDarkMode = true;

  @override
  void initState() {
    super.initState();
    _isDarkMode = widget.prefs.getBool('dark_mode') ?? true;
  }

  void _toggleTheme() {
    setState(() {
      _isDarkMode = !_isDarkMode;
      widget.prefs.setBool('dark_mode', _isDarkMode);
    });
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'AI Chat',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme(),
      darkTheme: AppTheme.darkTheme(),
      themeMode: _isDarkMode ? ThemeMode.dark : ThemeMode.light,
      initialRoute: '/',
      routes: {
        '/': (ctx) => HomeScreen(
          prefs: widget.prefs,
          onToggleTheme: _toggleTheme,
          isDarkMode: _isDarkMode,
        ),
        '/settings': (ctx) => SettingsScreen(prefs: widget.prefs),
      },
    );
  }
}
