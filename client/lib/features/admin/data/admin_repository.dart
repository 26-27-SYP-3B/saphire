import 'package:dio/dio.dart';

import '../../../core/api/server_error.dart';
import '../../../core/config/api_config.dart';
import '../../../core/storage/session_store.dart';
import '../../auth/domain/user.dart';

/// Raised when an administration call fails.
class AdminException implements Exception {
  AdminException(this.message, [this.statusCode]);

  final String message;

  /// What the server answered with. A 403 says the account is not an admin; a 409
  /// says the server keeps at least one admin. Both are answers, not a lost session.
  final int? statusCode;

  @override
  String toString() => message;
}

/// Calls the administration endpoints. Only administrators may use them; the server
/// answers the others with a 403, which the page shows as such.
class AdminRepository {
  AdminRepository(this._dio, this.session);

  final Dio _dio;
  final SessionStore session;

  // The header is only built when there is a token, the same rule every repository
  // follows: a "Bearer null" request is answered as an unknown session.
  Map<String, String> get _headers {
    final token = session.token;
    return token == null ? const {} : {'Authorization': 'Bearer $token'};
  }

  /// GET /api/admin/users: every account ordered by id, without password hashes.
  Future<List<User>> listUsers() async {
    try {
      final response = await _dio.get(
        '$apiBaseUrl/api/admin/users',
        options: Options(headers: _headers),
      );
      final data = response.data;
      if (data is! List) throw AdminException(unreadableAnswer);
      return [for (final row in data) User.fromJson(row as Map<String, dynamic>)];
    } on DioException catch (error) {
      throw AdminException(serverErrorMessage(error), error.response?.statusCode);
    } on TypeError {
      throw AdminException(unreadableAnswer);
    }
  }

  /// PATCH /api/admin/users/{id}: changes one account's role (`admin` or `user`).
  /// The server refuses to demote the last admin with a 409.
  Future<User> setRole(int id, String role) async {
    try {
      final response = await _dio.patch(
        '$apiBaseUrl/api/admin/users/$id',
        data: {'role': role},
        options: Options(headers: _headers),
      );
      return User.fromJson(response.data as Map<String, dynamic>);
    } on DioException catch (error) {
      throw AdminException(serverErrorMessage(error), error.response?.statusCode);
    } on TypeError {
      throw AdminException(unreadableAnswer);
    }
  }
}
