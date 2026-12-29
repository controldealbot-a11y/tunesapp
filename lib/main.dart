import 'dart:convert';
import 'dart:math';
import 'dart:ui';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_background/just_audio_background.dart';
import 'package:shared_preferences/shared_preferences.dart';

final player = AudioPlayer();
late SharedPreferences prefs;
const accent = Color(0xFFFF6B4A);

Future<void> main() async {
  await JustAudioBackground.init(
      androidNotificationChannelId: 'app.tunes.audio',
      androidNotificationChannelName: 'Playback');
  prefs = await SharedPreferences.getInstance();
  runApp(MaterialApp(
    title: 'Tunes',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(colorSchemeSeed: accent, brightness: Brightness.dark),
    home: prefs.containsKey('token') ? const Home() : const Login(),
  ));
}

Uri api(String method, [Map<String, String> q = const {}]) =>
    Uri.parse('${prefs.getString('url')}/rest/$method').replace(queryParameters: {
      'u': prefs.getString('user'),
      't': prefs.getString('token'),
      's': prefs.getString('salt'),
      'v': '1.16.1',
      'c': 'tunes',
      'f': 'json',
      ...q,
    });

Future<Map> call(String method, [Map<String, String> q = const {}]) async {
  final res = await http.get(api(method, q)).timeout(const Duration(seconds: 15));
  final body = jsonDecode(utf8.decode(res.bodyBytes))['subsonic-response'] as Map;
  if (body['status'] != 'ok') throw Exception(body['error']['message']);
  return body;
}

Widget art(Uri? uri, double size) => ClipRRect(
      borderRadius: BorderRadius.circular(size / 12),
      child: Image.network('$uri',
          width: size, height: size, fit: BoxFit.cover,
          errorBuilder: (_, __, ___) => Container(
              width: size, height: size, color: Colors.white12,
              child: const Icon(Icons.music_note))),
    );

Uri cover(Map s) => api('getCoverArt', {'id': '${s['coverArt'] ?? s['id']}', 'size': '500'});

Future<void> play(List songs, int index) async {
  await player.setAudioSource(
      ConcatenatingAudioSource(children: [
        for (final s in songs)
          AudioSource.uri(api('stream', {'id': '${s['id']}'}),
              tag: MediaItem(id: '${s['id']}', title: s['title'], artist: s['artist'], artUri: cover(s)))
      ]),
      initialIndex: index);
  player.play();
}

/// Rebuilds when the song or play state changes.
Widget live(Widget Function(MediaItem? item) build) => StreamBuilder(
    stream: player.playerStateStream,
    builder: (_, __) => StreamBuilder(
        stream: player.sequenceStateStream,
        builder: (_, __) => build(player.sequenceState?.currentSource?.tag as MediaItem?)));

class Login extends StatefulWidget {
  const Login({super.key});
  @override
  State<Login> createState() => _LoginState();
}

class _LoginState extends State<Login> {
  final url = TextEditingController(text: 'https://');
  final user = TextEditingController();
  final pass = TextEditingController();
  String error = '';

  Future<void> signIn() async {
    final salt = Random.secure().nextInt(1000000000).toRadixString(16);
    await prefs.setString('url', url.text.trim().replaceAll(RegExp(r'/+$'), ''));
    await prefs.setString('user', user.text.trim());
    await prefs.setString('salt', salt);
    await prefs.setString('token', '${md5.convert(utf8.encode('${pass.text}$salt'))}');
    try {
      await call('ping');
      if (mounted) {
        Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => const Home()));
      }
    } catch (e) {
      await prefs.remove('token');
      if (mounted) setState(() => error = 'Could not sign in. $e');
    }
  }

  Widget field(TextEditingController c, String label, [bool hide = false]) => TextField(
      controller: c, obscureText: hide, autocorrect: false,
      decoration: InputDecoration(labelText: label));

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Center(
          child: ListView(shrinkWrap: true, padding: const EdgeInsets.all(28), children: [
            const Text('Tunes', style: TextStyle(fontSize: 48, fontWeight: FontWeight.w900)),
            field(url, 'Server address'),
            field(user, 'Username'),
            field(pass, 'Password', true),
            const SizedBox(height: 24),
            FilledButton(onPressed: signIn, child: const Text('Sign in')),
            Text(error),
          ]),
        ),
      );
}

class Home extends StatefulWidget {
  const Home({super.key});
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  List songs = [];
  String message = 'Loading songs';

  @override
  void initState() {
    super.initState();
    load('');
  }

  Future<void> load(String query) async {
    try {
      final r = await call('search3',
          {'query': query, 'songCount': '500', 'albumCount': '0', 'artistCount': '0'});
      if (!mounted) return;
      setState(() {
        songs = r['searchResult3']?['song'] ?? [];
        message = songs.isEmpty ? 'No songs found' : '';
      });
    } catch (e) {
      if (mounted) setState(() => message = 'Could not load songs. $e');
    }
  }

  Widget row(int i) => TweenAnimationBuilder<double>(
        key: ValueKey(songs[i]['id']),
        tween: Tween(begin: 0, end: 1),
        duration: Duration(milliseconds: 250 + min(i, 10) * 60),
        curve: Curves.easeOutCubic,
        builder: (_, v, child) => Opacity(
            opacity: v, child: Transform.translate(offset: Offset(0, 30 * (1 - v)), child: child)),
        child: live((item) {
          final current = item?.id == '${songs[i]['id']}';
          return ListTile(
            leading: art(cover(songs[i]), 52),
            title: Text(songs[i]['title'],
                maxLines: 1, style: TextStyle(color: current ? accent : null)),
            subtitle: Text(songs[i]['artist'] ?? '', maxLines: 1),
            trailing: current ? Bars(playing: player.playing) : null,
            onTap: () => play(songs, i),
          );
        }),
      );

  @override
  Widget build(BuildContext context) => Scaffold(
        body: SafeArea(
          child: CustomScrollView(slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: TextField(
                    onSubmitted: load,
                    decoration: InputDecoration(
                        hintText: 'What do you want to hear?',
                        prefixIcon: const Icon(Icons.search),
                        filled: true,
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(30)))),
              ),
            ),
            if (message.isNotEmpty)
              SliverToBoxAdapter(child: Center(child: Text(message)))
            else ...[
              SliverToBoxAdapter(
                child: SizedBox(
                  height: 170,
                  child: ListView.builder(
                    scrollDirection: Axis.horizontal,
                    itemCount: min(songs.length, 12),
                    itemBuilder: (_, i) => Padding(
                      padding: const EdgeInsets.only(left: 16),
                      child: GestureDetector(
                        onTap: () => play(songs, i),
                        child: Column(children: [
                          art(cover(songs[i]), 140),
                          SizedBox(width: 140, child: Text(songs[i]['title'], maxLines: 1)),
                        ]),
                      ),
                    ),
                  ),
                ),
              ),
              SliverList.builder(itemCount: songs.length, itemBuilder: (_, i) => row(i)),
            ],
          ]),
        ),
        bottomNavigationBar: live((item) => AnimatedSize(
              duration: const Duration(milliseconds: 300),
              child: item == null
                  ? const SizedBox.shrink()
                  : SafeArea(
                      child: ListTile(
                        tileColor: Colors.white10,
                        leading: Hero(tag: 'art', child: art(item.artUri, 48)),
                        title: Text(item.title, maxLines: 1),
                        subtitle: Text(item.artist ?? '', maxLines: 1),
                        trailing: const PlayButton(size: 30),
                        onTap: () => Navigator.push(
                            context,
                            PageRouteBuilder(
                                transitionDuration: const Duration(milliseconds: 450),
                                pageBuilder: (_, __, ___) => const NowPlaying(),
                                transitionsBuilder: (_, a, __, child) => SlideTransition(
                                    position: Tween(begin: const Offset(0, 1), end: Offset.zero)
                                        .animate(CurvedAnimation(parent: a, curve: Curves.easeOutCubic)),
                                    child: child))),
                      ),
                    ),
            )),
      );
}

class PlayButton extends StatelessWidget {
  const PlayButton({super.key, required this.size});
  final double size;
  @override
  Widget build(BuildContext context) => live((_) => IconButton.filled(
        iconSize: size,
        onPressed: () => player.playing ? player.pause() : player.play(),
        icon: AnimatedSwitcher(
          duration: const Duration(milliseconds: 250),
          transitionBuilder: (c, a) => ScaleTransition(scale: a, child: c),
          child: Icon(player.playing ? Icons.pause : Icons.play_arrow,
              key: ValueKey(player.playing)),
        ),
      ));
}

class NowPlaying extends StatelessWidget {
  const NowPlaying({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
        body: live((item) {
          if (item == null) return const SizedBox.shrink();
          final size = min(MediaQuery.sizeOf(context).width - 64, 340.0);
          return Stack(fit: StackFit.expand, children: [
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 700),
              child: ImageFiltered(
                key: ValueKey(item.id),
                imageFilter: ImageFilter.blur(sigmaX: 60, sigmaY: 60),
                child: Image.network('${item.artUri}',
                    width: double.infinity, height: double.infinity, fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => const SizedBox.expand()),
              ),
            ),
            const ColoredBox(color: Colors.black54),
            SafeArea(
              child: SingleChildScrollView(
                child: Column(children: [
                  Align(
                      alignment: Alignment.centerLeft,
                      child: IconButton(
                          icon: const Icon(Icons.keyboard_arrow_down, size: 32),
                          onPressed: () => Navigator.pop(context))),
                  AnimatedScale(
                    scale: player.playing ? 1 : 0.82,
                    duration: const Duration(milliseconds: 500),
                    curve: Curves.easeOutBack,
                    child: Hero(tag: 'art', child: art(item.artUri, size)),
                  ),
                  const SizedBox(height: 24),
                  Text(item.title,
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 24, fontWeight: FontWeight.bold)),
                  Text(item.artist ?? ''),
                  StreamBuilder(
                      stream: player.positionStream,
                      builder: (_, __) {
                        final total = player.duration?.inMilliseconds.toDouble() ?? 0;
                        return Slider(
                            max: total,
                            value: player.position.inMilliseconds.toDouble().clamp(0, total),
                            onChanged: (v) => player.seek(Duration(milliseconds: v.round())));
                      }),
                  StatefulBuilder(
                    builder: (_, refresh) => Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
                      IconButton(
                          icon: const Icon(Icons.shuffle),
                          color: player.shuffleModeEnabled ? accent : null,
                          onPressed: () async {
                            await player.setShuffleModeEnabled(!player.shuffleModeEnabled);
                            refresh(() {});
                          }),
                      IconButton(icon: const Icon(Icons.skip_previous, size: 36), onPressed: player.seekToPrevious),
                      const PlayButton(size: 44),
                      IconButton(icon: const Icon(Icons.skip_next, size: 36), onPressed: player.seekToNext),
                      IconButton(
                          icon: const Icon(Icons.repeat),
                          color: player.loopMode == LoopMode.all ? accent : null,
                          onPressed: () async {
                            await player.setLoopMode(
                                player.loopMode == LoopMode.all ? LoopMode.off : LoopMode.all);
                            refresh(() {});
                          }),
                    ]),
                  ),
                ]),
              ),
            ),
          ]);
        }),
      );
}

/// Animated equalizer beside the current song.
class Bars extends StatefulWidget {
  const Bars({super.key, required this.playing});
  final bool playing;
  @override
  State<Bars> createState() => _BarsState();
}

class _BarsState extends State<Bars> with SingleTickerProviderStateMixin {
  late final c = AnimationController(vsync: this, duration: const Duration(milliseconds: 900));

  @override
  Widget build(BuildContext context) {
    widget.playing ? c.repeat() : c.stop();
    return AnimatedBuilder(
      animation: c,
      builder: (_, __) => Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.end, children: [
        for (var i = 0; i < 3; i++)
          Container(
              width: 4,
              height: 6 + 14 * sin((c.value + i / 3) * pi).abs(),
              margin: const EdgeInsets.only(left: 2),
              color: accent),
      ]),
    );
  }

  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }
}
