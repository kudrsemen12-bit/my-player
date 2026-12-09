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

class ConvxSettings extends ChangeNotifier {
  static final ConvxSettings instance = ConvxSettings._();
  ConvxSettings._();

  // Liquid Glass 3D
  double vibrancy = 1.2, blurRadius = 26, refractHeight = 22, refractAmount = 34;
  bool chromatic = true, depthEffect = true, adaptiveContrast = true;
  bool glassMiniPlayer = true, glassNavBar = true;
  double surfaceOpacity = 0.16, pillOpacity = 0.28, highlightOpacity = 0.65;

  // Theme & Player Theme
  int themeMode = 2; // 0: Auto, 1: Light, 2: Dark, 3: OLED
  int artworkShape = 0; // 0: Card, 1: Vinyl, 2: Clover
  int bgStyle = 2; // 0: Follow theme, 1: Gradient, 2: Blur
  int seekStyle = 1; // 0: Default, 1: Wavy, 2: Slim
  double coverRadius = 24;
  bool showQualityBadge = true, miniWaveform = true, multiIconMini = false;

  // Lyrics & Audio
  bool glowingLyrics = true, appleLyricsBlur = true, autoScrollLyrics = true;
  bool oneTapLyrics = false, collapseUpward = true, swipeChangeSong = true;
  bool hqAudio = true, crossfade = false, hideVolumeBar = false;
  bool persistentQueue = true, autoLoadMore = true, persistentShuffle = false;
  bool keepScreenOn = true, bouncyScroll = true, highRefreshRate = true;

  void update(VoidCallback fn) { fn(); notifyListeners(); _save(); }

  Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    vibrancy = p.getDouble('lg_vib') ?? 1.2;
    blurRadius = p.getDouble('lg_blur') ?? 26;
    refractHeight = p.getDouble('lg_rh') ?? 22;
    refractAmount = p.getDouble('lg_ra') ?? 34;
    chromatic = p.getBool('lg_chr') ?? true;
    depthEffect = p.getBool('lg_dep') ?? true;
    glassMiniPlayer = p.getBool('lg_mini') ?? true;
    glassNavBar = p.getBool('lg_nav') ?? true;
    surfaceOpacity = p.getDouble('lg_sop') ?? 0.16;
    pillOpacity = p.getDouble('lg_pop') ?? 0.28;
    highlightOpacity = p.getDouble('lg_hop') ?? 0.65;
    themeMode = p.getInt('th_mode') ?? 2;
    artworkShape = p.getInt('pl_art') ?? 0;
    bgStyle = p.getInt('pl_bg') ?? 2;
    seekStyle = p.getInt('pl_seek') ?? 1;
    coverRadius = p.getDouble('pl_rad') ?? 24;
    glowingLyrics = p.getBool('ly_glow') ?? true;
    appleLyricsBlur = p.getBool('ly_blur') ?? true;
    autoScrollLyrics = p.getBool('ly_auto') ?? true;
    hqAudio = p.getBool('au_hq') ?? true;
    autoLoadMore = p.getBool('au_more') ?? true;
    notifyListeners();
  }

  Future<void> _save() async {
    final p = await SharedPreferences.getInstance();
    await p.setDouble('lg_vib', vibrancy);
    await p.setDouble('lg_blur', blurRadius);
    await p.setDouble('lg_rh', refractHeight);
    await p.setDouble('lg_ra', refractAmount);
    await p.setBool('lg_chr', chromatic);
    await p.setBool('lg_dep', depthEffect);
    await p.setBool('lg_mini', glassMiniPlayer);
    await p.setBool('lg_nav', glassNavBar);
    await p.setDouble('lg_sop', surfaceOpacity);
    await p.setDouble('lg_pop', pillOpacity);
    await p.setDouble('lg_hop', highlightOpacity);
    await p.setInt('th_mode', themeMode);
    await p.setInt('pl_art', artworkShape);
    await p.setInt('pl_bg', bgStyle);
    await p.setInt('pl_seek', seekStyle);
    await p.setDouble('pl_rad', coverRadius);
    await p.setBool('ly_glow', glowingLyrics);
    await p.setBool('ly_blur', appleLyricsBlur);
    await p.setBool('ly_auto', autoScrollLyrics);
    await p.setBool('au_hq', hqAudio);
    await p.setBool('au_more', autoLoadMore);
  }
}
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent, statusBarIconBrightness: Brightness.light,
  ));
  await ConvxSettings.instance.load();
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
    return ListenableBuilder(
      listenable: ConvxSettings.instance,
      builder: (_, __) {
        final s = ConvxSettings.instance;
        final bg = s.themeMode == 3 ? Colors.black : (s.themeMode == 1 ? const Color(0xFFF3F4F8) : const Color(0xFF0A0A0D));
        return MaterialApp(
          title: 'Convx Music', debugShowCheckedModeBanner: false,
          theme: (s.themeMode == 1 ? ThemeData.light() : ThemeData.dark()).copyWith(
            scaffoldBackgroundColor: bg, splashColor: Colors.transparent, highlightColor: Colors.transparent,
          ),
          home: const ConvxShell(),
        );
      },
    );
  }
}

class _ConvxGlassPainter extends CustomPainter {
  final double radius, refractAmount, refractHeight, chromatic, depth, glare;
  final Color tint;
  _ConvxGlassPainter({required this.radius, required this.refractAmount, required this.refractHeight, required this.chromatic, required this.depth, required this.glare, required this.tint});

  @override
  void paint(Canvas canvas, Size size) {
    if (convxShaderProgram == null || size.isEmpty) return;
    final sh = convxShaderProgram!.fragmentShader();
    sh.setFloat(0, size.width);
    sh.setFloat(1, size.height);
    sh.setFloat(2, refractAmount);
    sh.setFloat(3, refractHeight);
    sh.setFloat(4, chromatic);
    sh.setFloat(5, depth);
    sh.setFloat(6, glare);
    sh.setFloat(7, radius);
    sh.setFloat(8, tint.red / 255.0);
    sh.setFloat(9, tint.green / 255.0);
    sh.setFloat(10, tint.blue / 255.0);
    sh.setFloat(11, tint.opacity);
    canvas.drawRect(Offset.zero & size, Paint()..shader = sh);
  }
  @override
  bool shouldRepaint(covariant _ConvxGlassPainter old) => true;
}

class LiquidGlass3D extends StatelessWidget {
  final Widget child;
  final double borderRadius;
  final EdgeInsetsGeometry? padding;
  final bool enabled;
  final double boost;
  final Color? tintOverride;
  const LiquidGlass3D({super.key, required this.child, this.borderRadius = 28, this.padding, this.enabled = true, this.boost = 1.0, this.tintOverride});

  @override
  Widget build(BuildContext context) {
    if (!enabled) return Container(padding: padding, decoration: BoxDecoration(color: const Color(0xFF17171D), borderRadius: BorderRadius.circular(borderRadius)), child: child);
    return ListenableBuilder(
      listenable: ConvxSettings.instance,
      builder: (_, __) {
        final s = ConvxSettings.instance;
        final clearFactor = boost > 1.05 ? 0.45 : 1.0; // Эффект Convx: капсула становится прозрачнее при нажатии
        final tint = (tintOverride ?? Colors.white.withOpacity(s.surfaceOpacity)).withOpacity(((tintOverride?.opacity ?? s.surfaceOpacity) * clearFactor).clamp(0.02, 0.85));
        return ClipRRect(
          borderRadius: BorderRadius.circular(borderRadius),
          child: BackdropFilter(
            filter: ui.ImageFilter.blur(sigmaX: s.blurRadius, sigmaY: s.blurRadius),
            child: CustomPaint(
              painter: _ConvxGlassPainter(
                radius: borderRadius, refractAmount: s.refractAmount * boost, refractHeight: s.refractHeight * boost,
                chromatic: s.chromatic ? 1.35 * boost : 0.0, depth: s.depthEffect ? 1.25 * boost : 0.0,
                glare: s.highlightOpacity * boost, tint: tint,
              ),
              child: Container(
                padding: padding,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(borderRadius),
                  border: Border.all(color: Colors.white.withOpacity((0.16 + s.highlightOpacity * 0.28).clamp(0.1, 0.75)), width: 1.1),
                  boxShadow: s.depthEffect ? [BoxShadow(color: Colors.black.withOpacity(0.32), blurRadius: 20, offset: const Offset(0, 8))] : null,
                ),
                child: child,
              ),
            ),
          ),
        );
      },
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

class WavySeekBar extends StatelessWidget {
  final double progress;
  final int style; // 0: Default, 1: Wavy, 2: Slim
  final Color accent;
  final ValueChanged<double> onSeek;
  const WavySeekBar({super.key, required this.progress, required this.style, required this.accent, required this.onSeek});

  @override
  Widget build(BuildContext context) {
    if (style != 1) {
      return SliderTheme(
        data: SliderTheme.of(context).copyWith(trackHeight: style == 2 ? 2.5 : 4.5, thumbShape: RoundSliderThumbShape(enabledThumbRadius: style == 2 ? 0 : 6)),
        child: Slider(value: progress.clamp(0.0, 1.0), activeColor: Colors.white, inactiveColor: Colors.white24, onChanged: onSeek),
      );
    }
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onHorizontalDragUpdate: (d) {
        final box = context.findRenderObject() as RenderBox;
        onSeek((d.localPosition.dx / box.size.width).clamp(0.0, 1.0));
      },
      onTapDown: (d) {
        final box = context.findRenderObject() as RenderBox;
        onSeek((d.localPosition.dx / box.size.width).clamp(0.0, 1.0));
      },
      child: SizedBox(
        height: 28, width: double.infinity,
        child: CustomPaint(painter: _WavyPainter(progress: progress.clamp(0.0, 1.0), color: Colors.white)),
      ),
    );
  }
}

class _WavyPainter extends CustomPainter {
  final double progress;
  final Color color;
  _WavyPainter({required this.progress, required this.color});
  @override
  void paint(Canvas canvas, Size size) {
    final pActive = Paint()..color = color..strokeWidth = 3..style = PaintingStyle.stroke..strokeCap = StrokeCap.round;
    final pBg = Paint()..color = Colors.white24..strokeWidth = 3..style = PaintingStyle.stroke..strokeCap = StrokeCap.round;
    final splitX = size.width * progress;
    final path = Path();
    for (double x = 0; x <= splitX; x += 2) {
      final y = size.height / 2 + math.sin(x * 0.28) * 3.5;
      if (x == 0) path.moveTo(x, y); else path.lineTo(x, y);
    }
    canvas.drawPath(path, pActive);
    canvas.drawLine(Offset(splitX, size.height / 2), Offset(size.width, size.height / 2), pBg);
    canvas.drawCircle(Offset(splitX, size.height / 2), 6, Paint()..color = color);
  }
  @override
  bool shouldRepaint(covariant _WavyPainter old) => old.progress != progress;
}
class ConvxShell extends StatefulWidget {
  const ConvxShell({super.key});
  @override
  State<ConvxShell> createState() => _ConvxShellState();
}

class _ConvxShellState extends State<ConvxShell> with SingleTickerProviderStateMixin {
  int _tab = 0;
  bool _dockPressed = false, _waveLaunching = false;
  String _token = '', _uid = '', _login = 'Яндекс Музыка';
  List<YTrack> _liked = [], _chart = [], _history = [];
  List<YArtist> _artists = [];
  List<YPlaylist> _playlists = [];
  final ValueNotifier<YTrack?> _nowTrack = ValueNotifier(null);
  Color _accent = const Color(0xFFB86BFF);

  @override
  void initState() {
    super.initState();
    _initData();
    audioHandler.mediaItem.listen((item) {
      if (item == null || !mounted) return;
      final t = audioHandler.queueList.isNotEmpty && audioHandler.curIdx < audioHandler.queueList.length ? audioHandler.queueList[audioHandler.curIdx] : null;
      if (t != null) {
        _nowTrack.value = t;
        _history.removeWhere((e) => e.id == t.id);
        _history.insert(0, t);
        _extractCoverColor(t.cover);
      }
    });
  }

  Future<void> _extractCoverColor(String url) async {
    if (url.isEmpty) return;
    try {
      final res = await http.get(Uri.parse(url));
      if (res.statusCode == 200 && res.bodyBytes.isNotEmpty) {
        final h = res.bodyBytes.fold<int>(0, (p, e) => (p + e) & 0xFFFFFF);
        if (mounted) setState(() => _accent = HSLColor.fromAHSL(1, (h % 360).toDouble(), 0.58, 0.58).toColor());
      }
    } catch (_) {}
  }

  Future<void> _initData() async {
    final p = await SharedPreferences.getInstance();
    _token = p.getString('ym_token') ?? '';
    _uid = p.getString('ym_uid') ?? '';
    if (_token.isNotEmpty) {
      await YandexApi.initAccount(_token);
      _uid = YandexApi.uid;
      final res = await Future.wait([YandexApi.getAllLikes(), YandexApi.getTopChart(), YandexApi.getFavArtists(), YandexApi.fetchPlaylists()]);
      _liked = res[0] as List<YTrack>;
      _chart = res[1] as List<YTrack>;
      _artists = res[2] as List<YArtist>;
      _playlists = res[3] as List<YPlaylist>;
    }
    if (mounted) setState(() {});
  }

  Future<void> _playList(List<YTrack> list, int idx) async {
    if (list.isEmpty) return;
    _nowTrack.value = list[idx];
    await audioHandler.playTrack(list[idx], newQueue: list, index: idx);
  }

  Future<void> _startWave([String station = 'user:onyourwave']) async {
    HapticFeedback.mediumImpact();
    setState(() => _waveLaunching = true);
    final tracks = await YandexApi.getWave(station: station);
    if (mounted) setState(() => _waveLaunching = false);
    if (tracks.isNotEmpty) _playList(tracks, 0);
  }
  void _openFullPlayer() {
    Navigator.of(context).push(PageRouteBuilder(
      opaque: false, transitionDuration: const Duration(milliseconds: 420), reverseTransitionDuration: const Duration(milliseconds: 350),
      pageBuilder: (_, anim, __) => FadeTransition(
        opacity: anim,
        child: FullPlayerScreen(
          nowTrack: _nowTrack, token: _token, uid: _uid, liked: _liked, accent: _accent,
          onStartWave: (t) => _startWave('track:${t.id}'),
          onToggleLike: (t) async {
            final isL = _liked.any((e) => e.id == t.id);
            await YandexApi.toggleLike(t, !isL);
            setState(() => isL ? _liked.removeWhere((e) => e.id == t.id) : _liked.insert(0, t));
          },
        ),
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final s = ConvxSettings.instance;
    final bgTop = Color.lerp(Theme.of(context).scaffoldBackgroundColor, _accent, 0.22)!;
    return Scaffold(
      body: Container(
        decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [bgTop, Theme.of(context).scaffoldBackgroundColor])),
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
                    builder: (_, t, __) => AnimatedSwitcher(
                      duration: const Duration(milliseconds: 520),
                      switchInCurve: Curves.elasticOut,
                      transitionBuilder: (child, anim) => SlideTransition(
                        position: Tween<Offset>(begin: const Offset(0, 0.8), end: Offset.zero).animate(anim),
                        child: ScaleTransition(scale: Tween<double>(begin: 0.78, end: 1.0).animate(anim), child: child),
                      ),
                      child: t == null
                          ? const SizedBox.shrink()
                          : GestureDetector(
                              key: ValueKey('mini_${t.id}'),
                              onTap: _openFullPlayer,
                              onHorizontalDragEnd: (d) {
                                if ((d.primaryVelocity ?? 0) < -200) audioHandler.skipToNext();
                                if ((d.primaryVelocity ?? 0) > 200) audioHandler.skipToPrevious();
                              },
                              child: Hero(
                                tag: 'convx_mini_player',
                                child: Material(
                                  color: Colors.transparent,
                                  child: LiquidGlass3D(
                                    enabled: s.glassMiniPlayer, borderRadius: 24,
                                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                    child: Row(
                                      children: [
                                        ClipRRect(borderRadius: BorderRadius.circular(10), child: Image.network(t.cover, width: 42, height: 42, fit: BoxFit.cover, errorBuilder: (_, __, ___) => Container(width: 42, height: 42, color: Colors.white12))),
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
                                              if (s.miniWaveform) LiveWaveform(isPlaying: playing, color: Colors.white70),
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
                            ),
                    ),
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
    final s = ConvxSettings.instance;
    final items = [(Icons.home_rounded, 'Home'), (Icons.library_music_rounded, 'Library'), (Icons.settings_rounded, 'Settings')];
    return Row(
      children: [
        Expanded(
          child: Listener(
            onPointerDown: (_) => setState(() => _dockPressed = true),
            onPointerUp: (_) => setState(() => _dockPressed = false),
            onPointerCancel: (_) => setState(() => _dockPressed = false),
            child: AnimatedScale(
              scale: _dockPressed ? 1.08 : 1.0,
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutBack,
              child: LiquidGlass3D(
                enabled: s.glassNavBar, borderRadius: 34, padding: const EdgeInsets.all(4),
                boost: _dockPressed ? 1.45 : 1.0,
                child: LayoutBuilder(builder: (_, c) {
                  final w = c.maxWidth / 3;
                  return Stack(
                    children: [
                      AnimatedPositioned(
                        duration: const Duration(milliseconds: 300), curve: Curves.easeOutBack,
                        left: _tab * w, top: 0, bottom: 0, width: w,
                        child: AnimatedScale(
                          scale: _dockPressed ? 1.14 : 1.0,
                          duration: const Duration(milliseconds: 220),
                          child: Container(
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(30),
                              gradient: LinearGradient(colors: [Colors.white.withOpacity(s.pillOpacity), _accent.withOpacity(s.pillOpacity)]),
                              border: Border.all(color: Colors.white.withOpacity(0.45), width: 1.2),
                            ),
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
          ),
        ),
        const SizedBox(width: 10),
        GestureDetector(
          onTap: () => showModalBottomSheet(context: context, isScrollControlled: true, backgroundColor: Colors.transparent, builder: (_) => SearchSheet(token: _token, onPlay: (t) => _playList([t], 0))),
          child: LiquidGlass3D(enabled: s.glassNavBar, borderRadius: 34, padding: const EdgeInsets.all(15), child: const Icon(Icons.search_rounded, size: 24, color: Colors.white)),
        ),
      ],
    );
  }

  void _openWaveSettings() {
    showModalBottomSheet(
      context: context, backgroundColor: const Color(0xFF14141A),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
      builder: (_) => StatefulBuilder(
        builder: (ctx, setS) => Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Настройка Моей волны', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
              const SizedBox(height: 16),
              const Text('Настроение', style: TextStyle(color: Colors.white70, fontWeight: FontWeight.w700)),
              const SizedBox(height: 8),
              Wrap(spacing: 8, children: [
                for (final item in [('all', 'Любое'), ('active', 'Бодрое'), ('calm', 'Спокойное'), ('sad', 'Грустное')])
                  ChoiceChip(
                    label: Text(item.$2), selected: YandexApi.waveMood == item.$1, selectedColor: _accent,
                    onSelected: (_) { setS(() => YandexApi.waveMood = item.$1); _startWave(); Navigator.pop(ctx); },
                  ),
              ]),
              const SizedBox(height: 16),
              const Text('Характер', style: TextStyle(color: Colors.white70, fontWeight: FontWeight.w700)),
              const SizedBox(height: 8),
              Wrap(spacing: 8, children: [
                for (final item in [('default', 'По умолчанию'), ('favorite', 'Любимое'), ('discover', 'Незнакомое'), ('popular', 'Популярное')])
                  ChoiceChip(
                    label: Text(item.$2), selected: YandexApi.waveDiversity == item.$1, selectedColor: _accent,
                    onSelected: (_) { setS(() => YandexApi.waveDiversity = item.$1); _startWave(); Navigator.pop(ctx); },
                  ),
              ]),
              const SizedBox(height: 12),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHome() {
    return ListView(
      padding: EdgeInsets.fromLTRB(16, MediaQuery.of(context).padding.top + 12, 16, 180),
      children: [
        Row(children: [
          Text('CONVX', style: TextStyle(color: _accent, fontWeight: FontWeight.w900, letterSpacing: 1.5, fontSize: 14)),
          const Spacer(),
          CircleAvatar(radius: 17, backgroundColor: _accent.withOpacity(0.25), child: const Text('U', style: TextStyle(fontWeight: FontWeight.bold, color: Colors.white))),
        ]),
        const SizedBox(height: 6),
        const Text('Listen Now', style: TextStyle(fontSize: 32, fontWeight: FontWeight.w800)),
        const SizedBox(height: 16),
        GestureDetector(
          onTap: () => _startWave(),
          child: AnimatedScale(
            scale: _waveLaunching ? 0.94 : 1.0,
            duration: const Duration(milliseconds: 240), curve: Curves.easeOutBack,
            child: LiquidGlass3D(
              borderRadius: 24, padding: const EdgeInsets.all(18), boost: _waveLaunching ? 1.6 : 1.0,
              tintOverride: _accent.withOpacity(_waveLaunching ? 0.42 : 0.22),
              child: Row(children: [
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [Icon(Icons.auto_awesome, color: _accent, size: 20), const SizedBox(width: 8), const Text('Моя волна', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800))]),
                  const SizedBox(height: 4),
                  Text(_waveLaunching ? 'Подбираем поток под твой вайб...' : 'Бесконечный поток под твой вкус', style: const TextStyle(color: Colors.white70, fontSize: 13)),
                ])),
                IconButton(
                  icon: const Icon(Icons.tune_rounded, color: Colors.white),
                  onPressed: _openWaveSettings,
                ),
                const SizedBox(width: 4),
                Container(
                  width: 48, height: 48, decoration: BoxDecoration(color: _accent, shape: BoxShape.circle),
                  child: _waveLaunching
                      ? const Padding(padding: EdgeInsets.all(12), child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.black))
                      : const Icon(Icons.play_arrow_rounded, color: Colors.black, size: 30),
                ),
              ]),
            ),
          ),
        ),
        const SizedBox(height: 20),
        Row(children: [
          const Text('Your Yandex playlists', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 18)),
          const Spacer(),
          GestureDetector(onTap: () => setState(() => _tab = 1), child: Text('See All', style: TextStyle(color: _accent, fontWeight: FontWeight.w600, fontSize: 13))),
        ]),
        const SizedBox(height: 12),
        SizedBox(
          height: 185,
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              _playlistCard('Liked Music', '${_liked.length} tracks', '', Icons.favorite_rounded, [const Color(0xFFB36BFF), const Color(0xFFFF6BA8)], () => _playList(_liked, 0)),
              ..._playlists.map((pl) => _playlistCard(pl.title, '${pl.trackCount} tracks', pl.cover, Icons.queue_music_rounded, [const Color(0xFF6B8CFF), const Color(0xFF42E695)], () async {
                final tr = await YandexApi.fetchPlaylistTracks(pl.ownerUid, pl.kind);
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
            scrollDirection: Axis.horizontal, itemCount: _artists.length,
            itemBuilder: (_, i) {
              final a = _artists[i];
              return GestureDetector(
                onTap: () => _startWave('artist:${a.id}'),
                child: Container(
                  width: 125, margin: const EdgeInsets.only(right: 12),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    ClipRRect(borderRadius: BorderRadius.circular(18), child: Image.network(a.cover, width: 125, height: 125, fit: BoxFit.cover, errorBuilder: (_, __, ___) => Container(width: 125, height: 125, color: Colors.white12))),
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
      padding: EdgeInsets.fromLTRB(16, MediaQuery.of(context).padding.top + 12, 16, 180),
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
              Expanded(child: LiquidGlass3D(borderRadius: 18, child: Center(child: Icon(t.$2, size: 28, color: Colors.white70)))),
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
          leading: ClipRRect(borderRadius: BorderRadius.circular(10), child: Image.network(e.value.cover, width: 46, height: 46, fit: BoxFit.cover, errorBuilder: (_, __, ___) => Container(width: 46, height: 46, color: Colors.white12))),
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
              leading: ClipRRect(borderRadius: BorderRadius.circular(8), child: Image.network(t.cover, width: 44, height: 44, fit: BoxFit.cover)),
              title: Text(t.title, maxLines: 1), subtitle: Text(t.artist, maxLines: 1, style: const TextStyle(color: Colors.white54)),
              onTap: () { Navigator.pop(context); _playList(items, i - 1); },
            );
          },
        ),
      ),
    );
  }

  Widget _buildSettings() {
    Widget row(IconData ic, Color col, String title, VoidCallback onTap) => ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
      leading: Container(width: 34, height: 34, decoration: BoxDecoration(color: col.withOpacity(0.22), borderRadius: BorderRadius.circular(10)), child: Icon(ic, color: col, size: 20)),
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15)),
      trailing: const Icon(Icons.chevron_right_rounded, color: Colors.white38),
      onTap: onTap,
    );
    Widget sec(String h, List<Widget> children) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(padding: const EdgeInsets.fromLTRB(4, 18, 0, 8), child: Text(h, style: const TextStyle(color: Colors.white54, fontSize: 12, fontWeight: FontWeight.w700, letterSpacing: 1.1))),
      LiquidGlass3D(borderRadius: 20, child: Column(children: children)),
    ]);
    return ListView(
      padding: EdgeInsets.fromLTRB(16, MediaQuery.of(context).padding.top + 12, 16, 180),
      children: [
        const Text('Settings', style: TextStyle(fontSize: 30, fontWeight: FontWeight.w800)),
        sec('GENERAL', [
          row(Icons.system_update_rounded, const Color(0xFF4BA3FF), 'System update · v11.0', () {}),
          row(Icons.palette_rounded, const Color(0xFFB86BFF), 'Appearance & Liquid Glass', () => Navigator.push(context, MaterialPageRoute(builder: (_) => const AppearancePage()))),
          row(Icons.graphic_eq_rounded, const Color(0xFFFF4F79), 'Player and audio', () => Navigator.push(context, MaterialPageRoute(builder: (_) => const PlayerAudioPage()))),
        ]),
        sec('ACCOUNT', [
          row(Icons.account_circle_rounded, const Color(0xFF34C759), 'Account · $_login', () async {
            final url = 'https://' + 'oauth.yandex.ru/authorize?response_type=token&client_id=23cabbbdc6cd418abb4b39c32c41195d';
            final res = await Navigator.push<String>(context, MaterialPageRoute(builder: (_) => YandexBrowserLoginPage(authUrl: url)));
            if (res != null && res.isNotEmpty) { final p = await SharedPreferences.getInstance(); await p.setString('ym_token', res); _initData(); }
          }),
          row(Icons.group_rounded, const Color(0xFF5E5CE6), 'Listen Together', () {}),
        ]),
        sec('ACTIVITY', [
          row(Icons.history_rounded, const Color(0xFF32ADE6), 'History (${_history.length})', () => _showTrackList('History', _history)),
          row(Icons.bar_chart_rounded, const Color(0xFFFFCC00), 'Stats · ${_liked.length} liked', () {}),
        ]),
      ],
    );
  }
}
class AppearancePage extends StatelessWidget {
  const AppearancePage({super.key});
  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: ConvxSettings.instance,
      builder: (_, __) {
        final s = ConvxSettings.instance;
        return Scaffold(
          appBar: AppBar(title: const Text('Appearance'), backgroundColor: Colors.transparent),
          body: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              ListTile(leading: const Icon(Icons.blur_circular), title: const Text('Liquid Glass (3D Shader)'), subtitle: const Text('Преломление, радуга, объём'), trailing: const Icon(Icons.chevron_right), onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const LiquidGlassSettingsPage()))),
              ListTile(leading: const Icon(Icons.album_rounded), title: const Text('Player theme'), subtitle: const Text('Card / Vinyl / Clover, Seek bar'), trailing: const Icon(Icons.chevron_right), onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const PlayerThemePage()))),
              const Divider(),
              const Padding(padding: EdgeInsets.symmetric(vertical: 8), child: Text('Theme Mode', style: TextStyle(fontWeight: FontWeight.bold, color: Colors.white70))),
              SegmentedButton<int>(
                segments: const [ButtonSegment(value: 0, label: Text('Auto')), ButtonSegment(value: 1, label: Text('Light')), ButtonSegment(value: 2, label: Text('Dark')), ButtonSegment(value: 3, label: Text('OLED'))],
                selected: {s.themeMode},
                onSelectionChanged: (v) => s.update(() => s.themeMode = v.first),
              ),
              const SizedBox(height: 14),
              SwitchListTile(title: const Text('Enable glowing lyrics effect'), subtitle: const Text('Свечение активной строки текста'), value: s.glowingLyrics, onChanged: (v) => s.update(() => s.glowingLyrics = v)),
              SwitchListTile(title: const Text('Apple Music Lyrics Blur'), subtitle: const Text('Размытие неактивных строк'), value: s.appleLyricsBlur, onChanged: (v) => s.update(() => s.appleLyricsBlur = v)),
              SwitchListTile(title: const Text('Auto scroll lyrics'), value: s.autoScrollLyrics, onChanged: (v) => s.update(() => s.autoScrollLyrics = v)),
              SwitchListTile(title: const Text('Mini player waveform seek bar'), value: s.miniWaveform, onChanged: (v) => s.update(() => s.miniWaveform = v)),
              SwitchListTile(title: const Text('Show audio quality badge'), value: s.showQualityBadge, onChanged: (v) => s.update(() => s.showQualityBadge = v)),
            ],
          ),
        );
      },
    );
  }
}

class LiquidGlassSettingsPage extends StatelessWidget {
  const LiquidGlassSettingsPage({super.key});
  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: ConvxSettings.instance,
      builder: (_, __) {
        final s = ConvxSettings.instance;
        return Scaffold(
          appBar: AppBar(title: const Text('Liquid Glass'), backgroundColor: Colors.transparent),
          body: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Container(
                height: 150, decoration: BoxDecoration(borderRadius: BorderRadius.circular(24), gradient: const LinearGradient(colors: [Color(0xFF4B2B7F), Color(0xFF1D4E68), Color(0xFF8E3B63)])),
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: LiquidGlass3D(
                      borderRadius: 32, padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 20),
                      child: const Row(mainAxisAlignment: MainAxisAlignment.spaceAround, children: [Icon(Icons.home_rounded), Icon(Icons.group_rounded), Icon(Icons.library_music_rounded), Icon(Icons.search_rounded)]),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text('Blur Radius: ${s.blurRadius.toInt()}'), Slider(value: s.blurRadius, min: 0, max: 50, onChanged: (v) => s.update(() => s.blurRadius = v)),
              Text('Lens Refraction Height: ${s.refractHeight.toInt()}'), Slider(value: s.refractHeight, min: 4, max: 50, onChanged: (v) => s.update(() => s.refractHeight = v)),
              Text('Lens Refraction Amount: ${s.refractAmount.toInt()}'), Slider(value: s.refractAmount, min: 0, max: 80, onChanged: (v) => s.update(() => s.refractAmount = v)),
              SwitchListTile(title: const Text('Chromatic Aberration'), subtitle: const Text('Радужная призма по краям линзы'), value: s.chromatic, onChanged: (v) => s.update(() => s.chromatic = v)),
              SwitchListTile(title: const Text('Depth Effect'), subtitle: const Text('3D-глубина и тень стекла'), value: s.depthEffect, onChanged: (v) => s.update(() => s.depthEffect = v)),
              Text('Surface Opacity: ${(s.surfaceOpacity * 100).toInt()}%'), Slider(value: s.surfaceOpacity, min: 0.02, max: 0.5, onChanged: (v) => s.update(() => s.surfaceOpacity = v)),
              Text('Highlight Opacity: ${(s.highlightOpacity * 100).toInt()}%'), Slider(value: s.highlightOpacity, min: 0.0, max: 1.0, onChanged: (v) => s.update(() => s.highlightOpacity = v)),
              SwitchListTile(title: const Text('Glass Mini Player'), value: s.glassMiniPlayer, onChanged: (v) => s.update(() => s.glassMiniPlayer = v)),
              SwitchListTile(title: const Text('Glass Navigation Bar'), value: s.glassNavBar, onChanged: (v) => s.update(() => s.glassNavBar = v)),
            ],
          ),
        );
      },
    );
  }
}

class PlayerThemePage extends StatelessWidget {
  const PlayerThemePage({super.key});
  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: ConvxSettings.instance,
      builder: (_, __) {
        final s = ConvxSettings.instance;
        return Scaffold(
          appBar: AppBar(title: const Text('Player theme'), backgroundColor: Colors.transparent),
          body: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              const Text('Artwork Shape', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
              const SizedBox(height: 8),
              SegmentedButton<int>(
                segments: const [ButtonSegment(value: 0, label: Text('Card')), ButtonSegment(value: 1, label: Text('Vinyl')), ButtonSegment(value: 2, label: Text('Clover'))],
                selected: {s.artworkShape}, onSelectionChanged: (v) => s.update(() => s.artworkShape = v.first),
              ),
              const SizedBox(height: 20),
              const Text('Player Background Style', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
              const SizedBox(height: 8),
              SegmentedButton<int>(
                segments: const [ButtonSegment(value: 0, label: Text('Follow theme')), ButtonSegment(value: 1, label: Text('Gradient')), ButtonSegment(value: 2, label: Text('Blur'))],
                selected: {s.bgStyle}, onSelectionChanged: (v) => s.update(() => s.bgStyle = v.first),
              ),
              const SizedBox(height: 20),
              const Text('Seek Bar Style', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
              const SizedBox(height: 8),
              SegmentedButton<int>(
                segments: const [ButtonSegment(value: 0, label: Text('Default')), ButtonSegment(value: 1, label: Text('Wavy')), ButtonSegment(value: 2, label: Text('Slim'))],
                selected: {s.seekStyle}, onSelectionChanged: (v) => s.update(() => s.seekStyle = v.first),
              ),
              const SizedBox(height: 20),
              Text('Thumbnail Corner Radius: ${s.coverRadius.toInt()}dp'),
              Slider(value: s.coverRadius, min: 4, max: 44, onChanged: (v) => s.update(() => s.coverRadius = v)),
            ],
          ),
        );
      },
    );
  }
}

class PlayerAudioPage extends StatelessWidget {
  const PlayerAudioPage({super.key});
  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: ConvxSettings.instance,
      builder: (_, __) {
        final s = ConvxSettings.instance;
        return Scaffold(
          appBar: AppBar(title: const Text('Player and audio'), backgroundColor: Colors.transparent),
          body: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              SwitchListTile(title: const Text('High Quality Audio (320 kbps)'), value: s.hqAudio, onChanged: (v) => s.update(() => s.hqAudio = v)),
              SwitchListTile(title: const Text('Auto load more songs'), subtitle: const Text('Бесконечная подгрузка треков в Моей волне'), value: s.autoLoadMore, onChanged: (v) => s.update(() => s.autoLoadMore = v)),
              SwitchListTile(title: const Text('Persistent queue'), subtitle: const Text('Сохранять очередь при перезапуске'), value: s.persistentQueue, onChanged: (v) => s.update(() => s.persistentQueue = v)),
              SwitchListTile(title: const Text('Hide Volume Bar'), value: s.hideVolumeBar, onChanged: (v) => s.update(() => s.hideVolumeBar = v)),
              SwitchListTile(title: const Text('Keep screen on when player is expanded'), value: s.keepScreenOn, onChanged: (v) => s.update(() => s.keepScreenOn = v)),
            ],
          ),
        );
      },
    );
  }
}
class FullPlayerScreen extends StatefulWidget {
  final ValueNotifier<YTrack?> nowTrack;
  final String token, uid;
  final List<YTrack> liked;
  final Color accent;
  final Function(YTrack) onStartWave, onToggleLike;
  const FullPlayerScreen({super.key, required this.nowTrack, required this.token, required this.uid, required this.liked, required this.accent, required this.onStartWave, required this.onToggleLike});
  @override
  State<FullPlayerScreen> createState() => _FullPlayerScreenState();
}

class _FullPlayerScreenState extends State<FullPlayerScreen> {
  final ScrollController _lyrCtrl = ScrollController();
  bool _showLyrics = false;
  double _vol = 0.85;
  int _lastLyrIdx = -1;
  List<LyricLine> _lyrics = [];
  String _loadedTrackId = '';

  Future<void> _loadLyrics(YTrack t) async {
    if (_loadedTrackId == t.id) return;
    _loadedTrackId = t.id;
    final l = await YandexApi.getLyrics(t.id);
    if (mounted) setState(() { _lyrics = l; _lastLyrIdx = -1; });
  }

  String _fmt(int ms) {
    final s = (ms ~/ 1000).clamp(0, 35999);
    return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
  }

  void _openQueueSheet(YTrack current) {
    showModalBottomSheet(
      context: context, isScrollControlled: true, backgroundColor: Colors.transparent,
      builder: (_) => DraggableScrollableSheet(
        initialChildSize: 0.78, maxChildSize: 0.92, minChildSize: 0.5,
        builder: (_, sc) => LiquidGlass3D(
          borderRadius: 30, tintOverride: Color.lerp(const Color(0xFF14181E), widget.accent, 0.25)!.withOpacity(0.88),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 12, 10),
                child: Row(children: [
                  ClipRRect(borderRadius: BorderRadius.circular(10), child: Image.network(current.cover, width: 46, height: 46, fit: BoxFit.cover)),
                  const SizedBox(width: 12),
                  Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(current.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                    Text(current.artist, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white70, fontSize: 13)),
                  ])),
                  IconButton(icon: const Icon(Icons.favorite_border_rounded), onPressed: () => widget.onToggleLike(current)),
                ]),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(children: [
                  Expanded(child: LiquidGlass3D(borderRadius: 16, padding: const EdgeInsets.symmetric(vertical: 12), child: const Row(mainAxisAlignment: MainAxisAlignment.center, children: [Icon(Icons.shuffle_rounded, size: 18), SizedBox(width: 6), Text('Shuffle', style: TextStyle(fontWeight: FontWeight.w700))]))),
                  const SizedBox(width: 8),
                  Expanded(child: LiquidGlass3D(borderRadius: 16, padding: const EdgeInsets.symmetric(vertical: 12), child: const Row(mainAxisAlignment: MainAxisAlignment.center, children: [Icon(Icons.repeat_rounded, size: 18), SizedBox(width: 6), Text('Repeat', style: TextStyle(fontWeight: FontWeight.w700))]))),
                  const SizedBox(width: 8),
                  Expanded(child: GestureDetector(onTap: () { Navigator.pop(context); widget.onStartWave(current); }, child: LiquidGlass3D(borderRadius: 16, padding: const EdgeInsets.symmetric(vertical: 12), child: const Row(mainAxisAlignment: MainAxisAlignment.center, children: [Icon(Icons.sensors_rounded, size: 18), SizedBox(width: 6), Text('Radio', style: TextStyle(fontWeight: FontWeight.w700))])))),
                ]),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                child: Row(children: [
                  const Text('Continue Playing', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                  const Spacer(),
                  Text('${audioHandler.queueList.length} songs', style: const TextStyle(color: Colors.white60, fontSize: 13)),
                ]),
              ),
              Expanded(
                child: ListView.builder(
                  controller: sc, itemCount: audioHandler.queueList.length,
                  itemBuilder: (_, i) {
                    final item = audioHandler.queueList[i];
                    final isCur = i == audioHandler.curIdx;
                    return Container(
                      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
                      decoration: BoxDecoration(color: isCur ? Colors.white.withOpacity(0.14) : Colors.transparent, borderRadius: BorderRadius.circular(14)),
                      child: ListTile(
                        leading: Stack(alignment: Alignment.center, children: [
                          ClipRRect(borderRadius: BorderRadius.circular(8), child: Image.network(item.cover, width: 44, height: 44, fit: BoxFit.cover)),
                          if (isCur) Container(width: 44, height: 44, decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(8)), child: const Center(child: LiveWaveform(isPlaying: true, color: Colors.white))),
                        ]),
                        title: Text(item.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: isCur ? FontWeight.w800 : FontWeight.w600)),
                        subtitle: Text(item.artist, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white60, fontSize: 12)),
                        onTap: () { Navigator.pop(context); audioHandler.playTrack(item, newQueue: audioHandler.queueList, index: i); },
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: ConvxSettings.instance,
      builder: (_, __) {
        final s = ConvxSettings.instance;
        return ValueListenableBuilder<YTrack?>(
          valueListenable: widget.nowTrack,
          builder: (_, t, __) {
            if (t == null) return const SizedBox.shrink();
            _loadLyrics(t);
            final isLiked = widget.liked.any((e) => e.id == t.id);
            final hasTimedLyrics = _lyrics.any((l) => l.timeMs > 0);
            final bgBase = Color.lerp(const Color(0xFF14161A), widget.accent, 0.35)!;
            return Scaffold(
              backgroundColor: bgBase,
              body: Stack(
                fit: StackFit.expand,
                children: [
                  if (!_showLyrics && t.cover.isNotEmpty)
                    Align(
                      alignment: Alignment.topCenter,
                      child: ShaderMask(
                        shaderCallback: (rect) => const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Colors.white, Colors.white, Colors.transparent], stops: [0.0, 0.62, 1.0]).createShader(rect),
                        blendMode: BlendMode.dstIn,
                        child: Image.network(t.cover, width: double.infinity, height: MediaQuery.of(context).size.height * 0.56, fit: BoxFit.cover),
                      ),
                    )
                  else if (t.cover.isNotEmpty) ...[
                    Image.network(t.cover, fit: BoxFit.cover),
                    BackdropFilter(filter: ui.ImageFilter.blur(sigmaX: 55, sigmaY: 55), child: Container(color: Colors.black.withOpacity(0.6))),
                  ],
                  SafeArea(
                    child: GestureDetector(
                      onVerticalDragEnd: (d) { if ((d.primaryVelocity ?? 0) > 350) Navigator.pop(context); },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 8),
                        child: Column(
                          children: [
                            if (_showLyrics)
                              Row(children: [
                                ClipRRect(borderRadius: BorderRadius.circular(12), child: Image.network(t.cover, width: 52, height: 52, fit: BoxFit.cover)),
                                const SizedBox(width: 12),
                                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                  Text(t.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                                  Text(t.artist, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white70, fontSize: 13)),
                                ])),
                                IconButton(icon: const Icon(Icons.close_fullscreen_rounded), onPressed: () => setState(() => _showLyrics = false)),
                              ])
                            else
                              Row(children: [
                                IconButton(icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 32), onPressed: () => Navigator.pop(context)),
                                const Spacer(),
                              ]),
                            if (_showLyrics)
                              Expanded(
                                child: StreamBuilder<Duration>(
                                  stream: AudioService.position,
                                  builder: (_, snap) {
                                    final posMs = (snap.data ?? Duration.zero).inMilliseconds;
                                    int activeIdx = 0;
                                    if (hasTimedLyrics) {
                                      for (int i = 0; i < _lyrics.length; i++) {
                                        if (posMs >= _lyrics[i].timeMs) activeIdx = i;
                                      }
                                      if (s.autoScrollLyrics && activeIdx != _lastLyrIdx && _lyrCtrl.hasClients) {
                                        _lastLyrIdx = activeIdx;
                                        WidgetsBinding.instance.addPostFrameCallback((_) {
                                          if (_lyrCtrl.hasClients) _lyrCtrl.animateTo((activeIdx * 54.0).clamp(0.0, _lyrCtrl.position.maxScrollExtent), duration: const Duration(milliseconds: 350), curve: Curves.easeOutCubic);
                                        });
                                      }
                                    }
                                    return _lyrics.isEmpty
                                        ? const Center(child: Text('Текст для этого трека не найден', style: TextStyle(color: Colors.white54)))
                                        : ListView.builder(
                                            controller: _lyrCtrl, padding: const EdgeInsets.symmetric(vertical: 40),
                                            itemCount: _lyrics.length,
                                            itemBuilder: (_, i) {
                                              final act = !hasTimedLyrics || i == activeIdx;
                                              final txt = Text(_lyrics[i].text, style: TextStyle(fontSize: act ? 23 : 20, fontWeight: FontWeight.w800, color: act ? Colors.white : Colors.white38, shadows: (act && hasTimedLyrics && s.glowingLyrics) ? [Shadow(color: widget.accent.withOpacity(0.8), blurRadius: 18)] : null));
                                              return GestureDetector(
                                                onTap: hasTimedLyrics ? () => audioHandler.seek(Duration(milliseconds: _lyrics[i].timeMs)) : null,
                                                child: Padding(
                                                  padding: const EdgeInsets.symmetric(vertical: 8),
                                                  child: (!act && s.appleLyricsBlur) ? ImageFiltered(imageFilter: ui.ImageFilter.blur(sigmaX: 1.6, sigmaY: 1.6), child: txt) : txt,
                                                ),
                                              );
                                            },
                                          );
                                  },
                                ),
                              )
                            else ...[
                              const Spacer(),
                              Hero(tag: 'convx_mini_player', child: Material(color: Colors.transparent, child: const SizedBox(height: 10))),
                              Row(children: [
                                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                  Text(t.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w900)),
                                  const SizedBox(height: 2),
                                  Text(t.artist, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white70, fontSize: 15, fontWeight: FontWeight.w600)),
                                ])),
                                GestureDetector(
                                  onTap: () => widget.onStartWave(t),
                                  child: LiquidGlass3D(borderRadius: 20, padding: const EdgeInsets.all(10), child: const Icon(Icons.more_horiz_rounded, size: 22)),
                                ),
                                const SizedBox(width: 8),
                                GestureDetector(
                                  onTap: () { widget.onToggleLike(t); setState(() {}); },
                                  child: LiquidGlass3D(borderRadius: 20, padding: const EdgeInsets.all(10), child: Icon(isLiked ? Icons.favorite_rounded : Icons.favorite_border_rounded, color: isLiked ? widget.accent : Colors.white, size: 22)),
                                ),
                              ]),
                            ],
                            const SizedBox(height: 12),
                            StreamBuilder<Duration>(
                              stream: AudioService.position,
                              builder: (_, snap) {
                                final pos = snap.data ?? Duration.zero;
                                final dur = audioHandler.player.duration?.inMilliseconds ?? (t.durationMs > 0 ? t.durationMs : 1);
                                return Column(children: [
                                  WavySeekBar(progress: pos.inMilliseconds / dur.clamp(1, 99999999), style: s.seekStyle, accent: widget.accent, onSeek: (v) => audioHandler.seek(Duration(milliseconds: (v * dur).toInt()))),
                                  Row(children: [
                                    Text(_fmt(pos.inMilliseconds), style: const TextStyle(color: Colors.white60, fontSize: 12)),
                                    const Spacer(),
                                    Container(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3), decoration: BoxDecoration(color: Colors.white12, borderRadius: BorderRadius.circular(12)), child: Text(s.hqAudio ? '✦ 320 KBPS' : '✦ AUTO', style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: Colors.white70))),
                                    const Spacer(),
                                    Text(_fmt(dur), style: const TextStyle(color: Colors.white60, fontSize: 12)),
                                  ]),
                                ]);
cat << 'EOF' >> ~/my_player/lib/main.dart
                              },
                            ),
                            const SizedBox(height: 10),
                            StreamBuilder<PlaybackState>(
                              stream: audioHandler.playbackState,
                              builder: (_, snap) {
                                final playing = snap.data?.playing ?? false;
                                return Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
                                  IconButton(icon: const Icon(Icons.fast_rewind_rounded, size: 42), onPressed: () => audioHandler.skipToPrevious()),
                                  GestureDetector(
                                    onTap: () => playing ? audioHandler.pause() : audioHandler.play(),
                                    child: Container(width: 72, height: 72, decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle), child: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded, color: Colors.black, size: 42)),
                                  ),
                                  IconButton(icon: const Icon(Icons.fast_forward_rounded, size: 42), onPressed: () => audioHandler.skipToNext()),
                                ]);
                              },
                            ),
                            if (!s.hideVolumeBar)
                              Row(children: [
                                const Icon(Icons.volume_mute_rounded, size: 18, color: Colors.white54),
                                Expanded(child: Slider(value: _vol, activeColor: Colors.white, inactiveColor: Colors.white24, onChanged: (v) { setState(() => _vol = v); audioHandler.player.setVolume(v); })),
                                const Icon(Icons.volume_up_rounded, size: 18, color: Colors.white54),
                              ]),
                            Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                              IconButton(icon: const Icon(Icons.queue_music_rounded, size: 26, color: Colors.white), onPressed: () => _openQueueSheet(t)),
                              GestureDetector(
                                onTap: () => widget.onStartWave(t),
                                child: LiquidGlass3D(borderRadius: 20, padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8), child: Row(children: [Icon(Icons.auto_awesome, color: widget.accent, size: 16), const SizedBox(width: 6), const Text('Моя волна', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12))])),
                              ),
                              IconButton(icon: Icon(Icons.chat_bubble_outline_rounded, size: 24, color: _showLyrics ? widget.accent : Colors.white), onPressed: () => setState(() => _showLyrics = !_showLyrics)),
                            ]),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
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
      height: MediaQuery.of(context).size.height * 0.85, padding: const EdgeInsets.all(16),
      decoration: const BoxDecoration(color: Color(0xFF121217), borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
      child: Column(children: [
        TextField(
          autofocus: true,
          decoration: InputDecoration(hintText: 'Поиск треков и артистов...', prefixIcon: const Icon(Icons.search), filled: true, fillColor: Colors.white10, border: OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: BorderSide.none)),
          onSubmitted: (q) async { final r = await YandexApi.search(q); if (mounted) setState(() => _res = r); },
        ),
        const SizedBox(height: 12),
        Expanded(child: ListView.builder(itemCount: _res.length, itemBuilder: (_, i) => ListTile(
          leading: ClipRRect(borderRadius: BorderRadius.circular(8), child: Image.network(_res[i].cover, width: 44, height: 44, fit: BoxFit.cover)),
          title: Text(_res[i].title, maxLines: 1), subtitle: Text(_res[i].artist, maxLines: 1),
          onTap: () { Navigator.pop(context); widget.onPlay(_res[i]); },
        ))),
      ]),
    );
  }
}
                              },
                            ),
                            const SizedBox(height: 10),
                            StreamBuilder<PlaybackState>(
                              stream: audioHandler.playbackState,
                              builder: (_, snap) {
                                final playing = snap.data?.playing ?? false;
                                return Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
                                  IconButton(icon: const Icon(Icons.fast_rewind_rounded, size: 42), onPressed: () => audioHandler.skipToPrevious()),
                                  GestureDetector(
                                    onTap: () => playing ? audioHandler.pause() : audioHandler.play(),
                                    child: Container(width: 72, height: 72, decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle), child: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded, color: Colors.black, size: 42)),
                                  ),
                                  IconButton(icon: const Icon(Icons.fast_forward_rounded, size: 42), onPressed: () => audioHandler.skipToNext()),
                                ]);
                              },
                            ),
                            if (!s.hideVolumeBar)
                              Row(children: [
                                const Icon(Icons.volume_mute_rounded, size: 18, color: Colors.white54),
                                Expanded(child: Slider(value: _vol, activeColor: Colors.white, inactiveColor: Colors.white24, onChanged: (v) { setState(() => _vol = v); audioHandler.player.setVolume(v); })),
                                const Icon(Icons.volume_up_rounded, size: 18, color: Colors.white54),
                              ]),
                            Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                              IconButton(icon: const Icon(Icons.queue_music_rounded, size: 26, color: Colors.white), onPressed: () => _openQueueSheet(t)),
                              GestureDetector(
                                onTap: () => widget.onStartWave(t),
                                child: LiquidGlass3D(borderRadius: 20, padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8), child: Row(children: [Icon(Icons.auto_awesome, color: widget.accent, size: 16), const SizedBox(width: 6), const Text('Моя волна', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12))])),
                              ),
                              IconButton(icon: Icon(Icons.chat_bubble_outline_rounded, size: 24, color: _showLyrics ? widget.accent : Colors.white), onPressed: () => setState(() => _showLyrics = !_showLyrics)),
                            ]),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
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
      height: MediaQuery.of(context).size.height * 0.85, padding: const EdgeInsets.all(16),
      decoration: const BoxDecoration(color: Color(0xFF121217), borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
      child: Column(children: [
        TextField(
          autofocus: true,
          decoration: InputDecoration(hintText: 'Поиск треков и артистов...', prefixIcon: const Icon(Icons.search), filled: true, fillColor: Colors.white10, border: OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: BorderSide.none)),
          onSubmitted: (q) async { final r = await YandexApi.search(q); if (mounted) setState(() => _res = r); },
        ),
        const SizedBox(height: 12),
        Expanded(child: ListView.builder(itemCount: _res.length, itemBuilder: (_, i) => ListTile(
          leading: ClipRRect(borderRadius: BorderRadius.circular(8), child: Image.network(_res[i].cover, width: 44, height: 44, fit: BoxFit.cover)),
          title: Text(_res[i].title, maxLines: 1), subtitle: Text(_res[i].artist, maxLines: 1),
          onTap: () { Navigator.pop(context); widget.onPlay(_res[i]); },
        ))),
      ]),
    );
  }
}
