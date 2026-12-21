import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../config/api_config.dart';

const _key = 'settings';

/// What the guided setup decided (which server the app talks to), what the user
/// chose when the app had no session yet (run without a server), and the design
/// (light/dark and the accent). All belong to one run, so they are one entry:
/// like SessionStore, a test store stays in memory.
///
/// It notifies, because the theme is read from here on every build; a colour the
/// settings page saves takes effect without a restart.
class SettingsStore extends ChangeNotifier {
  SettingsStore([this._storage]);

  /// Null in tests: the plugin has no platform there, so the store stays in memory.
  final FlutterSecureStorage? _storage;

  String? serverBase;
  bool localMode = false;

  /// System follows the OS setting; the other two pin it.
  ThemeMode themeMode = ThemeMode.system;

  /// Null is the house terracotta, so the palette also survives a future change of it.
  Color? accent;

  /// The settings the last run saved. A broken keychain must not keep the app from
  /// starting: it then behaves like a first run.
  static Future<SettingsStore> restore() async {
    const storage = FlutterSecureStorage();
    final store = SettingsStore(storage);
    try {
      final saved = await storage.read(key: _key);
      if (saved == null) return store;

      final data = jsonDecode(saved) as Map<String, dynamic>;
      store.serverBase = data['server'] as String?;
      store.localMode = data['local'] == true;
      store.themeMode = ThemeMode.values.firstWhere(
        (mode) => mode.name == data['theme'],
        orElse: () => ThemeMode.system,
      );
      final accent = data['accent'];
      if (accent is int) store.accent = Color(accent);
      // The only place the address the app talks to is set, so the store and the
      // repositories cannot disagree.
      if (store.serverBase != null) apiBaseUrl = store.serverBase!;
    } catch (_) {
      return SettingsStore(storage);
    }
    return store;
  }

  /// Saves what this run decided. Nothing passed in keeps its current value, so the
  /// two choices cannot overwrite each other.
  Future<void> save({String? server, bool? localMode}) async {
    if (server != null) {
      serverBase = server;
      // The repositories read apiBaseUrl while they work, so a new server takes
      // effect without rebuilding them.
      apiBaseUrl = server;
    }
    if (localMode != null) this.localMode = localMode;

    notifyListeners();
    await _write();
  }

  /// A picked theme or accent. Null keeps the current value, so the two cannot
  /// overwrite each other either.
  Future<void> setTheme({ThemeMode? themeMode, Color? accent}) {
    if (themeMode != null) this.themeMode = themeMode;
    if (accent != null) this.accent = accent;
    notifyListeners();
    return _write();
  }

  /// Back to the house colours, in the mode the OS asks for.
  Future<void> resetTheme() {
    themeMode = ThemeMode.system;
    accent = null;
    notifyListeners();
    return _write();
  }

  // Writes are chained, never parallel: the web plugin cannot handle two writes to the
  // same key at once (see session_store.dart). A caller may drop the future — a theme
  // change does — and the order still holds. A broken keychain must not block the caller:
  // the values work in memory for this run.
  Future<void> _pending = Future.value();

  Future<void> _write() {
    _pending = _pending.then((_) async {
      try {
        await _storage?.write(
          key: _key,
          value: jsonEncode({
            'server': serverBase,
            'local': localMode,
            'theme': themeMode.name,
            'accent': accent?.toARGB32(),
          }),
        );
      } catch (_) {}
    });
    return _pending;
  }
}
