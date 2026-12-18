import 'dart:async';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:saphire_client/core/storage/session_store.dart';

/// In memory through the package's own test platform, so no device is needed.
void useEmptyStorage() => FlutterSecureStorage.setMockInitialValues({});

int inOneHour() => DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch ~/ 1000;

/// A storage whose write waits for the test to release it, so a delete issued right after it
/// can be checked to run only afterwards.
class DelayedStorage extends FlutterSecureStoragePlatform {
  final Map<String, String> data = {};
  final Completer<void> writeStarted = Completer<void>();
  final Completer<void> releaseWrite = Completer<void>();
  bool deleted = false;

  @override
  Future<void> write({
    required String key,
    required String value,
    required Map<String, String> options,
  }) async {
    if (!writeStarted.isCompleted) writeStarted.complete();
    await releaseWrite.future;
    data[key] = value;
  }

  @override
  Future<void> delete({
    required String key,
    required Map<String, String> options,
  }) async {
    deleted = true;
    data.remove(key);
  }

  @override
  Future<bool> containsKey({
    required String key,
    required Map<String, String> options,
  }) async => data.containsKey(key);

  @override
  Future<String?> read({
    required String key,
    required Map<String, String> options,
  }) async => data[key];

  @override
  Future<Map<String, String>> readAll({
    required Map<String, String> options,
  }) async => Map.of(data);

  @override
  Future<void> deleteAll({required Map<String, String> options}) async {
    data.clear();
  }
}

void main() {
  test('a session survives a restart', () async {
    useEmptyStorage();

    SessionStore(FlutterSecureStorage()).save('a' * 64, inOneHour(), 'b' * 64);
    // save() does not wait for the write, so give the write its turn.
    await Future<void>.delayed(Duration.zero);

    final restored = await SessionStore.restore();

    expect(restored.isLoggedIn, true);
    expect(restored.token, 'a' * 64);
    expect(restored.streamToken, 'b' * 64);
  });

  test('an expired session does not come back logged in', () async {
    useEmptyStorage();
    // A token that was saved last week.
    SessionStore(FlutterSecureStorage()).save('b' * 64, inOneHour() - 8 * 24 * 3600);
    await Future<void>.delayed(Duration.zero);

    final restored = await SessionStore.restore();

    expect(restored.isLoggedIn, false);
    expect(restored.token, null);
  });

  test('clear waits for an in-flight save and then deletes it', () async {
    final storage = DelayedStorage();
    FlutterSecureStoragePlatform.instance = storage;
    addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));

    final store = SessionStore(const FlutterSecureStorage());
    store.save('a' * 64, inOneHour(), 'b' * 64);
    await storage.writeStarted.future;

    var cleared = false;
    final clearing = store.clear().then((_) => cleared = true);
    await Future<void>.delayed(Duration.zero);
    expect(cleared, isFalse, reason: 'clear finished while the save was still pending');
    expect(storage.deleted, isFalse);

    storage.releaseWrite.complete();
    await clearing;
    expect(storage.deleted, isTrue);
    expect(storage.data.containsKey('session'), isFalse);
  });
}
