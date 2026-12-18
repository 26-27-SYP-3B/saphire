import 'dart:async';

import 'package:dio/dio.dart';

import '../../../core/api/server_error.dart';
import '../../../core/config/api_config.dart';
import '../../../core/storage/session_store.dart';
import '../domain/user.dart';

/// Raised when an auth call fails: the message from the server, or our own
/// explanation when the server was not reachable.
class AuthException implements Exception {
  AuthException(this.message, {this.offline = false, this.statusCode});

  final String message;

  /// True when the server could not be reached at all. Only this is "offline":
  /// a server that answers with an error is reachable, it just says no.
  final bool offline;

  /// The HTTP status when the server answered, so a caller can tell a lost session (401)
  /// from a busy server (429) or a server error.
  final int? statusCode;

  @override
  String toString() => message;
}

/// Calls the auth endpoints of the server.
class AuthRepository {
  AuthRepository(this._dio, this.session);

  final Dio _dio;
  final SessionStore session;

  // The same message as everywhere else, plus whether the server was reachable at
  // all — that is what the screen shows as offline.
  AuthException _error(DioException failure) => AuthException(
    serverErrorMessage(failure),
    offline: failure.type == DioExceptionType.connectionError,
    statusCode: failure.response?.statusCode,
  );

  /// POST /api/register, which creates the user and returns it including its id.
  Future<User> register({
    required String username,
    required String password,
  }) async {
    Response response;
    try {
      response = await _dio.post(
        '$apiBaseUrl/api/register',
        data: {'username': username, 'password': password},
      );
    } on DioException catch (error) {
      throw _error(error);
    }

    return User.fromJson(response.data as Map<String, dynamic>);
  }

  /// POST /api/login. The token in the answer is the only time the client ever
  /// sees it, the server stores only its hash, so we keep it here for the
  /// session check and save nothing else.
  Future<void> login({
    required String username,
    required String password,
  }) async {
    Response response;
    try {
      response = await _dio.post(
        '$apiBaseUrl/api/login',
        data: {'username': username, 'password': password},
      );
    } on DioException catch (error) {
      throw _error(error);
    }

    final data = response.data as Map<String, dynamic>;
    // JSON numbers arrive as double on the web, so read them as num.
    session.save(
      data['token'] as String,
      (data['expires_at'] as num).toInt(),
      data['stream_token'] as String?,
    );
  }

  /// GET /api/session with the stored token: how the app checks that the
  /// session is still valid.
  Future<User> currentSession() async {
    try {
      final response = await _dio.get(
        '$apiBaseUrl/api/session',
        options: Options(headers: {'Authorization': 'Bearer ${session.token}'}),
      );
      return User.fromJson(response.data as Map<String, dynamic>);
    } on DioException catch (error) {
      throw _error(error);
    }
  }

  /// Ends the session on the server and drops the token here. The local token goes first, so a
  /// server that cannot be reached (or is already gone) still leaves this device logged out;
  /// the call is best effort, because the user asked to log out, not to wait.
  ///
  /// The server-side call is what makes the logout a revocation: without it a token that leaked
  /// out of this device would stay usable for the rest of its 24 h.
  Future<void> logout() async {
    final token = session.token;
    await session.clear();
    if (token == null) return;

    try {
      // Bounded: the settings and setup pages await this call while they switch the app over,
      // and a server that does not answer must not keep them waiting.
      await _dio
          .post(
            '$apiBaseUrl/api/logout',
            options: Options(headers: {'Authorization': 'Bearer $token'}),
          )
          .timeout(const Duration(seconds: 5));
    } on DioException {
      // A logout that could not reach the server is still a logout on this device; the token
      // expires on its own.
    } on TimeoutException {
      // Same: the device is logged out, the server row runs out with its TTL.
    }
  }
}
