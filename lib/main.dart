import 'dart:async';
import 'dart:convert';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:audio_service/audio_service.dart';
import 'audio_handler.dart';


// ── Global now-playing state ──
final ValueNotifier<Song?> nowPlayingNotifier = ValueNotifier(null);
String? _nowPlayingSid;

// 🔹 NEW: Add these to track the queue globally
List<Song> globalQueue = [];
int globalQueueIndex = 0;

//////////////////////////////////////////////////////////////
// 🔹 CONFIG
//////////////////////////////////////////////////////////////

class Config {
  // Point this at your backend's address, e.g. a Tailscale MagicDNS
  // hostname (http://your-machine.your-tailnet.ts.net:8000) or a
  // plain IP/domain if you're not using Tailscale.
  static const String baseUrl = "http://localhost:8000";
  static const Duration httpTimeout = Duration(seconds: 10);
}

//////////////////////////////////////////////////////////////
// 🔹 SETTINGS
//////////////////////////////////////////////////////////////

class AppSettings {
  static bool hifi = true;
}

//////////////////////////////////////////////////////////////
// 🔹 SONG MODEL
//////////////////////////////////////////////////////////////

class Song {
  final String sid;
  final String name;
  final Uint8List? pictureBytes;

  Song({required this.sid, required this.name, this.pictureBytes});

  factory Song.fromJson(Map<String, dynamic> json) {
    final pic = json['picture'] as String?;
    return Song(
      sid: json['sid'] as String? ?? json['song_sid'] as String? ?? '',
      name: json['name'] as String? ?? json['song_name'] as String? ?? '',
      pictureBytes: pic != null ? base64Decode(pic) : null,
    );
  }
}

class Playlist {
  final int id;
  final String name;
  final String? cover;

  Playlist({required this.id, required this.name, this.cover});

  factory Playlist.fromJson(Map<String, dynamic> json) {
    return Playlist(
      id: json['id'],
      name: json['name'],
      cover: json['cover'],
    );
  }
}

//////////////////////////////////////////////////////////////
// 🔹 USER MODEL
//////////////////////////////////////////////////////////////

class User {
  final String email;
  final String password;
  final String name;
  final String token;
  final bool hifi;

  User({
    required this.email,
    required this.password,
    required this.name,
    required this.token,
    required this.hifi,
  });
}

//////////////////////////////////////////////////////////////
// 🔹 CUSTOM PAGE ROUTE  (slide-up for player)
//////////////////////////////////////////////////////////////

Route<T> _slideUpRoute<T>(Widget page) {
  return PageRouteBuilder<T>(
    pageBuilder: (context, animation, secondaryAnimation) => page,
    transitionDuration: const Duration(milliseconds: 400),
    reverseTransitionDuration: const Duration(milliseconds: 350),
    transitionsBuilder: (context, animation, secondaryAnimation, child) {
      final slide = Tween<Offset>(
        begin: const Offset(0, 1),
        end: Offset.zero,
      ).animate(CurvedAnimation(parent: animation, curve: Curves.easeOutCubic));
      return SlideTransition(position: slide, child: child);
    },
  );
}

Route<T> _fadeSlideRoute<T>(Widget page) {
  return PageRouteBuilder<T>(
    pageBuilder: (context, animation, secondaryAnimation) => page,
    transitionDuration: const Duration(milliseconds: 300),
    transitionsBuilder: (context, animation, secondaryAnimation, child) {
      final fade = CurvedAnimation(parent: animation, curve: Curves.easeOut);
      final slide = Tween<Offset>(
        begin: const Offset(0, 0.06),
        end: Offset.zero,
      ).animate(fade);
      return FadeTransition(
        opacity: fade,
        child: SlideTransition(position: slide, child: child),
      );
    },
  );
}

//////////////////////////////////////////////////////////////
// 🔹 MAIN & APP
//////////////////////////////////////////////////////////////

MyAudioHandler? audioHandler;

Future<MyAudioHandler> getAudioHandler() async {
  if (audioHandler != null) {
    return audioHandler!;
  }
  throw StateError('AudioHandler has not been initialized.');
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  audioHandler = await AudioService.init(
    builder: () => MyAudioHandler(),
    config: const AudioServiceConfig(
      androidNotificationChannelId: 'com.melodia.audio',
      androidNotificationChannelName: 'Melodia Playback',
      androidNotificationOngoing: true,
    ),
  );

  runApp(const MyApp());
}

class MyApp extends StatefulWidget {
  const MyApp({super.key});
  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> {
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: const Color(0xFF0A0A0A),
        primaryColor: Colors.black,
        appBarTheme: const AppBarTheme(
          backgroundColor: Colors.transparent,
          elevation: 0,
          centerTitle: true,
          iconTheme: IconThemeData(color: Colors.white),
          titleTextStyle: TextStyle(
            color: Colors.white,
            fontSize: 18,
            fontWeight: FontWeight.w600,
            letterSpacing: 1.2,
          ),
        ),
        inputDecorationTheme: InputDecorationTheme(
          hintStyle: TextStyle(color: Colors.white.withValues(alpha: 0.4)),
          filled: true,
          fillColor: Colors.white.withValues(alpha: 0.08),
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(30),
            borderSide: const BorderSide(color: Colors.transparent),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(30),
            borderSide:
                BorderSide(color: Colors.white.withValues(alpha: 0.2), width: 1.5),
          ),
        ),
      ),
      home: const SplashRouter(),
    );
  }
}

class _SplashScreen extends StatelessWidget {
  const _SplashScreen();
  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      backgroundColor: Color(0xFF0A0A0A),
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.music_note_rounded, size: 48, color: Colors.white24),
            SizedBox(height: 24),
            SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(
                  color: Colors.white54, strokeWidth: 2),
            ),
          ],
        ),
      ),
    );
  }
}

//////////////////////////////////////////////////////////////
// 🔹 SPLASH ROUTER
//////////////////////////////////////////////////////////////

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
    final name = prefs.getString('name') ?? '';
    final email = prefs.getString('email') ?? '';
    final hifi = prefs.getBool('hifi') ?? true;
    AppSettings.hifi = hifi;

    if (!mounted) return;

    if (token != null && token.isNotEmpty) {
      Navigator.pushReplacement(
        context,
        _fadeSlideRoute(HomePage(
          user: User(
            email: email,
            name: name,
            token: token,
            password: '',
            hifi: hifi,
          ),
        )),
      );
    } else {
      Navigator.pushReplacement(
        context,
        _fadeSlideRoute(const LoginPage()),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return const _SplashScreen();
  }
}

//////////////////////////////////////////////////////////////
// 🔹 LOGIN PAGE
//////////////////////////////////////////////////////////////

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
    duration: const Duration(milliseconds: 700),
  )..forward();

  late final List<Animation<double>> _anims = List.generate(4, (i) {
    final start = i * 0.15;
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
        SnackBar(
          content: const Text("Enter valid email and password"),
          behavior: SnackBarBehavior.floating,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        ),
      );
      return;
    }

    setState(() => _isLoading = true);

    try {
      final response = await http
          .post(
            Uri.parse(
              "${Config.baseUrl}/login?email=${Uri.encodeComponent(email)}&password=${Uri.encodeComponent(password)}",
            ),
          )
          .timeout(Config.httpTimeout);

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        final bool hifi = data["hifi"] == true;
        AppSettings.hifi = hifi;
        await _saveSession(data["token"], data["name"], email, hifi);
        if (!mounted) return;
        Navigator.pushReplacement(
          context,
          _fadeSlideRoute(HomePage(
            user: User(
              email: email,
              password: password,
              name: data["name"],
              token: data["token"],
              hifi: hifi,
            ),
          )),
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
            SnackBar(
                content: Text(msg), behavior: SnackBarBehavior.floating),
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

  Future<void> _saveSession(
      String token, String name, String email, bool hifi) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('token', token);
    await prefs.setString('name', name);
    await prefs.setString('email', email);
    await prefs.setBool('hifi', hifi);
  }

  Widget _fadeSlide(Animation<double> anim, Widget child) {
    return FadeTransition(
      opacity: anim,
      child: AnimatedBuilder(
        animation: anim,
        builder: (_, c) => Transform.translate(
          offset: Offset(0, 18 * (1 - anim.value)),
          child: c,
        ),
        child: child,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text("WELCOME")),
      body: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            _fadeSlide(
              _anims[0],
              const Icon(Icons.music_note_rounded,
                  size: 80, color: Colors.white),
            ),
            const SizedBox(height: 40),
            _fadeSlide(
              _anims[1],
              TextField(
                controller: emailController,
                style: const TextStyle(color: Colors.white),
                decoration: const InputDecoration(
                  hintText: "Email",
                  prefixIcon:
                      Icon(Icons.email_outlined, color: Colors.white54),
                ),
              ),
            ),
            const SizedBox(height: 16),
            _fadeSlide(
              _anims[2],
              TextField(
                controller: passwordController,
                obscureText: true,
                style: const TextStyle(color: Colors.white),
                decoration: const InputDecoration(
                  hintText: "Password",
                  prefixIcon:
                      Icon(Icons.lock_outline, color: Colors.white54),
                ),
              ),
            ),
            const SizedBox(height: 40),
            _fadeSlide(
              _anims[3],
              SizedBox(
                width: double.infinity,
                height: 55,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: Colors.black,
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(30)),
                  ),
                  onPressed: _isLoading ? null : login,
                  child: _isLoading
                      ? const SizedBox(
                          height: 22,
                          width: 22,
                          child: CircularProgressIndicator(
                              color: Colors.black, strokeWidth: 2.5),
                        )
                      : const Text("Login",
                          style: TextStyle(
                              fontSize: 18, fontWeight: FontWeight.bold)),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

//////////////////////////////////////////////////////////////
// 🔹 HOME PAGE
//////////////////////////////////////////////////////////////

class HomePage extends StatefulWidget {
  final User user;
  const HomePage({super.key, required this.user});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  int index = 0;

  @override
  Widget build(BuildContext context) {
    final pages = [
      _HomeTab(user: widget.user),
      const SearchPage(),
      const SavedPage(),
    ];

    return Scaffold(
      appBar: AppBar(
        title: const Text("MELODIA"),
        actions: [
          IconButton(
            icon: const Icon(Icons.settings_outlined, color: Colors.white70),
            onPressed: () => Navigator.push(
              context,
              _fadeSlideRoute(const SettingsPage()),
            ),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: AnimatedSwitcher(
        duration: const Duration(milliseconds: 280),
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        transitionBuilder: (child, animation) {
          return FadeTransition(
            opacity: animation,
            child: SlideTransition(
              position: Tween<Offset>(
                begin: const Offset(0, 0.05),
                end: Offset.zero,
              ).animate(animation),
              child: child,
            ),
          );
        },
        child: KeyedSubtree(key: ValueKey(index), child: pages[index]),
      ),
      bottomNavigationBar: ValueListenableBuilder<Song?>(
        valueListenable: nowPlayingNotifier,
        builder: (context, currentSong, child) {
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [

              // 🔹 MINI PLAYER
              if (currentSong != null)
                MiniPlayer(song: currentSong),

              // 🔹 NAVIGATION BAR
              Theme(
                data: Theme.of(context).copyWith(
                  splashColor: Colors.transparent,
                  highlightColor: Colors.transparent,
                ),
                child: NavigationBar(
                  backgroundColor: const Color(0xFF0A0A0A),
                  indicatorColor: Colors.white.withValues(alpha: 0.1),
                  height: 70,
                  selectedIndex: index,
                  onDestinationSelected: (i) => setState(() => index = i),
                  destinations: const [
                    NavigationDestination(
                      icon: Icon(Icons.home_outlined, color: Colors.white54),
                      selectedIcon:
                          Icon(Icons.home_rounded, color: Colors.white),
                      label: "Home",
                    ),
                    NavigationDestination(
                      icon: Icon(Icons.search_outlined, color: Colors.white54),
                      selectedIcon:
                          Icon(Icons.search_rounded, color: Colors.white),
                      label: "Search",
                    ),
                    NavigationDestination(
                      icon: Icon(Icons.bookmark_outline, color: Colors.white54),
                      selectedIcon:
                          Icon(Icons.bookmark_rounded, color: Colors.white),
                      label: "Saved",
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

//////////////////////////////////////////////////////////////
// 🔹 MINI PLAYER
//////////////////////////////////////////////////////////////

class MiniPlayer extends StatelessWidget {
  final Song song;
  const MiniPlayer({super.key, required this.song});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () => Navigator.push(
        context,
        _slideUpRoute(PlayerPage(
          sid: song.sid,
          name: song.name,
          pictureBytes: song.pictureBytes,
          queue: globalQueue,          // 🔹 FIX: Pass the global queue back
          queueIndex: globalQueueIndex, // 🔹 FIX: Pass the current index
        )),
      ),
      child: Container(
        height: 64,
        margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
        decoration: BoxDecoration(
          color: const Color(0xFF1E1E1E),
          borderRadius: BorderRadius.circular(16),
          boxShadow: [BoxShadow(color: Colors.black45, blurRadius: 12, offset: const Offset(0, 4))],
        ),
        child: Row(
          children: [
            // Album art
            ClipRRect(
              borderRadius: const BorderRadius.horizontal(left: Radius.circular(16)),
              child: song.pictureBytes != null
                  ? Image.memory(song.pictureBytes!, width: 64, height: 64, fit: BoxFit.cover)
                  : Container(
                      width: 64, height: 64,
                      color: const Color(0xFF2A2A2A),
                      child: const Icon(Icons.music_note_rounded, color: Colors.white38, size: 28),
                    ),
            ),
            const SizedBox(width: 12),
            // Song name
            Expanded(
              child: Text(
                song.name,
                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 14),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            // Play/pause
            StreamBuilder<PlayerState>(
              stream: audioHandler?.player.playerStateStream,
              builder: (context, snapshot) {
                final playing = snapshot.data?.playing ?? false;
                return IconButton(
                  icon: Icon(
                    playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                    color: Colors.white,
                    size: 32,
                  ),
                  onPressed: () {
                    final player = audioHandler?.player;
                    if (player == null) return;
                    if (playing) {
                      player.pause();
                      debugPrint('[MiniPlayer] pause pressed');
                    } else {
                      player.play();
                      debugPrint('[MiniPlayer] play pressed');
                    }
                  },
                );
              },
            ),
            const SizedBox(width: 4),
          ],
        ),
      ),
    );
  }
}

//////////////////////////////////////////////////////////////
// 🔹 HOME TAB  (3-section home screen)
//////////////////////////////////////////////////////////////

class _HomeTab extends StatefulWidget {
  final User user;
  const _HomeTab({required this.user});

  @override
  State<_HomeTab> createState() => _HomeTabState();
}

class _HomeTabState extends State<_HomeTab> {
  // ── Playlists ──
  List<Playlist> _playlists = [];
  bool _loadingPlaylists = true;

  // ── Top songs ──
  List<Song> _topSongs = [];
  bool _loadingTopSongs = true;

  // ── Remix ──
  final TextEditingController _remixCtrl = TextEditingController();
  bool _remixSending = false;

  @override
  void initState() {
    super.initState();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadPlaylists();
      _loadTopSongs();
    });
  }

  @override
  void dispose() {
    _remixCtrl.dispose();
    super.dispose();
  }

  // ── Data loaders ────────────────────────────────────────────────────────

  Future<void> _loadPlaylists() async {
    if (!mounted) return;
    setState(() => _loadingPlaylists = true);
    try {
      final res = await http
          .get(Uri.parse(
              "${Config.baseUrl}/playlists?token=${widget.user.token}"))
          .timeout(Config.httpTimeout);
      if (res.statusCode == 200 && mounted) {
        final data = jsonDecode(res.body) as List;
        final playlists = data.map((e) => Playlist.fromJson(e)).toList();
        setState(() {
          _playlists = playlists;
          _loadingPlaylists = false;
        });
      } else {
        if (mounted) setState(() => _loadingPlaylists = false);
      }
    } catch (_) {
      if (mounted) setState(() => _loadingPlaylists = false);
    }
  }

  Future<void> _loadTopSongs() async {
    if (!mounted) return;
    setState(() => _loadingTopSongs = true);
    try {
      final res = await http
          .get(Uri.parse(
              "${Config.baseUrl}/top-songs?token=${widget.user.token}"))
          .timeout(Config.httpTimeout);
      if (res.statusCode == 200 && mounted) {
        final data = jsonDecode(res.body) as List;
        setState(() {
          _topSongs = data
              .map((e) => Song.fromJson({
                    'sid': e['sid'],
                    'name': e['name'],
                    'picture': e['picture'],
                  }))
              .toList();
          _loadingTopSongs = false;
        });
      } else {
        if (mounted) setState(() => _loadingTopSongs = false);
      }
    } catch (_) {
      if (mounted) setState(() => _loadingTopSongs = false);
    }
  }

  Future<void> _sendRemix() async {
    final prompt = _remixCtrl.text.trim();
    if (prompt.isEmpty || prompt.length > 100) return;
    setState(() => _remixSending = true);
    try {
      final response = await http
          .post(Uri.parse(
              "${Config.baseUrl}/remix?token=${widget.user.token}&prompt=${Uri.encodeComponent(prompt)}"))
          .timeout(Config.httpTimeout);
      if (response.statusCode == 200 && mounted) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        final result = data['result'] as Map<String, dynamic>?;
        if (result != null && data['success'] == true) {
          final remixedSong = Song.fromJson(result);
          _remixCtrl.clear();
          Navigator.push(
            context,
            _slideUpRoute(PlayerPage(
              sid: remixedSong.sid,
              name: remixedSong.name,
              pictureBytes: remixedSong.pictureBytes,
              queue: [remixedSong],
              queueIndex: 0,
            )),
          );
          return;
        }
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text("Remix request failed or returned no track."),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text("Failed to send remix request"),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _remixSending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      onRefresh: () async {
        await Future.wait([_loadPlaylists(), _loadTopSongs()]);
      },
      color: Colors.white,
      backgroundColor: const Color(0xFF1A1A1A),
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(
            parent: BouncingScrollPhysics()),
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.only(top: 16, bottom: 48),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Text(
                    "Hey, ${widget.user.name.split(' ').first} 👋",
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 26,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                const SizedBox(height: 32),
                _sectionLabel("YOUR PLAYLISTS"),
                const SizedBox(height: 14),
                _buildPlaylistsRow(),
                const SizedBox(height: 38),
                _sectionLabel("MOST PLAYED"),
                const SizedBox(height: 14),
                _buildTopSongs(),
                const SizedBox(height: 38),
                _sectionLabel("CREATE A REMIX"),
                const SizedBox(height: 6),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Text(
                    "Describe what you want — we'll make it happen",
                    style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.4),
                        fontSize: 13),
                  ),
                ),
                const SizedBox(height: 14),
                _buildRemixSection(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _sectionLabel(String label) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Text(
          label,
          style: const TextStyle(
            color: Colors.white70,
            fontSize: 11,
            letterSpacing: 2.5,
            fontWeight: FontWeight.w700,
          ),
        ),
      );

  Widget _buildPlaylistsRow() {
    if (_loadingPlaylists) {
      return const SizedBox(
        height: 190,
        child: Center(
            child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2)),
      );
    }
    if (_playlists.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Container(
          height: 100,
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.04),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
          ),
          child: Center(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.library_music_outlined,
                    color: Colors.white24, size: 28),
                const SizedBox(width: 12),
                Text(
                  "No playlists yet — save songs to create one",
                  style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.35),
                      fontSize: 13),
                ),
              ],
            ),
          ),
        ),
      );
    }
    return SizedBox(
      height: 190,
      child: ListView.builder(
        scrollDirection: Axis.horizontal,
        physics: const BouncingScrollPhysics(),
        padding: const EdgeInsets.symmetric(horizontal: 20),
        itemCount: _playlists.length,
        itemBuilder: (context, i) {
          final pl = _playlists[i];
          final coverBytes = pl.cover != null ? base64Decode(pl.cover!) : null;
          return GestureDetector(
            onTap: () => Navigator.push(
                context, _fadeSlideRoute(PlaylistPage(playlist: pl))),
            child: Container(
              width: 145,
              margin:
                  EdgeInsets.only(right: i < _playlists.length - 1 ? 14 : 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(18),
                    child: coverBytes != null
                        ? Image.memory(coverBytes,
                            width: 145,
                            height: 145,
                            fit: BoxFit.cover,
                            gaplessPlayback: true)
                        : Container(
                            width: 145,
                            height: 145,
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                colors: [
                                  Colors.white.withValues(alpha: 0.10),
                                  Colors.white.withValues(alpha: 0.03),
                                ],
                              ),
                            ),
                            child: const Icon(Icons.library_music_rounded,
                                color: Colors.white24, size: 42),
                          ),
                  ),
                  const SizedBox(height: 9),
                  Text(
                    pl.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w600,
                        fontSize: 13),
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
            child:
                CircularProgressIndicator(color: Colors.white, strokeWidth: 2)),
      );
    }
    if (_topSongs.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.04),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
          ),
          child: Row(
            children: [
              const Icon(Icons.equalizer_rounded,
                  color: Colors.white24, size: 34),
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  "Your top tracks will appear here as you listen",
                  style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.35),
                      fontSize: 13),
                ),
              ),
            ],
          ),
        ),
      );
    }

    const rankColors = [Colors.amber, Colors.white70, Color(0xFFCD7F32)];

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Column(
        children: List.generate(_topSongs.length, (i) {
          final song = _topSongs[i];
          return Container(
            margin:
                EdgeInsets.only(bottom: i < _topSongs.length - 1 ? 10 : 0),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.05),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: Colors.white.withValues(alpha: 0.05)),
            ),
            child: ListTile(
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              leading: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 22,
                    child: Text(
                      "${i + 1}",
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color:
                            i < rankColors.length ? rankColors[i] : Colors.white38,
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: song.pictureBytes != null
                        ? Image.memory(song.pictureBytes!,
                            width: 50,
                            height: 50,
                            fit: BoxFit.cover,
                            gaplessPlayback: true)
                        : Container(
                            width: 50,
                            height: 50,
                            color: Colors.white.withValues(alpha: 0.1),
                            child: const Icon(Icons.music_note,
                                color: Colors.white54),
                          ),
                  ),
                ],
              ),
              title: Text(
                song.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    color: Colors.white, fontWeight: FontWeight.w600),
              ),
              trailing: const Icon(Icons.play_circle_fill_rounded,
                  color: Colors.white, size: 36),
              onTap: () => Navigator.push(
                context,
                _slideUpRoute(PlayerPage(
                  sid: song.sid,
                  name: song.name,
                  pictureBytes: song.pictureBytes,
                  queue: _topSongs,
                  queueIndex: i,
                )),
              ),
            ),
          );
        }),
      ),
    );
  }

  Widget _buildRemixSection() {
    final textLen = _remixCtrl.text.length;
    final atLimit = textLen >= 100;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.05),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                TextField(
                  controller: _remixCtrl,
                  maxLength: 100,
                  maxLines: 3,
                  minLines: 2,
                  style: const TextStyle(
                      color: Colors.white, fontSize: 15, height: 1.5),
                  onChanged: (_) => setState(() {}),
                  buildCounter: (context,
                          {required currentLength,
                          required isFocused,
                          maxLength}) =>
                      const SizedBox.shrink(),
                  decoration: InputDecoration(
                    hintText:
                        "e.g. 'make it lo-fi with rain sounds...'",
                    hintStyle: TextStyle(
                        color: Colors.white.withValues(alpha: 0.25),
                        fontSize: 14),
                    filled: false,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    contentPadding:
                        const EdgeInsets.fromLTRB(16, 16, 16, 4),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(right: 14, bottom: 10),
                  child: Text(
                    "$textLen / 100",
                    style: TextStyle(
                      color: atLimit
                          ? Colors.redAccent
                          : Colors.white.withValues(alpha: 0.3),
                      fontSize: 11,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          AnimatedOpacity(
            opacity: _remixCtrl.text.trim().isNotEmpty ? 1.0 : 0.45,
            duration: const Duration(milliseconds: 200),
            child: SizedBox(
              width: double.infinity,
              height: 52,
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.white,
                  foregroundColor: Colors.black,
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(18)),
                  elevation: 0,
                ),
                onPressed: _remixCtrl.text.trim().isEmpty || _remixSending
                    ? null
                    : _sendRemix,
                child: _remixSending
                    ? const SizedBox(
                        height: 20,
                        width: 20,
                        child: CircularProgressIndicator(
                            color: Colors.black, strokeWidth: 2.5),
                      )
                    : const Text(
                        "Send Remix Request",
                        style: TextStyle(
                            fontWeight: FontWeight.bold, fontSize: 15),
                      ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

//////////////////////////////////////////////////////////////
// 🔹 SETTINGS PAGE
//////////////////////////////////////////////////////////////

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});
  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  bool _hifi = AppSettings.hifi;

  @override
  void initState() {
    super.initState();
    _hifi = AppSettings.hifi;
  }

  Future<void> _logout() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.clear();
    if (mounted) {
      Navigator.pushReplacement(
        context,
        _fadeSlideRoute(const LoginPage()),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text("SETTINGS")),
      body: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          children: [
            Container(
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.05),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                    color: Colors.white.withValues(alpha: 0.08)),
              ),
              child: SwitchListTile(
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                value: _hifi,
                activeThumbColor: Colors.white,
                activeTrackColor: Colors.white.withValues(alpha: 0.25),
                inactiveThumbColor: Colors.white54,
                inactiveTrackColor: Colors.white.withValues(alpha: 0.08),
                onChanged: (value) async {
                  setState(() => _hifi = value);
                  AppSettings.hifi = value;
                  final prefs = await SharedPreferences.getInstance();
                  await prefs.setBool('hifi', value);
                  final token = prefs.getString('token');
                  if (token != null) {
                    try {
                      await http.post(
                        Uri.parse(
                          "${Config.baseUrl}/user/settings?token=$token&hifi=$value",
                        ),
                      );
                    } catch (_) {}
                  }
                },
                secondary: Icon(
                  _hifi
                      ? Icons.high_quality_rounded
                      : Icons.graphic_eq_rounded,
                  color: _hifi ? Colors.white : Colors.white54,
                  size: 30,
                ),
                title: const Text(
                  "Hi-Fi Audio",
                  style: TextStyle(
                      color: Colors.white, fontWeight: FontWeight.w700),
                ),
                subtitle: Text(
                  _hifi
                      ? "Streaming original FLAC / WAV"
                      : "Streaming compressed MP3",
                  style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.5),
                      fontSize: 13),
                ),
              ),
            ),
            const SizedBox(height: 14),
            Text(
              "Hi-Fi streams original lossless audio. "
              "Turning it off saves bandwidth by converting to MP3.",
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.35),
                fontSize: 12,
                height: 1.5,
              ),
            ),
            const SizedBox(height: 16),
            Container(
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.05),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                    color: Colors.white.withValues(alpha: 0.08)),
              ),
              child: ListTile(
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                leading: const Icon(Icons.logout_rounded,
                    color: Colors.redAccent, size: 28),
                title: const Text("Logout",
                    style: TextStyle(
                        color: Colors.redAccent,
                        fontWeight: FontWeight.w600)),
                onTap: _logout,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

//////////////////////////////////////////////////////////////
// 🔹 SEARCH PAGE
//////////////////////////////////////////////////////////////

class SearchPage extends StatefulWidget {
  const SearchPage({super.key});
  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  final TextEditingController searchController = TextEditingController();
  Timer? _debounce;
  final Map<String, List<Song>> _cache = {};
  List<Song> _results = [];
  bool _isLoading = false;
  bool _hasError = false;
  String _currentQuery = "";

  Future<void> _fetchSongs(String query) async {
    if (_cache.containsKey(query)) {
      setState(() {
        _results = _cache[query]!;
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
      final response = await http
          .get(Uri.parse(
              "${Config.baseUrl}/search?q=${Uri.encodeComponent(query)}"))
          .timeout(Config.httpTimeout);

      if (query != _currentQuery) return;

      if (response.statusCode == 200) {
        final List data = jsonDecode(response.body);
        final songs = data.map((e) => Song.fromJson(e)).toList();
        _cache[query] = songs;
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
      if (mounted && query == _currentQuery) {
        setState(() {
          _isLoading = false;
          _hasError = true;
        });
      }
    }
  }

  void _onSearchChanged(String value) {
    _debounce?.cancel();
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      setState(() {
        _currentQuery = "";
        _results = [];
        _isLoading = false;
        _hasError = false;
      });
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 300), () {
      _currentQuery = trimmed;
      _fetchSongs(trimmed);
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Column(
        children: [
          const SizedBox(height: 20),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: TextField(
              controller: searchController,
              style: const TextStyle(color: Colors.white),
              onChanged: _onSearchChanged,
              decoration: const InputDecoration(
                hintText: "What do you want to listen to?",
                prefixIcon: Padding(
                  padding: EdgeInsets.only(left: 10),
                  child:
                      Icon(Icons.search_rounded, color: Colors.white54),
                ),
              ),
            ),
          ),
          const SizedBox(height: 20),
          Expanded(
            child: _currentQuery.isEmpty
                ? const Center(
                    child: Icon(Icons.library_music_rounded,
                        size: 80, color: Colors.white12),
                  )
                : _isLoading
                    ? const Center(
                        child: CircularProgressIndicator(
                            color: Colors.white))
                    : _hasError
                        ? Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(Icons.wifi_off_rounded,
                                    size: 48, color: Colors.white24),
                                const SizedBox(height: 12),
                                const Text(
                                  "Could not connect to server",
                                  style: TextStyle(
                                      color: Colors.white54,
                                      fontSize: 16),
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  Config.baseUrl,
                                  style: TextStyle(
                                      color: Colors.white
                                          .withValues(alpha: 0.25),
                                      fontSize: 12),
                                ),
                              ],
                            ),
                          )
                        : _results.isEmpty
                            ? const Center(
                                child: Text("No results found",
                                    style: TextStyle(
                                        color: Colors.white54,
                                        fontSize: 16)))
                            : ListView.builder(
                                physics: const BouncingScrollPhysics(),
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 20),
                                itemCount: _results.length,
                                itemBuilder: (context, index) {
                                  final song = _results[index];
                                  return TweenAnimationBuilder<double>(
                                    tween: Tween(begin: 0.0, end: 1.0),
                                    duration: Duration(
                                        milliseconds: 300 +
                                            (index * 60).clamp(0, 400)),
                                    curve: Curves.easeOutQuart,
                                    builder: (context, value, child) =>
                                        Transform.translate(
                                      offset:
                                          Offset(0, 20 * (1 - value)),
                                      child: Opacity(
                                          opacity: value, child: child),
                                    ),
                                    child: Container(
                                      margin:
                                          const EdgeInsets.only(bottom: 12),
                                      decoration: BoxDecoration(
                                        color: Colors.white
                                            .withValues(alpha: 0.05),
                                        borderRadius:
                                            BorderRadius.circular(16),
                                        border: Border.all(
                                            color: Colors.white
                                                .withValues(alpha: 0.05)),
                                      ),
                                      child: ListTile(
                                        contentPadding:
                                            const EdgeInsets.symmetric(
                                                horizontal: 12,
                                                vertical: 8),
                                        leading: ClipRRect(
                                          borderRadius:
                                              BorderRadius.circular(10),
                                          child: song.pictureBytes != null
                                              ? Image.memory(
                                                  song.pictureBytes!,
                                                  width: 55,
                                                  height: 55,
                                                  fit: BoxFit.cover,
                                                  gaplessPlayback: true,
                                                )
                                              : Container(
                                                  width: 55,
                                                  height: 55,
                                                  color: Colors.white
                                                      .withValues(
                                                          alpha: 0.1),
                                                  child: const Icon(
                                                      Icons.music_note,
                                                      color:
                                                          Colors.white54),
                                                ),
                                        ),
                                        title: Text(
                                          song.name,
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontWeight: FontWeight.w600,
                                            fontSize: 16,
                                          ),
                                        ),
                                        trailing: const Icon(
                                            Icons.play_circle_fill_rounded,
                                            color: Colors.white,
                                            size: 36),
                                        onTap: () => Navigator.push(
                                          context,
                                          _slideUpRoute(PlayerPage(
                                            sid: song.sid,
                                            name: song.name,
                                            pictureBytes: song.pictureBytes,
                                            queue: List.from(_results),
                                            queueIndex: index,
                                          )),
                                        ),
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

//////////////////////////////////////////////////////////////
// 🔹 SAVED PAGE
//////////////////////////////////////////////////////////////

class SavedPage extends StatefulWidget {
  const SavedPage({super.key});

  @override
  State<SavedPage> createState() => _SavedPageState();
}

class _SavedPageState extends State<SavedPage> {
  bool _loading = true;
  List<Playlist> _playlists = [];

  @override
  void initState() {
    super.initState();
    _loadPlaylists();
  }

  Future<void> _loadPlaylists() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final token = prefs.getString('token');

      final res = await http.get(
        Uri.parse("${Config.baseUrl}/playlists?token=$token"),
      );

      if (res.statusCode == 200) {
        final data = jsonDecode(res.body) as List;

        setState(() {
          _playlists = data.map((e) => Playlist.fromJson(e)).toList();
          _loading = false;
        });
      } else {
        setState(() => _loading = false);
      }
    } catch (_) {
      setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(
        child: CircularProgressIndicator(color: Colors.white),
      );
    }

    if (_playlists.isEmpty) {
      return const Center(
        child: Text(
          "No playlists yet",
          style: TextStyle(color: Colors.white54, fontSize: 18),
        ),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.all(20),
      itemCount: _playlists.length,
      itemBuilder: (_, i) {
        final playlist = _playlists[i];

        return TweenAnimationBuilder<double>(
          tween: Tween(begin: 0.0, end: 1.0),
          duration: Duration(milliseconds: 300 + (i * 70).clamp(0, 500)),
          curve: Curves.easeOutQuart,
          builder: (_, value, child) => Transform.translate(
            offset: Offset(0, 16 * (1 - value)),
            child: Opacity(opacity: value, child: child),
          ),
          child: Container(
            margin: const EdgeInsets.only(bottom: 14),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.05),
              borderRadius: BorderRadius.circular(22),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.05),
              ),
            ),
            child: ListTile(
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
              leading: Container(
                width: 58,
                height: 58,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(16),
                  color: Colors.white.withValues(alpha: 0.08),
                ),
                child: const Icon(Icons.library_music_rounded,
                    color: Colors.white),
              ),
              title: Text(
                playlist.name,
                style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                    fontSize: 16),
              ),
              subtitle: Text(
                "Playlist",
                style:
                    TextStyle(color: Colors.white.withValues(alpha: 0.5)),
              ),
              trailing: const Icon(Icons.arrow_forward_ios_rounded,
                  color: Colors.white54, size: 18),
              onTap: () => Navigator.push(
                context,
                _fadeSlideRoute(PlaylistPage(playlist: playlist)),
              ),
            ),
          ),
        );
      },
    );
  }
}

//////////////////////////////////////////////////////////////
// 🔹 PLAYLIST PAGE
//////////////////////////////////////////////////////////////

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

      final res = await http.get(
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
        if (mounted) setState(() { _hasError = true; _loading = false; });
      }
    } catch (_) {
      if (mounted) setState(() { _hasError = true; _loading = false; });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.playlist.name),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh_rounded),
            onPressed: _loadSongs,
          ),
        ],
      ),

      // 🔹 MiniPlayer visible globally
      bottomNavigationBar: ValueListenableBuilder<Song?>(
        valueListenable: nowPlayingNotifier,
        builder: (context, currentSong, child) {
          if (currentSong == null) {
            return const SizedBox.shrink();
          }
          return MiniPlayer(song: currentSong);
        },
      ),

      body: SafeArea(
        child: _loading
            ? const Center(
                child: CircularProgressIndicator(color: Colors.white))
            : _hasError
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.error_outline,
                            size: 48, color: Colors.white24),
                        const SizedBox(height: 12),
                        const Text("Could not load playlist",
                            style: TextStyle(
                                color: Colors.white54, fontSize: 16)),
                        const SizedBox(height: 8),
                        ElevatedButton(
                            onPressed: _loadSongs,
                            child: const Text("Retry")),
                      ],
                    ),
                  )
                : _songs.isEmpty
                    ? const Center(
                        child: Text("Playlist is empty",
                            style: TextStyle(
                                color: Colors.white54, fontSize: 16)),
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.all(20),
                        itemCount: _songs.length,
                        itemBuilder: (context, index) {
                          final song = _songs[index];
                          return TweenAnimationBuilder<double>(
                            tween: Tween(begin: 0.0, end: 1.0),
                            duration: Duration(
                                milliseconds:
                                    280 + (index * 60).clamp(0, 450)),
                            curve: Curves.easeOutQuart,
                            builder: (_, v, child) => Transform.translate(
                              offset: Offset(0, 14 * (1 - v)),
                              child: Opacity(opacity: v, child: child),
                            ),
                            child: Container(
                              margin: const EdgeInsets.only(bottom: 12),
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.05),
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(
                                    color: Colors.white
                                        .withValues(alpha: 0.05)),
                              ),
                              child: ListTile(
                                contentPadding:
                                    const EdgeInsets.symmetric(
                                        horizontal: 16, vertical: 10),
                                title: Text(
                                  song.name,
                                  style: const TextStyle(
                                      color: Colors.white,
                                      fontWeight: FontWeight.w600),
                                ),
                                trailing: const Icon(
                                    Icons.play_circle_fill_rounded,
                                    color: Colors.white),
                                onTap: () => Navigator.push(
                                  context,
                                  _slideUpRoute(PlayerPage(
                                    sid: song.sid,
                                    name: song.name,
                                    pictureBytes: song.pictureBytes,
                                    queue: List.from(_songs),
                                    queueIndex: index,
                                  )),
                                ),
                              ),
                            ),
                          );
                        },
                      ),
      ),
    );
  }
}

//////////////////////////////////////////////////////////////
// 🔹 LYRIC MODELS & PARSER
//////////////////////////////////////////////////////////////

class LyricLine {
  final Duration time;
  final String text;
  const LyricLine({required this.time, required this.text});
}

class WordTimestamp {
  final double start;
  final double end;
  final String word;
  const WordTimestamp(
      {required this.start, required this.end, required this.word});

  factory WordTimestamp.fromJson(Map<String, dynamic> j) => WordTimestamp(
        start: (j['start'] as num).toDouble(),
        end: (j['end'] as num).toDouble(),
        word: j['word'] as String,
      );
}

List<LyricLine> parseLrc(String rawLyrics) {
  final result = <LyricLine>[];
  final regex = RegExp(r'\[(\d{2}):(\d{2})\.(\d{2,3})\](.*)');
  for (final line in rawLyrics.split('\n')) {
    final match = regex.firstMatch(line);
    if (match != null) {
      final minutes = int.parse(match.group(1)!);
      final seconds = int.parse(match.group(2)!);
      final millisText = match.group(3)!;
      final millis =
          int.parse(millisText.length == 2 ? '${millisText}0' : millisText);
      final text = match.group(4)!.trim();
      if (text.isNotEmpty) {
        result.add(LyricLine(
          time: Duration(
              minutes: minutes, seconds: seconds, milliseconds: millis),
          text: text,
        ));
      }
    }
  }
  return result;
}

//////////////////////////////////////////////////////////////
// 🔹 PLAYER PAGE  (with sequential next/prev and fixed async lock)
//////////////////////////////////////////////////////////////

enum RepeatModeState { off, all, one }

const double _kLyricItemHeight = 72.0;

class PlayerPage extends StatefulWidget {
  final String sid;
  final String name;
  final Uint8List? pictureBytes;
  final List<Song>? queue;    
  final int queueIndex;       

  const PlayerPage({
    super.key,
    required this.sid,
    required this.name,
    this.pictureBytes,
    this.queue,
    this.queueIndex = 0,
  });

  @override
  State<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends State<PlayerPage>
    with TickerProviderStateMixin {
  AudioPlayer? _player;
  final _lyricScrollController = ScrollController();

  late String _sid;
  late String _currentName;
  late Uint8List? _pictureBytes;
  late List<Song> _queue;
  late int _currentQueueIndex;

  String? _lyricsText;
  List<LyricLine> _parsedLyrics = [];
  int _currentLyricIndex = 0;
  List<WordTimestamp> _wordTimestamps = [];
  int _currentWordIndex = -1;

  Duration? _metadataDuration;
  bool _isSeeking = false;
  double _seekValue = 0.0;

  StreamSubscription<Duration>? _positionSub;
  StreamSubscription<PlayerState>? _playerStateSub;

  bool _audioReady = false;
  bool _isPlaying = false;
  bool _showLyrics = false;

  RepeatModeState _repeatMode = RepeatModeState.off;
  List<Playlist> _playlists = [];
  bool _loadingPlaylists = false;

  late final AnimationController _artBreathCtrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1800),
  );
  late final Animation<double> _artScale = Tween<double>(
    begin: 1.0,
    end: 1.035,
  ).animate(CurvedAnimation(
    parent: _artBreathCtrl,
    curve: Curves.easeInOut,
  ));

  late final AnimationController _playBtnCtrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 120),
    lowerBound: 0.85,
    upperBound: 1.0,
  )..value = 1.0;

  @override
  void initState() {
    super.initState();
    _sid = widget.sid;
    _currentName = widget.name;
    _pictureBytes = widget.pictureBytes;
    _queue = widget.queue ?? [];
    _currentQueueIndex = widget.queueIndex;

    () async {
      try {
        final handler = await getAudioHandler();
        _player = handler.player;

        await _startAudio();
        await _loadMetadata();

        handler.onNext = _skipNext;
        handler.onPrev = _skipPrev;

        _playerStateSub = _player!.playerStateStream.listen((state) {
          if (!mounted) return;
          setState(() => _isPlaying = state.playing);
          if (state.playing) {
            _artBreathCtrl.repeat(reverse: true);
          } else {
            _artBreathCtrl.stop();
            _artBreathCtrl.animateTo(0.0,
                duration: const Duration(milliseconds: 400),
                curve: Curves.easeOut);
          }
        });

        _positionSub = _player!.positionStream.listen((pos) {
          if (!mounted) return;
          final secs = pos.inMilliseconds / 1000.0;

          if (_parsedLyrics.isNotEmpty) {
            int newIndex = _parsedLyrics.indexWhere((l) => l.time > pos) - 1;
            if (newIndex == -2) newIndex = _parsedLyrics.length - 1;
            if (newIndex < 0) newIndex = 0;
            if (newIndex != _currentLyricIndex) {
              setState(() => _currentLyricIndex = newIndex);
              if (_showLyrics &&
                  _wordTimestamps.isEmpty &&
                  _lyricScrollController.hasClients) {
                _lyricScrollController.animateTo(
                  (_currentLyricIndex * _kLyricItemHeight).clamp(
                      0.0, _lyricScrollController.position.maxScrollExtent),
                  duration: const Duration(milliseconds: 350),
                  curve: Curves.easeOutCubic,
                );
              }
            }
          }

          if (_wordTimestamps.isNotEmpty) {
            final idx =
                _wordTimestamps.lastIndexWhere((w) => w.start <= secs);
            if (idx != _currentWordIndex) {
              setState(() => _currentWordIndex = idx);
            }
          }
        });
      } catch (e) {
        if (mounted) setState(() => _audioReady = true);
      }
    }();
  }

  void _skipPrev() {
    if (_player == null) return;
    if (_player!.position.inSeconds > 3) {
      _player!.seek(Duration.zero);
      return;
    }
    if (_queue.isEmpty) return;
    final prev = (_currentQueueIndex - 1 + _queue.length) % _queue.length;
    _changeSong(prev);
  }

  void _skipNext() {
    if (_queue.isEmpty) return;
    final next = (_currentQueueIndex + 1) % _queue.length;
    _changeSong(next);
  }

  Future<void> _changeSong(int newIndex) async {
    final song = _queue[newIndex];
    setState(() {
      _currentQueueIndex = newIndex;
      _sid = song.sid;
      _currentName = song.name;
      _pictureBytes = song.pictureBytes;
      _lyricsText = null;
      _parsedLyrics = [];
      _wordTimestamps = [];
      _currentLyricIndex = 0;
      _currentWordIndex = -1;
      _metadataDuration = null;
      _audioReady = false; 
      _isPlaying = false;
    });
    
    _player?.stop(); 
    await _startAudio();
    await _loadMetadata();
  }

  Future<void> _startAudio() async {

    // 🔹 Save active queue globally for MiniPlayer
    globalQueue = _queue;
    globalQueueIndex = _currentQueueIndex;

    nowPlayingNotifier.value = Song(
      sid: _sid,
      name: _currentName,
      pictureBytes: _pictureBytes,
    );

    final alreadyPlaying = _nowPlayingSid == _sid &&
        (_player?.processingState == ProcessingState.ready ||
            _player?.processingState == ProcessingState.buffering);
    if (alreadyPlaying) {
      if (mounted) setState(() => _audioReady = true);
      return;
    }

    try {
      String idStr = _sid;
      if (_sid.contains(RegExp(r'^[A-Za-z0-9+/=]+$')) && _sid.length % 4 == 0) {
        try {
          idStr = int.parse(utf8.decode(base64.decode(_sid))).toString();
        } catch (_) {
          idStr = _sid;
        }
      }

      final prefs = await SharedPreferences.getInstance();
      final token = prefs.getString('token');
      final url = token != null
          ? "${Config.baseUrl}/play/$idStr?token=$token"
          : "${Config.baseUrl}/play/$idStr?hifi=${AppSettings.hifi}";

      if (mounted) {
        setState(() {
          _audioReady = true; 
        });
      }

      _nowPlayingSid = _sid;
      final handler = await getAudioHandler();

      await handler.playSong(
        url: url,
        title: _currentName,
        imageUrl: "${Config.baseUrl}/cover/$idStr",
      );

      if (token != null) {
        try {
          http.post(
            Uri.parse(
              "${Config.baseUrl}/record-play"
              "?token=$token"
              "&sid=${Uri.encodeComponent(_sid)}"
              "&song_name=${Uri.encodeComponent(_currentName)}",
            ),
          ).timeout(const Duration(seconds: 2), onTimeout: () => http.Response('Timeout', 408));
        } catch (_) {}
      }
    } catch (e) {
      if (mounted) setState(() => _audioReady = true);
    }
  }

  Future<void> _loadMetadata() async {
    try {
      final res = await http
          .get(Uri.parse("${Config.baseUrl}/song?sid=$_sid"))
          .timeout(Config.httpTimeout);

      if (res.statusCode == 200 && mounted) {
        final data = jsonDecode(res.body);
        final pic = data["picture"] as String?;
        final lyricsRaw = data["lyrics"] as String?;
        final rawWords = data["word_timestamps"];
        final durationSecs = data["duration"] as int?;

        print("[DEBUG] Lyrics raw: ${lyricsRaw?.substring(0, lyricsRaw.length > 100 ? 100 : lyricsRaw.length) ?? 'NULL'}");

        setState(() {
          if (pic != null) _pictureBytes = base64Decode(pic);
          _lyricsText = lyricsRaw;
          if (lyricsRaw != null && lyricsRaw.isNotEmpty) {
            _parsedLyrics = parseLrc(lyricsRaw);
            print("[DEBUG] Parsed ${_parsedLyrics.length} lyric lines");
          }
          if (rawWords != null) {
            _wordTimestamps = (rawWords as List)
                .map((e) => WordTimestamp.fromJson(e))
                .toList();
            print("[DEBUG] Word timestamps: ${_wordTimestamps.length}");
          }
          if (durationSecs != null) {
            _metadataDuration = Duration(seconds: durationSecs);
          }
        });
      } else {
        print("[DEBUG] Metadata fetch failed: ${res.statusCode}");
      }
    } catch (e) {
      print("[DEBUG] Metadata error: $e");
    }
  }

  void _togglePlay() {
    if (_player == null) return;
    HapticFeedback.lightImpact();
    _playBtnCtrl
        .animateTo(0.85,
            duration: const Duration(milliseconds: 80),
            curve: Curves.easeIn)
        .then((_) => _playBtnCtrl.animateTo(1.0,
            duration: const Duration(milliseconds: 120),
            curve: Curves.easeOut));
    if (_isPlaying) {
      _player!.pause();
    } else {
      _player!.play();
    }
  }

  void _toggleRepeat() {
    if (_player == null) return;
    setState(() {
      switch (_repeatMode) {
        case RepeatModeState.off:
          _repeatMode = RepeatModeState.all;
          _player!.setLoopMode(LoopMode.all);
          break;
        case RepeatModeState.all:
          _repeatMode = RepeatModeState.one;
          _player!.setLoopMode(LoopMode.one);
          break;
        case RepeatModeState.one:
          _repeatMode = RepeatModeState.off;
          _player!.setLoopMode(LoopMode.off);
          break;
      }
    });
  }

  Future<List<Playlist>> fetchPlaylists() async {
    final prefs = await SharedPreferences.getInstance();
    final token = prefs.getString('token');
    final res = await http.get(
        Uri.parse("${Config.baseUrl}/playlists?token=$token"));
    if (res.statusCode != 200) return [];
    final data = jsonDecode(res.body) as List;
    return data.map((e) => Playlist.fromJson(e)).toList();
  }

  Future<void> createPlaylist(String name) async {
    final prefs = await SharedPreferences.getInstance();
    final token = prefs.getString('token');
    await http.post(Uri.parse(
      "${Config.baseUrl}/playlists/create"
      "?token=$token"
      "&name=${Uri.encodeComponent(name)}",
    ));
  }

  Future<void> addSongToPlaylist(int playlistId) async {
    final prefs = await SharedPreferences.getInstance();
    final token = prefs.getString('token');
    final res = await http.post(Uri.parse(
      "${Config.baseUrl}/playlists/$playlistId/add"
      "?token=$token"
      "&sid=$_sid"
      "&song_name=${Uri.encodeComponent(_currentName)}",
    ));
    if (res.statusCode == 200 && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("Added to playlist")),
      );
    }
  }

  Future<void> _showPlaylistSheet() async {
    setState(() => _loadingPlaylists = true);
    _playlists = await fetchPlaylists();
    if (mounted) setState(() => _loadingPlaylists = false);
    if (!mounted) return;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF121212),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(30)),
      ),
      builder: (_) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            return Padding(
              padding: const EdgeInsets.all(20),
              child: SafeArea(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 60,
                      height: 5,
                      decoration: BoxDecoration(
                        color: Colors.white24,
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    const SizedBox(height: 25),
                    const Text(
                      "Add To Playlist",
                      style: TextStyle(
                          color: Colors.white,
                          fontSize: 22,
                          fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 25),
                    if (_loadingPlaylists)
                      const Padding(
                        padding: EdgeInsets.all(30),
                        child: CircularProgressIndicator(
                            color: Colors.white),
                      )
                    else if (_playlists.isEmpty)
                      Padding(
                        padding: const EdgeInsets.all(20),
                        child: Text(
                          "No playlists yet",
                          style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.6)),
                        ),
                      )
                    else
                      Flexible(
                        child: ListView.builder(
                          shrinkWrap: true,
                          itemCount: _playlists.length,
                          itemBuilder: (_, i) {
                            final p = _playlists[i];
                            return Container(
                              margin: const EdgeInsets.only(bottom: 10),
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.05),
                                borderRadius: BorderRadius.circular(18),
                              ),
                              child: ListTile(
                                leading: const Icon(
                                    Icons.queue_music_rounded,
                                    color: Colors.white),
                                title: Text(
                                  p.name,
                                  style: const TextStyle(
                                      color: Colors.white,
                                      fontWeight: FontWeight.w600),
                                ),
                                onTap: () async {
                                  final navigator = Navigator.of(context);
                                  await addSongToPlaylist(p.id);
                                  if (mounted) navigator.pop();
                                },
                              ),
                            );
                          },
                        ),
                      ),
                    const SizedBox(height: 15),
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.white,
                          foregroundColor: Colors.black,
                          padding:
                              const EdgeInsets.symmetric(vertical: 16),
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(18)),
                        ),
                        icon: const Icon(Icons.add_rounded),
                        label: const Text("Create Playlist",
                            style:
                                TextStyle(fontWeight: FontWeight.bold)),
                        onPressed: () async {
                          final controller = TextEditingController();
                          try {
                            await showDialog(
                              context: context,
                              builder: (dialogContext) {
                                return AlertDialog(
                                  backgroundColor:
                                      const Color(0xFF1E1E1E),
                                  shape: RoundedRectangleBorder(
                                      borderRadius:
                                          BorderRadius.circular(24)),
                                  title: const Text("New Playlist",
                                      style: TextStyle(
                                          color: Colors.white)),
                                  content: TextField(
                                    controller: controller,
                                    autofocus: true,
                                    style: const TextStyle(
                                        color: Colors.white),
                                    decoration:
                                        const InputDecoration(
                                      hintText: "Playlist name",
                                    ),
                                  ),
                                  actions: [
                                    TextButton(
                                      onPressed: () =>
                                          Navigator.pop(dialogContext),
                                      child: const Text("Cancel",
                                          style: TextStyle(
                                              color: Colors.white54)),
                                    ),
                                    TextButton(
                                      onPressed: () async {
                                        final name =
                                            controller.text.trim();
                                        if (name.isNotEmpty) {
                                          await createPlaylist(name);
                                          final updated =
                                              await fetchPlaylists();
                                          if (mounted) {
                                            setState(() =>
                                                _playlists = updated);
                                            setModalState(() {});
                                          }
                                        }
                                        if (dialogContext.mounted) {
                                          Navigator.pop(dialogContext);
                                        }
                                      },
                                      child: const Text("Create",
                                          style: TextStyle(
                                              color: Colors.white,
                                              fontWeight:
                                                  FontWeight.bold)),
                                    ),
                                  ],
                                );
                              },
                            );
                          } finally {
                            controller.dispose();
                          }
                        },
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  @override
  void dispose() {
    _positionSub?.cancel();
    _playerStateSub?.cancel();
    _artBreathCtrl.dispose();
    _playBtnCtrl.dispose();
    _lyricScrollController.dispose();
    super.dispose();
  }

  String _fmt(Duration d) {
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return "$m:$s";
  }

  Widget _buildWordLyrics() {
    return LayoutBuilder(builder: (context, constraints) {
      final words = _wordTimestamps;
      final currentIdx = _currentWordIndex;
      final List<Widget> spans = [];
      for (int i = 0; i < words.length; i++) {
        final isActive = i == currentIdx;
        final isPast = i < currentIdx;
        spans.add(
          AnimatedDefaultTextStyle(
            duration: const Duration(milliseconds: 120),
            style: TextStyle(
              fontSize: isActive ? 32 : 26,
              fontWeight:
                  isActive ? FontWeight.w900 : FontWeight.w700,
              color: isActive
                  ? Colors.white
                  : isPast
                      ? Colors.white38
                      : Colors.white24,
              height: 1.4,
            ),
            child: Text("${words[i].word} "),
          ),
        );
      }
      return SingleChildScrollView(
        controller: _lyricScrollController,
        physics: const BouncingScrollPhysics(),
        padding: EdgeInsets.symmetric(
            horizontal: 24,
            vertical: constraints.maxHeight / 3),
        child: Wrap(children: spans),
      );
    });
  }

  Widget _buildSeekBar() {
    if (_player == null) return const SizedBox();
    return StreamBuilder<Duration>(
      stream: _player!.positionStream,
      builder: (context, snapshot) {
        final pos = snapshot.data ?? Duration.zero;
        final dur = _player!.duration ?? _metadataDuration ?? Duration.zero;
        final maxMs = dur.inMilliseconds.toDouble().clamp(1.0, double.infinity);
        final displayMs = _isSeeking
            ? _seekValue
            : pos.inMilliseconds.toDouble().clamp(0.0, maxMs);

        return Column(
          children: [
            SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 3,
                thumbShape:
                    const RoundSliderThumbShape(enabledThumbRadius: 6),
                overlayShape:
                    const RoundSliderOverlayShape(overlayRadius: 14),
                activeTrackColor: Colors.white,
                inactiveTrackColor: Colors.white24,
                thumbColor: Colors.white,
                overlayColor: Colors.white24,
              ),
              child: Slider(
                min: 0,
                max: maxMs,
                value: displayMs.clamp(0.0, maxMs),
                onChangeStart: (v) {
                  setState(() {
                    _isSeeking = true;
                    _seekValue = v;
                  });
                },
                onChanged: (v) {
                  setState(() => _seekValue = v);
                },
                onChangeEnd: (v) {
                  _player!.seek(
                      Duration(milliseconds: v.toInt()));
                  setState(() => _isSeeking = false);
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    _fmt(Duration(
                        milliseconds: displayMs.toInt())),
                    style: const TextStyle(
                        color: Colors.white70, fontSize: 12),
                  ),
                  Text(
                    _fmt(dur),
                    style: const TextStyle(
                        color: Colors.white70, fontSize: 12),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildGlassBottomCard() {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 20, vertical: 25),
      height: 310,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(35),
        border:
            Border.all(color: Colors.white.withValues(alpha: 0.15)),
        boxShadow: [
          BoxShadow(
              color: Colors.black.withValues(alpha: 0.3),
              blurRadius: 20,
              offset: const Offset(0, 10)),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(35),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 30, sigmaY: 30),
          child: Container(
            color: Colors.white.withValues(alpha: 0.08),
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                RepaintBoundary(
                  child: Column(
                    children: [
                      Text(
                        _currentName,     
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                            color: Colors.white,
                            fontSize: 22,
                            fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        "Unknown Artist",
                        style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.6),
                            fontSize: 14),
                      ),
                    ],
                  ),
                ),

                _buildSeekBar(),

                RepaintBoundary(
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      IconButton(
                        icon: const Icon(Icons.skip_previous_rounded,
                            size: 40, color: Colors.white),
                        onPressed: _skipPrev,   
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(),
                      ),
                      const SizedBox(width: 30),
                      GestureDetector(
                        onTap: _togglePlay,
                        child: ScaleTransition(
                          scale: _playBtnCtrl,
                          child: Container(
                            height: 65,
                            width: 65,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: Colors.white,
                              boxShadow: [
                                BoxShadow(
                                    color: Colors.white
                                        .withValues(alpha: 0.2),
                                    blurRadius: 10),
                              ],
                            ),
                            child: AnimatedSwitcher(
                              duration:
                                  const Duration(milliseconds: 200),
                              transitionBuilder: (child, anim) =>
                                  ScaleTransition(
                                      scale: anim, child: child),
                              child: Icon(
                                _isPlaying
                                    ? Icons.pause_rounded
                                    : Icons.play_arrow_rounded,
                                key: ValueKey(_isPlaying),
                                size: 38,
                                color: Colors.black,
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 30),
                      IconButton(
                        icon: const Icon(Icons.skip_next_rounded,
                            size: 40, color: Colors.white),
                        onPressed: _skipNext,   
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(),
                      ),
                    ],
                  ),
                ),

                RepaintBoundary(
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      IconButton(
                        icon: Icon(
                          _repeatMode == RepeatModeState.one
                              ? Icons.repeat_one_rounded
                              : Icons.repeat_rounded,
                          color: _repeatMode == RepeatModeState.off
                              ? Colors.white70
                              : Colors.white,
                          size: 26,
                        ),
                        onPressed: _toggleRepeat,
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(),
                      ),
                      const SizedBox(width: 50),
                      IconButton(
                        icon: Icon(
                          _showLyrics
                              ? Icons.lyrics_rounded
                              : Icons.lyrics_outlined,
                          color: _showLyrics
                              ? Colors.white
                              : Colors.white70,
                          size: 26,
                        ),
                        onPressed: () =>
                            setState(() => _showLyrics = !_showLyrics),
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_audioReady) {
      return Scaffold(
        backgroundColor: const Color(0xFF0A0A0A),
        appBar: AppBar(
          leading: IconButton(
            icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 36),
            onPressed: () => Navigator.pop(context),
          ),
        ),
        body: const Center(
            child: CircularProgressIndicator(color: Colors.white)),
      );
    }

    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 36),
          onPressed: () => Navigator.pop(context),
        ),
        title: const Text("NOW PLAYING",
            style: TextStyle(
                fontSize: 14, letterSpacing: 2, color: Colors.white70)),
        actions: [
          IconButton(
              icon: const Icon(Icons.playlist_add_rounded,
                  size: 30, color: Colors.white),
              onPressed: _showPlaylistSheet),
          const SizedBox(width: 8),
        ],
      ),
      body: Stack(
        fit: StackFit.expand,
        children: [
          if (_pictureBytes != null)
            Image.memory(_pictureBytes!,
                fit: BoxFit.cover, gaplessPlayback: true),
          Positioned.fill(
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 45, sigmaY: 45),
              child: Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.black.withValues(alpha: 0.3),
                      Colors.black.withValues(alpha: 0.7),
                      Colors.black.withValues(alpha: 0.9),
                    ],
                  ),
                ),
              ),
            ),
          ),

          SafeArea(
            child: Column(
              children: [
                const SizedBox(height: 20),
                Expanded(
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 600),
                    switchInCurve: Curves.easeOutCubic,
                    switchOutCurve: Curves.easeOutCubic,
                    child: _showLyrics
                        ? RepaintBoundary(
                            key: const ValueKey("lyrics"),
                            child: _wordTimestamps.isNotEmpty
                                ? _buildWordLyrics()
                                : (_parsedLyrics.isNotEmpty && _lyricsText != null && _lyricsText!.contains(RegExp(r'\[\d{2}:\d{2}')))
                                    ? ListView.builder(
                                        controller: _lyricScrollController,
                                        physics:
                                            const BouncingScrollPhysics(),
                                        itemExtent: _kLyricItemHeight,
                                        padding: EdgeInsets.only(
                                          top: MediaQuery.of(context)
                                                  .size
                                                  .height /
                                              6,
                                          bottom: MediaQuery.of(context)
                                                  .size
                                                  .height /
                                              3,
                                          left: 20,
                                          right: 20,
                                        ),
                                        itemCount: _parsedLyrics.length,
                                        itemBuilder: (context, i) {
                                          final isActive =
                                              i == _currentLyricIndex;
                                          return Center(
                                            child: AnimatedDefaultTextStyle(
                                              duration: const Duration(
                                                  milliseconds: 180),
                                              style: TextStyle(
                                                color: isActive
                                                    ? Colors.white
                                                    : const Color(
                                                        0xFF888888),
                                                fontSize:
                                                    isActive ? 28 : 22,
                                                fontWeight: isActive
                                                    ? FontWeight.w800
                                                    : FontWeight.w600,
                                              ),
                                              child: Text(
                                                _parsedLyrics[i].text,
                                                textAlign: TextAlign.center,
                                                maxLines: 2,
                                                overflow:
                                                    TextOverflow.ellipsis,
                                              ),
                                            ),
                                          );
                                        },
                                      )
                                    : Center(
                                        child: Padding(
                                          padding:
                                              const EdgeInsets.symmetric(
                                                  horizontal: 28),
                                          child: Text(
                                            _lyricsText ??
                                                "No lyrics available.",
                                            textAlign: TextAlign.center,
                                            style: const TextStyle(
                                                color: Colors.white70,
                                                fontSize: 18,
                                                height: 1.6),
                                          ),
                                        ),
                                      ),
                          )
                        : Center(
                            key: ValueKey("art_$_sid"),   
                            child: ScaleTransition(
                              scale: _artScale,
                              child: Hero(
                                tag: "album_art_$_sid",   
                                child: RepaintBoundary(
                                  child: Container(
                                    width: MediaQuery.of(context).size.width *
                                        0.85,
                                    height:
                                        MediaQuery.of(context).size.width *
                                            0.85,
                                    decoration: BoxDecoration(
                                      borderRadius:
                                          BorderRadius.circular(20),
                                      boxShadow: [
                                        BoxShadow(
                                            color: Colors.black
                                                .withValues(alpha: 0.5),
                                            blurRadius: 45,
                                            spreadRadius: 2,
                                            offset:
                                                const Offset(0, 15)),
                                      ],
                                      image: _pictureBytes != null
                                          ? DecorationImage(
                                              image: MemoryImage(
                                                  _pictureBytes!),
                                              fit: BoxFit.cover)
                                          : null,
                                    ),
                                    child: _pictureBytes == null
                                        ? const Center(
                                            child: Icon(
                                                Icons.music_note,
                                                size: 80,
                                                color: Colors.white24))
                                        : null,
                                  ),
                                ),
                              ),
                            ),
                          ),
                  ),
                ),
                _buildGlassBottomCard(),
              ],
            ),
          ),
        ],
      ),
    );
  }
}