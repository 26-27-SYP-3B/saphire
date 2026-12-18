import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:saphire_client/app/router.dart';
import 'package:saphire_client/core/config/api_config.dart';
import 'package:saphire_client/core/storage/settings_store.dart';
import 'package:saphire_client/features/auth/data/auth_repository.dart';
import 'package:saphire_client/features/home/presentation/home_screen.dart';
import 'package:saphire_client/features/library/data/local_library.dart';
import 'package:saphire_client/features/library/presentation/library_screen.dart';
import 'package:saphire_client/features/player/domain/player.dart';
import 'package:saphire_client/features/player/domain/queue.dart';
import 'package:saphire_client/features/upload/data/upload_repository.dart';
import 'package:saphire_client/shared/widgets/dream.dart';
import 'package:saphire_client/shared/widgets/library_sidebar.dart';
import 'package:saphire_client/shared/widgets/nav_bar.dart';
import 'package:saphire_client/shared/widgets/player_bar.dart';
import 'package:saphire_client/shared/widgets/saphire_logo.dart';

import '../../support/fake_player.dart';
import '../../support/stub_adapter.dart';
import '../../support/wiring.dart';

const userAnswer = {'id': 7.0, 'username': 'lukas'};

/// The library as GET /api/music answers it. The search on this page filters exactly this,
/// because the server has no search endpoint. No song has an album tag, so the album row
/// stays out of the way of the sections these tests look at.
const libraryAnswer = [
  {'id': 4.0, 'title': 'lied.wav'},
  {'id': 8.0, 'title': 'Technogal.mp3'},
];

/// A queue answer with two entries, as POST /api/queue answers it. The second one is there
/// so a test can watch the player move to the next song.
const twoSongQueue = [
  {
    'position': 1.0,
    'track_id': 8.0,
    'title': 'Technogal.mp3',
    'artist': 'Kraftwerk',
  },
  {'position': 2.0, 'track_id': 4.0, 'title': 'lied.wav', 'artist': 'Anna'},
];

/// A local library with songs whose bytes are in memory, so a test can play them without a
/// file on disk.
LocalLibrary localWith(List<String> names) {
  final library = LocalLibrary();
  for (final name in names) {
    library.add(name: name, bytes: Uint8List.fromList([0x49, 0x44, 0x33]));
  }
  return library;
}

/// Opens the start page with the pieces the app wires in, but with a player that needs no
/// platform. The page is given the repositories a test answers through.
Future<Wiring> openHome(
  WidgetTester tester, {
  int userStatus = 200,
  Object userBody = userAnswer,
  StubAdapter? library,
  StubAdapter? queues,
  SongPlayer? audio,
  SettingsStore? settings,
  LocalLibrary? localLibrary,

  /// What the player already played, newest first, as it would have been before the page
  /// opened.
  List<QueueEntry> history = const [],
  Size size = const Size(1200, 900),
}) async {
  tester.view
    ..physicalSize = size
    ..devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final wiring = Wiring(
    loggedIn(),
    libraryAdapter: library,
    queueAdapter: queues,
    audio: audio,
  );
  addTearDown(wiring.dispose);
  for (final entry in history) {
    wiring.queue.recordPlayed(entry);
  }

  await tester.pumpWidget(
    MaterialApp(
      home: HomeScreen(
        repository: AuthRepository(
          Dio()..httpClientAdapter = StubAdapter(userStatus, userBody),
          wiring.session,
        ),
        library: wiring.library,
        queues: wiring.queues,
        playlists: wiring.playlists,
        session: wiring.session,
        player: wiring.player,
        settings: settings,
        localLibrary: localLibrary,
      ),
    ),
  );
  await tester.pumpAndSettle();

  return wiring;
}

/// The title of a card, not the same words in the player bar below it.
Finder cardText(String title) =>
    find.descendant(of: find.byType(DreamCard), matching: find.text(title));

void main() {
  test('the greeting follows the time of day', () {
    expect(greetingFor(DateTime(2026, 11, 7, 9)), 'Guten Morgen');
    expect(greetingFor(DateTime(2026, 11, 7, 15)), 'Guten Nachmittag');
    expect(greetingFor(DateTime(2026, 11, 7, 20)), 'Guten Abend');
  });

  // User story 70: with an account the greeting names the person the session belongs to.
  testWidgets('the greeting shows the account name from the session check', (
    tester,
  ) async {
    await openHome(tester);

    // The greeting names the account: the whole line, not just a name somewhere on the page.
    expect(find.text('${greetingFor(DateTime.now())}, lukas'), findsOneWidget);
  });

  // User story 70: without a server there is no account, so there is nobody to name. The
  // greeting must not invent a "du" or show a placeholder while it waits for an answer.
  testWidgets('without an account the greeting is only the greeting', (
    tester,
  ) async {
    await openHome(
      tester,
      settings: SettingsStore()..save(localMode: true),
      localLibrary: localWith(const ['a.mp3']),
    );

    final greeting = greetingFor(DateTime.now());
    expect(find.text(greeting), findsOneWidget);
    // No name, no "du", no comma that would introduce one.
    expect(find.text('$greeting, du'), findsNothing);
    expect(find.textContaining('lukas'), findsNothing);
  });

  // The logo is the one fixed point of the frame: it stays in the top-left corner on a
  // desktop and on a phone, and the scrolling sidebar moves below it instead of past it.
  testWidgets('the logo keeps its top-left corner on desktop and phone', (
    tester,
  ) async {
    await openHome(tester);

    final logo = find.byType(SaphireLogo);
    expect(logo, findsOneWidget);
    expect(tester.getRect(logo).topLeft, const Offset(16, 16));
    expect(
      find.ancestor(of: logo, matching: find.byType(SingleChildScrollView)),
      findsNothing,
    );

    tester.view
      ..physicalSize = const Size(420, 900)
      ..devicePixelRatio = 1.0;
    await tester.pumpAndSettle();

    expect(logo, findsOneWidget);
    expect(tester.getRect(logo).topLeft, const Offset(16, 16));
    expect(tester.takeException(), isNull);

    // A window shorter than a page can use drops the logo rather than pushing the page over.
    tester.view
      ..physicalSize = const Size(700, 240)
      ..devicePixelRatio = 1.0;
    await tester.pumpAndSettle();

    expect(logo, findsNothing);
    expect(tester.takeException(), isNull);
  });

  // User story 71: with the arrows gone the search field starts at the content edge, on a
  // phone and on a desktop, and it is the page's first line.
  testWidgets('the search field starts at the content edge, with no arrows', (
    tester,
  ) async {
    await openHome(tester);

    expect(find.byIcon(Icons.chevron_left), findsNothing);
    expect(find.byIcon(Icons.chevron_right), findsNothing);
    expect(find.byIcon(Icons.arrow_back), findsNothing);
    expect(find.byIcon(Icons.arrow_forward), findsNothing);

    double left(Finder finder) => tester.getRect(finder).left;

    // Desktop: the field starts where the greeting starts, not a gutter away from it.
    expect(left(find.byType(TextField)), left(find.textContaining('Guten')));
    // ... and that edge is the content area's, right of the sidebar.
    expect(left(find.byType(TextField)), 296);

    tester.view
      ..physicalSize = const Size(420, 900)
      ..devicePixelRatio = 1.0;
    await tester.pumpAndSettle();

    // Phone: one 16 px gutter for both, so the field is not 8 px left of the greeting.
    expect(left(find.byType(TextField)), 16);
    expect(left(find.textContaining('Guten')), 16);
  });

  // The sidebar is one column: navigation, library heading and chips start on the same
  // left edge, and the plus ends on the right content edge. A resize must not change that.
  testWidgets('the sidebar rows and chips share one left edge', (tester) async {
    await openHome(tester);

    Rect rect(Finder finder) => tester.getRect(finder);
    final sidebar = find.byType(LibrarySidebar);
    final home = find.byIcon(Icons.home_filled);
    final search = find.byIcon(Icons.search).first;
    final library = find.byIcon(Icons.library_books);
    final chip = find
        .ancestor(of: find.text('Playlists'), matching: find.byType(InkWell))
        .first;
    final add = find.descendant(of: sidebar, matching: find.byIcon(Icons.add));

    void edges() {
      expect(rect(home).left, 12);
      expect(rect(search).left, 12);
      expect(rect(library).left, 12);
      expect(rect(chip).left, 12);
      expect(rect(find.text('Noch keine Playlists.')).left, 12);
      expect(rect(add).right, rect(sidebar).right - 12);
    }

    edges();

    tester.view
      ..physicalSize = const Size(1200, 900)
      ..devicePixelRatio = 1.0;
    await tester.pumpAndSettle();

    edges();
  });

  // The server said this token is gone, so the app must not keep it.
  testWidgets('a session the server rejects is dropped from the store', (
    tester,
  ) async {
    final wiring = await openHome(
      tester,
      userStatus: 401,
      userBody: {'error': 'session is not valid or expired'},
    );

    expect(find.text('session is not valid or expired'), findsOneWidget);
    expect(wiring.session.isLoggedIn, false);
  });

  // A rate-limited or temporarily unreachable server is not a lost login: the stored token
  // must stay so the next start works without typing the password again.
  testWidgets('a rate-limited session check keeps the stored session', (
    tester,
  ) async {
    final wiring = await openHome(
      tester,
      userStatus: 429,
      userBody: {'error': 'too many requests from this address, try again later'},
    );

    expect(find.textContaining('too many requests'), findsOneWidget);
    expect(wiring.session.isLoggedIn, true);
    expect(wiring.session.token, 'a' * 64);
  });

  // The page shows no invented playlists; the Playlists page is where the user's own are.
  testWidgets('the home page has no static playlist rows', (tester) async {
    await openHome(tester);

    expect(find.text('Zuletzt gehört'), findsNothing);
    expect(find.text('Lieblingssongs'), findsNothing);
    expect(find.text('Workout'), findsNothing);
  });

  // One navigation for every page: Playlists appears once, the section heading is gone, and
  // the two labels without a screen yet are there.
  testWidgets('the navigation lists every page once', (tester) async {
    await openHome(tester);

    expect(find.text('Playlists'), findsOneWidget);
    expect(find.text('Deine Inhalte'), findsNothing);
    expect(find.text('Alben'), findsOneWidget);
    expect(find.text('Künstler*innen'), findsOneWidget);
  });

  // The search is the one place this page shows real songs: it filters the library the page
  // read once, because the server has no search endpoint.
  testWidgets('the search finds a song in the library', (tester) async {
    await openHome(tester, library: StubAdapter(200, libraryAnswer));

    await tester.enterText(find.byType(TextField), 'techno');
    await tester.pumpAndSettle();

    expect(find.text('Suchergebnisse'), findsOneWidget);
    expect(find.text('Technogal.mp3'), findsOneWidget);
    expect(find.text('lied.wav'), findsNothing);
  });

  // The same field finds a song that is only on this device, so the search works with no server.
  testWidgets('the search finds a local song', (tester) async {
    await openHome(
      tester,
      settings: SettingsStore()..save(localMode: true),
      localLibrary: localWith(const ['song.mp3']),
    );

    await tester.enterText(find.byType(TextField), 'song');
    await tester.pumpAndSettle();

    expect(find.text('Suchergebnisse'), findsOneWidget);
    expect(find.text('song.mp3'), findsWidgets);

    // What does not match is not a result, and the sections are not repeated under it.
    await tester.enterText(find.byType(TextField), 'nichts');
    await tester.pumpAndSettle();

    expect(find.text('Suchergebnisse'), findsNothing);
    expect(find.text('song.mp3'), findsNothing);
    // A search that found nothing says so instead of showing an empty page.
    expect(find.textContaining('Nichts gefunden'), findsOneWidget);
  });

  // Opening a result does not play by itself. It fills the shared queue with that song,
  // the way the Playlists page starts a playlist, and the player reads that queue.
  testWidgets('opening a search result fills the shared queue with that song', (
    tester,
  ) async {
    final queues = StubAdapter(200, twoSongQueue);
    final wiring = await openHome(
      tester,
      library: StubAdapter(200, libraryAnswer),
      queues: queues,
    );

    await tester.enterText(find.byType(TextField), 'techno');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Technogal.mp3'));
    await tester.pumpAndSettle();

    expect(queues.lastOptions?.uri.path, '/api/queue');
    expect(queues.lastOptions?.data, {'source': 'track', 'source_id': 8});
    expect(wiring.queue.current?.title, 'Technogal.mp3');
    expect(
      find.descendant(
        of: find.byType(PlayerBar),
        matching: find.textContaining('Kraftwerk'),
      ),
      findsOneWidget,
    );
  });

  // User story 72: the section is on the start page even before anything was played, and it
  // says what it would show instead of looking broken.
  testWidgets('the recently played section says when nothing was played yet', (
    tester,
  ) async {
    await openHome(tester, library: StubAdapter(200, libraryAnswer));

    expect(find.text('Zuletzt gespielte Songs'), findsOneWidget);
    expect(find.textContaining('Noch nichts gespielt'), findsOneWidget);
  });

  // User story 72: the song that was just started is the first entry, and it is in the bar.
  testWidgets('a played song is the first of recently played', (tester) async {
    await openHome(
      tester,
      library: StubAdapter(200, libraryAnswer),
      queues: StubAdapter(200, twoSongQueue),
    );

    await tester.enterText(find.byType(TextField), 'techno');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Technogal.mp3'));
    await tester.pumpAndSettle();

    // Back to the sections: the query would keep the page on the result list.
    await tester.enterText(find.byType(TextField), '');
    await tester.pumpAndSettle();

    expect(find.text('Zuletzt gespielte Songs'), findsOneWidget);
    expect(cardText('Technogal.mp3'), findsOneWidget);
    // The bar names the same song, which is what "gespielt" means here.
    expect(
      find.descendant(
        of: find.byType(PlayerBar),
        matching: find.text('Technogal.mp3'),
      ),
      findsOneWidget,
    );
  });

  // User story 72: a newer song goes in front of the older one.
  testWidgets('a newly played song is first in recently played', (
    tester,
  ) async {
    final audio = FakePlayer();
    addTearDown(audio.dispose);
    final wiring = await openHome(
      tester,
      library: StubAdapter(200, libraryAnswer),
      queues: StubAdapter(200, twoSongQueue),
      audio: audio,
    );

    await tester.enterText(find.byType(TextField), 'techno');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Technogal.mp3'));
    await tester.pumpAndSettle();

    // The song ends and the player moves on to the second row on its own.
    audio.complete();
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), '');
    await tester.pumpAndSettle();

    expect(wiring.queue.history.map((entry) => entry.title), [
      'lied.wav',
      'Technogal.mp3',
    ]);
    // Same row, so the newest entry is the leftmost card.
    expect(
      tester.getRect(cardText('lied.wav')).left,
      lessThan(tester.getRect(cardText('Technogal.mp3')).left),
    );
  });

  // User story 72: a tap on a row of that section plays the song and shows it in the bar.
  testWidgets('tapping a recently played song plays it again', (tester) async {
    final queues = StubAdapter(200, twoSongQueue);
    final wiring = await openHome(
      tester,
      library: StubAdapter(200, libraryAnswer),
      queues: queues,
      // The player played this before, the way it records every song it opens.
      history: const [
        QueueEntry(
          position: 1,
          trackId: 8,
          title: 'Technogal.mp3',
          artist: 'Kraftwerk',
        ),
      ],
    );

    await tester.tap(cardText('Technogal.mp3'));
    await tester.pumpAndSettle();

    expect(queues.lastOptions?.data, {'source': 'track', 'source_id': 8});
    expect(wiring.queue.current?.trackId, 8);
    expect(
      find.descendant(
        of: find.byType(PlayerBar),
        matching: find.text('Technogal.mp3'),
      ),
      findsOneWidget,
    );
  });

  // The player even when it is paused or stopped: a tap on a page must not leave a page out.
  testWidgets('a local song of recently played opens the file on this device', (
    tester,
  ) async {
    final audio = FakePlayer();
    addTearDown(audio.dispose);
    final local = localWith(const ['a.mp3']);
    await openHome(
      tester,
      settings: SettingsStore()..save(localMode: true),
      localLibrary: local,
      audio: audio,
      history: [QueueEntry.fromLocal(1, local.tracks.single)],
    );

    await tester.tap(cardText('a.mp3'));
    await tester.pumpAndSettle();

    // The bytes of the pick, because that is what the library kept for this song.
    expect(audio.opened.single, startsWith('data:audio/mpeg'));
    expect(find.textContaining('Lokal'), findsWidgets);
  });

  // A first start has nothing to show: the page says what to do once instead of stacking
  // empty sections.
  testWidgets('a first start offers the next step', (tester) async {
    await openHome(
      tester,
      settings: SettingsStore()..save(localMode: true),
      localLibrary: LocalLibrary(),
    );

    expect(find.text('Hier ist noch nichts.'), findsOneWidget);
    expect(find.text('Zuletzt gespielte Songs'), findsNothing);
    expect(find.widgetWithText(FilledButton, 'Zur Bibliothek'), findsOneWidget);
  });

  // A read that failed is not an empty library: the page shows the reason and must not also
  // claim that there is nothing in it.
  testWidgets('a failed library read does not claim the page is empty', (
    tester,
  ) async {
    await openHome(
      tester,
      library: StubAdapter(500, {'error': 'die Bibliothek ist nicht lesbar'}),
    );

    expect(find.text('die Bibliothek ist nicht lesbar'), findsOneWidget);
    expect(find.text('Hier ist noch nichts.'), findsNothing);
  });

  // While nothing is playing the bar is not an empty row; it says what would start something.
  testWidgets('the bar says what to do while nothing is playing', (
    tester,
  ) async {
    await openHome(tester);

    expect(find.text('Nichts wird abgespielt'), findsOneWidget);
    expect(find.textContaining('Suche ein Lied'), findsOneWidget);
  });

  testWidgets('the bar plays and pauses the shared player', (tester) async {
    final audio = FakePlayer();
    addTearDown(audio.dispose);
    await openHome(
      tester,
      library: StubAdapter(200, libraryAnswer),
      queues: StubAdapter(200, twoSongQueue),
      audio: audio,
    );

    await tester.enterText(find.byType(TextField), 'techno');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Technogal.mp3'));
    await tester.pumpAndSettle();

    expect(audio.opened, ['$apiBaseUrl/api/music/8']);

    // Playing is what the last tap did, so the bar offers pause first.
    expect(find.widgetWithIcon(IconButton, Icons.pause), findsOneWidget);

    await tester.tap(find.widgetWithIcon(IconButton, Icons.pause));
    await tester.pumpAndSettle();
    expect(find.widgetWithIcon(IconButton, Icons.play_arrow), findsOneWidget);
  });

  // A song that ends on its own has no tap behind it, so the bar needs the player's
  // listener. A page that only rebuilt on a tap would show the song that just finished.
  testWidgets('when a song ends the bar shows the next one', (tester) async {
    final audio = FakePlayer();
    addTearDown(audio.dispose);
    await openHome(
      tester,
      library: StubAdapter(200, libraryAnswer),
      queues: StubAdapter(200, twoSongQueue),
      audio: audio,
    );

    await tester.enterText(find.byType(TextField), 'techno');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Technogal.mp3'));
    await tester.pumpAndSettle();

    audio.complete();
    await tester.pumpAndSettle();

    expect(
      find.descendant(
        of: find.byType(PlayerBar),
        matching: find.textContaining('Anna'),
      ),
      findsOneWidget,
    );
    expect(find.textContaining('lied.wav'), findsWidgets);
  });

  // A song that cannot be opened is not a JSON answer from the server, so the message here
  // is ours. Before this was only the queue exception caught, and the tap said nothing.
  testWidgets('a song that cannot be opened says why', (tester) async {
    final audio = FakePlayer();
    audio.openError = 'das Audioobjekt ist geschlossen';
    addTearDown(audio.dispose);
    final wiring = await openHome(
      tester,
      library: StubAdapter(200, libraryAnswer),
      queues: StubAdapter(200, twoSongQueue),
      audio: audio,
    );

    await tester.enterText(find.byType(TextField), 'techno');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Technogal.mp3'));
    await tester.pumpAndSettle();

    expect(
      find.textContaining('Das Lied konnte nicht gespielt werden'),
      findsOneWidget,
    );
    // A song that never played is not in "Zuletzt gespielt"; only a real open records it.
    expect(wiring.queue.history, isEmpty);
  });

  // An auto-advance has no tap behind it, so the player reports its failure itself and the
  // bar has to show that. A bar that only showed the slot would move on silently.
  testWidgets('an auto-advance that cannot open the next song says why', (
    tester,
  ) async {
    final audio = FakePlayer();
    addTearDown(audio.dispose);
    await openHome(
      tester,
      library: StubAdapter(200, libraryAnswer),
      queues: StubAdapter(200, twoSongQueue),
      audio: audio,
    );

    await tester.enterText(find.byType(TextField), 'techno');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Technogal.mp3'));
    await tester.pumpAndSettle();

    audio.openError = 'das Audioobjekt ist geschlossen';
    audio.complete();
    await tester.pumpAndSettle();

    expect(
      find.textContaining('Das Lied konnte nicht gespielt werden'),
      findsOneWidget,
    );
  });

  // A local song that is not in the stored queue must not be dropped by a tap on play: the
  // bar keeps naming it and the file is not opened again.
  testWidgets('the bar resumes a local song that is not in the stored queue', (
    tester,
  ) async {
    final audio = FakePlayer();
    addTearDown(audio.dispose);

    final wiring = await openHome(
      tester,
      settings: SettingsStore()..save(localMode: true),
      localLibrary: localWith(const ['song.mp3']),
      audio: audio,
    );

    await tester.enterText(find.byType(TextField), 'song');
    await tester.pumpAndSettle();
    await tester.tap(find.text('song.mp3'));
    await tester.pumpAndSettle();
    expect(wiring.player.localTitle, 'song.mp3');

    await tester.tap(find.widgetWithIcon(IconButton, Icons.pause));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithIcon(IconButton, Icons.play_arrow));
    await tester.pumpAndSettle();

    expect(wiring.player.localTitle, 'song.mp3');
    expect(audio.opened, hasLength(1));
    expect(audio.played, hasLength(2));
  });

  testWidgets('F1 shows the keyboard shortcut overview', (tester) async {
    await openHome(tester);

    await tester.sendKeyEvent(LogicalKeyboardKey.f1);
    await tester.pumpAndSettle();

    // The sidebar has the same label; the dialog adds its title.
    expect(find.text('Tastenkürzel'), findsWidgets);
    expect(find.text('Abspielen oder pausieren'), findsOneWidget);
  });

  // Below AppShell.wideAt the sidebar has no room, so the navigation becomes the row at the bottom
  // of the page — the row a thumb reaches without the other hand. Only the items that lead
  // somewhere are on it, and each is as tall as a touch is aimed at.
  testWidgets(
    'on a phone the navigation row is at the bottom and still navigates',
    (tester) async {
      tester.view
        ..physicalSize = const Size(420, 900)
        ..devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final wiring = Wiring(
        loggedIn(),
        libraryAdapter: StubAdapter(200, libraryAnswer),
        queueAdapter: StubAdapter(200, <Object>[]),
      );
      addTearDown(wiring.dispose);

      // Home asks who the session belongs to and drops it when the answer is not there, so that call
      // has to answer; without it the guard would leave the test on the login.
      final auth = AuthRepository(
        Dio()..httpClientAdapter = StubAdapter(200, userAnswer),
        wiring.session,
      );
      final router = buildRouter(
        auth: auth,
        uploads: UploadRepository(Dio(), wiring.session),
        library: wiring.library,
        playlists: wiring.playlists,
        queues: wiring.queues,
        queue: wiring.queue,
        player: wiring.player,
        session: wiring.session,
        settings: withServer(),
        dio: Dio(),
      );

      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pumpAndSettle();

      // The row is the only navigation in this shape, and it is the last thing on the screen, below
      // the bar.
      final row = find.byType(NavBar);
      expect(row, findsOneWidget);
      expect(tester.getRect(row).bottom, closeTo(900, 1));
      expect(
        tester.getRect(row).top,
        greaterThanOrEqualTo(tester.getRect(find.byType(PlayerBar)).bottom),
      );

      // The three destinations of the phone navigation are real screens, so all three are
      // on the row; the labels without a screen (Alben, Künstler*innen) are not.
      expect(find.text('Suche'), findsOneWidget);
      expect(find.text('Alben'), findsNothing);
      expect(find.text('Künstler*innen'), findsNothing);

      expect(
        tester
            .getRect(
              find.ancestor(
                of: find.text('Bibliothek'),
                matching: find.byType(InkWell),
              ),
            )
            .height,
        greaterThanOrEqualTo(48),
      );

      await tester.tap(find.text('Bibliothek'));
      await tester.pumpAndSettle();

      expect(find.byType(LibraryScreen), findsOneWidget);
      expect(find.text('Technogal.mp3'), findsOneWidget);
    },
  );

  // A phone is 360 px wide and the page cannot borrow room from anywhere: the search field keeps
  // the space the mock's chevrons took, two cards share a row instead of one leaving half the
  // width empty, and the desktop keeps the mock's fixed card width.
  testWidgets('on a phone the page is laid out for the width it has', (
    tester,
  ) async {
    final local = localWith(const ['a.mp3', 'b.mp3']);
    await openHome(
      tester,
      size: const Size(360, 740),
      settings: SettingsStore()..save(localMode: true),
      localLibrary: local,
      history: [
        QueueEntry.fromLocal(1, local.tracks[0]),
        QueueEntry.fromLocal(2, local.tracks[1]),
      ],
    );

    // The field is what a person aims at, so the decoration that goes nowhere gives it its room.
    expect(tester.getRect(find.byType(TextField)).width, greaterThan(200));
    expect(find.byIcon(Icons.chevron_left), findsNothing);

    // Two cards are on the same row, and each is as wide as half of it.
    final left = tester.getRect(cardText('b.mp3'));
    final right = tester.getRect(cardText('a.mp3'));
    expect(left.top, closeTo(right.top, 1));
    expect(right.left, greaterThan(left.right));
    expect(left.width, closeTo(right.width, 1));

    // The mock's frame is what the desktop gets, so there a card keeps its 186 px.
    tester.view
      ..physicalSize = const Size(1600, 1200)
      ..devicePixelRatio = 1.0;
    await tester.pumpAndSettle();

    expect(
      tester
          .getRect(
            find
                .ancestor(
                  of: cardText('a.mp3'),
                  matching: find.byType(DreamCard),
                )
                .first,
          )
          .width,
      186,
    );
  });
}
