import 'package:dio/dio.dart';
import 'package:go_router/go_router.dart';

import '../core/storage/session_store.dart';
import '../core/storage/settings_store.dart';
import '../core/utils/pick_image.dart';
import '../features/admin/data/admin_repository.dart';
import '../features/admin/presentation/admin_screen.dart';
import '../features/auth/data/auth_repository.dart';
import '../features/auth/presentation/auth_screen.dart';
import '../features/home/presentation/home_screen.dart';
import '../features/library/data/library_repository.dart';
import '../features/library/data/local_library.dart';
import '../features/library/presentation/library_screen.dart';
import '../features/playlists/data/cover_store.dart';
import '../features/playlists/data/playlist_repository.dart';
import '../features/playlists/presentation/playlists_screen.dart';
import '../features/search/presentation/search_screen.dart';
import '../features/player/data/queue_repository.dart';
import '../features/player/domain/player.dart';
import '../features/player/domain/queue.dart';
import '../features/setup/presentation/settings_screen.dart';
import '../features/setup/presentation/setup_screen.dart';
import '../features/upload/data/upload_repository.dart';

/// Login and registration: same fields, two routes, both pages link to each
/// other. After a successful login or registration the app goes to the home
/// page – but only with a valid session, without it the app stays on the
/// login. In local mode there is no account, and the home page is open
/// there without a session.
///
/// The guided start belongs before the login: without a saved server no
/// route can pass the setup, with it the app opens directly as before.
///
/// The queue and the player are passed in, not created here: one queue and one player
/// belong to the whole app, so the bar at the bottom of every page shows the same list a
/// playlist just filled. A route that made its own queue would lose it on the next
/// navigation.
/// The pages a login may return to. A "from" address is a path in this app, never an absolute
/// URL or a path the router does not know: either would turn the login form into a redirect to
/// something the user never asked for, or into an error page.
const _fromPaths = {'/home', '/library', '/playlists', '/settings', '/admin'};

String? _safeFrom(String? value) {
  if (value == null || value.isEmpty || value.contains('\\')) return null;
  // Encoded separators can turn into the same path only after decoding, which is too late.
  final lower = value.toLowerCase();
  if (lower.contains('%2f') || lower.contains('%5c')) return null;
  final uri = Uri.tryParse(value);
  if (uri == null || uri.hasScheme || uri.hasAuthority) return null;
  if (!_fromPaths.contains(uri.path)) return null;
  return value;
}

GoRouter buildRouter({
  required AuthRepository auth,
  required UploadRepository uploads,
  required LibraryRepository library,
  required PlaylistRepository playlists,
  required QueueRepository queues,
  required PlaybackQueue queue,
  required QueuePlayer player,
  required SessionStore session,
  SettingsStore? settings,
  LocalLibrary? localLibrary,
  CoverStore? covers,
  PickImage? pickImage,
  // Null in a test that does not visit the admin page: the route then builds its
  // own repository from the dio and the session it already has.
  AdminRepository? admin,
  required Dio dio,
}) {
  final settingsStore = settings ?? SettingsStore();

  return GoRouter(
    // The app always opens on the home screen. The redirect below sends a first run to the
    // setup and a session that is gone to the login, so a returning user sees no other page.
    initialLocation: '/home',
    redirect: (context, state) {
      // Without a stored server there is nothing to log in to, so every other
      // address – a web reload of /login included – belongs in the setup. Local mode
      // has no server by design, so it is not sent there.
      if (!settingsStore.localMode &&
          settingsStore.serverBase == null &&
          state.matchedLocation != '/setup') {
        return '/setup';
      }
      final loggedIn = session.isLoggedIn;
      final atAuthPage =
          state.matchedLocation == '/login' ||
          state.matchedLocation == '/register';
      // A session restored from the last run skips the form; a browser that
      // reloads on the login page has no session left and stays there.
      // A link that landed on the form first sends the user back to what they asked for.
      if (loggedIn && atAuthPage) {
        return _safeFrom(state.uri.queryParameters['from']) ?? '/home';
      }
      // The setup is the page that finds the first server, so it stays reachable
      // without a session – and so does the home screen in local mode.
      if (!loggedIn &&
          !atAuthPage &&
          state.matchedLocation != '/setup' &&
          !settingsStore.localMode) {
        return '/login?from=${Uri.encodeComponent(state.uri.toString())}';
      }
      return null;
    },
    routes: [
      GoRoute(
        path: '/setup',
        builder: (context, state) =>
            SetupScreen(settings: settingsStore, repository: auth, dio: dio),
      ),
      GoRoute(
        path: '/settings',
        builder: (context, state) =>
            SettingsScreen(settings: settingsStore, repository: auth, dio: dio),
      ),
      GoRoute(
        path: '/login',
        builder: (context, state) => AuthScreen(
          repository: auth,
          mode: AuthMode.login,
          settings: settingsStore,
          from: _safeFrom(state.uri.queryParameters['from']),
        ),
      ),
      GoRoute(
        path: '/register',
        builder: (context, state) => AuthScreen(
          repository: auth,
          mode: AuthMode.register,
          settings: settingsStore,
          from: _safeFrom(state.uri.queryParameters['from']),
        ),
      ),
      GoRoute(
        path: '/home',
        // The home page's bar shows the shared queue and player rather than a second set
        // built for this page.
        builder: (context, state) => HomeScreen(
          repository: auth,
          library: library,
          queues: queues,
          playlists: playlists,
          session: session,
          player: player,
          settings: settingsStore,
          localLibrary: localLibrary,
        ),
      ),
      GoRoute(
        path: '/playlists',
        builder: (context, state) => PlaylistsScreen(
          playlists: playlists,
          library: library,
          queues: queues,
          queue: queue,
          player: player,
          session: session,
          pickImage: pickImage ?? pickImageFile,
          settings: settingsStore,
          localLibrary: localLibrary,
          covers: covers,
          initialId: int.tryParse(state.uri.queryParameters['id'] ?? ''),
          initialLocalName: state.uri.queryParameters['local'],
          openCreate: state.uri.queryParameters['create'] == '1',
        ),
      ),
      GoRoute(
        path: '/search',
        builder: (context, state) => SearchScreen(
          library: library,
          playlists: playlists,
          queues: queues,
          queue: queue,
          player: player,
          session: session,
          settings: settingsStore,
          localLibrary: localLibrary,
        ),
      ),
      GoRoute(
        path: '/admin',
        builder: (context, state) => AdminScreen(
          admin: admin ?? AdminRepository(dio, session),
          auth: auth,
          player: player,
          queues: queues,
          playlists: playlists,
          library: library,
          session: session,
          settings: settingsStore,
          localLibrary: localLibrary,
        ),
      ),
      GoRoute(
        path: '/library',
        // The page plays through the shared queue and shows the bar that opens it, so it
        // gets the app's one queue and player rather than its own.
        builder: (context, state) => LibraryScreen(
          library: library,
          playlists: playlists,
          queues: queues,
          queue: queue,
          player: player,
          uploads: uploads,
          session: session,
          settings: settingsStore,
          localLibrary: localLibrary,
          initialTrackId: int.tryParse(
            state.uri.queryParameters['track'] ?? '',
          ),
          initialView: state.uri.queryParameters['view'],
          initialAlbum: state.uri.queryParameters['album'],
          initialArtist: state.uri.queryParameters['artist'],
        ),
      ),
    ],
  );
}
