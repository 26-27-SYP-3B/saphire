import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../app/theme.dart';
import '../../../core/storage/session_store.dart';
import '../../../core/storage/settings_store.dart';
import '../../../shared/utils/track_display.dart';
import '../../../shared/widgets/app_shell.dart';
import '../../../shared/widgets/dream.dart';
import '../../../shared/widgets/shortcut_help.dart';
import '../../auth/data/auth_repository.dart';
import '../../auth/domain/user.dart';
import '../../library/data/library_repository.dart';
import '../../library/data/local_library.dart';
import '../../library/domain/local_track.dart';
import '../../player/data/queue_repository.dart';
import '../../player/domain/player.dart';
import '../../player/domain/queue.dart';
import '../../playlists/data/playlist_repository.dart';
import '../../playlists/domain/playlist.dart';
import '../../upload/domain/track.dart';

/// The greeting follows the time of day.
String greetingFor(DateTime now) {
  if (now.hour < 11) return 'Guten Morgen';
  if (now.hour < 18) return 'Guten Nachmittag';
  return 'Guten Abend';
}

/// The start page: a greeting that knows who is listening, what was played last, and the
/// albums in the library. It is a place to resume listening, not a second library — adding
/// songs belongs to the page that owns the library, so it is not repeated here.
///
/// The search field is the one place this page shows real songs: the server has no search
/// endpoint, so the page reads the library once and filters what it got. The bar at the
/// bottom shows what the shared player is playing — this page does not own a player, it only
/// puts a song into the queue the player reads.
class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    required this.repository,
    required this.library,
    required this.queues,
    required this.playlists,
    required this.session,
    required this.player,
    this.settings,
    this.localLibrary,
  });

  final AuthRepository repository;
  final LibraryRepository library;
  final QueueRepository queues;

  /// What the queue frame needs: the playlists a row can be added to, and the session the queue
  /// calls are made with.
  final PlaylistRepository playlists;
  final SessionStore session;
  final QueuePlayer player;

  /// Null in a test that does not care about local mode: the stores then stay in memory.
  final SettingsStore? settings;
  final LocalLibrary? localLibrary;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  List<Track> _library = [];
  List<Playlist> _playlists = [];
  final TextEditingController _search = TextEditingController();

  late final SettingsStore _settings = widget.settings ?? SettingsStore();
  late final LocalLibrary _local = widget.localLibrary ?? LocalLibrary();

  // The message from the session check.
  String? _note;
  User? _user;
  // True while the library is on its way. A page that is still reading must not claim that
  // there is nothing to show, so the first-start card waits for the answer.
  bool _loadingLibrary = false;
  // While a queue call is running the same tap must not start it again.
  bool _busy = false;
  StreamSubscription<void>? _changes;

  @override
  void initState() {
    super.initState();
    // The player moves on its own when a song ends. Without a listener the bar would keep
    // showing the song that just finished and "Zuletzt gespielt" would miss it.
    _changes = widget.player.changes.listen((_) {
      if (mounted) setState(() {});
    });
    // The name in the greeting is the account name, so it comes from the session
    // check: the session store holds only the token, nothing that says who we are.
    // Local mode has no account and no server to ask, so both reads are skipped there.
    if (!_settings.localMode) {
      _loadUser();
      // The search has nothing to filter until the library is here, so it is read once
      // when the page opens rather than on every keystroke.
      _loadLibrary();
      // The desktop sidebar lists the playlists. A read that fails only leaves that list
      // short; it is not a message the start page has to show.
      _loadSidebarPlaylists();
    }
  }

  @override
  void dispose() {
    // The player belongs to the whole app, so only this page's listener is dropped here.
    _changes?.cancel();
    _search.dispose();
    super.dispose();
  }

  Future<void> _loadUser() async {
    try {
      final user = await widget.repository.currentSession();
      if (mounted) setState(() => _user = user);
    } on AuthException catch (error) {
      if (!mounted) return;
      if (error.statusCode == 401) {
        // Only a real 401 says the token is gone. A rate limit or a network error must not
        // throw away a session that will work again when the server is reachable.
        await widget.repository.logout();
        if (!mounted) return;
        setState(() => _note = error.message);
        GoRouter.maybeOf(context)?.go('/login');
        return;
      }
      setState(() => _note = error.message);
    }
  }

  Future<void> _loadSidebarPlaylists() async {
    try {
      final playlists = await widget.playlists.list();
      if (mounted) setState(() => _playlists = playlists);
    } on PlaylistException {
      // Only the sidebar shortcut is missing; the page itself still works.
    }
  }

  Future<void> _loadLibrary() async {
    setState(() => _loadingLibrary = true);
    try {
      final library = await widget.library.list();
      if (!mounted) return;
      setState(() => _library = library);
    } on LibraryException catch (error) {
      if (mounted) setState(() => _note = error.message);
    } finally {
      if (mounted) setState(() => _loadingLibrary = false);
    }
  }

  bool _matches(String title) {
    final query = _search.text.trim().toLowerCase();
    return query.isEmpty || title.toLowerCase().contains(query);
  }

  /// What the search field finds among the server's songs. The server has no search endpoint
  /// (api-docs.md, Upcoming), so this filters the library the page loaded. Without a query
  /// nothing is a result, because without a query the page shows its sections instead.
  List<Track> _results() {
    final query = _search.text.trim().toLowerCase();
    if (query.isEmpty) return const [];
    return [
      for (final entry in _library)
        if (_matches(entry.title)) entry,
    ];
  }

  /// The first song of every album the library names, in the order the library returned them.
  /// A song without an album tag is not an album; the home page shows songs elsewhere.
  List<({String album, String artist, Track track})> _albums() {
    final seen = <String>{};
    final albums = <({String album, String artist, Track track})>[];
    for (final track in _library) {
      final album = track.album.trim();
      if (album.isEmpty || !seen.add(album)) continue;
      albums.add((album: album, artist: displayArtist(track), track: track));
    }
    return albums.take(6).toList();
  }

  /// The same search over the songs on this device, so a phone without a server can search too.
  List<LocalTrack> _localResults() {
    final query = _search.text.trim().toLowerCase();
    if (query.isEmpty) return const [];
    return [
      for (final track in _local.tracks)
        if (_matches(track.title)) track,
    ];
  }

  /// What the player played, newest first. The queue keeps the list, so the home page and the
  /// queue's history tab cannot disagree about the last song.
  List<QueueEntry> _recent() => widget.player.queue.history;

  /// One action on the shared player at a time. The page rebuilds after every one of them:
  /// a player that is only paused does not report anything, so a page that rebuilt only on
  /// the tap itself would keep the icon from before the tap.
  Future<void> _control(Future<void> Function() action) async {
    if (_busy) return;

    setState(() {
      _busy = true;
      _note = null;
    });
    try {
      await action();
    } catch (error) {
      // A player that cannot open a song is not a JSON error, so the message is ours
      // there. A missing local file already says what is wrong.
      if (mounted) {
        setState(() {
          _note = switch (error) {
            QueueException(:final message) => message,
            PlaybackException(:final message) => message,
            _ => 'Das Lied konnte nicht gespielt werden: $error',
          };
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Opening a search result fills the queue with that one song and plays it, the way the
  /// Playlists page starts a playlist. The player only ever reads a queue, so a song picked
  /// here and a song from a playlist play exactly the same way.
  Future<void> _play(Track entry) => _control(() async {
    widget.player.queue.fill(
      await widget.queues.fill(QueueSource.track(entry.id)),
    );
    await widget.player.playCurrent();
  });

  /// A local song plays straight from the device: no queue call and no token, so it works
  /// with no server and no account.
  Future<void> _playLocal(LocalTrack track) => _control(() async {
    // The stored queue is what the queue panel reads; a song played on its own replaces it,
    // so the panel names the song that is really playing.
    _local.setQueue([track]);
    await widget.player.playLocal(track);
  });

  /// A row of "Zuletzt gespielt" is a song the player already knows: a device file opens its
  /// file, a server row asks the queue for that one song, exactly like a search result.
  Future<void> _playRecent(QueueEntry entry) {
    final local = entry.local;
    if (local != null) return _playLocal(local);
    return _control(() async {
      widget.player.queue.fill(
        await widget.queues.fill(QueueSource.track(entry.trackId)),
      );
      await widget.player.playCurrent();
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final results = _results();
    final localResults = _localResults();
    final albums = _albums();
    final recent = _recent();
    // While something is typed the page is a result list: the same songs under their sections
    // would say the same thing twice.
    final searching = _search.text.trim().isNotEmpty;
    // "Nothing here yet" is only true when the reads actually answered. A failed read already
    // says what happened above, and calling that an empty page would blame the user for it.
    final empty =
        !searching &&
        _note == null &&
        !_loadingLibrary &&
        recent.isEmpty &&
        albums.isEmpty &&
        _library.isEmpty &&
        _local.tracks.isEmpty;

    return AppShell(
      selected: '/home',
      player: widget.player,
      queues: widget.queues,
      playlists: widget.playlists,
      library: widget.library,
      session: widget.session,
      localMode: _settings.localMode,
      localLibrary: _local,
      sidebarPlaylists: _playlists,
      child: Column(
        children: [
          _topBar(),
          Expanded(
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(
                AppShell.gutter(context),
                8,
                AppShell.gutter(context),
                24,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _greeting(),
                  if (_note != null) ...[
                    const SizedBox(height: 16),
                    Text(_note!, style: TextStyle(color: scheme.error)),
                  ],
                  if (searching && results.isEmpty && localResults.isEmpty)
                    _noResults()
                  else if (searching) ...[
                    _section('Suchergebnisse'),
                    _row([
                      for (final entry in results) _songCard(entry),
                      for (final track in localResults) _localCard(track),
                    ]),
                  ] else if (empty)
                    _startEmptyState()
                  else ...[
                    // The thing a start page is for: what I listened to last, a tap away.
                    _section('Zuletzt gespielte Songs'),
                    if (recent.isEmpty)
                      Text(
                        'Noch nichts gespielt. Öffne einen Song, dann steht er hier.',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      )
                    else
                      _row([
                        for (final entry in recent.take(12)) _recentCard(entry),
                      ]),
                    if (albums.isNotEmpty) ...[
                      _section('Deine Alben'),
                      _row([
                        for (final album in albums)
                          _albumCard(album.album, album.artist, album.track),
                      ]),
                    ],
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// The header: search and the account. It starts at the same gutter as the page below it,
  /// so the field, the greeting and every section share one left edge on both shapes.
  Widget _topBar() {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final name = _user?.username;
    final gutter = AppShell.gutter(context);

    return Padding(
      padding: EdgeInsets.fromLTRB(gutter, 12, gutter, 2),
      child: Row(
        children: [
          Expanded(
            // The server has no search endpoint, so what is typed here filters the library
            // this page loaded once (see the shortcut in library/data/library_repository.dart).
            child: TextField(
              controller: _search,
              textInputAction: TextInputAction.search,
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) {
                final results = _results();
                if (results.isNotEmpty) {
                  _play(results.first);
                  return;
                }
                final local = _localResults();
                if (local.isNotEmpty) _playLocal(local.first);
              },
              decoration: InputDecoration(
                hintText: 'Was möchtest du wiedergeben?',
                prefixIcon: Icon(
                  Icons.search,
                  size: 20,
                  color: scheme.onSurfaceVariant,
                ),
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
          ),
          const SizedBox(width: 12),
          PopupMenuButton<String>(
            tooltip: 'Konto',
            offset: const Offset(0, 44),
            onSelected: (value) {
              if (value == 'admin') {
                context.go('/admin');
                return;
              }
              if (value == 'settings') {
                context.go('/settings');
                return;
              }
              if (value == 'shortcuts') {
                showShortcutHelp(context);
                return;
              }
              // Local mode ends with a login: the form saves that choice, so the next
              // start asks for the password again instead of opening the home screen.
              if (value == 'connect') {
                // Without a saved server there is no address for the login; the
                // guided start asks for one first. Otherwise the login would go to the default server.
                context.go(_settings.serverBase == null ? '/setup' : '/login');
                return;
              }
              if (value != 'logout') return;
              // The repository drops the token here and revokes it on the server, so the session
              // cannot be used after this page is gone.
              widget.repository.logout();
              context.go('/login');
            },
            itemBuilder: (context) => [
              // Who is listening belongs in the menu the name is missing from: the circle
              // alone only says "an account", not which one.
              PopupMenuItem<String>(
                enabled: false,
                height: 40,
                child: Text(
                  name ??
                      (_settings.localMode ? 'Ohne Konto' : 'Nicht angemeldet'),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
              const PopupMenuDivider(),
              // Only an admin sees the administration entry; the page itself also
              // checks the role, so a direct address is not an admin's page by accident.
              if (_user?.isAdmin == true)
                const PopupMenuItem(value: 'admin', child: Text('Administration')),
              const PopupMenuItem(
                value: 'settings',
                child: Text('Einstellungen'),
              ),
              const PopupMenuItem(
                value: 'shortcuts',
                child: Text('Tastenkürzel'),
              ),
              if (_settings.localMode)
                const PopupMenuItem(
                  value: 'connect',
                  child: Text('Mit Server verbinden'),
                )
              else
                const PopupMenuItem(value: 'logout', child: Text('Abmelden')),
            ],
            child: Container(
              width: 40,
              height: 40,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: DreamTokens.of(context).bgRaised,
                shape: BoxShape.circle,
                border: Border.all(color: DreamTokens.of(context).border),
              ),
              child: Text(
                name == null || name.isEmpty
                    ? '?'
                    : name.substring(0, 1).toUpperCase(),
                style: theme.textTheme.labelLarge?.copyWith(
                  color: scheme.onSurface,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _greeting() {
    final theme = Theme.of(context);
    final name = _user?.username;
    // Without a server or an account there is nobody to name, and while the session check is
    // still running the greeting must not guess: it is the plain greeting until the name is
    // really known.
    final text = name == null
        ? greetingFor(DateTime.now())
        : '${greetingFor(DateTime.now())}, $name';

    return Text(text, style: theme.textTheme.displayLarge);
  }

  /// A section title, with the control that belongs to the section. A phone puts the control at
  /// the end of the row, where the title stays where the eye looks for it and the button is a
  /// thumb's reach away; the wide frame keeps it next to the title, where the mock has it.
  Widget _section(String title, {Widget? action}) {
    final theme = Theme.of(context);
    final phone = MediaQuery.sizeOf(context).width < AppShell.wideAt;
    final label = Expanded(
      child: Text(
        title,
        style: theme.textTheme.titleLarge,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    );

    return Padding(
      padding: const EdgeInsets.fromLTRB(0, 24, 0, 12),
      child: Row(
        children: phone
            ? [label, ?action]
            : [
                if (action != null) ...[action, const SizedBox(width: 10)],
                label,
              ],
      ),
    );
  }

  /// The cards of one section. A phone fits two of them side by side, and two are what fills the
  /// row: one 186 px card there would leave half the width empty. A wide frame keeps the 186 px of
  /// the mock whatever width the queue column leaves it, so opening the queue does not resize them.
  Widget _row(List<Widget> cards) {
    final phone = MediaQuery.sizeOf(context).width < AppShell.wideAt;

    return LayoutBuilder(
      builder: (context, constraints) {
        final half = (constraints.maxWidth - 12) / 2;
        final width = phone && half < 186 ? half : 186.0;
        return Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            for (final card in cards)
              SizedBox(width: width, height: 186, child: card),
          ],
        );
      },
    );
  }

  Widget _card(
    ({String title, String meta, IconData icon, Uint8List? cover}) item, {
    VoidCallback? onTap,
    IconData overlayIcon = Icons.play_arrow_rounded,
  }) {
    final theme = Theme.of(context);
    final t = DreamTokens.of(context);

    return DreamCard(
      radius: 16,
      // The tap lives inside the card. DreamCard's fill is opaque, so an InkWell outside it
      // would splash on the page underneath and never be seen.
      padding: EdgeInsets.zero,
      child: InkWell(
        onTap: onTap,
        hoverColor: t.bgHover,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Container(
                  width: double.infinity,
                  decoration: BoxDecoration(
                    color: t.bgRaised,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (item.cover == null)
                        Center(
                          child: Text(
                            item.title.trim().isEmpty
                                ? '?'
                                : String.fromCharCode(
                                    item.title.trim().runes.first,
                                  ).toUpperCase(),
                            style: theme.textTheme.displaySmall?.copyWith(
                              fontSize: 44,
                              color: t.accentText,
                              height: 1,
                            ),
                          ),
                        )
                      else
                        ClipRRect(
                          borderRadius: BorderRadius.circular(12),
                          child: Image.memory(
                            item.cover!,
                            fit: BoxFit.cover,
                            cacheWidth: 400,
                            errorBuilder: (context, error, stack) => Align(
                              alignment: Alignment.center,
                              child: Icon(item.icon, color: t.textMuted),
                            ),
                          ),
                        ),
                      Positioned(
                        right: 8,
                        bottom: 8,
                        child: IgnorePointer(
                          child: Container(
                            padding: const EdgeInsets.all(6),
                            decoration: BoxDecoration(
                              color: t.surface,
                              shape: BoxShape.circle,
                              border: Border.all(color: t.border),
                            ),
                            child: Icon(
                              overlayIcon,
                              size: 16,
                              color: t.textMuted,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Text(
                item.title,
                style: theme.textTheme.titleMedium,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              Text(
                item.meta,
                style: theme.textTheme.bodySmall?.copyWith(color: t.textMuted),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// A real library song: the same card as the other sections, but it can be opened,
  /// because a search result is something the user means to play.
  Widget _songCard(Track entry) {
    return _card((
      title: entry.title,
      meta: displayArtist(entry),
      icon: Icons.audio_file,
      cover: entry.cover,
    ), onTap: _busy ? null : () => _play(entry));
  }

  /// One album from the loaded library. Tapping it opens the album in the library, so the row
  /// is a real shortcut rather than a picture that does nothing.
  Widget _albumCard(String album, String artist, Track first) {
    return _card(
      (
        title: album,
        meta: artist,
        icon: Icons.album_outlined,
        cover: first.cover,
      ),
      // A card opens what its name says. Playing only the first song under an album title
      // would not be what a tap on an album means.
      onTap: () =>
          context.go('/library?view=songs&album=${Uri.encodeComponent(album)}'),
      overlayIcon: Icons.arrow_outward,
    );
  }

  /// A song the player played before: a tap puts it back on. A device file says so under the
  /// title, because its play does not go through the server.
  Widget _recentCard(QueueEntry entry) {
    final local = entry.local != null;
    final artist = entry.artist.trim().isEmpty
        ? unknownArtist
        : entry.artist.trim();

    return _card((
      title: entry.title,
      meta: local ? '$artist · Lokal' : artist,
      icon: Icons.audiotrack,
      cover: entry.cover,
    ), onTap: _busy ? null : () => _playRecent(entry));
  }

  /// A local song: the same card as a library song, but the line under the title says it
  /// comes from this device and not from the server.
  Widget _localCard(LocalTrack track) {
    return _card((
      title: track.title,
      meta: '${displayArtist(track.toTrack())} · Lokal',
      icon: Icons.audiotrack,
      cover: track.cover,
    ), onTap: _busy ? null : () => _playLocal(track));
  }

  /// A search that found nothing says which list it looked in, so an empty page is not
  /// mistaken for a broken one.
  Widget _noResults() {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 24),
      child: Text(
        'Nichts gefunden. Die Suche schaut in die Bibliothek und in die Songs auf diesem Gerät.',
        style: theme.textTheme.bodyMedium?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }

  /// The very first start, with nothing to play and nothing to show. A production app says
  /// what to do instead of leaving four empty sections on the screen.
  Widget _startEmptyState() {
    final theme = Theme.of(context);
    final local = _settings.localMode;

    return Padding(
      padding: const EdgeInsets.only(top: 32),
      child: DreamCard(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Hier ist noch nichts.',
              style: theme.textTheme.headlineMedium,
            ),
            const SizedBox(height: 8),
            Text(
              local
                  ? 'Songs, die du auf diesem Gerät hinzufügst, erscheinen hier und in der Bibliothek.'
                  : 'Lade deine erste Datei hoch oder füge Songs von diesem Gerät hinzu — danach zeigt diese Seite, was du zuletzt gehört hast.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: () => context.go('/library'),
              child: Text(local ? 'Zur Bibliothek' : 'Songs hinzufügen'),
            ),
          ],
        ),
      ),
    );
  }
}
