import 'package:flutter/material.dart';

import '../../../app/theme.dart';
import '../../../core/storage/session_store.dart';
import '../../../core/storage/settings_store.dart';
import '../../../shared/widgets/app_shell.dart';
import '../../../shared/widgets/dream.dart';
import '../../auth/data/auth_repository.dart';
import '../../auth/domain/user.dart';
import '../../library/data/library_repository.dart';
import '../../library/data/local_library.dart';
import '../../playlists/data/playlist_repository.dart';
import '../../player/data/queue_repository.dart';
import '../../player/domain/player.dart';
import '../data/admin_repository.dart';

/// The administration page: the accounts the server knows and their roles. Only an
/// admin may use it — the page asks the session who is signed in and says so when
/// it is not an admin, instead of showing an empty list that looks like "no accounts".
///
/// The role change is one tap: the button offers the other role, and the server
/// answers with the updated account (or refuses, e.g. the last admin with a 409).
class AdminScreen extends StatefulWidget {
  const AdminScreen({
    super.key,
    required this.admin,
    required this.auth,
    required this.player,
    required this.queues,
    required this.playlists,
    required this.library,
    required this.session,
    this.settings,
    this.localLibrary,
  });

  final AdminRepository admin;
  final AuthRepository auth;
  final QueuePlayer player;
  final QueueRepository queues;
  final PlaylistRepository playlists;
  final LibraryRepository library;
  final SessionStore session;
  final SettingsStore? settings;
  final LocalLibrary? localLibrary;

  @override
  State<AdminScreen> createState() => _AdminScreenState();
}

class _AdminScreenState extends State<AdminScreen> {
  late final SettingsStore _settings = widget.settings ?? SettingsStore();

  List<User> _users = [];
  String? _note;
  bool _loading = true;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    if (_settings.localMode) {
      _loading = false;
      _note = 'Administration benötigt einen Server.';
    } else {
      _load();
    }
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      // The role comes from the session, not from the token: the store holds only
      // the token, nothing that says what the account may do.
      final user = await widget.auth.currentSession();
      if (!mounted) return;
      if (!user.isAdmin) {
        setState(() {
          _note = 'Diese Seite ist nur für Administratoren.';
          _loading = false;
        });
        return;
      }
      final users = await widget.admin.listUsers();
      if (!mounted) return;
      setState(() {
        _users = users;
        _note = null;
        _loading = false;
      });
    } on AuthException catch (error) {
      if (!mounted) return;
      setState(() {
        _note = error.message;
        _loading = false;
      });
    } on AdminException catch (error) {
      if (!mounted) return;
      setState(() {
        _note = error.message;
        _loading = false;
      });
    }
  }

  Future<void> _changeRole(User user) async {
    if (_busy) return;
    final role = user.isAdmin ? 'user' : 'admin';
    setState(() {
      _busy = true;
      _note = null;
    });
    try {
      final updated = await widget.admin.setRole(user.id, role);
      if (!mounted) return;
      setState(() {
        _users = [
          for (final entry in _users)
            if (entry.id == updated.id) updated else entry,
        ];
      });
    } on AdminException catch (error) {
      // A 409 (the last admin) or a 403 is the server's answer, shown as it is.
      if (mounted) setState(() => _note = error.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final t = DreamTokens.of(context);

    return AppShell(
      selected: '/admin',
      player: widget.player,
      queues: widget.queues,
      playlists: widget.playlists,
      library: widget.library,
      session: widget.session,
      localMode: _settings.localMode,
      localLibrary: widget.localLibrary,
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
            child: DreamTitle('Administration'),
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
                    child: Text(_note!, style: TextStyle(color: theme.colorScheme.error)),
                  ),
                  if (!_loading)
                    TextButton(
                      onPressed: _busy ? null : _load,
                      child: const Text('Erneut versuchen'),
                    ),
                ],
              ),
            ),
          Expanded(
            child: _users.isEmpty && !_loading && _note == null
                ? Center(
                    child: Text(
                      'Keine Konten gefunden.',
                      style: theme.textTheme.bodyMedium?.copyWith(color: t.textMuted),
                    ),
                  )
                : ListView(
                    padding: const EdgeInsets.fromLTRB(16, 10, 24, 24),
                    children: [
                      for (final user in _users) _userRow(user, theme, t),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _userRow(User user, ThemeData theme, DreamTokens t) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: DreamCard(
        radius: 12,
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        child: Row(
          children: [
            CircleAvatar(
              backgroundColor: t.bgRaised,
              foregroundColor: t.text,
              child: Text(user.username.substring(0, 1).toUpperCase()),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(user.username, style: theme.textTheme.labelLarge),
                  Text(
                    user.isAdmin ? 'Administrator' : 'Benutzer',
                    style: theme.textTheme.bodySmall?.copyWith(color: t.textMuted),
                  ),
                ],
              ),
            ),
            TextButton(
              onPressed: _busy ? null : () => _changeRole(user),
              child: Text(user.isAdmin ? 'Zu Benutzer machen' : 'Zu Admin machen'),
            ),
          ],
        ),
      ),
    );
  }
}
