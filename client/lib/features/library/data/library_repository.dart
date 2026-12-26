import 'package:dio/dio.dart';

import '../../../core/api/server_error.dart';
import '../../../core/config/api_config.dart';
import '../../../core/storage/session_store.dart';
import '../../upload/domain/track.dart';

/// Raised when the library cannot be read.
class LibraryException implements Exception {
  LibraryException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// One page of a server search: the songs that matched and how many matched in
/// total. `total` can be larger than `items.length`, because the server returns
/// a bounded page (api-docs.md, GET /api/music/search).
typedef SearchPage = ({List<Track> items, int total});

/// Reads the shared library. Only a logged-in user may read it, so the stored session
/// token goes as a Bearer header, like every other call.
///
/// The unfiltered list comes from GET /api/music; the bounded, server-side search from
/// GET /api/music/search. A page that only needs matches uses the search, so a large
/// library is not read whole for one query.
class LibraryRepository {
  LibraryRepository(this._dio, this.session);

  final Dio _dio;
  final SessionStore session;

  // The header is only built when there is a token. "Bearer null" would be answered as an
  // unknown session, and the user would read a message about a token they never sent.
  Map<String, String> get _headers {
    final token = session.token;
    return token == null ? const {} : {'Authorization': 'Bearer $token'};
  }

  /// The library, ordered by id as the server answers it. An empty library answers [],
  /// so this is an empty list and never null. An answer that is not that list is an
  /// error, not an empty library: the page cannot say what a library holds before it has
  /// an answer.
  Future<List<Track>> list() async {
    try {
      final response = await _dio.get(
        '$apiBaseUrl/api/music',
        options: Options(headers: _headers),
      );

      final data = response.data;
      if (data is! List) throw LibraryException(unreadableAnswer);
      return [for (final row in data) Track.fromJson(row as Map<String, dynamic>)];
    } on DioException catch (error) {
      throw LibraryException(serverErrorMessage(error));
    } on TypeError {
      // A row that is not the documented object throws here rather than showing half a song.
      throw LibraryException(unreadableAnswer);
    }
  }

  /// One bounded page of GET /api/music/search. The query is trimmed; an empty query is
  /// refused by the server with a 400, so a page that has no query does not call this.
  Future<SearchPage> search(String query, {int limit = 50, int offset = 0}) async {
    try {
      final response = await _dio.get(
        '$apiBaseUrl/api/music/search',
        queryParameters: {'q': query.trim(), 'limit': limit, 'offset': offset},
        options: Options(headers: _headers),
      );

      final data = response.data;
      if (data is! Map<String, dynamic>) throw LibraryException(unreadableAnswer);
      final items = [
        for (final row in data['items'] as List<dynamic>? ?? const [])
          Track.fromJson(row as Map<String, dynamic>),
      ];
      // JSON numbers arrive as double on the web, so the cast goes through num.
      final total = (data['total'] as num?)?.toInt() ?? items.length;
      return (items: items, total: total);
    } on DioException catch (error) {
      throw LibraryException(serverErrorMessage(error));
    } on TypeError {
      throw LibraryException(unreadableAnswer);
    }
  }

  /// PATCH /api/music/{id}: changes the metadata of one song without replacing its
  /// file. Only the fields that are passed are sent; the server rejects a body with
  /// none of them. Returns the updated track row.
  Future<Track> update(
    int id, {
    String? title,
    String? artist,
    String? album,
    String? genre,
    int? year,
  }) async {
    final fields = <String, Object>{};
    if (title != null) fields['title'] = title;
    if (artist != null) fields['artist'] = artist;
    if (album != null) fields['album'] = album;
    if (genre != null) fields['genre'] = genre;
    if (year != null) fields['year'] = year;
    try {
      final response = await _dio.patch(
        '$apiBaseUrl/api/music/$id',
        data: fields,
        options: Options(headers: _headers),
      );
      return Track.fromJson(response.data as Map<String, dynamic>);
    } on DioException catch (error) {
      throw LibraryException(serverErrorMessage(error));
    } on TypeError {
      throw LibraryException(unreadableAnswer);
    }
  }

  /// DELETE /api/music/{id}. The server removes the song, its playlist and queue
  /// references and its playback-progress rows; the answer has no body.
  Future<void> delete(int id) async {
    try {
      await _dio.delete(
        '$apiBaseUrl/api/music/$id',
        options: Options(headers: _headers),
      );
    } on DioException catch (error) {
      throw LibraryException(serverErrorMessage(error));
    }
  }
}
