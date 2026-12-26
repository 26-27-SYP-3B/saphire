import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../app/theme.dart';
import '../../../core/storage/session_store.dart';
import '../../../core/storage/settings_store.dart';
import '../../../shared/domain/track.dart';
import '../../../shared/utils/snack.dart';
import '../../../shared/utils/track_display.dart';
import '../../../shared/widgets/app_shell.dart';
import '../../../shared/widgets/dream.dart';
import '../../../shared/widgets/track_art.dart';
import '../../library/data/library_repository.dart';
import '../../library/data/local_library.dart';
import '../../library/domain/local_track.dart';
import '../../player/data/queue_repository.dart';
import '../../player/domain/player.dart';
import '../../player/domain/queue.dart';
import '../../playlists/data/playlist_repository.dart';
import '../../playlists/domain/playlist.dart';

/// The search page: the same field the start page has, but it searches both the server library
/// and the songs on this device, so one answer is one list of playable rows.
///
/// With a server the songs come from GET /api/music/search (a bounded page), while the
/// album and artist sections keep their counts from the whole library this page loaded.
/// Until the first server search has answered — or when it fails, e.g. against a server
/// without the endpoint — the loaded library is filtered locally, which is the behavior
/// the page had before the endpoint existed.
class SearchScreen extends StatefulWidget {
  const SearchScreen({
    super.key,
    required this.library,
    required this.playlists,
    required this.queues,
    required this.queue,
    required this.player,
    required this.session,
    this.settings,
    this.localLibrary,
  });

  final LibraryRepository library;
  final PlaylistRepository playlists;
  final QueueRepository queues;
  final PlaybackQueue queue;
  final QueuePlayer player;
  final SessionStore session;
  final SettingsStore? settings;
  final LocalLibrary? localLibrary;

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final TextEditingController _search = TextEditingController();

  late final SettingsStore _settings = widget.settings ?? SettingsStore();
  late final LocalLibrary _local = widget.localLibrary ?? LocalLibrary();

  List<Track> _server = [];
  List<Playlist> _playlists = [];
  String? _note;
  bool _loadFailed = false;
  bool _loading = false;
  bool _busy = false;

  // The server search is debounced: the library bucket allows 10 requests per IP and
  // refills one every 12 s, so one request per keystroke would rate-limit a fast typist.
  // Until the first search has answered, the results come from the loaded library filtered
  // locally; a failed search keeps that fallback instead of showing an error for a query.
  Timer? _debounce;
  List<Track> _serverResults = [];
  bool _serverSearchReady = false;
  bool _serverSearchFailed = false;
  // Answers can arrive out of order when a query changes while a search is running;
  // only the newest generation may update the list.
  int _searchGeneration = 0;

  /// A long answer shows its first few songs, then the albums and artists. The rest is one
  /// tap away; pushing those sections below 200 rows would hide them.
  bool _showAllSongs = false;
  StreamSubscription<void>? _changes;

  @override
  void initState() {
    super.initState();
    _changes = widget.player.changes.listen((_) {
      if (mounted) setState(() {});
    });
    if (!_settings.localMode) _load();
  }

  @override
  void dispose() {
    _changes?.cancel();
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    // A second tap on Retry while the first request is open would start a second read.
    if (_loading) return;
    setState(() => _loading = true);
    try {
      final tracks = await widget.library.list();
      if (!mounted) return;
      setState(() {
        _server = tracks;
        _note = null;
        _loadFailed = false;
      });
    } on LibraryException catch (error) {
      if (!mounted) return;
      setState(() {
        _note = error.message;
        _loadFailed = true;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _note = 'Die Bibliothek konnte nicht geladen werden.';
        _loadFailed = true;
      });
    } finally {
      if (mounted) setState(() => _loading = false);
    }
    try {
      final playlists = await widget.playlists.list();
      if (mounted) setState(() => _playlists = playlists);
    } on PlaylistException {
      // The menus fall back to "no playlist"; the songs are what this page is for.
    }
  }

  List<Track> get _all => [
    ..._server,
    for (final track in _local.tracks) track.toTrack(),
  ];

  bool _matches(Track track, String query) =>
      track.title.toLowerCase().contains(query) ||
      track.artist.toLowerCase().contains(query) ||
      track.album.toLowerCase().contains(query);

  /// The server search for the current query, after a short pause so a fast typist does
  /// not spend the library rate-limit bucket on every keystroke. Local mode has no
  /// server, so there is nothing to ask.
  void _scheduleServerSearch() {
    _debounce?.cancel();
    _searchGeneration += 1;
    if (_settings.localMode) return;
    final query = _search.text.trim();
    if (query.isEmpty) {
      setState(() {
        _serverResults = [];
        _serverSearchReady = false;
      });
      return;
    }
    _serverResults = [];
    _serverSearchReady = false;
    _serverSearchFailed = false;
    _debounce = Timer(const Duration(milliseconds: 350), () => _runServerSearch(query));
  }

  Future<void> _runServerSearch(String query) async {
    final generation = _searchGeneration;
    try {
      // A large page: the list shows up to eight songs and then "alle anzeigen", so the
      // page size should not cut a normal result list short.
      final page = await widget.library.search(query, limit: 100);
      if (!mounted || generation != _searchGeneration) return;
      setState(() {
        _serverResults = page.items;
        _serverSearchReady = true;
        _serverSearchFailed = false;
      });
    } on LibraryException {
      // The loaded library is still filtered locally, so a search that fails (an older
      // server, a rate limit) costs the page its server side and not its results.
      if (!mounted || generation != _searchGeneration) return;
      setState(() => _serverSearchFailed = true);
    }
  }

  List<Track> _results() {
    final query = _search.text.trim().toLowerCase();
    if (query.isEmpty) return const [];
    // Before the first server search has answered — and when it failed — the library
    // this page loaded is filtered locally, which is what the page did before the
    // search endpoint existed.
    if (_settings.localMode || !_serverSearchReady || _serverSearchFailed) {
      return [for (final track in _all) if (_matches(track, query)) track];
    }
    return [
      ..._serverResults,
      for (final track in _local.tracks)
        if (_matches(track.toTrack(), query)) track.toTrack(),
    ];
  }

  Future<void> _play(Track track) => _control(() async {
    if (track.isLocal) {
      final file = track.toLocalTrack();
      _local.setQueue([file]);
      await widget.player.playLocal(file);
      return;
    }
    widget.queue.fill(await widget.queues.fill(QueueSource.track(track.id)));
    await widget.player.playCurrent();
  });

  Future<void> _addToQueue(Track track) => _control(() async {
    if (track.isLocal) {
      _local.addToQueue(track.toLocalTrack());
      await widget.player.syncLocalQueue(_local.queue);
      if (mounted) {
        showAppSnack(context, '${track.title} in die Warteschlange gelegt.');
      }
      return;
    }
    final entry = await widget.queues.append(track.id);
    if (!mounted) return;
    widget.queue.append(entry.asManual());
    showAppSnack(context, '${track.title} in die Warteschlange gelegt.');
  });

  Future<void> _addToPlaylist(
    Track track,
    int? playlistId,
    String? localName,
  ) async {
    await _control(() async {
      if (track.isLocal) {
        final match = _local.playlists.where(
          (playlist) => playlist.name == localName,
        );
        if (match.isEmpty) return;
        _local.addToPlaylist(match.first, track.toLocalTrack());
        if (mounted) {
          showAppSnack(
            context,
            'Song zur Playlist „${match.first.name}“ hinzugefügt.',
          );
        }
        return;
      }

      int id = playlistId ?? 0;
      if (id == 0) {
        final created = await widget.playlists.create('Meine Playlist');
        if (!mounted) return;
        setState(() => _playlists = [..._playlists, created]);
        id = created.id;
      }
      final song = await widget.playlists.addSong(id, track.id);
      if (mounted) {
        showAppSnack(
          context,
          'Song an Position ${song.position} zur Playlist hinzugefügt.',
        );
      }
    });
  }

  Future<void> _control(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _note = null;
      _loadFailed = false;
    });
    try {
      await action();
    } on QueueException catch (error) {
      if (mounted) setState(() => _note = error.message);
    } on PlaylistException catch (error) {
      if (mounted) setState(() => _note = error.message);
    } catch (error) {
      if (mounted) {
        setState(() => _note = 'Das Lied konnte nicht gespielt werden: $error');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final results = _results();
    final query = _search.text.trim();

    return AppShell(
      selected: '/search',
      player: widget.player,
      queues: widget.queues,
      playlists: widget.playlists,
      library: widget.library,
      session: widget.session,
      localMode: _settings.localMode,
      localLibrary: _local,
      sidebarPlaylists: _playlists,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(
              AppShell.gutter(context),
              16,
              AppShell.gutter(context),
              8,
            ),
            child: ConstrainedBox(
              // A field is as wide as a field, not as wide as the window: at 1200 px a
              // full-width search bar reads like a banner and is a long way to aim across.
              constraints: const BoxConstraints(maxWidth: 560),
              child: DreamCard(
                radius: 16,
                padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    DreamTitle('Suche'),
                    const SizedBox(height: 14),
                    TextField(
                      controller: _search,
                      autofocus: true,
                      textInputAction: TextInputAction.search,
                      onChanged: (_) {
                        setState(() => _showAllSongs = false);
                        _scheduleServerSearch();
                      },
                      onSubmitted: (_) {
                        final results = _results();
                        if (results.isNotEmpty) _play(results.first);
                      },
                      decoration: InputDecoration(
                        hintText: 'Wonach suchst du?',
                        prefixIcon: const Icon(Icons.search),
                        suffixIcon: _search.text.isEmpty
                            ? null
                            : IconButton(
                                tooltip: 'Suche leeren',
                                onPressed: () {
                                  _search.clear();
                                  setState(() {});
                                },
                                icon: const Icon(Icons.close, size: 18),
                              ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (_loading)
            const Padding(
              padding: EdgeInsets.fromLTRB(24, 8, 24, 0),
              child: LinearProgressIndicator(minHeight: 2),
            ),
          if (_note != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 0),
              child: Row(
                children: [
                  Expanded(
                    child: Text(_note!, style: TextStyle(color: scheme.error)),
                  ),
                  if (_loadFailed)
                    TextButton(
                      onPressed: _loading ? null : _load,
                      child: const Text('Erneut versuchen'),
                    ),
                ],
              ),
            ),
          Expanded(
            child: query.isEmpty
                ? _start(theme)
                : results.isEmpty
                ? _empty(theme, query)
                : _resultsList(theme, results, query),
          ),
        ],
      ),
    );
  }

  /// The answer in the shape a music search has: the songs themselves, then the albums and
  /// artists they belong to. The album and artist tiles open the library filtered to that name,
  /// so a hit that is not a song still leads somewhere instead of being a dead label.
  Widget _resultsList(ThemeData theme, List<Track> results, String query) {
    // What the collection holds, not what the query matched in it: tapping an album opens
    // all of its songs, so "Album · 1 Song" under a ten-song album would be a lie.
    final albumTotals = <String, int>{};
    final artistTotals = <String, int>{};
    for (final track in _all) {
      final album = track.album.trim();
      if (album.isNotEmpty) albumTotals[album] = (albumTotals[album] ?? 0) + 1;
      final artist = track.artist.trim();
      if (artist.isNotEmpty) {
        artistTotals[artist] = (artistTotals[artist] ?? 0) + 1;
      }
    }

    final albums = <String, ({Uint8List? cover, int count})>{};
    final artists = <String, int>{};
    for (final track in results) {
      final album = track.album.trim();
      if (album.isNotEmpty) {
        final known = albums[album];
        albums[album] = (
          cover: known?.cover ?? track.cover,
          count: albumTotals[album] ?? (known?.count ?? 0) + 1,
        );
      }
      final artist = track.artist.trim();
      if (artist.isNotEmpty) artists[artist] = (artists[artist] ?? 0) + 1;
    }

    // The tiles have a fixed cover; the label area grows with the system text scale so a
    // large font does not overflow the horizontal rows.
    final textScale = MediaQuery.textScalerOf(context).scale(1);
    final albumHeight = 150 + 8 + 38 * textScale + 6;
    final artistHeight = 132 + 8 + 38 * textScale + 6;
    final shownSongs = _showAllSongs
        ? results
        : results.take(8).toList(growable: false);

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 10, 24, 24),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 0, 10, 6),
          child: Text(
            '${results.length} Treffer für „$query“',
            style: theme.textTheme.bodySmall?.copyWith(
              color: DreamTokens.of(context).textMuted,
            ),
          ),
        ),
        _section('Songs'),
        for (final track in shownSongs) _row(track),
        if (shownSongs.length < results.length)
          Align(
            alignment: Alignment.centerLeft,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 2, 8, 8),
              child: TextButton(
                onPressed: () => setState(() => _showAllSongs = true),
                child: Text('Alle ${results.length} Songs anzeigen'),
              ),
            ),
          ),
        if (albums.isNotEmpty) ...[
          const SizedBox(height: 18),
          _section('Alben'),
          SizedBox(
            height: albumHeight,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: albums.length,
              separatorBuilder: (context, index) => const SizedBox(width: 12),
              itemBuilder: (context, index) {
                final entry = albums.entries.elementAt(index);
                return _albumTile(
                  entry.key,
                  entry.value.cover,
                  entry.value.count,
                );
              },
            ),
          ),
        ],
        if (artists.isNotEmpty) ...[
          const SizedBox(height: 18),
          _section('Künstler*innen'),
          SizedBox(
            height: artistHeight,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: artists.length,
              separatorBuilder: (context, index) => const SizedBox(width: 12),
              itemBuilder: (context, index) {
                final entry = artists.entries.elementAt(index);
                return _artistTile(
                  entry.key,
                  artistTotals[entry.key] ?? entry.value,
                );
              },
            ),
          ),
        ],
        const SizedBox(height: 12),
      ],
    );
  }

  Widget _section(String title) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
      child: Text(title, style: Theme.of(context).textTheme.titleMedium),
    );
  }

  Widget _albumTile(String album, Uint8List? cover, int count) {
    final theme = Theme.of(context);
    final t = DreamTokens.of(context);
    return SizedBox(
      width: 150,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => context.go(
          '/library?view=songs&album=${Uri.encodeComponent(album)}',
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TrackArt(
              cover: cover,
              size: 150,
              radius: 12,
              label: album,
              icon: Icons.album_outlined,
            ),
            const SizedBox(height: 8),
            Text(
              album,
              style: theme.textTheme.labelLarge,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            Text(
              'Album · $count ${count == 1 ? 'Song' : 'Songs'}',
              style: theme.textTheme.bodySmall?.copyWith(color: t.textMuted),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
    );
  }

  Widget _artistTile(String artist, int count) {
    final theme = Theme.of(context);
    final t = DreamTokens.of(context);
    return SizedBox(
      width: 132,
      child: InkWell(
        borderRadius: BorderRadius.circular(66),
        onTap: () => context.go(
          '/library?view=songs&artist=${Uri.encodeComponent(artist)}',
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TrackArt(size: 132, radius: 66, label: artist, icon: Icons.person),
            const SizedBox(height: 8),
            Text(
              artist,
              style: theme.textTheme.labelLarge,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            Text(
              '$count ${count == 1 ? 'Song' : 'Songs'}',
              style: theme.textTheme.bodySmall?.copyWith(color: t.textMuted),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
    );
  }

  Widget _start(ThemeData theme) {
    const hint = 'Suche nach Titel, Interpret oder Album.';

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: DreamCard(
          radius: 16,
          padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 26),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: DreamTokens.of(context).bgRaised,
                  border: Border.all(color: DreamTokens.of(context).border),
                ),
                child: Icon(
                  Icons.travel_explore,
                  color: DreamTokens.of(context).textMuted,
                ),
              ),
              const SizedBox(height: 14),
              Text(
                hint,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: DreamTokens.of(context).textMuted,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _empty(ThemeData theme, String query) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          DreamBadge(
            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
            child: Text(
              'Keine Treffer für „$query“.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: DreamTokens.of(context).textMuted,
              ),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            'Suche nach Titel, Interpret oder Album.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: DreamTokens.of(context).textMuted,
            ),
          ),
        ],
      ),
    );
  }

  Widget _row(Track track) {
    final theme = Theme.of(context);
    final t = DreamTokens.of(context);
    final current = track.isLocal
        ? identical(widget.player.localCurrent?.path, track.localPath)
        : widget.queue.current?.trackId == track.id;

    return InkWell(
      onTap: _busy ? null : () => _play(track),
      onSecondaryTapDown: (details) =>
          _contextMenu(details.globalPosition, track),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: current ? t.bgRaised : null,
          border: Border(
            left: BorderSide(
              color: current ? t.accentText : Colors.transparent,
              width: 2,
            ),
            bottom: BorderSide(color: t.border),
          ),
        ),
        child: Row(
          children: [
            TrackArt(
              cover: track.cover,
              size: 48,
              radius: 10,
              label: track.title,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      if (current) ...[
                        Icon(Icons.graphic_eq, size: 16, color: t.accentText),
                        const SizedBox(width: 6),
                      ],
                      Flexible(
                        child: Text(
                          track.title,
                          style: theme.textTheme.labelLarge?.copyWith(
                            color: current ? t.accentText : t.text,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                  Text(
                    displayMeta(track),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: t.textMuted,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            if (track.isLocal) const SourceBadge(local: true),
            const SizedBox(width: 8),
            PopupMenuButton<String>(
              tooltip: 'Aktionen für ${track.title}',
              constraints: const BoxConstraints(minWidth: 280, maxWidth: 340),
              onSelected: (value) => _choose(track, value),
              itemBuilder: (context) => _menuItems(track),
            ),
          ],
        ),
      ),
    );
  }

  Widget _menuItem(IconData icon, String label) => Row(
    children: [
      Icon(icon, size: 18),
      const SizedBox(width: 10),
      Flexible(
        child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
    ],
  );

  /// What the three-dot menu and a right click both offer. They share the list, so the
  /// pointer and the button cannot drift apart.
  List<PopupMenuEntry<String>> _menuItems(Track track) => [
    PopupMenuItem(
      value: 'queue',
      child: _menuItem(Icons.queue_music, 'Zur Warteschlange hinzufügen'),
    ),
    if (track.isLocal) ...[
      if (_local.playlists.isEmpty)
        PopupMenuItem(
          enabled: false,
          child: _menuItem(Icons.playlist_add, 'Keine lokale Playlist'),
        )
      else
        for (final playlist in _local.playlists)
          PopupMenuItem(
            value: 'local:${playlist.name}',
            child: _menuItem(Icons.playlist_add, 'Zu „${playlist.name}“'),
          ),
    ] else ...[
      if (_playlists.isEmpty)
        PopupMenuItem(
          value: 'new',
          child: _menuItem(
            Icons.playlist_add,
            'Zur neuen Playlist „Meine Playlist“',
          ),
        )
      else
        for (final playlist in _playlists)
          PopupMenuItem(
            value: '${playlist.id}',
            child: _menuItem(Icons.playlist_add, 'Zu „${playlist.name}“'),
          ),
    ],
  ];

  Future<void> _choose(Track track, String value) async {
    if (value == 'queue') {
      await _addToQueue(track);
      return;
    }
    if (value == 'new') {
      await _addToPlaylist(track, null, null);
      return;
    }
    if (value.startsWith('local:')) {
      await _addToPlaylist(track, null, value.substring(6));
      return;
    }
    await _addToPlaylist(track, int.tryParse(value), null);
  }

  Future<void> _contextMenu(Offset position, Track track) async {
    final overlay = Overlay.of(context).context.findRenderObject();
    if (overlay is! RenderBox) return;
    final value = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(
        position & const Size(1, 1),
        Offset.zero & overlay.size,
      ),
      constraints: const BoxConstraints(minWidth: 280, maxWidth: 340),
      items: _menuItems(track),
    );
    if (value != null) await _choose(track, value);
  }
}
