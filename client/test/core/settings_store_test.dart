import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:saphire_client/core/config/api_config.dart';
import 'package:saphire_client/core/storage/settings_store.dart';

/// A keychain that refuses every call, like a locked one.
class _BrokenStorage implements FlutterSecureStorage {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('keychain locked');
}

void main() {
  test('the server the first run saved comes back on the next start', () async {
    FlutterSecureStorage.setMockInitialValues({});

    await SettingsStore(FlutterSecureStorage())
        .save(server: 'https://musik.meinserver.at');

    final restored = await SettingsStore.restore();

    // The whole point of the store: the address, and the value the repositories read.
    expect(restored.serverBase, 'https://musik.meinserver.at');
    expect(apiBaseUrl, 'https://musik.meinserver.at');
  });

  // A user who chose the local mode must not be asked for a login on the next start.
  test('local mode survives a restart', () async {
    FlutterSecureStorage.setMockInitialValues({});

    await SettingsStore(FlutterSecureStorage()).save(localMode: true);

    final restored = await SettingsStore.restore();

    expect(restored.localMode, true);
  });

  // Both choices are one entry, so saving one must not drop the other. The other order
  // too: save() reads the current value, so the two calls cannot overwrite each other
  // whichever one comes first.
  test('the server and the local choice come back together', () async {
    FlutterSecureStorage.setMockInitialValues({});

    final store = SettingsStore(FlutterSecureStorage());
    await store.save(server: 'https://musik.meinserver.at');
    await store.save(localMode: true);

    final restored = await SettingsStore.restore();

    expect(restored.serverBase, 'https://musik.meinserver.at');
    expect(restored.localMode, true);
  });

  test('the local choice and then the server come back together', () async {
    FlutterSecureStorage.setMockInitialValues({});

    final store = SettingsStore(FlutterSecureStorage());
    await store.save(localMode: true);
    await store.save(server: 'https://musik.meinserver.at');

    final restored = await SettingsStore.restore();

    expect(restored.serverBase, 'https://musik.meinserver.at');
    expect(restored.localMode, true);
  });

  test('an unreadable settings entry behaves like a first run', () async {
    FlutterSecureStorage.setMockInitialValues({'settings': 'not json'});

    final restored = await SettingsStore.restore();

    expect(restored.serverBase, isNull);
  });

  // The setup screen awaits save() before it goes to the login; a throw here used to
  // leave it on "Wird geprüft…" forever.
  test(
    'a save the keychain refuses still lets this run use the server',
    () async {
      final store = SettingsStore(_BrokenStorage());

      await store.save(server: 'https://musik.meinserver.at');

      expect(store.serverBase, 'https://musik.meinserver.at');
      expect(apiBaseUrl, 'https://musik.meinserver.at');
    },
  );

  // Story 78: the design belongs to the device, so it comes back in local mode too, and
  // it must not drop the server the same entry holds.
  test(
    'the picked design survives a restart next to the server choice',
    () async {
      FlutterSecureStorage.setMockInitialValues({});

      final store = SettingsStore(FlutterSecureStorage());
      await store.save(server: 'https://musik.meinserver.at', localMode: true);
      await store.setTheme(
        themeMode: ThemeMode.dark,
        accent: const Color(0xFF00A0FF),
      );

      final restored = await SettingsStore.restore();

      expect(restored.themeMode, ThemeMode.dark);
      expect(restored.accent, const Color(0xFF00A0FF));
      expect(restored.serverBase, 'https://musik.meinserver.at');
      expect(restored.localMode, true);
    },
  );

  test('reset returns to the house scheme', () async {
    FlutterSecureStorage.setMockInitialValues({});

    final store = SettingsStore(FlutterSecureStorage());
    await store.setTheme(
      themeMode: ThemeMode.light,
      accent: const Color(0xFF00A0FF),
    );
    await store.resetTheme();

    final restored = await SettingsStore.restore();

    expect(restored.themeMode, ThemeMode.system);
    expect(restored.accent, isNull);
  });

  // An entry written before story 78 has no design keys; it must still read like a
  // first run's design, not fail.
  test('an old entry without a design keeps the house scheme', () async {
    FlutterSecureStorage.setMockInitialValues({
      'settings': '{"server": "https://musik.meinserver.at", "local": true}',
    });

    final restored = await SettingsStore.restore();

    expect(restored.themeMode, ThemeMode.system);
    expect(restored.accent, isNull);
    expect(restored.serverBase, 'https://musik.meinserver.at');
  });
}
