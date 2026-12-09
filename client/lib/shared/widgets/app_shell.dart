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
import 'dream.dart';
import 'library_sidebar.dart';
import 'nav_bar.dart';
import 'now_playing_header.dart';
import 'player_bar.dart';
import 'saphire_logo.dart';
import 'shortcut_help.dart';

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

  static const double sidebarWidth = 264;
  static const double queueWidth = 340;
  static const double wideAt = 800;

  /// The edge every page starts and ends at. A page's header and the content below it read
  /// this one number, so the search field, the greeting and the rows share a left edge instead
  /// of drifting a few pixels apart (user story 71).
  static double gutter(BuildContext context) =>
      MediaQuery.sizeOf(context).width >= wideAt ? 24 : 16;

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

  /// A shortcut must not fire while the person is typing, and not while a dialog or a menu
  /// owns the screen: the keys there belong to that surface.
  bool _shortcutsAllowed() {
    if (_typing()) return false;
    return ModalRoute.of(context)?.isCurrent ?? true;
  }

  void _shortcut(VoidCallback action) {
    // Volume and like change the player without a stream event, so the frame that shows
    // them would keep the old icon while paused without this rebuild.
    if (_shortcutsAllowed()) setState(action);
  }

  bool get _hasTrack =>
      widget.player.queue.current != null || widget.player.localCurrent != null;

  void _seekBy(int seconds) {
    if (widget.player.duration == Duration.zero) return;
    if (widget.player.queue.current == null &&
        widget.player.localCurrent == null) {
      return;
    }
    widget.player.skip(Duration(seconds: seconds));
  }

  void _changeVolume(double by) {
    final next = (widget.player.volume + by).clamp(0.0, 1.0).toDouble();
    widget.player.setVolume(next);
  }

  void _toggleQueue() => setState(() {
    _playerOpen = false;
    _queueOpen = !_queueOpen;
  });

  void _openPlayer() {
    if (MediaQuery.sizeOf(context).width >= AppShell.wideAt) {
      // A desktop has no full-screen card; the player is the column on the right.
      setState(() {
        _queueOpen = true;
        _playerOpen = false;
      });
    } else {
      setState(() {
        _playerOpen = true;
        _queueOpen = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = DreamTokens.of(context);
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
            : widget.child;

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
                SizedBox(
                  width: AppShell.queueWidth,
                  child: Container(
                    decoration: BoxDecoration(
                      color: t.bgSubtle,
                      border: Border(left: BorderSide(color: t.border)),
                    ),
                    // The rows and tabs ink on the nearest Material; without this the opaque
                    // column would paint over splashes that land on the page underneath.
                    child: Material(
                      type: MaterialType.transparency,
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
                  right: 12,
                  bottom: 12,
                  width: AppShell.queueWidth,
                  child: DreamCard(
                    radius: 12,
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                    shadow: true,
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
                      child: DreamCard(
                        radius: 16,
                        padding: EdgeInsets.zero,
                        shadow: true,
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
          backgroundColor: t.bg,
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
                          child: Container(
                            decoration: BoxDecoration(
                              color: t.bgSubtle,
                              border: Border(
                                right: BorderSide(color: t.border),
                              ),
                            ),
                            child: Material(
                              type: MaterialType.transparency,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                      16,
                                      16,
                                      16,
                                      8,
                                    ),
                                    child: Align(
                                      alignment: Alignment.centerLeft,
                                      child: Tooltip(
                                        message: 'Startseite',
                                        child: InkWell(
                                          borderRadius: BorderRadius.circular(
                                            8,
                                          ),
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
                                  const Divider(height: 1),
                                  Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                      8,
                                      6,
                                      8,
                                      10,
                                    ),
                                    child: Row(
                                      children: [
                                        Expanded(
                                          child: TextButton.icon(
                                            onPressed: () =>
                                                showShortcutHelp(context),
                                            icon: const Icon(
                                              Icons.keyboard_outlined,
                                              size: 18,
                                            ),
                                            label: const Text('Tastenkürzel'),
                                          ),
                                        ),
                                        IconButton(
                                          tooltip: 'Einstellungen',
                                          onPressed: () =>
                                              context.go('/settings'),
                                          icon: const Icon(
                                            Icons.settings_outlined,
                                            size: 20,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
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
                            child: SizedBox(
                              width: 8,
                              child: Center(
                                child: Container(
                                  width: 2,
                                  height: 54,
                                  decoration: BoxDecoration(
                                    color: t.border,
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        Expanded(
                          child: Center(
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 1120),
                              child: content,
                            ),
                          ),
                        ),
                      ],
                    ),
                  )
                else
                  Expanded(child: content),
                if (!fullscreen)
                  PlayerBar(
                    player: widget.player,
                    localMode: widget.localMode,
                    localLibrary: widget.localLibrary,
                    onQueueOpen: _toggleQueue,
                    onPlayerOpen: _openPlayer,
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
            const SingleActivator(
              LogicalKeyboardKey.space,
              includeRepeats: false,
            ): () =>
                _shortcut(_togglePlay),
            const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
                _shortcut(() => _seekBy(-5)),
            const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
                _shortcut(() => _seekBy(5)),
            const SingleActivator(
              LogicalKeyboardKey.arrowLeft,
              shift: true,
            ): () => _shortcut(() {
              if (_hasTrack) widget.player.previous();
            }),
            const SingleActivator(
              LogicalKeyboardKey.arrowRight,
              shift: true,
            ): () => _shortcut(() {
              if (_hasTrack) widget.player.next();
            }),
            const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
                _shortcut(() => _changeVolume(0.05)),
            const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
                _shortcut(() => _changeVolume(-0.05)),
            const SingleActivator(
              LogicalKeyboardKey.keyM,
              includeRepeats: false,
            ): () => _shortcut(
              () => widget.player.setVolume(
                widget.player.volume == 0 ? widget.player.volumeBeforeMute : 0,
              ),
            ),
            const SingleActivator(
              LogicalKeyboardKey.keyL,
              includeRepeats: false,
            ): () => _shortcut(() {
              if (_hasTrack) widget.player.toggleLike();
            }),
            const SingleActivator(
              LogicalKeyboardKey.keyQ,
              includeRepeats: false,
            ): () =>
                _shortcut(_toggleQueue),
            const SingleActivator(
              LogicalKeyboardKey.keyP,
              includeRepeats: false,
            ): () =>
                _shortcut(_openPlayer),
            const SingleActivator(
              LogicalKeyboardKey.escape,
              includeRepeats: false,
            ): () => _shortcut(() {
              _queueOpen = false;
              _playerOpen = false;
            }),
            const SingleActivator(LogicalKeyboardKey.keyK, control: true): () =>
                _shortcut(() => context.go('/search')),
            const SingleActivator(LogicalKeyboardKey.keyK, meta: true): () =>
                _shortcut(() => context.go('/search')),
            const SingleActivator(LogicalKeyboardKey.f1): () =>
                showShortcutHelp(context),
          },
          child: Focus(autofocus: true, child: body),
        );
      },
    );
  }
}
