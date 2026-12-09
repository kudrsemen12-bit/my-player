import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:audio_service/audio_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'yandex_core.dart';

late AudioHandler _audioHandler;
ui.FragmentProgram? _convxProgram;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try { _convxProgram = await ui.FragmentProgram.fromAsset('shaders/convx_glass.frag'); } catch (_) {}
  _audioHandler = await AudioService.init(
    builder: () => YandexAudioHandler(),
    config: const AudioServiceConfig(
      androidNotificationChannelId: 'com.liquidglass.ymusic.channel',
      androidNotificationChannelName: 'Convx Music',
      androidNotificationOngoing: true,
    ),
  );
  runApp(const ConvxApp());
}

class GlassTheme {
  final String name;
  final Color accent;
  final List<Color> bg;
  const GlassTheme(this.name, this.accent, this.bg);
}

const kThemes = [
  GlassTheme("Dynamic Cover", Color(0xFF64D2FF), [Color(0xFF07090E), Color(0xFF0E1D30), Color(0xFF06080C)]),
  GlassTheme("Яндекс Золото", Color(0xFFFFCC00), [Color(0xFF0A0A0E), Color(0xFF2B1E05), Color(0xFF0B0D14)]),
  GlassTheme("iOS Океан", Color(0xFF0A84FF), [Color(0xFF040812), Color(0xFF092340), Color(0xFF050E1A)]),
  GlassTheme("Аметист", Color(0xFFBF5AF2), [Color(0xFF0B0614), Color(0xFF260D42), Color(0xFF0A0714)]),
  GlassTheme("Неон", Color(0xFFFF2D55), [Color(0xFF0B0510), Color(0xFF330824), Color(0xFF0C081A)]),
];

class ConvxApp extends StatelessWidget {
  const ConvxApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(debugShowCheckedModeBanner: false, theme: ThemeData.dark(useMaterial3: true), home: const ConvxHome());
}

class ConvxHome extends StatefulWidget {
  const ConvxHome({super.key});
  @override
  State<ConvxHome> createState() => _ConvxHomeState();
}

class _ConvxHomeState extends State<ConvxHome> {
  final _searchCtrl = TextEditingController();
  final _setSearchCtrl = TextEditingController();
  int _tab = 0, _themeIdx = 0, _playerStyle = 0, _lyricsOffsetMs = 0;
  double _blur = 16, _opacity = 0.08, _radius = 26, _glare = 0.65;
  double _refractAmount = 28, _refractHeight = 24, _chromatic = 1.25, _depth3d = 1.1, _dockDragX = -1.0;
  bool _dockDragging = false, _loading = false, _loggedIn = false, _hq = true, _autoScrollLyrics = true, _blurInactiveLyrics = true, _dynamicColor = true;
  String _waveMood = 'all', _waveDiv = 'default', _waveLang = 'any', _setQuery = '';
  Color? _coverAccent;
  List<YTrack> _favs = [], _searchRes = [], _topChart = [];
  List<YArtist> _artists = [];
  List<LyricLine> _lyrics = [];
  YTrack? _current;

  GlassTheme get _baseTh => kThemes[_themeIdx];
  Color get _accent => (_dynamicColor && _coverAccent != null) ? _coverAccent! : _baseTh.accent;
  List<Color> get _bg => (_dynamicColor && _coverAccent != null)
      ? [Color.lerp(const Color(0xFF06070A), _coverAccent!, 0.16)!, Color.lerp(const Color(0xFF0D1017), _coverAccent!, 0.30)!, const Color(0xFF07080C)]
      : _baseTh.bg;

  @override
  void initState() {
    super.initState();
    _initSession();
    _audioHandler.mediaItem.listen((m) async {
      if (m != null && mounted) {
        final art = m.artUri.toString();
        setState(() { _current = YTrack(id: m.id, albumId: '', title: m.title, artist: m.artist ?? '', thumb: art, durationMs: m.duration?.inMilliseconds ?? 0); _lyrics = []; });
        if (_dynamicColor) extractDominantColor(art).then((c) { if (c != null && mounted && _current?.id == m.id) setState(() => _coverAccent = c); });
        final lyr = await YandexApi.getLyrics(m.id);
        if (mounted && _current?.id == m.id) setState(() => _lyrics = lyr);
      }
    });
  }

  Future<void> _initSession() async {
    final p = await SharedPreferences.getInstance();
    setState(() {
      _themeIdx = p.getInt('th') ?? 0; _playerStyle = p.getInt('pstyle') ?? 0; _lyricsOffsetMs = p.getInt('loff') ?? 0;
      _blur = p.getDouble('blur') ?? 16; _opacity = p.getDouble('op') ?? 0.08; _radius = p.getDouble('rad') ?? 26;
      _glare = p.getDouble('glare') ?? 0.65; _refractAmount = p.getDouble('ramt') ?? 28; _refractHeight = p.getDouble('rhgt') ?? 24;
      _chromatic = p.getDouble('chr') ?? 1.25; _depth3d = p.getDouble('d3d') ?? 1.1; _hq = p.getBool('hq') ?? true;
      _autoScrollLyrics = p.getBool('aslyr') ?? true; _blurInactiveLyrics = p.getBool('blyr') ?? true; _dynamicColor = p.getBool('dyn') ?? true;
      YandexApi.highQuality = _hq;
    });
    final savedToken = p.getString('ym_token') ?? '';
    if (savedToken.isNotEmpty) {
      if (await YandexApi.initAccount(savedToken)) {
        setState(() { _loggedIn = true; _loading = true; });
        final res = await Future.wait([YandexApi.getAllLikes(), YandexApi.getFavArtists(), YandexApi.getTopChart()]);
        if (mounted) setState(() { _favs = res[0] as List<YTrack>; _artists = res[1] as List<YArtist>; _topChart = res[2] as List<YTrack>; _loading = false; });
      }
    }
  }

  Future<void> _saveUi() async {
    final p = await SharedPreferences.getInstance();
    await p.setInt('th', _themeIdx); await p.setInt('pstyle', _playerStyle); await p.setInt('loff', _lyricsOffsetMs);
    await p.setDouble('blur', _blur); await p.setDouble('op', _opacity); await p.setDouble('rad', _radius);
    await p.setDouble('glare', _glare); await p.setDouble('ramt', _refractAmount); await p.setDouble('rhgt', _refractHeight);
    await p.setDouble('chr', _chromatic); await p.setDouble('d3d', _depth3d); await p.setBool('hq', _hq);
    await p.setBool('aslyr', _autoScrollLyrics); await p.setBool('blyr', _blurInactiveLyrics); await p.setBool('dyn', _dynamicColor);
    YandexApi.highQuality = _hq;
  }

  Future<void> _loginWithBrowser() async {
    const authUrl = 'https://oauth.yandex.ru/authorize?response_type=token&client_id=23cabbbdc6cd418abb4b39c32c41195d';
    final token = await Navigator.push<String>(context, MaterialPageRoute(builder: (_) => const YandexBrowserLoginPage(authUrl: authUrl)));
    if (token != null && token.isNotEmpty) {
      final p = await SharedPreferences.getInstance();
      await p.setString('ym_token', token);
      await _initSession();
      if (mounted) setState(() => _tab = 0);
    }
  }

  Future<void> _toggleFav(YTrack t) async {
    final exists = _favs.any((x) => x.id == t.id);
    setState(() { if (exists) { _favs.removeWhere((x) => x.id == t.id); } else { _favs.insert(0, t); } });
    await YandexApi.toggleLike(t, !exists);
  }

  Future<void> _playWave([String station = 'user:onyourwave']) async {
    if (!_loggedIn) { _loginWithBrowser(); return; }
    setState(() => _loading = true);
    if (station == 'user:onyourwave') await YandexApi.setWaveSettings(mood: _waveMood, diversity: _waveDiv, language: _waveLang);
    final wave = await YandexApi.getWave(station: station, lastId: _current?.id);
    setState(() { _searchRes = wave; _loading = false; });
    if (wave.isNotEmpty) (_audioHandler as YandexAudioHandler).playTrack(wave[0], newQueue: wave, index: 0);
  }

  Future<void> _doSearch(String q) async {
    if (!_loggedIn) { _loginWithBrowser(); return; }
    if (q.trim().isEmpty) return;
    setState(() => _loading = true);
    final res = await YandexApi.search(q);
    setState(() { _searchRes = res; _loading = false; });
  }

  String _fmtDur(Duration d) => '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';

  Widget glassCard({required Widget child, double? r, EdgeInsets? pad, VoidCallback? onTap, double mult = 1.0}) {
    final rad = r ?? _radius;
    return RepaintBoundary(
      child: GestureDetector(
        onTap: onTap,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(rad),
          child: LayoutBuilder(builder: (_, box) {
            ui.ImageFilter filter = ui.ImageFilter.blur(sigmaX: _blur, sigmaY: _blur);
            if (_convxProgram != null && ui.ImageFilter.isShaderFilterSupported && box.maxWidth.isFinite && box.maxHeight.isFinite) {
              final sh = _convxProgram!.fragmentShader();
              sh.setFloat(0, box.maxWidth); sh.setFloat(1, box.maxHeight); sh.setFloat(2, 0.0); sh.setFloat(3, 0.0);
              sh.setFloat(4, _refractAmount * mult); sh.setFloat(5, _refractHeight * mult); sh.setFloat(6, _chromatic * mult);
              sh.setFloat(7, _depth3d * mult); sh.setFloat(8, _glare); sh.setFloat(9, rad);
              sh.setFloat(10, _accent.r); sh.setFloat(11, _accent.g); sh.setFloat(12, _accent.b); sh.setFloat(13, _opacity);
              filter = ui.ImageFilter.compose(outer: ui.ImageFilter.shader(sh), inner: filter);
            }
            return BackdropFilter(
              filter: filter,
              child: Container(padding: pad ?? const EdgeInsets.all(14), decoration: BoxDecoration(borderRadius: BorderRadius.circular(rad), color: Colors.white.withOpacity(0.04)), child: child),
            );
          }),
        ),
      ),
    );
  }
  void _openSearchSheet() {
    showModalBottomSheet(
      context: context, isScrollControlled: true, backgroundColor: Colors.transparent,
      builder: (_) => StatefulBuilder(
        builder: (ctx, setM) => Container(
          height: MediaQuery.of(context).size.height * 0.85, padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(gradient: LinearGradient(colors: _bg), borderRadius: const BorderRadius.vertical(top: Radius.circular(32))),
          child: Column(children: [
            glassCard(r: 22, pad: const EdgeInsets.symmetric(horizontal: 14, vertical: 2), child: TextField(controller: _searchCtrl, autofocus: true, decoration: const InputDecoration(hintText: "Треки, артисты, альбомы...", border: InputBorder.none, icon: Icon(Icons.search_rounded)), onSubmitted: (v) async { await _doSearch(v); setM(() {}); })),
            const SizedBox(height: 14),
            Expanded(child: ListView.builder(physics: const BouncingScrollPhysics(), itemCount: _searchRes.length, itemBuilder: (_, i) => _trackRow(_searchRes[i], _searchRes, i))),
          ]),
        ),
      ),
    );
  }

  void _openFullPlayer() {
    if (_current == null) return;
    final p = (_audioHandler as YandexAudioHandler).player;
    final lyrCtrl = ScrollController();
    bool showLyrics = false;
    double? dragRatio;
    int lastIdx = -1;

    showModalBottomSheet(
      context: context, isScrollControlled: true, backgroundColor: Colors.transparent,
      builder: (_) => StatefulBuilder(
        builder: (ctx, setM) => Container(
          height: MediaQuery.of(context).size.height * 0.95,
          decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: _bg), borderRadius: const BorderRadius.vertical(top: Radius.circular(36))),
          child: Stack(children: [
            Positioned.fill(child: Opacity(opacity: 0.28, child: ClipRRect(borderRadius: const BorderRadius.vertical(top: Radius.circular(36)), child: Image.network(_current!.thumb, fit: BoxFit.cover)))),
            Positioned.fill(child: BackdropFilter(filter: ui.ImageFilter.blur(sigmaX: 50, sigmaY: 50), child: Container(color: Colors.black.withOpacity(0.30)))),
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 16, 22, 24),
              child: Column(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                  IconButton(icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 32), onPressed: () => Navigator.pop(ctx)),
                  Row(children: [_pill("Convx", 0, _playerStyle, (v) { setState(() => _playerStyle = v); _saveUi(); setM(() {}); }), const SizedBox(width: 6), _pill("3D", 1, _playerStyle, (v) { setState(() => _playerStyle = v); _saveUi(); setM(() {}); })]),
                  IconButton(icon: Icon(Icons.lyrics_rounded, color: showLyrics ? _accent : Colors.white), onPressed: () { lastIdx = -1; setM(() => showLyrics = !showLyrics); }),
                ]),
                if (showLyrics)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      child: _lyrics.isEmpty
                          ? const Center(child: Text("Текст для этого трека не найден", style: TextStyle(color: Colors.white70)))
                          : StreamBuilder<Duration>(
                              stream: p.positionStream,
                              builder: (_, snap) {
                                final pos = (snap.data ?? Duration.zero) + Duration(milliseconds: _lyricsOffsetMs);
                                final tot = p.duration ?? Duration(milliseconds: _current!.durationMs);
                                final hasTimed = _lyrics.any((e) => e.time > Duration.zero);
                                int activeIdx = 0;
                                if (hasTimed) { for (int i = 0; i < _lyrics.length; i++) { if (_lyrics[i].time <= pos) activeIdx = i; } }
                                else if (tot.inMilliseconds > 0) { activeIdx = ((pos.inMilliseconds / tot.inMilliseconds) * _lyrics.length).floor().clamp(0, _lyrics.length - 1); }
                                if (_autoScrollLyrics && activeIdx != lastIdx && lyrCtrl.hasClients) {
                                  lastIdx = activeIdx;
                                  lyrCtrl.animateTo((activeIdx * 56.0 - 120.0).clamp(0.0, lyrCtrl.position.maxScrollExtent), duration: const Duration(milliseconds: 350), curve: Curves.easeOutCubic);
                                }
                                return ShaderMask(
                                  shaderCallback: (rect) => const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Colors.transparent, Colors.white, Colors.white, Colors.transparent], stops: [0.0, 0.14, 0.86, 1.0]).createShader(rect),
                                  blendMode: BlendMode.dstIn,
                                  child: ListView.builder(
                                    controller: lyrCtrl, padding: const EdgeInsets.symmetric(vertical: 90), itemCount: _lyrics.length,
                                    itemBuilder: (_, i) {
                                      final act = i == activeIdx;
                                      final blurVal = (_blurInactiveLyrics && !act) ? ((i - activeIdx).abs() * 1.1).clamp(0.5, 3.2) : 0.0;
                                      return GestureDetector(
                                        onTap: () { if (_lyrics[i].time > Duration.zero) p.seek(_lyrics[i].time); },
                                        child: Container(height: 56, alignment: Alignment.centerLeft, child: ImageFiltered(imageFilter: ui.ImageFilter.blur(sigmaX: blurVal, sigmaY: blurVal), child: AnimatedDefaultTextStyle(duration: const Duration(milliseconds: 220), style: TextStyle(fontSize: act ? 22 : 17, fontWeight: act ? FontWeight.bold : FontWeight.w500, color: act ? Colors.white : Colors.white.withOpacity(0.38)), child: Text(_lyrics[i].text, maxLines: 2, overflow: TextOverflow.ellipsis)))),
                                      );
                                    },
                                  ),
                                );
                              },
                            ),
                    ),
                  )
                else
                  Transform(
                    alignment: Alignment.center,
                    transform: _playerStyle == 1 ? (Matrix4.identity()..setEntry(3, 2, 0.001)..rotateX(-0.07)..rotateY(0.07)) : Matrix4.identity(),
                    child: Container(
                      decoration: BoxDecoration(borderRadius: BorderRadius.circular(_radius + 6), boxShadow: [BoxShadow(color: _accent.withOpacity(0.45), blurRadius: 42, spreadRadius: -4, offset: const Offset(0, 14)), BoxShadow(color: Colors.black.withOpacity(0.55), blurRadius: 28, offset: const Offset(0, 16))]),
                      child: ClipRRect(borderRadius: BorderRadius.circular(_radius + 6), child: Image.network(_current!.thumb, width: 275, height: 275, fit: BoxFit.cover)),
                    ),
                  ),
                Row(children: [
                  Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(_current!.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold)), Text(_current!.artist, maxLines: 1, style: const TextStyle(fontSize: 15, color: Colors.white70))])),
                  IconButton(icon: Icon(_favs.any((x) => x.id == _current!.id) ? Icons.favorite_rounded : Icons.favorite_border_rounded, color: _accent, size: 30), onPressed: () { _toggleFav(_current!); setM(() {}); }),
                ]),
                StreamBuilder<Duration>(
                  stream: p.positionStream,
                  builder: (_, snap) {
                    final pos = snap.data ?? Duration.zero;
                    final tot = p.duration ?? Duration(milliseconds: _current!.durationMs);
                    final maxMs = tot.inMilliseconds > 0 ? tot.inMilliseconds.toDouble() : 1.0;
                    final ratio = (dragRatio ?? (pos.inMilliseconds / maxMs)).clamp(0.0, 1.0);
                    return Column(children: [
                      LayoutBuilder(builder: (_, box) {
                        final w = box.maxWidth;
                        return GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onHorizontalDragUpdate: (d) => setM(() => dragRatio = (d.localPosition.dx / w).clamp(0.0, 1.0)),
                          onHorizontalDragEnd: (_) { if (dragRatio != null) p.seek(Duration(milliseconds: (dragRatio! * maxMs).toInt())); setM(() => dragRatio = null); },
                          onTapDown: (d) => p.seek(Duration(milliseconds: ((d.localPosition.dx / w).clamp(0.0, 1.0) * maxMs).toInt())),
                          child: SizedBox(height: 34, child: Stack(alignment: Alignment.centerLeft, children: [
                            Container(height: 10, decoration: BoxDecoration(borderRadius: BorderRadius.circular(8), color: Colors.white.withOpacity(0.14))),
                            Container(width: (w * ratio).clamp(10.0, w), height: 10, decoration: BoxDecoration(borderRadius: BorderRadius.circular(8), gradient: LinearGradient(colors: [Colors.white.withOpacity(0.8), _accent]), boxShadow: [BoxShadow(color: _accent.withOpacity(0.6), blurRadius: 12)])),
                            Positioned(left: (w * ratio - 11).clamp(0.0, w - 22), child: Container(width: 22, height: 22, decoration: BoxDecoration(shape: BoxShape.circle, color: Colors.white, boxShadow: [BoxShadow(color: _accent.withOpacity(0.8), blurRadius: 14)]))),
                          ])),
                        );
cat << 'EOF' >> lib/main.dart
                            Positioned(left: (w * ratio - 11).clamp(0.0, w - 22), child: Container(width: 22, height: 22, decoration: BoxDecoration(shape: BoxShape.circle, color: Colors.white, boxShadow: [BoxShadow(color: _accent.withOpacity(0.8), blurRadius: 14)]))),
                          ])),
                        );
                      }),
                      Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [Text(_fmtDur(Duration(milliseconds: (ratio * maxMs).toInt())), style: const TextStyle(fontSize: 12, color: Colors.white70)), Text(_fmtDur(tot), style: const TextStyle(fontSize: 12, color: Colors.white70))]),
                    ]);
                  },
                ),
                StreamBuilder<PlaybackState>(
                  stream: _audioHandler.playbackState,
                  builder: (_, snap) {
                    final playing = snap.data?.playing ?? false;
                    return Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
                      IconButton(icon: const Icon(Icons.skip_previous_rounded, size: 42), onPressed: _audioHandler.skipToPrevious),
                      CircleAvatar(radius: 36, backgroundColor: _accent, child: IconButton(icon: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded, color: Colors.black, size: 40), onPressed: playing ? _audioHandler.pause : _audioHandler.play)),
                      IconButton(icon: const Icon(Icons.skip_next_rounded, size: 42), onPressed: _audioHandler.skipToNext),
                    ]);
                  },
                ),
                glassCard(onTap: () { Navigator.pop(ctx); _playWave('track:${_current!.id}'); }, child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [Icon(Icons.auto_awesome, color: _accent), const SizedBox(width: 8), Flexible(child: Text("Волна по треку: ${_current!.title}", maxLines: 1, overflow: TextOverflow.ellipsis))])),
              ]),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _pill(String lbl, int val, int cur, ValueChanged<int> onTap) {
    final sel = val == cur;
    return GestureDetector(onTap: () => onTap(val), child: Container(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5), decoration: BoxDecoration(color: sel ? _accent : Colors.white12, borderRadius: BorderRadius.circular(14)), child: Text(lbl, style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: sel ? Colors.black : Colors.white))));
  }
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: AnimatedContainer(
        duration: const Duration(milliseconds: 600),
        decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: _bg)),
        child: Stack(children: [
          Positioned(top: 60, left: -50, child: Container(width: 260, height: 260, decoration: BoxDecoration(shape: BoxShape.circle, color: _accent.withOpacity(0.18)))),
          Positioned(bottom: 140, right: -60, child: Container(width: 280, height: 280, decoration: BoxDecoration(shape: BoxShape.circle, color: _accent.withOpacity(0.15)))),
          SafeArea(child: Stack(children: [
            Padding(padding: const EdgeInsets.fromLTRB(16, 12, 16, 155), child: _tab == 0 ? _buildHome() : (_tab == 1 ? _buildFavs() : _buildSettings())),
            Positioned(left: 16, right: 16, bottom: 10, child: _buildDock()),
          ])),
        ]),
      ),
    );
  }

  Widget _trackRow(YTrack t, List<YTrack> q, int idx, {bool liked = false}) {
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
      leading: ClipRRect(borderRadius: BorderRadius.circular(12), child: Image.network(t.thumb, width: 52, height: 52, fit: BoxFit.cover)),
      title: Text(t.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15)),
      subtitle: Text(t.artist, maxLines: 1, style: const TextStyle(color: Colors.white60, fontSize: 13)),
      trailing: Icon(liked ? Icons.favorite_rounded : Icons.play_arrow_rounded, color: liked ? _accent : Colors.white70),
      onTap: () => (_audioHandler as YandexAudioHandler).playTrack(t, newQueue: q, index: idx),
    );
  }

  Widget _buildHome() {
    return ListView(physics: const BouncingScrollPhysics(), children: [
      Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text("Convx Music", style: TextStyle(fontSize: 28, fontWeight: FontWeight.bold)),
          Text(_loggedIn ? "Привет, ${YandexApi.userName}" : "Нажмите для входа через браузер", style: const TextStyle(color: Colors.white60, fontSize: 13)),
        ]),
        if (!_loggedIn) ElevatedButton(style: ElevatedButton.styleFrom(backgroundColor: _accent, foregroundColor: Colors.black), onPressed: _loginWithBrowser, child: const Text("Войти")),
      ]),
      const SizedBox(height: 18),
      glassCard(
        r: 28, pad: const EdgeInsets.all(22), onTap: _playWave,
        child: Row(children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [Icon(Icons.auto_awesome, color: _accent), const SizedBox(width: 8), const Text("Моя волна", style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold))]),
            const SizedBox(height: 6),
            const Text("Бесконечный поток под твой вкус", style: TextStyle(color: Colors.white70, fontSize: 13)),
          ])),
          CircleAvatar(radius: 28, backgroundColor: _accent, child: const Icon(Icons.play_arrow_rounded, color: Colors.black, size: 34)),
        ]),
      ),
      if (_loading) const Padding(padding: EdgeInsets.all(20), child: Center(child: CircularProgressIndicator())),
      if (_artists.isNotEmpty) ...[
        const SizedBox(height: 22),
        const Text("Любимые артисты", style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold)),
        const SizedBox(height: 12),
        SizedBox(height: 112, child: ListView.separated(
          physics: const BouncingScrollPhysics(), scrollDirection: Axis.horizontal, itemCount: _artists.length, separatorBuilder: (_, __) => const SizedBox(width: 14),
          itemBuilder: (_, i) => GestureDetector(onTap: () => _playWave('artist:${_artists[i].id}'), child: SizedBox(width: 80, child: Column(children: [CircleAvatar(radius: 36, backgroundImage: NetworkImage(_artists[i].cover)), const SizedBox(height: 6), Text(_artists[i].name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500))]))),
        )),
      ],
      if (_topChart.isNotEmpty) ...[
        const SizedBox(height: 20),
        const Text("Топ по прослушиваниям", style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        ..._topChart.asMap().entries.map((e) => _trackRow(e.value, _topChart, e.key)),
      ],
    ]);
  }

  Widget _buildFavs() {
    return ListView(physics: const BouncingScrollPhysics(), children: [
      Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [Text("Любимое (${_favs.length})", style: const TextStyle(fontSize: 26, fontWeight: FontWeight.bold)), IconButton(icon: const Icon(Icons.sync_rounded), onPressed: _initSession)]),
      const SizedBox(height: 10),
      ..._favs.asMap().entries.map((e) => _trackRow(e.value, _favs, e.key, liked: true)),
    ]);
  }

  Widget _convxSettingItem(Color iconBg, IconData ico, String title, String sub, VoidCallback onTap) {
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      leading: Container(width: 40, height: 40, decoration: BoxDecoration(color: iconBg.withOpacity(0.22), borderRadius: BorderRadius.circular(12)), child: Icon(ico, color: iconBg, size: 22)),
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15)),
      subtitle: Text(sub, style: const TextStyle(color: Colors.white60, fontSize: 12)),
      trailing: const Icon(Icons.chevron_right_rounded, color: Colors.white38),
      onTap: onTap,
    );
  }

  void _openShaderSheet() {
    showModalBottomSheet(
      context: context, backgroundColor: Colors.transparent, isScrollControlled: true,
      builder: (_) => StatefulBuilder(
        builder: (ctx, setM) => Container(
          padding: const EdgeInsets.all(22), decoration: BoxDecoration(gradient: LinearGradient(colors: _bg), borderRadius: const BorderRadius.vertical(top: Radius.circular(30))),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text("Liquid Glass Engine", style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
            const SizedBox(height: 14),
            Text("Lens Refraction Amount: ${_refractAmount.toInt()}"),
            Slider(value: _refractAmount, min: 0, max: 60, activeColor: _accent, onChanged: (v) { setState(() => _refractAmount = v); _saveUi(); setM(() {}); }),
            Text("Lens Refraction Height: ${_refractHeight.toInt()}"),
            Slider(value: _refractHeight, min: 4, max: 45, activeColor: _accent, onChanged: (v) { setState(() => _refractHeight = v); _saveUi(); setM(() {}); }),
            Text("Chromatic Aberration (Радуга): ${(_chromatic * 100).toInt()}%"),
            Slider(value: _chromatic, min: 0, max: 2.5, activeColor: _accent, onChanged: (v) { setState(() => _chromatic = v); _saveUi(); setM(() {}); }),
            Text("Blur Radius: ${_blur.toInt()}"),
            Slider(value: _blur, min: 0, max: 35, activeColor: _accent, onChanged: (v) { setState(() => _blur = v); _saveUi(); setM(() {}); }),
            Text("Specular Highlight: ${(_glare * 100).toInt()}%"),
            Slider(value: _glare, min: 0.1, max: 1.0, activeColor: _accent, onChanged: (v) { setState(() => _glare = v); _saveUi(); setM(() {}); }),
          ]),
        ),
      ),
    );
  }
  Widget _buildSettings() {
    return ListView(physics: const BouncingScrollPhysics(), children: [
      const Center(child: Text("Settings", style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold))),
      const SizedBox(height: 14),
      glassCard(r: 20, pad: const EdgeInsets.symmetric(horizontal: 14, vertical: 2), child: TextField(
        controller: _setSearchCtrl,
        decoration: const InputDecoration(hintText: "Search settings", border: InputBorder.none, icon: Icon(Icons.search_rounded, size: 20)),
        onChanged: (v) => setState(() => _setQuery = v.trim().toLowerCase()),
      )),
      const SizedBox(height: 18),
      const Text("APPEARANCE", style: TextStyle(color: Colors.white54, fontSize: 12, fontWeight: FontWeight.bold, letterSpacing: 1.1)),
      const SizedBox(height: 8),
      glassCard(r: 24, pad: const EdgeInsets.all(10), child: Column(children: [
        _convxSettingItem(const Color(0xFF0A84FF), Icons.blur_on_rounded, "Liquid Glass", "Преломление ${_refractAmount.toInt()} • Радужная призма ${(_chromatic * 100).toInt()}%", _openShaderSheet),
        SwitchListTile(contentPadding: const EdgeInsets.symmetric(horizontal: 6), title: const Text("Dynamic Cover Theme", style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15)), subtitle: const Text("Адаптация цвета под обложку", style: TextStyle(color: Colors.white60, fontSize: 12)), activeColor: _accent, value: _dynamicColor, onChanged: (v) { setState(() => _dynamicColor = v); _saveUi(); }),
      ])),
      const SizedBox(height: 18),
      const Text("PLAYER & LYRICS", style: TextStyle(color: Colors.white54, fontSize: 12, fontWeight: FontWeight.bold, letterSpacing: 1.1)),
      const SizedBox(height: 8),
      glassCard(r: 24, pad: const EdgeInsets.all(10), child: Column(children: [
        SwitchListTile(contentPadding: const EdgeInsets.symmetric(horizontal: 6), title: const Text("Auto-Scroll Lyrics", style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15)), activeColor: _accent, value: _autoScrollLyrics, onChanged: (v) { setState(() => _autoScrollLyrics = v); _saveUi(); }),
        SwitchListTile(contentPadding: const EdgeInsets.symmetric(horizontal: 6), title: const Text("Blur Inactive Lines", style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15)), activeColor: _accent, value: _blurInactiveLyrics, onChanged: (v) { setState(() => _blurInactiveLyrics = v); _saveUi(); }),
        SwitchListTile(contentPadding: const EdgeInsets.symmetric(horizontal: 6), title: const Text("High Quality Audio (320 kbps)", style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15)), activeColor: _accent, value: _hq, onChanged: (v) { setState(() => _hq = v); _saveUi(); }),
      ])),
      const SizedBox(height: 18),
      const Text("ACCOUNT", style: TextStyle(color: Colors.white54, fontSize: 12, fontWeight: FontWeight.bold, letterSpacing: 1.1)),
      const SizedBox(height: 8),
      glassCard(r: 24, pad: const EdgeInsets.all(10), child: _convxSettingItem(
        const Color(0xFFFFCC00), Icons.person_rounded,
        _loggedIn ? "Яндекс ID: ${YandexApi.userName}" : "Войти в Яндекс Музыку",
        _loggedIn ? "Синхронизировано (${_favs.length} треков) • Нажмите для смены" : "Открыть окно входа через браузер",
        _loginWithBrowser,
      )),
    ]);
  }

  Widget _buildDock() {
    final targetX = _tab == 0 ? -1.0 : (_tab == 1 ? 0.0 : 1.0);
    final curAlignX = _dockDragging ? _dockDragX : targetX;
    return Column(mainAxisSize: MainAxisSize.min, children: [
      if (_current != null)
        glassCard(r: 22, pad: const EdgeInsets.all(8), onTap: _openFullPlayer, child: Row(children: [
          ClipRRect(borderRadius: BorderRadius.circular(10), child: Image.network(_current!.thumb, width: 42, height: 42, fit: BoxFit.cover)),
          const SizedBox(width: 10),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(_current!.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14)), Text(_current!.artist, maxLines: 1, style: const TextStyle(color: Colors.white60, fontSize: 11))])),
          StreamBuilder<PlaybackState>(stream: _audioHandler.playbackState, builder: (_, snap) {
            final playing = snap.data?.playing ?? false;
            return IconButton(icon: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded, size: 30), onPressed: playing ? _audioHandler.pause : _audioHandler.play);
          }),
        ])),
      const SizedBox(height: 8),
      Row(children: [
        Expanded(child: LayoutBuilder(builder: (_, box) {
          final w = box.maxWidth;
          return GestureDetector(
            onHorizontalDragStart: (d) => setState(() { _dockDragging = true; _dockDragX = ((d.localPosition.dx / w) * 2 - 1).clamp(-1.0, 1.0); }),
            onHorizontalDragUpdate: (d) { final nx = ((d.localPosition.dx / w) * 2 - 1).clamp(-1.0, 1.0); setState(() { _dockDragX = nx; _tab = nx < -0.33 ? 0 : (nx < 0.33 ? 1 : 2); }); },
            onHorizontalDragEnd: (_) => setState(() => _dockDragging = false),
            child: glassCard(r: 34, pad: const EdgeInsets.all(5), child: SizedBox(height: 58, child: Stack(children: [
              AnimatedAlign(duration: Duration(milliseconds: _dockDragging ? 40 : 280), curve: Curves.easeOutCubic, alignment: Alignment(curAlignX, 0), child: FractionallySizedBox(widthFactor: 0.333, child: AnimatedScale(scale: _dockDragging ? 1.22 : 1.06, duration: const Duration(milliseconds: 180), child: glassCard(r: 28, pad: EdgeInsets.zero, mult: _dockDragging ? 1.8 : 1.35, child: const SizedBox.expand())))),
              Row(children: [_navBtn(Icons.home_rounded, "Home", 0), _navBtn(Icons.favorite_rounded, "Library", 1), _navBtn(Icons.settings_rounded, "Settings", 2)]),
            ]))),
          );
        })),
        const SizedBox(width: 10),
        glassCard(r: 34, pad: const EdgeInsets.all(18), onTap: _openSearchSheet, child: const Icon(Icons.search_rounded, size: 26)),
      ]),
    ]);
  }

  Widget _navBtn(IconData ico, String lbl, int idx) {
    final act = _tab == idx;
    return Expanded(child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: () => setState(() => _tab = idx), child: AnimatedScale(scale: act ? 1.15 : 0.92, duration: const Duration(milliseconds: 220), curve: Curves.easeOutBack, child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [Icon(ico, color: act ? Colors.white : Colors.white60, size: 23), Text(lbl, style: TextStyle(fontSize: 10, fontWeight: act ? FontWeight.bold : FontWeight.normal, color: act ? Colors.white : Colors.white60))]))));
  }
}
