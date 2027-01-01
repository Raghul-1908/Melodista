import 'dart:async';
import 'dart:convert';
import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'api.dart';
import 'audio_handler.dart';
import 'equalizer_sheet.dart';
import 'screens/library_pages.dart';
import 'screens/local_music_page.dart';
import 'screens/player_page.dart';
import 'screens/settings_page.dart';
import 'server_settings.dart';
import 'services/local_music_service.dart';
import 'widgets/cover_art.dart';
import 'widgets/mini_player.dart';
import 'widgets/queued_art_backdrop.dart';
import 'widgets/song_tile.dart';

Route<T> _fadeSlideRoute<T>(Widget page) {
  return PageRouteBuilder<T>(
    pageBuilder: (context, animation, secondaryAnimation) => page,
    transitionDuration: const Duration(milliseconds: 380),
    reverseTransitionDuration: const Duration(milliseconds: 300),
    transitionsBuilder: (context, animation, secondaryAnimation, child) {
      if (MediaQuery.disableAnimationsOf(context)) return child;
      final fade = CurvedAnimation(
        parent: animation,
        curve: const Cubic(0.22, 1.0, 0.36, 1.0),
        reverseCurve: Curves.easeInOutCubic,
      );
      final slide = Tween<Offset>(
        begin: const Offset(0, 0.045),
        end: Offset.zero,
      ).animate(fade);
      return FadeTransition(
        opacity: fade,
        child: SlideTransition(position: slide, child: child),
      );
    },
  );
}

late final MyAudioHandler audio;
final navigatorKey = GlobalKey<NavigatorState>();

class User {
  final String name;
  final String token;
  final bool offlineOnly;

  const User({
    required this.name,
    required this.token,
    this.offlineOnly = false,
  });
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Cap decoded image memory so rapid scrolling never triggers GC storms or OOMs
  PaintingBinding.instance.imageCache.maximumSize = 40;
  PaintingBinding.instance.imageCache.maximumSizeBytes = 24 * 1024 * 1024;
  await Config.load();
  await AppSettings.load();
  await LocalMusicService.init();

  audio = await AudioService.init(
    builder: () => MyAudioHandler(),
    config: const AudioServiceConfig(
      androidNotificationChannelId: 'com.melodia.audio',
      androidNotificationChannelName: 'Melodista Playback',
      androidNotificationOngoing: false,
      androidStopForegroundOnPause: true,
      androidResumeOnClick: false,
    ),
  );

  Api.onUnauthorized = () async {
    await Config.clearSession();
    await audio.stop();
    navigatorKey.currentState?.pushAndRemoveUntil(
      _fadeSlideRoute(const LoginPage()),
      (_) => false,
    );
  };

  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Melodista',
      navigatorKey: navigatorKey,
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: Colors.black,
        canvasColor: Colors.black,
        primaryColor: Colors.black,
        colorScheme: const ColorScheme.dark(
          surface: Color(0xFF0A0A0D),
          primary: Colors.white,
        ),
        dividerColor: Colors.transparent,
        highlightColor: Colors.transparent,
        listTileTheme: const ListTileThemeData(
          tileColor: Colors.transparent,
          selectedTileColor: Colors.transparent,
        ),
        expansionTileTheme: const ExpansionTileThemeData(
          shape: Border(),
          collapsedShape: Border(),
          backgroundColor: Colors.transparent,
          collapsedBackgroundColor: Colors.transparent,
        ),
        appBarTheme: const AppBarTheme(
          backgroundColor: Colors.black,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          centerTitle: true,
          iconTheme: IconThemeData(color: Colors.white),
          titleTextStyle: TextStyle(
            color: Colors.white,
            fontSize: 17,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.4,
          ),
        ),
        inputDecorationTheme: InputDecorationTheme(
          hintStyle: TextStyle(color: Colors.white.withValues(alpha: 0.38)),
          filled: true,
          fillColor: const Color(0xFF0E0E13),
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 20, vertical: 15),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(24),
            borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(24),
            borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.28)),
          ),
        ),
      ),
      home: const SplashRouter(),
    );
  }
}

class SplashRouter extends StatefulWidget {
  const SplashRouter({super.key});

  @override
  State<SplashRouter> createState() => _SplashRouterState();
}

class _SplashRouterState extends State<SplashRouter> {
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final token = prefs.getString('token');
    final name = prefs.getString('name') ?? 'Listener';
    final offlineOnly = prefs.getBool('offline_only') ?? false;

    if (!mounted) return;
    if ((token != null && token.isNotEmpty) || offlineOnly) {
      Navigator.pushReplacement(
        context,
        _fadeSlideRoute(
          HomePage(
            user: User(
              name: name,
              token: token ?? '',
              offlineOnly: offlineOnly && (token == null || token.isEmpty),
            ),
          ),
        ),
      );
    } else {
      Navigator.pushReplacement(context, _fadeSlideRoute(const LoginPage()));
    }
  }

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      backgroundColor: Colors.black,
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.graphic_eq_rounded, size: 52, color: Colors.white70),
            SizedBox(height: 20),
            SizedBox.square(
              dimension: 22,
              child: CircularProgressIndicator(
                color: Colors.white54,
                strokeWidth: 2,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class LoginPage extends StatefulWidget {
  const LoginPage({super.key});

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage>
    with SingleTickerProviderStateMixin {
  final emailController = TextEditingController();
  final passwordController = TextEditingController();
  bool _isLoading = false;

  late final AnimationController _fadeCtrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 600),
  )..forward();

  late final List<Animation<double>> _anims = List.generate(4, (i) {
    final start = i * 0.14;
    return CurvedAnimation(
      parent: _fadeCtrl,
      curve: Interval(start, (start + 0.5).clamp(0, 1), curve: Curves.easeOut),
    );
  });

  @override
  void dispose() {
    _fadeCtrl.dispose();
    emailController.dispose();
    passwordController.dispose();
    super.dispose();
  }

  Future<void> login() async {
    final email = emailController.text.trim();
    final password = passwordController.text.trim();

    if (!email.contains('@') || password.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text("Enter valid email and password"),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    setState(() => _isLoading = true);
    try {
      final response = await Api.post(
        Uri.parse(
          "${Config.baseUrl}/login?email=${Uri.encodeComponent(email)}&password=${Uri.encodeComponent(password)}",
        ),
      ).timeout(Config.httpTimeout);

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        final bool hifi = data["hifi"] == true;
        AppSettings.hifi = hifi;
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('token', data["token"]);
        await prefs.setString('name', data["name"]);
        await prefs.setString('email', email);
        await prefs.setBool('hifi', hifi);
        await prefs.setBool('offline_only', false);

        if (!mounted) return;
        Navigator.pushReplacement(
          context,
          _fadeSlideRoute(
            HomePage(user: User(name: data["name"], token: data["token"])),
          ),
        );
      } else {
        String msg = "Login failed";
        try {
          msg = jsonDecode(response.body)["detail"] ?? msg;
        } catch (_) {
          msg = "Server error (${response.statusCode})";
        }
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(msg), behavior: SnackBarBehavior.floating),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(e.toString()),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _enterOfflineMode() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('offline_only', true);
    if (!mounted) return;
    Navigator.pushReplacement(
      context,
      _fadeSlideRoute(
        const HomePage(
          user: User(name: 'Offline', token: '', offlineOnly: true),
        ),
      ),
    );
  }

  Widget _fadeSlide(Animation<double> anim, Widget child) {
    return FadeTransition(
      opacity: anim,
      child: AnimatedBuilder(
        animation: anim,
        builder: (_, c) => Transform.translate(
          offset: Offset(0, 16 * (1 - anim.value)),
          child: c,
        ),
        child: child,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        title: const Text("MELODISTA"),
        actions: [
          IconButton(
            tooltip: 'Server Settings',
            icon: const Icon(Icons.dns_outlined),
            onPressed: () => showModalBottomSheet<void>(
              context: context,
              isScrollControlled: true,
              backgroundColor: const Color(0xFF0A0A0D),
              builder: (context) => Padding(
                padding: EdgeInsets.fromLTRB(
                  24,
                  24,
                  24,
                  24 + MediaQuery.of(context).viewInsets.bottom,
                ),
                child: const SingleChildScrollView(child: ServerSettings()),
              ),
            ),
          ),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            _fadeSlide(
              _anims[0],
              const Icon(
                Icons.graphic_eq_rounded,
                size: 76,
                color: Colors.white,
              ),
            ),
            const SizedBox(height: 36),
            _fadeSlide(
              _anims[1],
              TextField(
                controller: emailController,
                style: const TextStyle(color: Colors.white),
                decoration: const InputDecoration(
                  hintText: "Email",
                  prefixIcon: Icon(Icons.email_outlined, color: Colors.white54),
                ),
              ),
            ),
            const SizedBox(height: 14),
            _fadeSlide(
              _anims[2],
              TextField(
                controller: passwordController,
                obscureText: true,
                style: const TextStyle(color: Colors.white),
                decoration: const InputDecoration(
                  hintText: "Password",
                  prefixIcon: Icon(Icons.lock_outline, color: Colors.white54),
                ),
              ),
            ),
            const SizedBox(height: 28),
            _fadeSlide(
              _anims[3],
              Column(
                children: [
                  SizedBox(
                    width: double.infinity,
                    height: 54,
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.white,
                        foregroundColor: Colors.black,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(24),
                        ),
                      ),
                      onPressed: _isLoading ? null : login,
                      child: _isLoading
                          ? const SizedBox.square(
                              dimension: 20,
                              child: CircularProgressIndicator(
                                color: Colors.black,
                                strokeWidth: 2.4,
                              ),
                            )
                          : const Text(
                              "Sign In",
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    height: 50,
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.white,
                        side: BorderSide(
                          color: Colors.white.withValues(alpha: 0.16),
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(24),
                        ),
                      ),
                      onPressed: _enterOfflineMode,
                      icon: const Icon(Icons.smartphone_rounded, size: 19),
                      label: const Text(
                        "Use Local / Offline Music Player",
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class HomePage extends StatefulWidget {
  final User user;
  const HomePage({super.key, required this.user});

  @override
  State<HomePage> createState() => _HomePageState();
}

const _kAccent = Color(0xFFFFC15E);
const _kMutedText = Color(0xFFBEC3CE);

class _HomePageState extends State<HomePage> {
  late int index = widget.user.offlineOnly ? 2 : 0;
  late final PageController _pageCtrl = PageController(initialPage: index);

  @override
  void dispose() {
    _pageCtrl.dispose();
    super.dispose();
  }

  void _switchTab(int i) {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => index = i);
    _pageCtrl.animateToPage(
      i,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    final isLandscape =
        MediaQuery.orientationOf(context) == Orientation.landscape;
    final pages = [
      _HomeTab(
        user: widget.user,
        onOpenLocal: () => _switchTab(2),
      ),
      SearchPage(onOpenLocal: () => _switchTab(2)),
      const LocalMusicPage(),
      LibraryHubPage(initialLocalMode: widget.user.offlineOnly),
    ];

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Stack(
      fit: StackFit.expand,
      children: [
        const QueuedArtBackdrop(),
        Scaffold(
          backgroundColor: Colors.transparent,
          appBar: index == 0
              ? AppBar(
                  backgroundColor: Colors.transparent,
                  elevation: 0,
                  scrolledUnderElevation: 0,
                  toolbarHeight: isLandscape ? 46 : kToolbarHeight,
                  title: const Text("MELODISTA"),
                  actions: [
                    IconButton(
                      tooltip: 'Equalizer / DSP',
                      icon: const Icon(
                        Icons.graphic_eq_rounded,
                        color: Colors.white,
                      ),
                      onPressed: () => showModalBottomSheet<void>(
                        context: context,
                        isScrollControlled: true,
                        backgroundColor: Colors.transparent,
                        builder: (_) => const EqualizerSheet(),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Settings',
                      icon: const Icon(
                        Icons.settings_outlined,
                        color: Colors.white,
                      ),
                      onPressed: () => Navigator.push(
                        context,
                        _fadeSlideRoute(const SettingsPage()),
                      ),
                    ),
                    const SizedBox(width: 4),
                  ],
                )
              : null,
          body: PageView(
            controller: _pageCtrl,
            physics: const BouncingScrollPhysics(),
            onPageChanged: (i) {
              FocusManager.instance.primaryFocus?.unfocus();
              setState(() => index = i);
            },
            children: pages,
          ),
          bottomNavigationBar: ValueListenableBuilder<Song?>(
            valueListenable: audio.current,
            builder: (context, currentSong, _) {
              return ColoredBox(
                color: Colors.black.withValues(alpha: 0.34),
                child: SizedBox(
                  width: double.infinity,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (currentSong != null) MiniPlayer(song: currentSong),
                      Container(
                        width: double.infinity,
                        decoration: BoxDecoration(
                          border: Border(
                            top: BorderSide(
                              color: Colors.white.withValues(alpha: 0.08),
                            ),
                          ),
                        ),
                        child: Theme(
                          data: Theme.of(context).copyWith(
                            splashColor: Colors.transparent,
                            highlightColor: Colors.transparent,
                          ),
                          child: NavigationBar(
                            backgroundColor: Colors.transparent,
                            indicatorColor: _kAccent.withValues(alpha: 0.20),
                            height: isLandscape ? 54 : 68,
                            labelBehavior: isLandscape
                                ? NavigationDestinationLabelBehavior
                                    .onlyShowSelected
                                : NavigationDestinationLabelBehavior.alwaysShow,
                            selectedIndex: index,
                            onDestinationSelected: _switchTab,
                            destinations: const [
                              NavigationDestination(
                                icon: Icon(
                                  Icons.home_outlined,
                                  color: Colors.white70,
                                ),
                                selectedIcon: Icon(
                                  Icons.home_rounded,
                                  color: _kAccent,
                                ),
                                label: "Home",
                              ),
                              NavigationDestination(
                                icon: Icon(
                                  Icons.explore_outlined,
                                  color: Colors.white70,
                                ),
                                selectedIcon: Icon(
                                  Icons.explore_rounded,
                                  color: _kAccent,
                                ),
                                label: "Explore",
                              ),
                              NavigationDestination(
                                icon: Icon(
                                  Icons.smartphone_outlined,
                                  color: Colors.white70,
                                ),
                                selectedIcon: Icon(
                                  Icons.smartphone_rounded,
                                  color: _kAccent,
                                ),
                                label: "Local",
                              ),
                              NavigationDestination(
                                icon: Icon(
                                  Icons.library_music_outlined,
                                  color: Colors.white70,
                                ),
                                selectedIcon: Icon(
                                  Icons.library_music_rounded,
                                  color: _kAccent,
                                ),
                                label: "Library",
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
      ),
    );
  }
}

class _HomeTab extends StatefulWidget {
  final User user;
  final VoidCallback onOpenLocal;
  const _HomeTab({required this.user, required this.onOpenLocal});

  @override
  State<_HomeTab> createState() => _HomeTabState();
}

class _HomeTabState extends State<_HomeTab> {
  List<Playlist> _playlists = [];
  List<Song> _topSongs = [];
  bool _loadingPlaylists = true;
  bool _loadingTopSongs = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _refreshAll());
  }

  Future<void> _refreshAll() async {
    await Future.wait([
      _loadPlaylists(),
      _loadTopSongs(),
    ]);
  }

  Future<void> _loadPlaylists() async {
    if (widget.user.token.isEmpty) {
      if (mounted) setState(() => _loadingPlaylists = false);
      return;
    }
    try {
      final res = await Api.get(
        Uri.parse("${Config.baseUrl}/playlists?token=${widget.user.token}"),
      );
      if (res.statusCode == 200 && mounted) {
        final data = jsonDecode(res.body) as List;
        setState(() {
          _playlists = data.map((e) => Playlist.fromJson(e)).toList();
          _loadingPlaylists = false;
        });
        return;
      }
    } catch (e) {
      debugPrint('[Home] failed to load playlists: $e');
    }
    if (mounted) setState(() => _loadingPlaylists = false);
  }

  Future<void> _loadTopSongs() async {
    if (widget.user.token.isEmpty) {
      if (mounted) setState(() => _loadingTopSongs = false);
      return;
    }
    try {
      final res = await Api.get(
        Uri.parse("${Config.baseUrl}/top-songs?token=${widget.user.token}"),
      );
      if (res.statusCode == 200 && mounted) {
        final data = jsonDecode(res.body) as List;
        setState(() {
          _topSongs = data
              .map((e) => Song.fromJson(e as Map<String, dynamic>))
              .toList();
          _loadingTopSongs = false;
        });
        return;
      }
    } catch (e) {
      debugPrint('[Home] failed to load top songs: $e');
    }
    if (mounted) setState(() => _loadingTopSongs = false);
  }

  Widget _sectionLabel(String label, {Widget? trailing}) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18),
        child: Row(
          children: [
            Text(
              label,
              style: const TextStyle(
                color: Colors.white70,
                fontSize: 11,
                letterSpacing: 2.3,
                fontWeight: FontWeight.w700,
              ),
            ),
            const Spacer(),
            ?trailing,
          ],
        ),
      );

  void _shuffleAll(BuildContext context) {
    final pool = <Song>[
      if (_topSongs.isNotEmpty) ..._topSongs,
      ...LocalMusicService.deviceSongs.value,
      ...LocalMusicService.downloadedSongs.value,
    ];
    final seen = <String>{};
    final unique = <Song>[];
    for (final s in pool) {
      if (seen.add(s.sid)) unique.add(s);
    }
    if (unique.isEmpty) {
      widget.onOpenLocal();
      return;
    }
    unique.shuffle();
    Navigator.push(
      context,
      powerampPlayerRoute(
        PlayerPage(
          sid: unique.first.sid,
          name: unique.first.name,
          pictureBytes: unique.first.pictureBytes,
          queue: unique,
          queueIndex: 0,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final firstName = widget.user.name.split(' ').first;
    return RefreshIndicator(
      onRefresh: _refreshAll,
      color: _kAccent,
      backgroundColor: const Color(0xFF101014),
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(
          parent: BouncingScrollPhysics(),
        ),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.only(top: 10, bottom: 96),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 18),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          "Hey, $firstName",
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 26,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.3,
                          ),
                        ),
                      ),
                      ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: _kAccent,
                          foregroundColor: Colors.black,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 8,
                          ),
                          minimumSize: const Size(0, 36),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(18),
                          ),
                        ),
                        onPressed: () => _shuffleAll(context),
                        icon: const Icon(Icons.shuffle_rounded, size: 17),
                        label: const Text(
                          'Shuffle all',
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 12.5,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 22),
                _buildRecentlyPlayed(),
                _buildRecentlyAddedAlbums(),
                if (_loadingPlaylists || _playlists.isNotEmpty) ...[
                  _sectionLabel("YOUR PLAYLISTS"),
                  const SizedBox(height: 12),
                  _buildPlaylistsRow(),
                  const SizedBox(height: 28),
                ],
                if (_loadingTopSongs || _topSongs.isNotEmpty) ...[
                  _sectionLabel("MOST PLAYED"),
                  const SizedBox(height: 12),
                  _buildTopSongs(),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildRecentlyAddedAlbums() {
    return ValueListenableBuilder<List<Song>>(
      valueListenable: LocalMusicService.deviceSongs,
      builder: (context, _, _) => ValueListenableBuilder<Set<String>>(
        valueListenable: LocalMusicService.selectedFolders,
        builder: (context, _, _) => ValueListenableBuilder<List<Song>>(
          valueListenable: LocalMusicService.downloadedSongs,
          builder: (context, downloads, _) {
            final filteredLocal = LocalMusicService.folderFilteredDeviceSongs;
            final all = [...downloads, ...filteredLocal];
            if (all.isEmpty) return const SizedBox.shrink();

          final byAlbum = <String, ({int latestId, List<Song> tracks})>{};
          for (final s in all) {
            final album = (s.album ?? '').trim().isNotEmpty
                ? s.album!.trim()
                : (s.folder ?? 'Unknown Album');
            final numericId =
                int.tryParse(s.sid.replaceFirst('local_', '')) ?? 0;
            final prev = byAlbum[album];
            if (prev == null) {
              byAlbum[album] = (latestId: numericId, tracks: [s]);
            } else {
              prev.tracks.add(s);
              if (numericId > prev.latestId) {
                byAlbum[album] = (latestId: numericId, tracks: prev.tracks);
              }
            }
          }
          final sorted = byAlbum.entries.toList()
            ..sort((a, b) => b.value.latestId.compareTo(a.value.latestId));
          final recentAlbums = sorted.take(12).toList();
          if (recentAlbums.isEmpty) return const SizedBox.shrink();

          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _sectionLabel("RECENTLY ADDED ALBUMS"),
              const SizedBox(height: 12),
              SizedBox(
                height: 164,
                child: ListView.builder(
                  scrollCacheExtent: const ScrollCacheExtent.pixels(560),
                  addAutomaticKeepAlives: false,
                  scrollDirection: Axis.horizontal,
                  physics: const BouncingScrollPhysics(),
                  padding: const EdgeInsets.symmetric(horizontal: 18),
                  itemCount: recentAlbums.length,
                  itemBuilder: (context, i) {
                    final entry = recentAlbums[i];
                    final name = entry.key;
                    final tracks = entry.value.tracks
                      ..sort(
                        (a, b) => (a.trackNumber ?? 9999)
                            .compareTo(b.trackNumber ?? 9999),
                      );
                    final cover = tracks.firstWhere(
                      (t) =>
                          t.pictureBytes != null ||
                          (t.localUri != null &&
                              LocalMusicService.getCachedArt(t.localUri!) !=
                                  null),
                      orElse: () => tracks.first,
                    );
                    final artist = tracks.first.artist ?? 'Local Artist';
                    return GestureDetector(
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute<void>(
                          builder: (_) => LocalAlbumDetailPage(
                            albumName: name,
                            artistName: artist,
                            tracks: tracks,
                          ),
                        ),
                      ),
                      child: Container(
                        width: 118,
                        margin: EdgeInsets.only(
                          right: i < recentAlbums.length - 1 ? 12 : 0,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            CoverArt(
                              bytes: cover.pictureBytes,
                              localUri: cover.localUri,
                              size: 118,
                              radius: 14,
                              fallbackIcon: Icons.album_rounded,
                            ),
                            const SizedBox(height: 7),
                            Text(
                              name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w600,
                                fontSize: 12.5,
                              ),
                            ),
                            Text(
                              artist,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: _kMutedText,
                                fontSize: 11,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 24),
            ],
          );
          },
        ),
      ),
    );
  }

  Widget _buildRecentlyPlayed() {
    return ValueListenableBuilder<List<Song>>(
      valueListenable: LocalMusicService.recentSongs,
      builder: (context, recents, _) {
        if (recents.isEmpty) return const SizedBox.shrink();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _sectionLabel("RECENTLY PLAYED"),
            const SizedBox(height: 12),
            SizedBox(
              height: 162,
              child: ListView.builder(
                scrollCacheExtent: const ScrollCacheExtent.pixels(560),
                addAutomaticKeepAlives: false,
                scrollDirection: Axis.horizontal,
                physics: const BouncingScrollPhysics(),
                padding: const EdgeInsets.symmetric(horizontal: 18),
                itemCount: recents.length,
                itemBuilder: (context, i) {
                  final song = recents[i];
                  return GestureDetector(
                    onTap: () => Navigator.push(
                      context,
                      powerampPlayerRoute(
                        PlayerPage(
                          sid: song.sid,
                          name: song.name,
                          pictureBytes: song.pictureBytes,
                          queue: recents,
                          queueIndex: i,
                        ),
                      ),
                    ),
                    child: Container(
                      width: 118,
                      margin: EdgeInsets.only(
                        right: i < recents.length - 1 ? 12 : 0,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          CoverArt(song: song, size: 118, radius: 16),
                          const SizedBox(height: 7),
                          Text(
                            song.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w600,
                              fontSize: 12.5,
                            ),
                          ),
                          Text(
                            song.artist ?? 'Unknown Artist',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: _kMutedText,
                              fontSize: 11,
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 26),
          ],
        );
      },
    );
  }

  Widget _buildPlaylistsRow() {
    if (_loadingPlaylists) {
      return const SizedBox(
        height: 140,
        child: Center(
          child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
        ),
      );
    }
    if (_playlists.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18),
        child: Container(
          height: 80,
          decoration: BoxDecoration(
            color: const Color(0xFF0C0C0F),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
          ),
          child: Center(
            child: Text(
              "No playlists yet — save songs while playing",
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.38),
                fontSize: 13,
              ),
            ),
          ),
        ),
      );
    }
    return SizedBox(
      height: 175,
      child: ListView.builder(
        scrollCacheExtent: const ScrollCacheExtent.pixels(560),
        addAutomaticKeepAlives: false,
        scrollDirection: Axis.horizontal,
        physics: const BouncingScrollPhysics(),
        padding: const EdgeInsets.symmetric(horizontal: 18),
        itemCount: _playlists.length,
        itemBuilder: (context, i) {
          final pl = _playlists[i];
          return GestureDetector(
            onTap: () => Navigator.push(
              context,
              _fadeSlideRoute(PlaylistPage(playlist: pl)),
            ),
            child: Container(
              width: 136,
              margin: EdgeInsets.only(
                right: i < _playlists.length - 1 ? 12 : 0,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  CoverArt(
                    bytes: pl.coverBytes,
                    size: 136,
                    radius: 18,
                    fallbackIcon: Icons.library_music_rounded,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    pl.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w600,
                      fontSize: 13,
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildTopSongs() {
    if (_loadingTopSongs) {
      return const SizedBox(
        height: 80,
        child: Center(
          child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
        ),
      );
    }
    if (_topSongs.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18),
        child: Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: const Color(0xFF0C0C0F),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
          ),
          child: Row(
            children: [
              const Icon(Icons.equalizer_rounded, color: Colors.white24),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  widget.user.offlineOnly || widget.user.token.isEmpty
                      ? "Server offline — play device files in Local Music"
                      : "Your top tracks will appear here as you listen",
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.45),
                    fontSize: 13,
                  ),
                ),
              ),
              if (widget.user.offlineOnly || widget.user.token.isEmpty)
                TextButton(
                  onPressed: widget.onOpenLocal,
                  child: const Text('Local'),
                ),
            ],
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 18),
      child: Column(
        children: [
          for (var i = 0; i < _topSongs.length; i++)
            SongTile(
              song: _topSongs[i],
              queue: _topSongs,
              index: i,
              rank: i + 1,
            ),
        ],
      ),
    );
  }
}

/// Explore and search page with format filters and featured albums.
class SearchPage extends StatefulWidget {
  final VoidCallback? onOpenLocal;
  const SearchPage({super.key, this.onOpenLocal});

  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  final TextEditingController searchController = TextEditingController();
  final FocusNode _focusNode = FocusNode();
  Timer? _debounce;
  final Map<String, List<Song>> _cache = {};
  List<Song> _results = [];
  List<AlbumInfo> _featuredAlbums = [];
  bool _isLoading = false;
  bool _hasError = false;
  String _currentQuery = "";
  String _selectedFormat = ""; // "", "FLAC", "WAV", "MP3"

  @override
  void initState() {
    super.initState();
    _loadExplore();
  }

  Future<void> _loadExplore() async {
    await Future.wait([_fetchSongs("", ""), _loadAlbums()]);
  }

  Future<void> _loadAlbums() async {
    try {
      final res = await Api.get(Uri.parse("${Config.baseUrl}/albums?limit=18"));
      if (res.statusCode == 200 && mounted) {
        final data = jsonDecode(res.body) as List;
        setState(() {
          _featuredAlbums = data.map((e) => AlbumInfo.fromJson(e)).toList();
        });
      }
    } catch (e) {
      debugPrint('[Search] failed to load albums: $e');
    }
  }

  Future<void> _fetchSongs(String query, String format) async {
    final cacheKey = "$query::$format";
    if (_cache.containsKey(cacheKey)) {
      setState(() {
        _results = _cache[cacheKey]!;
        _isLoading = false;
        _hasError = false;
      });
      return;
    }

    setState(() {
      _isLoading = true;
      _hasError = false;
    });

    try {
      final uri = Uri.parse("${Config.baseUrl}/search").replace(
        queryParameters: {
          'q': query,
          if (format.isNotEmpty) 'format': format,
          'limit': '80',
          'include_pictures': 'false',
        },
      );
      final response = await Api.get(uri);
      if (query != _currentQuery || format != _selectedFormat) return;
      if (response.statusCode == 200) {
        final List data = jsonDecode(response.body);
        final songs = data.map((e) => Song.fromJson(e)).toList();
        _cache[cacheKey] = songs;
        if (mounted) {
          setState(() {
            _results = songs;
            _isLoading = false;
          });
        }
      } else {
        throw Exception("Bad status: ${response.statusCode}");
      }
    } catch (_) {
      if (mounted && query == _currentQuery && format == _selectedFormat) {
        setState(() {
          _isLoading = false;
          _results = [];
          _hasError = true;
        });
      }
    }
  }

  void _onSearchChanged(String value) {
    _debounce?.cancel();
    final trimmed = value.trim();
    _debounce = Timer(const Duration(milliseconds: 240), () {
      _currentQuery = trimmed;
      _fetchSongs(trimmed, _selectedFormat);
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _focusNode.dispose();
    searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTap: () => _focusNode.unfocus(),
      child: SafeArea(
        child: CustomScrollView(
          scrollCacheExtent: const ScrollCacheExtent.pixels(560),
          physics: const BouncingScrollPhysics(),
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Expanded(
                          child: Text(
                            'Explore',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 26,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.4,
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Equalizer / DSP',
                          icon: const Icon(
                            Icons.graphic_eq_rounded,
                            color: Colors.white70,
                            size: 21,
                          ),
                          onPressed: () => showModalBottomSheet<void>(
                            context: context,
                            isScrollControlled: true,
                            backgroundColor: Colors.transparent,
                            builder: (_) => const EqualizerSheet(),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Settings',
                          icon: const Icon(
                            Icons.settings_outlined,
                            color: Colors.white70,
                            size: 21,
                          ),
                          onPressed: () => Navigator.push(
                            context,
                            _fadeSlideRoute(const SettingsPage()),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: searchController,
                      focusNode: _focusNode,
                      autofocus: false,
                      canRequestFocus: true,
                      style: const TextStyle(color: Colors.white),
                      onChanged: _onSearchChanged,
                      decoration: InputDecoration(
                        hintText: "Search songs, albums, artists...",
                        prefixIcon: const Icon(
                          Icons.search_rounded,
                          color: Colors.white54,
                        ),
                        suffixIcon: searchController.text.isNotEmpty
                            ? IconButton(
                                icon: const Icon(
                                  Icons.close_rounded,
                                  color: Colors.white54,
                                ),
                                onPressed: () {
                                  searchController.clear();
                                  _focusNode.unfocus();
                                  _currentQuery = "";
                                  _fetchSongs("", _selectedFormat);
                                },
                              )
                            : null,
                      ),
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      height: 36,
                      child: ListView(
                        scrollDirection: Axis.horizontal,
                        children: [
                          for (final (fmt, label) in [
                            ('', 'All Formats'),
                            ('FLAC', 'Hi-Res FLAC'),
                            ('WAV', 'Uncompressed WAV'),
                            ('MP3', 'MP3'),
                          ])
                            Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: ChoiceChip(
                                label: Text(label),
                                selected: _selectedFormat == fmt,
                                selectedColor: _kAccent,
                                backgroundColor:
                                    Colors.white.withValues(alpha: 0.07),
                                labelStyle: TextStyle(
                                  color: _selectedFormat == fmt
                                      ? Colors.black
                                      : Colors.white,
                                  fontWeight: FontWeight.w700,
                                  fontSize: 12,
                                ),
                                side: BorderSide(
                                  color: _selectedFormat == fmt
                                      ? _kAccent
                                      : Colors.white.withValues(alpha: 0.08),
                                ),
                                onSelected: (_) {
                                  _focusNode.unfocus();
                                  setState(() => _selectedFormat = fmt);
                                  _fetchSongs(_currentQuery, fmt);
                                },
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (_currentQuery.isEmpty && _featuredAlbums.isNotEmpty)
              SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Padding(
                      padding: EdgeInsets.fromLTRB(16, 10, 16, 10),
                      child: Text(
                        'FEATURED ALBUMS',
                        style: TextStyle(
                          color: Colors.white54,
                          fontSize: 11,
                          letterSpacing: 2.0,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    SizedBox(
                      height: 162,
                      child: ListView.builder(
                        scrollCacheExtent: const ScrollCacheExtent.pixels(560),
                        addAutomaticKeepAlives: false,
                        scrollDirection: Axis.horizontal,
                        physics: const BouncingScrollPhysics(),
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        itemCount: _featuredAlbums.length,
                        itemBuilder: (context, i) {
                          final a = _featuredAlbums[i];
                          return GestureDetector(
                            onTap: () {
                              _focusNode.unfocus();
                              Navigator.push(
                                context,
                                MaterialPageRoute<void>(
                                  builder: (_) => AlbumDetailPage(album: a),
                                ),
                              );
                            },
                            child: Container(
                              width: 118,
                              margin: const EdgeInsets.only(right: 12),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  CoverArt(
                                    bytes: a.pictureBytes,
                                    networkUrl: a.thumbUrl,
                                    size: 118,
                                    radius: 16,
                                    fallbackIcon: Icons.album_rounded,
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    a.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontWeight: FontWeight.w600,
                                      fontSize: 12,
                                    ),
                                  ),
                                  Text(
                                    '${a.songCount} ${a.songCount == 1 ? 'track' : 'tracks'}',
                                    style: const TextStyle(
                                      color: _kMutedText,
                                      fontSize: 11,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                    const Padding(
                      padding: EdgeInsets.fromLTRB(16, 16, 16, 8),
                      child: Text(
                        'TRACKS',
                        style: TextStyle(
                          color: Colors.white54,
                          fontSize: 11,
                          letterSpacing: 2.0,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            if (_isLoading)
              const SliverFillRemaining(
                child: Center(
                  child: CircularProgressIndicator(color: Colors.white),
                ),
              )
            else if (_hasError)
              SliverFillRemaining(
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.wifi_off_rounded,
                        size: 46,
                        color: Colors.white24,
                      ),
                      const SizedBox(height: 10),
                      const Text(
                        "Server offline — Explore & Search are online-only",
                        style: TextStyle(color: Colors.white60),
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 10,
                        children: [
                          OutlinedButton(
                            onPressed: () =>
                                _fetchSongs(_currentQuery, _selectedFormat),
                            child: const Text("Retry"),
                          ),
                          if (widget.onOpenLocal != null)
                            ElevatedButton.icon(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: Colors.white,
                                foregroundColor: Colors.black,
                              ),
                              onPressed: widget.onOpenLocal,
                              icon: const Icon(Icons.smartphone_rounded, size: 18),
                              label: const Text("Open Local Player"),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              )
            else if (_results.isEmpty)
              const SliverFillRemaining(
                child: Center(
                  child: Text(
                    "No matching songs",
                    style: TextStyle(color: Colors.white54),
                  ),
                ),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 100),
                sliver: SliverList(
                  delegate: SliverChildBuilderDelegate(
                    addAutomaticKeepAlives: false,
                    (context, index) => SongTile(
                      song: _results[index],
                      queue: _results,
                      index: index,
                      onTap: () {
                        _focusNode.unfocus();
                        Navigator.push(
                          context,
                          powerampPlayerRoute(
                            PlayerPage(
                              sid: _results[index].sid,
                              name: _results[index].name,
                              pictureBytes: _results[index].pictureBytes,
                              queue: List.from(_results),
                              queueIndex: index,
                            ),
                          ),
                        );
                      },
                    ),
                    childCount: _results.length,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class PlaylistPage extends StatefulWidget {
  final Playlist playlist;
  const PlaylistPage({super.key, required this.playlist});

  @override
  State<PlaylistPage> createState() => _PlaylistPageState();
}

class _PlaylistPageState extends State<PlaylistPage> {
  bool _loading = true;
  bool _hasError = false;
  List<Song> _songs = [];

  @override
  void initState() {
    super.initState();
    _loadSongs();
  }

  Future<void> _loadSongs() async {
    setState(() {
      _loading = true;
      _hasError = false;
    });
    try {
      final prefs = await SharedPreferences.getInstance();
      final token = prefs.getString('token');
      final res = await Api.get(
        Uri.parse(
          "${Config.baseUrl}/playlists/${widget.playlist.id}/songs?token=$token",
        ),
      );
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body) as List;
        if (mounted) {
          setState(() {
            _songs = data
                .map((e) => Song.fromJson(e as Map<String, dynamic>))
                .toList();
            _loading = false;
          });
        }
      } else {
        if (mounted) {
          setState(() {
            _hasError = true;
            _loading = false;
          });
        }
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _hasError = true;
          _loading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return QueuedArtScaffold(
      fallbackSong: _songs.isNotEmpty ? _songs.first : null,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        title: Text(widget.playlist.name),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh_rounded),
            onPressed: _loadSongs,
          ),
        ],
      ),
      bottomNavigationBar: ValueListenableBuilder<Song?>(
        valueListenable: audio.current,
        builder: (context, currentSong, _) => currentSong == null
            ? const SizedBox.shrink()
            : MiniPlayer(song: currentSong),
      ),
      body: SafeArea(
        child: _loading
            ? const Center(
                child: CircularProgressIndicator(color: Colors.white),
              )
            : _hasError
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text(
                          "Could not load playlist",
                          style: TextStyle(color: Colors.white54),
                        ),
                        const SizedBox(height: 8),
                        ElevatedButton(
                          onPressed: _loadSongs,
                          child: const Text("Retry"),
                        ),
                      ],
                    ),
                  )
                : _songs.isEmpty
                    ? const Center(
                        child: Text(
                          "Playlist is empty",
                          style: TextStyle(color: Colors.white54),
                        ),
                      )
                    : ListView.builder(
                        physics: const BouncingScrollPhysics(),
                        padding: const EdgeInsets.fromLTRB(16, 10, 16, 100),
                        itemCount: _songs.length,
                        itemBuilder: (context, index) => SongTile(
                          song: _songs[index],
                          queue: _songs,
                          index: index,
                        ),
                      ),
      ),
    );
  }
}
