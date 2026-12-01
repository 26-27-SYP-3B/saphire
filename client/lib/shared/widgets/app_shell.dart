import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';
import '../../core/storage/session_store.dart';

import '../../features/library/data/library_repository.dart';
import '../../features/library/data/local_library.dart';
import '../../features/player/data/queue_repository.dart';
import '../../features/player/domain/player.dart';
import '../../features/player/presentation/player_view.dart';
import '../../features/player/presentation/queue_panel.dart';
import '../../features/playlists/data/playlist_repository.dart';
import '../../features/playlists/domain/playlist.dart';
import 'glass.dart';
import 'library_sidebar.dart';
import 'nav_bar.dart';
import 'now_playing_header.dart';
import 'player_bar.dart';
import 'saphire_logo.dart';

/// The frame every signed-in page draws: the navigation (a sidebar on a wide window, the row at
/// the bottom of a phone), the page in the middle, the queue on the right where there is room,
/// and the player at the bottom.
///
/// The frame is the only place that knows the shapes. A page only hands in its content and, if
/// it already read them, its playlists for the sidebar; it does not draw a navigation or a
/// player of its own, so two pages cannot disagree about what is playing.
///
/// The queue is the right column on a desktop and a drop-up over the page on a phone, because a
/// narrow page has no room for a second column. Opening it does not leave the page: the frame
/// stays, the queue only comes in front of it, and closing it gives the page back. Nothing here
/// plays or stops anything, so a song keeps playing while the queue is open.
///
/// The full player is the middle of the frame. On a phone that middle is the whole page, so
/// opening it is the full-screen player; closing it gives the page back and the song keeps
/// running.
class AppShell extends StatefulWidget {
  const AppShell({
    super.key,
    required this.selected,
    required this.player,
    required this.queues,
    required this.playlists,
    required this.library,
    required this.session,
    required this.child,
    this.localMode = false,
    this.sidebarExtra,
    this.localLibrary,
    this.sidebarPlaylists = const [],
  });

  final String selected;
  final QueuePlayer player;

  /// What the queue reads and writes, and what the row menu adds a song to.
  final QueueRepository queues;
  final PlaylistRepository playlists;

  /// What the queue's search offers when no playlist is playing.
  final LibraryRepository library;
  final SessionStore session;

  /// What a page shows below the navigation. Nothing for a page that has none.
  final Widget child;

  /// Without a server the queue is the stored one and the songs come from the device.
  final bool localMode;

  /// What a narrow shape means here: rows are taken out by swiping, and there is no column to
  /// put the queue in.
  final LocalLibrary? localLibrary;

  /// What a page shows below the navigation.
  final Widget? sidebarExtra;

  /// The playlists a page already read, shown in the desktop sidebar. A page that has not read
  /// them hands in nothing and the sidebar simply lists no server playlist.
  final List<Playlist> sidebarPlaylists;

  static const double sidebarWidth = 248;
  static const double queueWidth = 360;
  static const double wideAt = 800;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  bool _queueOpen = false;
  bool _playerOpen = false;
  double _sidebarWidth = AppShell.sidebarWidth;

  void _togglePlay() {
    if (widget.player.playing) {
      widget.player.pause();
    } else if (widget.player.queue.current != null ||
        widget.player.localCurrent != null) {
      widget.player.resume();
    } else if (!widget.player.queue.isEmpty) {
      widget.player.playCurrent();
    }
  }

  /// Space is a player shortcut only while the focus is not in a text field. A search field
  /// must be able to receive a space as a character, not start or stop a song.
  bool _typing() {
    final focus = FocusManager.instance.primaryFocus;
    if (focus == null) return false;
    final context = focus.context;
    if (context == null) return false;
    if (context.widget is EditableText || context.widget is TextField) {
      return true;
    }
    var editing = false;
    context.visitAncestorElements((element) {
      if (element.widget is EditableText || element.widget is TextField) {
        editing = true;
        return false;
      }
      return true;
    });
    return editing;
  }

  void _togglePlayFromShortcut() {
    if (_typing()) return;
    _togglePlay();
  }

  @override
  Widget build(BuildContext context) {
    final localLibrary = widget.localLibrary ?? LocalLibrary();

    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= AppShell.wideAt;

        // The full-screen player is a phone view. A desktop has the right column instead, so a
        // window that grew wide while the player was open simply shows the page again.
        final fullscreenPlayer = _playerOpen && !wide;
        final Widget page = fullscreenPlayer
            ? PlayerView(
                player: widget.player,
                onQueueOpen: () => setState(() {
                  _playerOpen = false;
                  _queueOpen = true;
                }),
                onClose: () => setState(() => _playerOpen = false),
              )
            : GlassPanel(
                radius: 28,
                // The page is the largest surface and sits under a scrolling list; a softer
                // blur keeps the glass readable without paying the full 26 px cost per frame.
                blur: 18,
                padding: EdgeInsets.zero,
                child: SizedBox.expand(child: widget.child),
              );

        Widget content = page;
        if (_queueOpen) {
          final panel = QueuePanel(
            queues: widget.queues,
            playlists: widget.playlists,
            library: widget.library,
            queue: widget.player.queue,
            player: widget.player,
            session: widget.session,
            localMode: widget.localMode,
            localLibrary: widget.localLibrary,
            phone: !wide,
            onClose: () => setState(() => _queueOpen = false),
          );

          // A short window has no vertical room for the big now-playing card; the queue's
          // own rows are what the person opened the panel for, so the header steps aside.
          final showQueueHeader = constraints.maxHeight >= 700;
          final queueColumn = Column(
            children: [
              if (showQueueHeader) NowPlayingHeader(player: widget.player),
              Expanded(child: panel),
            ],
          );

          if (wide && constraints.maxWidth >= 1200) {
            content = Row(
              children: [
                Expanded(child: page),
                const SizedBox(width: 12),
                SizedBox(
                  width: AppShell.queueWidth,
                  child: Padding(
                    padding: const EdgeInsets.only(top: 12, bottom: 8),
                    child: GlassPanel(
                      radius: 28,
                      blur: 26,
                      padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
                      child: queueColumn,
                    ),
                  ),
                ),
              ],
            );
          } else if (wide) {
            // At an in-between width three columns would squeeze the page until its own
            // header breaks. The queue becomes a floating right-hand sheet instead, so the
            // page keeps its full width and the queue still has room for its rows.
            content = Stack(
              children: [
                content,
                Positioned.fill(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => setState(() => _queueOpen = false),
                    child: Container(
                      color: Colors.black.withValues(alpha: 0.18),
                    ),
                  ),
                ),
                Positioned(
                  top: 12,
                  right: 0,
                  bottom: 8,
                  width: AppShell.queueWidth,
                  child: GlassPanel(
                    radius: 28,
                    blur: 30,
                    padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
                    child: queueColumn,
                  ),
                ),
              ],
            );
          } else {
            // A drop-up, not a page: it covers the lower part of what the person was looking
            // at, so the page stays where it was and closing it costs no navigation. The bar
            // below stays visible, because the queue and the bar are the same song.
            content = Stack(
              children: [
                content,
                Positioned.fill(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => setState(() => _queueOpen = false),
                    child: Container(
                      color: Colors.black.withValues(alpha: 0.14),
                    ),
                  ),
                ),
                Align(
                  alignment: Alignment.bottomCenter,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: constraints.maxHeight * 0.62,
                    ),
                    child: SizedBox(
                      width: double.infinity,
                      child: GlassPanel(
                        radius: 28,
                        blur: 30,
                        padding: EdgeInsets.zero,
                        child: panel,
                      ),
                    ),
                  ),
                ),
              ],
            );
          }
        }

        // On a phone the full player is the whole page, so the bar and the navigation are not
        // drawn under it: a view that shows one song and its controls does not need a copy of the
        // same controls below it.
        final fullscreen = !wide && _playerOpen;

        final body = Scaffold(
          backgroundColor: Colors.transparent,
          body: SafeArea(
            child: Column(
              children: [
                // The phone has no sidebar to hold the logo, so the same corner sits above
                // the page. The full-screen player keeps the whole page to itself, and a
                // window too short for its pages drops the logo instead of overflowing them.
                if (!wide && !fullscreen && constraints.maxHeight >= 300)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: SaphireLogo(size: 44),
                    ),
                  ),
                if (wide)
                  Expanded(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SizedBox(
                          width: _sidebarWidth,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              // The logo is the fixed corner of the frame; the glass list
                              // below scrolls under it.
                              Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  16,
                                  16,
                                  16,
                                  0,
                                ),
                                child: Align(
                                  alignment: Alignment.centerLeft,
                                  child: Tooltip(
                                    message: 'Startseite',
                                    child: InkWell(
                                      borderRadius: BorderRadius.circular(12),
                                      onTap: () => context.go('/home'),
                                      child: const SizedBox(
                                        width: 48,
                                        height: 48,
                                        child: Align(
                                          alignment: Alignment.topLeft,
                                          child: SaphireLogo(size: 44),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              Expanded(
                                child: Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    0,
                                    8,
                                    0,
                                    8,
                                  ),
                                  child: GlassPanel(
                                    radius: 24,
                                    blur: 24,
                                    padding: const EdgeInsets.fromLTRB(
                                      0,
                                      8,
                                      0,
                                      8,
                                    ),
                                    child: SingleChildScrollView(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.stretch,
                                        children: [
                                          NavBar(selected: widget.selected),
                                          const SizedBox(height: 6),
                                          LibrarySidebar(
                                            playlists: widget.sidebarPlaylists,
                                            localLibrary: localLibrary,
                                            localMode: widget.localMode,
                                          ),
                                          ?widget.sidebarExtra,
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        // The sidebar is as wide as the person makes it; this is the grip that
                        // changes it. A hovered row is the shape a desktop app uses to show that
                        // the pointer is on something.
                        MouseRegion(
                          cursor: SystemMouseCursors.resizeColumn,
                          child: GestureDetector(
                            onHorizontalDragUpdate: (details) => setState(() {
                              _sidebarWidth = (_sidebarWidth + details.delta.dx)
                                  .clamp(200.0, 380.0);
                            }),
                            child: Container(
                              width: 8,
                              alignment: Alignment.center,
                              color: Colors.transparent,
                              child: Container(
                                width: 2,
                                height: 54,
                                decoration: BoxDecoration(
                                  color: glassBorderSoft,
                                  borderRadius: BorderRadius.circular(999),
                                ),
                              ),
                            ),
                          ),
                        ),
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(4, 12, 12, 8),
                            child: content,
                          ),
                        ),
                      ],
                    ),
                  )
                else
                  Expanded(
                    child: fullscreen
                        ? content
                        : Padding(
                            padding: const EdgeInsets.fromLTRB(10, 10, 10, 0),
                            child: content,
                          ),
                  ),
                if (!fullscreen)
                  PlayerBar(
                    player: widget.player,
                    localMode: widget.localMode,
                    localLibrary: widget.localLibrary,
                    onQueueOpen: () => setState(() {
                      // The side panel and the full player cannot share the middle on a narrow
                      // window: the queue would squeeze the player below its controls. Opening
                      // the queue from the bar therefore closes the player first.
                      _playerOpen = false;
                      _queueOpen = !_queueOpen;
                    }),
                    onPlayerOpen: () => setState(() {
                      if (wide) {
                        // Spotify's desktop has no full-screen card; the full-screen button
                        // opens the "Gerade läuft" column on the right.
                        _queueOpen = true;
                        _playerOpen = false;
                      } else {
                        _playerOpen = true;
                        // The full player is the whole page on a phone; a queue sheet floating
                        // over it would cover the controls it was opened for.
                        _queueOpen = false;
                      }
                    }),
                  ),
                if (!wide && !fullscreen)
                  NavBar(selected: widget.selected, vertical: false),
              ],
            ),
          ),
        );

        // The shortcuts sit above the focus node: key events bubble up from the focused
        // widget, so a binding below its own Focus would never see them. Space checks for a
        // text field first so typing stays typing.
        return CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.space):
                _togglePlayFromShortcut,
            const SingleActivator(LogicalKeyboardKey.escape): () =>
                setState(() {
                  _queueOpen = false;
                  _playerOpen = false;
                }),
            const SingleActivator(LogicalKeyboardKey.keyK, control: true): () =>
                context.go('/search'),
            const SingleActivator(LogicalKeyboardKey.keyK, meta: true): () =>
                context.go('/search'),
          },
          child: Focus(autofocus: true, child: body),
        );
      },
    );
  }
}
