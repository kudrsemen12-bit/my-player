import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:audio_service/audio_service.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:http/http.dart' as http;
import 'yandex_core.dart';

late YandexAudioHandler audioHandler;
ui.FragmentProgram? convxShaderProgram;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.light,
  ));
  try {
    convxShaderProgram = await ui.FragmentProgram.fromAsset('shaders/convx_glass.frag');
  } catch (_) {}
  audioHandler = await AudioService.init(
    builder: () => YandexAudioHandler(),
    config: const AudioServiceConfig(
      androidNotificationChannelId: 'com.convx.music.channel.audio',
      androidNotificationChannelName: 'Convx Music',
      androidNotificationOngoing: true,
    ),
  );
  runApp(const ConvxApp());
}
class ConvxApp extends StatelessWidget {
  const ConvxApp({super.key});
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Convx Music',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: const Color(0xFF0A0A0D),
        splashColor: Colors.transparent,
        highlightColor: Colors.transparent,
      ),
      home: const ConvxShell(),
    );
  }
}

class LiquidGlassBox extends StatelessWidget {
  final Widget child;
  final double borderRadius;
  final EdgeInsetsGeometry? padding;
  final double refract;
  final double chromatic;
  final double glare;
  final Color tint;
  const LiquidGlassBox({
    super.key, required this.child, this.borderRadius = 26,
    this.padding, this.refract = 28, this.chromatic = 1.25,
    this.glare = 0.85, this.tint = const Color(0x221E1E24),
  });
  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(borderRadius),
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: 24, sigmaY: 24),
        child: Container(
          padding: padding,
          decoration: BoxDecoration(
            color: tint,
            borderRadius: BorderRadius.circular(borderRadius),
            border: Border.all(color: Colors.white.withOpacity(0.18), width: 1.0),
            gradient: LinearGradient(
              begin: Alignment.topLeft, end: Alignment.bottomRight,
              colors: [Colors.white.withOpacity(0.20), Colors.white.withOpacity(0.03), const Color(0xFF8A7CFF).withOpacity(0.10)],
            ),
          ),
          child: child,
        ),
      ),
    );
  }
}
class LiveWaveform extends StatefulWidget {
  final bool isPlaying;
  final Color color;
  const LiveWaveform({super.key, required this.isPlaying, this.color = Colors.white70});
  @override
  State<LiveWaveform> createState() => _LiveWaveformState();
}

class _LiveWaveformState extends State<LiveWaveform> with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 900))..repeat();
  @override
  void dispose() { _ctrl.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (_, __) => Row(
        mainAxisSize: MainAxisSize.min,
        children: List.generate(4, (i) {
          final v = widget.isPlaying ? (0.3 + 0.7 * ((math.sin((_ctrl.value * 2 * math.pi) + i * 1.4) + 1) / 2)) : 0.25;
          return Container(
            width: 2.5, height: 14 * v, margin: const EdgeInsets.symmetric(horizontal: 1.2),
            decoration: BoxDecoration(color: widget.color, borderRadius: BorderRadius.circular(2)),
          );
        }),
      ),
    );
  }
}

class ConvxShell extends StatefulWidget {
  const ConvxShell({super.key});
  @override
  State<ConvxShell> createState() => _ConvxShellState();
}
class _ConvxShellState extends State<ConvxShell> {
  int _tab = 0;
  String _token = '', _uid = '', _login = 'Гость';
  List<YTrack> _liked = [], _chart = [], _history = [];
  List<YArtist> _artists = [];
  List<YPlaylist> _playlists = [];
  final ValueNotifier<YTrack?> _nowTrack = ValueNotifier(null);
  bool _loading = true, _dynamicTheme = true, _autoScroll = true, _blurLyrics = true, _hqAudio = true;
  double _refract = 28, _chromatic = 1.25;
  Color _accent = const Color(0xFFB86BFF);

  @override
  void initState() {
    super.initState();
    _initData();
    audioHandler.mediaItem.listen((item) {
      if (item == null || !mounted) return;
      final t = audioHandler.currentTrack;
      if (t != null) {
        _nowTrack.value = t;
        _addToHistory(t);
        if (_dynamicTheme) _extractCoverColor(t.coverUrl);
      }
    });
  }

  Future<void> _extractCoverColor(String url) async {
    if (url.isEmpty) return;
    try {
      final res = await http.get(Uri.parse(url));
      if (res.statusCode == 200 && res.bodyBytes.isNotEmpty) {
        final h = res.bodyBytes.fold<int>(0, (p, e) => (p + e) & 0xFFFFFF);
        if (mounted) setState(() => _accent = HSLColor.fromAHSL(1, (h % 360).toDouble(), 0.55, 0.58).toColor());
      }
    } catch (_) {}
  }

  Future<void> _addToHistory(YTrack t) async {
    _history.removeWhere((e) => e.id == t.id);
    _history.insert(0, t);
    if (_history.length > 50) _history = _history.sublist(0, 50);
  }
  Future<void> _initData() async {
    final p = await SharedPreferences.getInstance();
    _token = p.getString('ym_token') ?? '';
    _uid = p.getString('ym_uid') ?? '';
    _login = p.getString('ym_login') ?? 'Гость';
    _dynamicTheme = p.getBool('dyn_theme') ?? true;
    _autoScroll = p.getBool('auto_scroll') ?? true;
    _blurLyrics = p.getBool('blur_lyrics') ?? true;
    _hqAudio = p.getBool('hq_audio') ?? true;
    if (_token.isNotEmpty) {
      final info = await YandexApi.fetchAccountInfo(_token);
      if (info['uid']!.isNotEmpty) { _uid = info['uid']!; _login = info['login']!; }
      final res = await Future.wait([
        YandexApi.fetchLikedTracks(_token, _uid),
        YandexApi.fetchChart(_token),
        YandexApi.fetchLikedArtists(_token, _uid),
        YandexApi.fetchPlaylists(_token, _uid),
      ]);
      _liked = res[0] as List<YTrack>;
      _chart = res[1] as List<YTrack>;
      _artists = res[2] as List<YArtist>;
      _playlists = res[3] as List<YPlaylist>;
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _playList(List<YTrack> list, int idx) async {
    if (list.isEmpty) return;
    _nowTrack.value = list[idx];
    await audioHandler.playQueue(list, idx, _token, hq: _hqAudio);
  }

  Future<void> _startWave([String station = 'user:onyourwave']) async {
    final tracks = await YandexApi.fetchRotorTracks(_token, station: station);
    if (tracks.isNotEmpty) _playList(tracks, 0);
  }

  void _openFullPlayer() {
    Navigator.of(context).push(PageRouteBuilder(
      opaque: false,
      transitionDuration: const Duration(milliseconds: 420),
      reverseTransitionDuration: const Duration(milliseconds: 360),
      pageBuilder: (_, anim, __) => FadeTransition(
        opacity: anim,
        child: FullPlayerScreen(
          nowTrack: _nowTrack, token: _token, uid: _uid, liked: _liked,
          accent: _accent, autoScroll: _autoScroll, blurLyrics: _blurLyrics,
          onStartWave: (t) => _startWave('track:${t.id}'),
          onToggleLike: (t) async {
            final isL = _liked.any((e) => e.id == t.id);
            await YandexApi.toggleLike(_token, _uid, t.id, !isL);
            setState(() => isL ? _liked.removeWhere((e) => e.id == t.id) : _liked.insert(0, t));
          },
        ),
      ),
    ));
  }
  @override
  Widget build(BuildContext context) {
    final bgTop = _dynamicTheme ? Color.lerp(const Color(0xFF0A0A0D), _accent, 0.22)! : const Color(0xFF0A0A0D);
    return Scaffold(
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [bgTop, const Color(0xFF0A0A0D)]),
        ),
        child: Stack(
          children: [
            IndexedStack(index: _tab, children: [_buildHome(), _buildLibrary(), _buildSettings()]),
            Positioned(
              left: 14, right: 14, bottom: MediaQuery.of(context).padding.bottom + 10,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ValueListenableBuilder<YTrack?>(
                    valueListenable: _nowTrack,
                    builder: (_, t, __) {
                      if (t == null) return const SizedBox.shrink();
                      return GestureDetector(
                        onTap: _openFullPlayer,
                        onHorizontalDragEnd: (d) {
                          if ((d.primaryVelocity ?? 0) < -200) audioHandler.skipToNext();
                          if ((d.primaryVelocity ?? 0) > 200) audioHandler.skipToPrevious();
                        },
                        child: Hero(
                          tag: 'convx_mini_player',
                          child: Material(
                            color: Colors.transparent,
                            child: LiquidGlassBox(
                              borderRadius: 24, padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                              child: Row(
                                children: [
                                  ClipRRect(borderRadius: BorderRadius.circular(10), child: Image.network(t.coverUrl, width: 42, height: 42, fit: BoxFit.cover, errorBuilder: (_, __, ___) => Container(width: 42, height: 42, color: Colors.white12))),
                                  const SizedBox(width: 10),
                                  Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                    Text(t.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                                    Text(t.artist, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white60, fontSize: 12)),
                                  ])),
                                  StreamBuilder<PlaybackState>(
                                    stream: audioHandler.playbackState,
                                    builder: (_, snap) {
                                      final playing = snap.data?.playing ?? false;
                                      return Row(children: [
                                        LiveWaveform(isPlaying: playing, color: Colors.white70),
                                        const SizedBox(width: 8),
                                        IconButton(icon: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded, size: 28), onPressed: () => playing ? audioHandler.pause() : audioHandler.play()),
                                        IconButton(icon: const Icon(Icons.fast_forward_rounded, size: 24), onPressed: () => audioHandler.skipToNext()),
                                      ]);
                                    },
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 10),
                  _buildBottomDock(),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
  Widget _buildBottomDock() {
    final items = [(Icons.home_rounded, 'Home'), (Icons.library_music_rounded, 'Library'), (Icons.settings_rounded, 'Settings')];
    return Row(
      children: [
        Expanded(
          child: LiquidGlassBox(
            borderRadius: 34, padding: const EdgeInsets.all(4),
            child: LayoutBuilder(builder: (_, c) {
              final w = c.maxWidth / 3;
              return Stack(
                children: [
                  AnimatedPositioned(
                    duration: const Duration(milliseconds: 280), curve: Curves.easeOutCubic,
                    left: _tab * w, top: 0, bottom: 0, width: w,
                    child: Container(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(30),
                        gradient: LinearGradient(colors: [Colors.white.withOpacity(0.24), _accent.withOpacity(0.25)]),
                        border: Border.all(color: Colors.white.withOpacity(0.35), width: 1.2),
                      ),
                    ),
                  ),
                  Row(children: List.generate(3, (i) => Expanded(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () { HapticFeedback.selectionClick(); setState(() => _tab = i); },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Column(mainAxisSize: MainAxisSize.min, children: [
                          Icon(items[i].$1, size: 22, color: _tab == i ? Colors.white : Colors.white54),
                          const SizedBox(height: 2),
                          Text(items[i].$2, style: TextStyle(fontSize: 10, fontWeight: _tab == i ? FontWeight.w700 : FontWeight.w500, color: _tab == i ? Colors.white : Colors.white54)),
                        ]),
                      ),
                    ),
                  ))),
                ],
              );
            }),
          ),
        ),
        const SizedBox(width: 10),
        GestureDetector(
          onTap: () => showModalBottomSheet(context: context, isScrollControlled: true, backgroundColor: Colors.transparent, builder: (_) => SearchSheet(token: _token, onPlay: (t) => _playList([t], 0))),
          child: const LiquidGlassBox(borderRadius: 34, padding: EdgeInsets.all(15), child: Icon(Icons.search_rounded, size: 24, color: Colors.white)),
        ),
      ],
    );
  }
  Widget _buildHome() {
    return ListView(
      padding: EdgeInsets.fromLTRB(16, MediaQuery.of(context).padding.top + 12, 16, 175),
      children: [
        Row(children: [
          Text('CONVX', style: TextStyle(color: _accent, fontWeight: FontWeight.w900, letterSpacing: 1.5, fontSize: 14)),
          const Spacer(),
          CircleAvatar(radius: 17, backgroundColor: _accent.withOpacity(0.25), child: Text(_login.isNotEmpty ? _login[0].toUpperCase() : 'U', style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.white))),
        ]),
        const SizedBox(height: 6),
        const Text('Listen Now', style: TextStyle(fontSize: 32, fontWeight: FontWeight.w800)),
        const SizedBox(height: 16),
        GestureDetector(
          onTap: () => _startWave(),
          child: LiquidGlassBox(
            borderRadius: 24, padding: const EdgeInsets.all(18),
            tint: _accent.withOpacity(0.22),
            child: Row(children: [
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [Icon(Icons.auto_awesome, color: _accent, size: 20), const SizedBox(width: 8), const Text('Моя волна', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800))]),
                const SizedBox(height: 4),
                const Text('Бесконечный поток под твой вкус', style: TextStyle(color: Colors.white70, fontSize: 13)),
              ])),
              Container(width: 48, height: 48, decoration: BoxDecoration(color: _accent, shape: BoxShape.circle), child: const Icon(Icons.play_arrow_rounded, color: Colors.black, size: 30)),
            ]),
          ),
        ),
        const SizedBox(height: 20),
        Row(children: [
          CircleAvatar(radius: 16, backgroundColor: _accent, child: const Icon(Icons.music_note, size: 18, color: Colors.black)),
          const SizedBox(width: 10),
          Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Your Yandex playlists', style: TextStyle(color: Colors.white54, fontSize: 11)),
            Text(_login, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
          ]),
          const Spacer(),
          GestureDetector(onTap: () => setState(() => _tab = 1), child: Text('See All', style: TextStyle(color: _accent, fontWeight: FontWeight.w600, fontSize: 13))),
        ]),
        const SizedBox(height: 12),
        SizedBox(
          height: 185,
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              _playlistCard('Liked Music', 'Auto playlist · ${_liked.length} tracks', '', Icons.thumb_up_rounded, [const Color(0xFFB36BFF), const Color(0xFFFF6BA8)], () => _playList(_liked, 0)),
              ..._playlists.map((pl) => _playlistCard(pl.title, '${pl.trackCount} tracks', pl.coverUrl, Icons.queue_music_rounded, [const Color(0xFF6B8CFF), const Color(0xFF42E695)], () async {
                final tr = await YandexApi.fetchPlaylistTracks(_token, pl.ownerUid, pl.kind);
                if (tr.isNotEmpty) _playList(tr, 0);
              })),
            ],
          ),
        ),
        const SizedBox(height: 20),
        const Text('Albums & Artists for you', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
        const SizedBox(height: 12),
        SizedBox(
          height: 165,
          child: ListView.builder(
            scrollDirection: Axis.horizontal,
            itemCount: _artists.length,
            itemBuilder: (_, i) {
              final a = _artists[i];
              return GestureDetector(
                onTap: () => _startWave('artist:${a.id}'),
                child: Container(
                  width: 125, margin: const EdgeInsets.only(right: 12),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    ClipRRect(borderRadius: BorderRadius.circular(18), child: Image.network(a.coverUrl, width: 125, height: 125, fit: BoxFit.cover, errorBuilder: (_, __, ___) => Container(width: 125, height: 125, color: Colors.white12))),
                    const SizedBox(height: 6),
                    Text(a.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                  ]),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _playlistCard(String title, String sub, String img, IconData icon, List<Color> grad, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 142, margin: const EdgeInsets.only(right: 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(20),
            child: img.isNotEmpty
                ? Image.network(img, width: 142, height: 138, fit: BoxFit.cover)
                : Container(width: 142, height: 138, decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: grad)), child: Icon(icon, size: 54, color: Colors.white)),
          ),
          const SizedBox(height: 6),
          Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
          Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white54, fontSize: 11)),
        ]),
      ),
    );
  }
  Widget _buildLibrary() {
    final tiles = [
      ('Liked', Icons.favorite_border_rounded, () => _showTrackList('Liked (${_liked.length})', _liked)),
      ('My top 50', Icons.trending_up_rounded, () => _showTrackList('My top 50', _chart)),
      ('History', Icons.history_rounded, () => _showTrackList('History', _history)),
      ('Playlists', Icons.queue_music_rounded, () => _showTrackList('Liked (${_liked.length})', _liked)),
    ];
    return ListView(
      padding: EdgeInsets.fromLTRB(16, MediaQuery.of(context).padding.top + 12, 16, 175),
      children: [
        Row(children: [
          const Text('Library', style: TextStyle(fontSize: 30, fontWeight: FontWeight.w800)),
          const Spacer(),
          IconButton(icon: Icon(Icons.sync_rounded, color: _accent), onPressed: _initData),
        ]),
        const SizedBox(height: 12),
        Row(children: ['Playlists', 'Songs', 'Albums'].map((c) => Container(
          margin: const EdgeInsets.only(right: 8), padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
          decoration: BoxDecoration(color: Colors.white.withOpacity(0.10), borderRadius: BorderRadius.circular(20)),
          child: Text(c, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
        )).toList()),
        const SizedBox(height: 18),
        GridView.count(
          shrinkWrap: true, physics: const NeverScrollableScrollPhysics(),
          crossAxisCount: 4, mainAxisSpacing: 14, crossAxisSpacing: 10, childAspectRatio: 0.78,
          children: tiles.map((t) => GestureDetector(
            onTap: t.$3,
            child: Column(children: [
              Expanded(child: LiquidGlassBox(borderRadius: 18, child: Center(child: Icon(t.$2, size: 28, color: Colors.white70)))),
              const SizedBox(height: 6),
              Text(t.$1, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
            ]),
          )).toList(),
        ),
        const SizedBox(height: 20),
        Text('Любимое (${_liked.length})', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
        const SizedBox(height: 10),
        ..._liked.take(25).toList().asMap().entries.map((e) => ListTile(
          contentPadding: EdgeInsets.zero,
          leading: ClipRRect(borderRadius: BorderRadius.circular(10), child: Image.network(e.value.coverUrl, width: 46, height: 46, fit: BoxFit.cover, errorBuilder: (_, __, ___) => Container(width: 46, height: 46, color: Colors.white12))),
          title: Text(e.value.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
          subtitle: Text(e.value.artist, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white54, fontSize: 12)),
          trailing: Icon(Icons.favorite, color: _accent, size: 20),
          onTap: () => _playList(_liked, e.key),
        )),
      ],
    );
  }

  void _showTrackList(String title, List<YTrack> items) {
    showModalBottomSheet(
      context: context, isScrollControlled: true, backgroundColor: const Color(0xFF121217),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
      builder: (_) => DraggableScrollableSheet(
        expand: false, initialChildSize: 0.85,
        builder: (_, sc) => ListView.builder(
          controller: sc, padding: const EdgeInsets.all(16), itemCount: items.length + 1,
          itemBuilder: (_, i) {
            if (i == 0) return Padding(padding: const EdgeInsets.only(bottom: 12), child: Text(title, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)));
            final t = items[i - 1];
            return ListTile(
              leading: ClipRRect(borderRadius: BorderRadius.circular(8), child: Image.network(t.coverUrl, width: 44, height: 44, fit: BoxFit.cover)),
              title: Text(t.title, maxLines: 1), subtitle: Text(t.artist, maxLines: 1, style: const TextStyle(color: Colors.white54)),
              onTap: () { Navigator.pop(context); _playList(items, i - 1); },
            );
          },
        ),
      ),
    );
  }
  Widget _buildSettings() {
    Widget row(IconData ic, Color col, String title, VoidCallback onTap, {Widget? trailing}) => ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
      leading: Container(width: 34, height: 34, decoration: BoxDecoration(color: col.withOpacity(0.22), borderRadius: BorderRadius.circular(10)), child: Icon(ic, color: col, size: 20)),
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15)),
      trailing: trailing ?? const Icon(Icons.chevron_right_rounded, color: Colors.white38),
      onTap: onTap,
    );
    Widget sec(String h, List<Widget> children) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(padding: const EdgeInsets.fromLTRB(4, 18, 0, 8), child: Text(h, style: const TextStyle(color: Colors.white54, fontSize: 12, fontWeight: FontWeight.w700, letterSpacing: 1.1))),
      LiquidGlassBox(borderRadius: 20, child: Column(children: children)),
    ]);
    return ListView(
      padding: EdgeInsets.fromLTRB(16, MediaQuery.of(context).padding.top + 12, 16, 175),
      children: [
        const Text('Settings', style: TextStyle(fontSize: 30, fontWeight: FontWeight.w800)),
        sec('GENERAL', [
          row(Icons.system_update_rounded, const Color(0xFF4BA3FF), 'System update · v10.0', () {}),
          row(Icons.palette_rounded, const Color(0xFFB86BFF), 'Dynamic Cover Theme', () => setState(() => _dynamicTheme = !_dynamicTheme), trailing: Switch(value: _dynamicTheme, activeColor: _accent, onChanged: (v) => setState(() => _dynamicTheme = v))),
          row(Icons.high_quality_rounded, const Color(0xFFFF4F79), 'High Quality (320 kbps)', () => setState(() => _hqAudio = !_hqAudio), trailing: Switch(value: _hqAudio, activeColor: _accent, onChanged: (v) => setState(() => _hqAudio = v))),
        ]),
        sec('ACCOUNT', [
          row(Icons.account_circle_rounded, const Color(0xFF34C759), 'Account · $_login', () async {
            final res = await Navigator.push<Map<String, String>>(context, MaterialPageRoute(builder: (_) => const YandexBrowserLoginPage()));
            if (res != null) { final p = await SharedPreferences.getInstance(); await p.setString('ym_token', res['token']!); _initData(); }
          }),
          row(Icons.group_rounded, const Color(0xFF5E5CE6), 'Listen Together', () {}),
        ]),
        sec('ACTIVITY', [
          row(Icons.history_rounded, const Color(0xFF32ADE6), 'History (${_history.length})', () => _showTrackList('History', _history)),
          row(Icons.bar_chart_rounded, const Color(0xFFFFCC00), 'Stats · ${_liked.length} liked', () {}),
        ]),
        sec('CONTENT', [
          row(Icons.subtitles_rounded, const Color(0xFF64D2FF), 'Auto-Scroll Lyrics', () => setState(() => _autoScroll = !_autoScroll), trailing: Switch(value: _autoScroll, activeColor: _accent, onChanged: (v) => setState(() => _autoScroll = v))),
          row(Icons.blur_on_rounded, const Color(0xFFBF5AF2), 'Blur Inactive Lines', () => setState(() => _blurLyrics = !_blurLyrics), trailing: Switch(value: _blurLyrics, activeColor: _accent, onChanged: (v) => setState(() => _blurLyrics = v))),
        ]),
      ],
    );
  }
}

class FullPlayerScreen extends StatefulWidget {
  final ValueNotifier<YTrack?> nowTrack;
  final String token, uid;
  final List<YTrack> liked;
  final Color accent;
  final bool autoScroll, blurLyrics;
  final Function(YTrack) onStartWave, onToggleLike;
  const FullPlayerScreen({super.key, required this.nowTrack, required this.token, required this.uid, required this.liked, required this.accent, required this.autoScroll, required this.blurLyrics, required this.onStartWave, required this.onToggleLike});
  @override
  State<FullPlayerScreen> createState() => _FullPlayerScreenState();
}

class _FullPlayerScreenState extends State<FullPlayerScreen> {
  bool _showLyrics = false;
  List<LyricLine> _lyrics = [];
  String _loadedTrackId = '';

  Future<void> _loadLyrics(YTrack t) async {
    if (_loadedTrackId == t.id) return;
    _loadedTrackId = t.id;
    final l = await YandexApi.fetchLyrics(widget.token, t.id);
    if (mounted) setState(() => _lyrics = l);
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<YTrack?>(
      valueListenable: widget.nowTrack,
      builder: (_, t, __) {
        if (t == null) return const SizedBox.shrink();
        _loadLyrics(t);
        final isLiked = widget.liked.any((e) => e.id == t.id);
        return Scaffold(
          backgroundColor: Color.lerp(const Color(0xFF0A0A0D), widget.accent, 0.25),
          body: SafeArea(
            child: GestureDetector(
              onVerticalDragEnd: (d) { if ((d.primaryVelocity ?? 0) > 350) Navigator.pop(context); },
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 10),
                child: Column(
                  children: [
                    Row(children: [
                      IconButton(icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 32), onPressed: () => Navigator.pop(context)),
                      const Spacer(),
                      LiquidGlassBox(borderRadius: 20, padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6), child: Row(children: [const Text('Convx ', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12)), Container(padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2), decoration: BoxDecoration(color: widget.accent, borderRadius: BorderRadius.circular(8)), child: const Text('3D', style: TextStyle(color: Colors.black, fontWeight: FontWeight.w900, fontSize: 10)))])),
                      const Spacer(),
                      IconButton(icon: Icon(_showLyrics ? Icons.album_rounded : Icons.lyrics_rounded, color: _showLyrics ? widget.accent : Colors.white), onPressed: () => setState(() => _showLyrics = !_showLyrics)),
                    ]),
                    const Spacer(),
                    Hero(
                      tag: 'convx_mini_player',
                      child: Material(
                        color: Colors.transparent,
                        child: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 280),
                          child: _showLyrics
                              ? SizedBox(
                                  key: ValueKey('lyr_${t.id}'), height: 310,
                                  child: _lyrics.isEmpty
                                      ? const Center(child: Text('Текст недоступен', style: TextStyle(color: Colors.white54)))
                                      : ListView.builder(itemCount: _lyrics.length, itemBuilder: (_, i) => Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Text(_lyrics[i].text, style: TextStyle(fontSize: 21, fontWeight: FontWeight.w800, color: i == 0 ? Colors.white : Colors.white38)))),
                                )
                              : ClipRRect(key: ValueKey('cov_${t.id}'), borderRadius: BorderRadius.circular(28), child: Image.network(t.coverUrl, width: 290, height: 290, fit: BoxFit.cover)),
                        ),
                      ),
                    ),
                    const Spacer(),
                    Row(children: [
                      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(t.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
                        Text(t.artist, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white60, fontSize: 15)),
                      ])),
                      IconButton(icon: Icon(isLiked ? Icons.favorite : Icons.favorite_border, color: isLiked ? widget.accent : Colors.white70, size: 28), onPressed: () { widget.onToggleLike(t); setState(() {}); }),
                    ]),
                    const SizedBox(height: 14),
                    StreamBuilder<Duration>(
                      stream: AudioService.position,
                      builder: (_, snap) {
                        final pos = snap.data ?? Duration.zero;
                        final maxD = (t.durationMs > 0 ? t.durationMs : 1).toDouble();
                        return Slider(
                          value: pos.inMilliseconds.clamp(0, maxD.toInt()).toDouble(), max: maxD,
                          activeColor: Colors.white, inactiveColor: Colors.white24,
                          onChanged: (v) => audioHandler.seek(Duration(milliseconds: v.toInt())),
                        );
                      },
                    ),
                    StreamBuilder<PlaybackState>(
                      stream: audioHandler.playbackState,
                      builder: (_, snap) {
                        final playing = snap.data?.playing ?? false;
                        return Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
                          IconButton(icon: const Icon(Icons.skip_previous_rounded, size: 38), onPressed: () => audioHandler.skipToPrevious()),
                          GestureDetector(
                            onTap: () => playing ? audioHandler.pause() : audioHandler.play(),
                            child: Container(width: 68, height: 68, decoration: BoxDecoration(color: widget.accent, shape: BoxShape.circle), child: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded, color: Colors.black, size: 38)),
                          ),
                          IconButton(icon: const Icon(Icons.skip_next_rounded, size: 38), onPressed: () => audioHandler.skipToNext()),
                        ]);
                      },
                    ),
cat << 'EOF' >> ~/my_player/lib/main.dart
                    const SizedBox(height: 16),
                    GestureDetector(
                      onTap: () => widget.onStartWave(t),
                      child: LiquidGlassBox(
                        borderRadius: 22, padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 18),
                        child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                          Icon(Icons.auto_awesome, color: widget.accent, size: 18),
                          const SizedBox(width: 8),
                          Flexible(child: Text('Волна по треку: ${t.title}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700))),
                        ]),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class SearchSheet extends StatefulWidget {
  final String token;
  final Function(YTrack) onPlay;
  const SearchSheet({super.key, required this.token, required this.onPlay});
  @override
  State<SearchSheet> createState() => _SearchSheetState();
}

class _SearchSheetState extends State<SearchSheet> {
  List<YTrack> _res = [];
  @override
  Widget build(BuildContext context) {
    return Container(
      height: MediaQuery.of(context).size.height * 0.85,
      padding: const EdgeInsets.all(16),
      decoration: const BoxDecoration(color: Color(0xFF121217), borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
      child: Column(children: [
        TextField(
          autofocus: true,
          decoration: InputDecoration(hintText: 'Поиск треков и артистов...', prefixIcon: const Icon(Icons.search), filled: true, fillColor: Colors.white10, border: OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: BorderSide.none)),
          onSubmitted: (q) async { final r = await YandexApi.searchTracks(widget.token, q); if (mounted) setState(() => _res = r); },
        ),
        const SizedBox(height: 12),
        Expanded(child: ListView.builder(itemCount: _res.length, itemBuilder: (_, i) => ListTile(
          leading: ClipRRect(borderRadius: BorderRadius.circular(8), child: Image.network(_res[i].coverUrl, width: 44, height: 44, fit: BoxFit.cover)),
          title: Text(_res[i].title, maxLines: 1), subtitle: Text(_res[i].artist, maxLines: 1),
          onTap: () { Navigator.pop(context); widget.onPlay(_res[i]); },
        ))),
      ]),
    );
  }
}
