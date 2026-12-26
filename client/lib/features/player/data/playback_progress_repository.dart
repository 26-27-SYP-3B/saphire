import 'package:dio/dio.dart';

import '../../../core/api/server_error.dart';
import '../../../core/config/api_config.dart';
import '../../../core/storage/session_store.dart';

class PlaybackProgressException implements Exception {
  PlaybackProgressException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Per-user resume positions. The player treats this as an enhancement: a failed request
/// must never prevent a song from starting.
class PlaybackProgressRepository {
  PlaybackProgressRepository(this._dio, this.session);

  final Dio _dio;
  final SessionStore session;

  Map<String, String> get _headers {
    final token = session.token;
    return token == null ? const {} : {'Authorization': 'Bearer $token'};
  }

  Future<Duration> getPosition(int trackId) async {
    try {
      final response = await _dio.get(
        '$apiBaseUrl/api/playback/progress/$trackId',
        options: Options(headers: _headers),
      );
      final data = response.data as Map<String, dynamic>;
      return Duration(milliseconds: (data['position_ms'] as num?)?.toInt() ?? 0);
    } on DioException catch (error) {
      throw PlaybackProgressException(serverErrorMessage(error));
    } on TypeError {
      throw PlaybackProgressException(unreadableAnswer);
    }
  }

  Future<void> savePosition(int trackId, int positionMs) async {
    try {
      await _dio.put(
        '$apiBaseUrl/api/playback/progress/$trackId',
        data: {'position_ms': positionMs},
        options: Options(headers: _headers),
      );
    } on DioException catch (error) {
      throw PlaybackProgressException(serverErrorMessage(error));
    }
  }
}
