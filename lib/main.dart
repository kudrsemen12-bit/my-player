import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_displaymode/flutter_displaymode.dart';
import 'package:http/http.dart' as http;
import 'package:just_audio/just_audio.dart';
import 'package:audio_service/audio_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

late AudioHandler _audioHandler;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try { await FlutterDisplayMode.setHighRefreshRate(); } catch (_) {}
  _audioHandler = await AudioService.init(
    builder: () => YandexAudioHandler(),
    config: const AudioServiceConfig(
      androidNotificationChannelId: 'com.liquidglass.ymusic.channel',
      androidNotificationChannelName: 'Glass Music',
      androidNotificationOngoing: true,
    ),
  );
  runApp(const LiquidGlassApp());
}
class YTrack {
  final String id, albumId, title, artist, thumb;
  final int durationMs;
  YTrack({required this.id, required this.albumId, required this.title, required this.artist, required this.thumb, this.durationMs = 0});
  factory YTrack.fromJson(Map<String, dynamic> j) {
    final t = j.containsKey('track') ? j['track'] : j;
    final artists = (t['artists'] as List?)?.map((a) => a['name']).join(', ') ?? 'Исполнитель';
    final albums = (t['albums'] as List?) ?? [];
    final albId = albums.isNotEmpty ? albums[0]['id'].toString() : '';
    final cover = (t['coverUri'] ?? (albums.isNotEmpty ? albums[0]['coverUri'] : null))?.toString() ?? '';
    final thumbUrl = cover.isNotEmpty ? 'https://${cover.replaceAll('%%', '600x600')}' : 'https://yandex.ru';
    return YTrack(id: t['id'].toString(), albumId: albId, title: t['title']?.toString() ?? 'Без названия', artist: artists, thumb: thumbUrl, durationMs: (t['durationMs'] as num?)?.toInt() ?? 0);
  }
}

class YArtist {
  final String id, name, cover;
  YArtist({required this.id, required this.name, required this.cover});
  factory YArtist.fromJson(Map<String, dynamic> j) {
    final a = j.containsKey('artist') ? j['artist'] : j;
    final c = (a['cover']?['uri'] ?? a['ogImage'] ?? '').toString();
    final url = c.isNotEmpty ? 'https://${c.replaceAll('%%', '300x300')}' : 'https://yandex.ru';
    return YArtist(id: a['id'].toString(), name: a['name']?.toString() ?? 'Артист', cover: url);
  }
}

class YandexApi {
  static String token = '';
  static String uid = '';
  static bool highQuality = true;
  static Map<String, String> get _h => {'Authorization': 'OAuth $token', 'X-Yandex-Music-Client': 'YandexMusicAndroid/24023621', 'User-Agent': 'Yandex-Music-API'};
  static Uri _u(String path, [Map<String, String>? q]) => Uri.https('api.music.yandex.net', path, q);

  static Future<bool> initAccount(String t) async {
    token = t.trim();
    if (token.isEmpty) return false;
    final res = await http.get(_u('/account/status'), headers: _h);
    if (res.statusCode == 200) {
      uid = jsonDecode(utf8.decode(res.bodyBytes))['result']?['account']?['uid']?.toString() ?? '';
      return uid.isNotEmpty;
    }
    return false;
  }

  static Future<String?> getDirectAudioUrl(String trackId) async {
    final res = await http.get(_u('/tracks/$trackId/download-info'), headers: _h);
    if (res.statusCode != 200) return null;
    final list = (jsonDecode(utf8.decode(res.bodyBytes))['result'] as List?) ?? [];
    if (list.isEmpty) return null;
    list.sort((a, b) => ((b['bitrateInKbps'] as num?) ?? 0).compareTo((a['bitrateInKbps'] as num?) ?? 0));
    final chosen = highQuality ? list.first : list.last;
    final xml = jsonDecode(utf8.decode((await http.get(Uri.parse('${chosen['downloadInfoUrl']}&format=json'), headers: _h)).bodyBytes));
    final sign = md5.convert(utf8.encode('XGRlBW9FXlekgbPrRHuSiA${xml['path'].substring(1)}${xml['s']}')).toString();
    return 'https://${xml['host']}/get-mp3/$sign/${xml['ts']}${xml['path']}';
  }
  static Future<void> setWaveSettings({String? mood, String? diversity, String? language}) async {
    final body = <String, dynamic>{};
    if (mood != null && mood != 'all') body['moodEnergy'] = mood;
    if (diversity != null && diversity != 'default') body['diversity'] = diversity;
    if (language != null && language != 'any') body['language'] = language;
    await http.post(_u('/rotor/station/user:onyourwave/settings2'), headers: {..._h, 'Content-Type': 'application/json'}, body: jsonEncode(body));
  }

  static Future<List<YTrack>> getWave({String station = 'user:onyourwave', String? lastId}) async {
    final res = await http.get(_u('/rotor/station/$station/tracks', lastId != null ? {'queue': lastId} : null), headers: _h);
    if (res.statusCode != 200) return [];
    return ((jsonDecode(utf8.decode(res.bodyBytes))['result']?['sequence'] as List?) ?? []).map((e) => YTrack.fromJson(e)).toList();
  }

  static Future<List<YTrack>> getAllLikes() async {
    if (uid.isEmpty) return [];
    final res = await http.get(_u('/users/$uid/likes/tracks'), headers: _h);
    if (res.statusCode != 200) return [];
    final raw = (jsonDecode(utf8.decode(res.bodyBytes))['result']?['library']?['tracks'] as List?) ?? [];
    final allIds = raw.map((e) => '${e['id']}:${e['albumId']}').toList();
    final List<YTrack> result = [];
    for (var i = 0; i < allIds.length; i += 100) {
      final chunk = allIds.sublist(i, math.min(i + 100, allIds.length)).join(',');
      final full = await http.post(_u('/tracks'), headers: _h, body: {'track-ids': chunk});
      if (full.statusCode == 200) result.addAll(((jsonDecode(utf8.decode(full.bodyBytes))['result'] as List?) ?? []).map((e) => YTrack.fromJson(e)));
    }
    return result;
  }

  static Future<List<YArtist>> getFavArtists() async {
    if (uid.isEmpty) return [];
    final res = await http.get(_u('/users/$uid/likes/artists'), headers: _h);
    if (res.statusCode != 200) return [];
    return ((jsonDecode(utf8.decode(res.bodyBytes))['result'] as List?) ?? []).map((e) => YArtist.fromJson(e)).toList();
  }

  static Future<List<YTrack>> getTopChart() async {
    final res = await http.get(_u('/landing3/chart'), headers: _h);
    if (res.statusCode != 200) return [];
    return ((jsonDecode(utf8.decode(res.bodyBytes))['result']?['chart']?['tracks'] as List?) ?? []).take(20).map((e) => YTrack.fromJson(e)).toList();
  }

  static Future<void> toggleLike(YTrack t, bool add) async {
    if (uid.isNotEmpty) await http.post(_u('/users/$uid/likes/tracks/${add ? 'add-multiple' : 'remove'}'), headers: _h, body: {'track-ids': '${t.id}:${t.albumId}'});
  }

  static Future<List<YTrack>> search(String q) async {
    final res = await http.get(_u('/search', {'text': q, 'page': '0', 'type': 'track'}), headers: _h);
    return res.statusCode == 200 ? ((jsonDecode(utf8.decode(res.bodyBytes))['result']?['tracks']?['results'] as List?) ?? []).map((e) => YTrack.fromJson(e)).toList() : [];
  }
}

class YandexAudioHandler extends BaseAudioHandler with SeekHandler {
  final player = AudioPlayer();
  List<YTrack> queueList = [];
  int curIdx = -1;

  YandexAudioHandler() {
    player.playbackEventStream.map(_tr).pipe(playbackState);
    player.processingStateStream.listen((s) { if (s == ProcessingState.completed) skipToNext(); });
  }

  PlaybackState _tr(PlaybackEvent e) => PlaybackState(
    controls: [MediaControl.skipToPrevious, if (player.playing) MediaControl.pause else MediaControl.play, MediaControl.skipToNext],
    systemActions: const {MediaAction.seek, MediaAction.seekForward, MediaAction.seekBackward},
    androidCompactActionIndices: <int>[0, 1, 2],
    processingState: const {ProcessingState.idle: AudioProcessingState.idle, ProcessingState.loading: AudioProcessingState.loading, ProcessingState.buffering: AudioProcessingState.buffering, ProcessingState.ready: AudioProcessingState.ready, ProcessingState.completed: AudioProcessingState.completed}[player.processingState]!,
    playing: player.playing, updatePosition: player.position, bufferedPosition: player.bufferedPosition, speed: player.speed,
  );

  Future<void> playTrack(YTrack item, {List<YTrack>? newQueue, int index = 0}) async {
    if (newQueue != null) { queueList = newQueue; curIdx = index; }
    mediaItem.add(MediaItem(id: item.id, title: item.title, artist: item.artist, artUri: Uri.parse(item.thumb), duration: Duration(milliseconds: item.durationMs)));
    final url = await YandexApi.getDirectAudioUrl(item.id);
    if (url != null) { await player.setUrl(url, headers: {'User-Agent': 'Yandex-Music-API'}); player.play(); }
  }

  @override Future<void> play() => player.play();
  @override Future<void> pause() => player.pause();
  @override Future<void> seek(Duration pos) => player.seek(pos);
  @override Future<void> skipToNext() async { if (curIdx + 1 < queueList.length) { curIdx++; await playTrack(queueList[curIdx]); } }
  @override Future<void> skipToPrevious() async { if (curIdx - 1 >= 0) { curIdx--; await playTrack(queueList[curIdx]); } }
}
class GlassTheme {
  final String name;
  final Color accent;
  final List<Color> bg;
  const GlassTheme(this.name, this.accent, this.bg);
}

const kThemes = [
  GlassTheme("Яндекс Золото", Color(0xFFFFCC00), [Color(0xFF0C0C10), Color(0xFF332406), Color(0xFF141824)]),
  GlassTheme("iOS Океан", Color(0xFF0A84FF), [Color(0xFF050B16), Color(0xFF0B2948), Color(0xFF081A2E)]),
  GlassTheme("Неон Киберпанк", Color(0xFFFF2D55), [Color(0xFF0D0814), Color(0xFF360B28), Color(0xFF140F2D)]),
  GlassTheme("Изумруд", Color(0xFF30D158), [Color(0xFF06120C), Color(0xFF0E3321), Color(0xFF081E17)]),
  GlassTheme("Аметист", Color(0xFFBF5AF2), [Color(0xFF0F081A), Color(0xFF2B104A), Color(0xFF140D29)]),
  GlassTheme("Графит Pro", Color(0xFFE5E5EA), [Color(0xFF09090B), Color(0xFF1C1C22), Color(0xFF101014)]),
];

class LiquidGlassApp extends StatelessWidget {
  const LiquidGlassApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(debugShowCheckedModeBanner: false, theme: ThemeData.dark(useMaterial3: true), home: const MainScreen());
}

class MainScreen extends StatefulWidget {
  const MainScreen({super.key});
  @override
  State<MainScreen> createState() => _MainScreenState();
}

class _MainScreenState extends State<MainScreen> with SingleTickerProviderStateMixin {
  late AnimationController _animCtrl;
  final _searchCtrl = TextEditingController();
  final _favFilterCtrl = TextEditingController();
  final _tokenCtrl = TextEditingController();
  int _tab = 0, _themeIdx = 0;
  double _blur = 18, _opacity = 0.13, _radius = 24, _glare = 0.35;
  String _waveMood = 'all', _waveDiv = 'default', _waveLang = 'any', _favQuery = '';
  bool _loading = false, _loggedIn = false, _autoWave = false, _hq = true, _highHz = true;
  List<YTrack> _favs = [], _searchRes = [], _topChart = [];
  List<YArtist> _artists = [];
  YTrack? _current;

  GlassTheme get _th => kThemes[_themeIdx];

  @override
  void initState() {
    super.initState();
    _animCtrl = AnimationController(vsync: this, duration: const Duration(seconds: 9))..repeat(reverse: true);
    _initSession();
    _audioHandler.mediaItem.listen((m) {
      if (m != null && mounted) setState(() => _current = YTrack(id: m.id, albumId: '', title: m.title, artist: m.artist ?? '', thumb: m.artUri.toString(), durationMs: m.duration?.inMilliseconds ?? 0));
    });
  }

  @override
  void dispose() { _animCtrl.dispose(); super.dispose(); }

  Future<void> _applyHz() async {
    try { if (_highHz) { await FlutterDisplayMode.setHighRefreshRate(); } else { await FlutterDisplayMode.setLowRefreshRate(); } } catch (_) {}
  }

  Future<void> _initSession() async {
    final p = await SharedPreferences.getInstance();
    setState(() {
      _themeIdx = p.getInt('th') ?? 0; _blur = p.getDouble('blur') ?? 18;
      _opacity = p.getDouble('op') ?? 0.13; _radius = p.getDouble('rad') ?? 24;
      _glare = p.getDouble('glare') ?? 0.35; _autoWave = p.getBool('auto') ?? false;
      _hq = p.getBool('hq') ?? true; _highHz = p.getBool('hz') ?? true; YandexApi.highQuality = _hq;
    });
    _applyHz();
    final savedToken = p.getString('ym_token') ?? '';
    if (savedToken.isNotEmpty) {
      _tokenCtrl.text = savedToken;
      if (await YandexApi.initAccount(savedToken)) {
        setState(() { _loggedIn = true; _loading = true; });
        final res = await Future.wait([YandexApi.getAllLikes(), YandexApi.getFavArtists(), YandexApi.getTopChart()]);
        if (mounted) {
          setState(() { _favs = res[0] as List<YTrack>; _artists = res[1] as List<YArtist>; _topChart = res[2] as List<YTrack>; _loading = false; });
          if (_autoWave && _current == null) _playWave();
        }
      }
    }
  }

  Future<void> _saveUi() async {
    final p = await SharedPreferences.getInstance();
    await p.setInt('th', _themeIdx); await p.setDouble('blur', _blur); await p.setDouble('op', _opacity);
    await p.setDouble('rad', _radius); await p.setDouble('glare', _glare);
    await p.setBool('auto', _autoWave); await p.setBool('hq', _hq); await p.setBool('hz', _highHz);
    YandexApi.highQuality = _hq; _applyHz();
  }

  Future<void> _saveToken(String t) async {
    setState(() => _loading = true);
    if (await YandexApi.initAccount(t)) {
      final p = await SharedPreferences.getInstance();
      await p.setString('ym_token', t.trim());
      await _initSession();
      setState(() => _tab = 0);
    } else {
      setState(() => _loading = false);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Неверный токен Яндекс Музыки')));
    }
  }

  Future<void> _toggleFav(YTrack t) async {
    final exists = _favs.any((x) => x.id == t.id);
    setState(() { if (exists) { _favs.removeWhere((x) => x.id == t.id); } else { _favs.insert(0, t); } });
    await YandexApi.toggleLike(t, !exists);
  }

  Future<void> _playWave([String station = 'user:onyourwave']) async {
    if (!_loggedIn) { setState(() => _tab = 2); return; }
    setState(() => _loading = true);
    if (station == 'user:onyourwave') await YandexApi.setWaveSettings(mood: _waveMood, diversity: _waveDiv, language: _waveLang);
    final wave = await YandexApi.getWave(station: station, lastId: _current?.id);
    setState(() { _searchRes = wave; _loading = false; });
    if (wave.isNotEmpty) (_audioHandler as YandexAudioHandler).playTrack(wave[0], newQueue: wave, index: 0);
  }

  Future<void> _doSearch(String q) async {
    if (!_loggedIn) { setState(() => _tab = 2); return; }
    if (q.trim().isEmpty) return;
    setState(() => _loading = true);
    final res = await YandexApi.search(q);
    setState(() { _searchRes = res; _loading = false; });
  }

  String _fmtDur(Duration d) => '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';

  Widget liquidGlass({required Widget child, double? r, EdgeInsets? pad, VoidCallback? onTap}) {
    final rad = r ?? _radius;
    return RepaintBoundary(
      child: GestureDetector(
        onTap: onTap,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(rad),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: _blur, sigmaY: _blur),
            child: Container(
              padding: pad ?? const EdgeInsets.all(14),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(rad),
                gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Colors.white.withOpacity(_opacity + (_glare * 0.14)), Colors.white.withOpacity(_opacity * 0.5)]),
                border: Border.all(color: Colors.white.withOpacity(_glare), width: 1.2),
              ),
              child: child,
            ),
          ),
        ),
      ),
    );
  }
  void _openWaveSheet() {
    showModalBottomSheet(
      context: context, backgroundColor: Colors.transparent,
      builder: (_) => StatefulBuilder(
        builder: (ctx, setM) => Container(
          padding: const EdgeInsets.all(22),
          decoration: BoxDecoration(gradient: LinearGradient(colors: _th.bg), borderRadius: const BorderRadius.vertical(top: Radius.circular(30))),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text("Настройка Моей волны", style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
            const SizedBox(height: 12),
            const Text("Настроение", style: TextStyle(color: Colors.white70, fontSize: 13)),
            Wrap(spacing: 8, children: {'all': 'Любое', 'active': 'Бодрое', 'fun': 'Веселое', 'calm': 'Спокойное', 'sad': 'Грустное'}.entries.map((e) => ChoiceChip(label: Text(e.value), selected: _waveMood == e.key, selectedColor: _th.accent.withOpacity(0.4), onSelected: (_) { setState(() => _waveMood = e.key); setM(() {}); })).toList()),
            const SizedBox(height: 10),
            const Text("Характер", style: TextStyle(color: Colors.white70, fontSize: 13)),
            Wrap(spacing: 8, children: {'default': 'По умолчанию', 'favorite': 'Любимое', 'discover': 'Незнакомое', 'popular': 'Популярное'}.entries.map((e) => ChoiceChip(label: Text(e.value), selected: _waveDiv == e.key, selectedColor: _th.accent.withOpacity(0.4), onSelected: (_) { setState(() => _waveDiv = e.key); setM(() {}); })).toList()),
            const SizedBox(height: 10),
            const Text("Язык", style: TextStyle(color: Colors.white70, fontSize: 13)),
            Wrap(spacing: 8, children: {'any': 'Любой', 'russian': 'Русский', 'not-russian': 'Иностранный', 'without-words': 'Без слов'}.entries.map((e) => ChoiceChip(label: Text(e.value), selected: _waveLang == e.key, selectedColor: _th.accent.withOpacity(0.4), onSelected: (_) { setState(() => _waveLang = e.key); setM(() {}); })).toList()),
            const SizedBox(height: 14),
            SizedBox(width: double.infinity, child: ElevatedButton(style: ElevatedButton.styleFrom(backgroundColor: _th.accent, foregroundColor: Colors.black), onPressed: () { Navigator.pop(ctx); _playWave(); }, child: const Text("Запустить с этим вайбом", style: TextStyle(fontWeight: FontWeight.bold)))),
          ]),
        ),
      ),
    );
  }

  void _openFullPlayer() {
    if (_current == null) return;
    final p = (_audioHandler as YandexAudioHandler).player;
    showModalBottomSheet(
      context: context, isScrollControlled: true, backgroundColor: Colors.transparent,
      builder: (_) => StatefulBuilder(
        builder: (ctx, setModal) => Container(
          height: MediaQuery.of(context).size.height * 0.92,
          decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: _th.bg), borderRadius: const BorderRadius.vertical(top: Radius.circular(34))),
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [IconButton(icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 32), onPressed: () => Navigator.pop(ctx)), const Text("Моя волна • Яндекс", style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15)), IconButton(icon: const Icon(Icons.tune_rounded), onPressed: () { Navigator.pop(ctx); _openWaveSheet(); })]),
            ClipRRect(borderRadius: BorderRadius.circular(_radius), child: Image.network(_current!.thumb, width: 280, height: 280, fit: BoxFit.cover)),
            Row(children: [
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(_current!.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold)), Text(_current!.artist, maxLines: 1, style: const TextStyle(fontSize: 15, color: Colors.white70))])),
              IconButton(icon: Icon(_favs.any((x) => x.id == _current!.id) ? Icons.favorite_rounded : Icons.favorite_border_rounded, color: _th.accent, size: 30), onPressed: () { _toggleFav(_current!); setModal(() {}); }),
            ]),
            StreamBuilder<Duration>(stream: p.positionStream, builder: (_, snap) {
              final pos = snap.data ?? Duration.zero;
              final tot = p.duration ?? Duration(milliseconds: _current!.durationMs);
              final maxMs = tot.inMilliseconds > 0 ? tot.inMilliseconds.toDouble() : 1.0;
              return Column(children: [
                Slider(value: pos.inMilliseconds.clamp(0, maxMs.toInt()).toDouble(), min: 0, max: maxMs, activeColor: _th.accent, onChanged: (v) => p.seek(Duration(milliseconds: v.toInt()))),
                Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [Text(_fmtDur(pos), style: const TextStyle(fontSize: 12, color: Colors.white70)), Text(_fmtDur(tot), style: const TextStyle(fontSize: 12, color: Colors.white70))]),
              ]);
            }),
            StreamBuilder<PlaybackState>(stream: _audioHandler.playbackState, builder: (_, snap) {
              final playing = snap.data?.playing ?? false;
              return Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
                IconButton(icon: const Icon(Icons.skip_previous_rounded, size: 42), onPressed: _audioHandler.skipToPrevious),
                CircleAvatar(radius: 36, backgroundColor: _th.accent, child: IconButton(icon: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded, color: Colors.black, size: 40), onPressed: playing ? _audioHandler.pause : _audioHandler.play)),
                IconButton(icon: const Icon(Icons.skip_next_rounded, size: 42), onPressed: _audioHandler.skipToNext),
              ]);
            }),
            liquidGlass(onTap: () { Navigator.pop(ctx); _playWave('track:${_current!.id}'); }, child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [Icon(Icons.auto_awesome, color: _th.accent), const SizedBox(width: 8), Flexible(child: Text("Волна по треку: ${_current!.title}", maxLines: 1, overflow: TextOverflow.ellipsis))])),
          ]),
        ),
      ),
    );
  }
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: AnimatedBuilder(
        animation: _animCtrl,
        builder: (_, child) {
          final v = _animCtrl.value;
          return Container(
            decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment(-1 + v * 0.6, -1), end: Alignment(1, 1 - v * 0.6), colors: _th.bg)),
            child: Stack(children: [
              Positioned(top: 60 + math.sin(v * math.pi) * 40, left: -40 + v * 60, child: Container(width: 240, height: 240, decoration: BoxDecoration(shape: BoxShape.circle, color: _th.accent.withOpacity(0.18)))),
              Positioned(bottom: 140 - math.cos(v * math.pi) * 40, right: -50 + v * 50, child: Container(width: 260, height: 260, decoration: BoxDecoration(shape: BoxShape.circle, color: _th.accent.withOpacity(0.14)))),
              child!,
            ]),
          );
        },
        child: SafeArea(child: Stack(children: [
          Padding(padding: const EdgeInsets.fromLTRB(16, 12, 16, 155), child: AnimatedSwitcher(duration: const Duration(milliseconds: 280), child: KeyedSubtree(key: ValueKey(_tab), child: _tab == 0 ? _buildHome() : (_tab == 1 ? _buildFavs() : _buildSettings())))),
          Positioned(left: 16, right: 16, bottom: 10, child: _buildDock()),
        ])),
      ),
    );
  }

  Widget _trackTile(YTrack t, List<YTrack> q, int idx, {bool liked = false}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: liquidGlass(r: _radius * 0.75, pad: const EdgeInsets.all(10), onTap: () => (_audioHandler as YandexAudioHandler).playTrack(t, newQueue: q, index: idx), child: Row(children: [
        ClipRRect(borderRadius: BorderRadius.circular(10), child: Image.network(t.thumb, width: 48, height: 48, fit: BoxFit.cover)),
        const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(t.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)), Text(t.artist, maxLines: 1, style: const TextStyle(color: Colors.white70, fontSize: 12))])),
        Icon(liked ? Icons.favorite_rounded : Icons.play_arrow_rounded, color: liked ? _th.accent : Colors.white),
      ])),
    );
  }

  Widget _buildHome() {
    return ListView(children: [
      if (!_loggedIn) Padding(padding: const EdgeInsets.only(bottom: 12), child: liquidGlass(onTap: () => setState(() => _tab = 2), child: Row(children: [Icon(Icons.login_rounded, color: _th.accent), const SizedBox(width: 12), const Expanded(child: Text("Войдите в Яндекс Музыку во вкладке Настройки", style: TextStyle(fontWeight: FontWeight.w600)))]))),
      Row(children: [
        Expanded(child: liquidGlass(r: _radius * 0.75, pad: const EdgeInsets.symmetric(horizontal: 14, vertical: 4), child: TextField(controller: _searchCtrl, decoration: const InputDecoration(hintText: "Поиск в Яндекс Музыке...", border: InputBorder.none), onSubmitted: _doSearch))),
        const SizedBox(width: 8),
        liquidGlass(r: _radius * 0.75, onTap: () => _doSearch(_searchCtrl.text), child: const Icon(Icons.search_rounded)),
      ]),
      const SizedBox(height: 16),
      liquidGlass(
        pad: const EdgeInsets.all(20), onTap: _playWave,
        child: Row(children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [Icon(Icons.auto_awesome, color: _th.accent), const SizedBox(width: 8), const Text("Моя волна", style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold))]),
            const SizedBox(height: 4),
            Text("Вайб: $_waveMood • $_waveDiv", style: const TextStyle(color: Colors.white70, fontSize: 12)),
          ])),
          IconButton(icon: const Icon(Icons.tune_rounded), onPressed: _openWaveSheet),
          CircleAvatar(radius: 26, backgroundColor: _th.accent, child: const Icon(Icons.play_arrow_rounded, color: Colors.black, size: 32)),
        ]),
      ),
      if (_loading) const Padding(padding: EdgeInsets.all(20), child: Center(child: CircularProgressIndicator())),
      if (_artists.isNotEmpty) ...[
        const SizedBox(height: 18),
        const Text("Любимые артисты", style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
        const SizedBox(height: 10),
        SizedBox(height: 112, child: ListView.separated(
          scrollDirection: Axis.horizontal, itemCount: _artists.length, separatorBuilder: (_, __) => const SizedBox(width: 12),
          itemBuilder: (_, i) => GestureDetector(
            onTap: () => _playWave('artist:${_artists[i].id}'),
            child: SizedBox(width: 82, child: Column(children: [
              CircleAvatar(radius: 36, backgroundImage: NetworkImage(_artists[i].cover)),
              const SizedBox(height: 6),
              Text(_artists[i].name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500)),
            ])),
          ),
        )),
      ],
      if (_searchRes.isNotEmpty) ...[
        const SizedBox(height: 16),
        const Text("Поток / Поиск", style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
        const SizedBox(height: 10),
        ..._searchRes.asMap().entries.map((e) => _trackTile(e.value, _searchRes, e.key)),
      ],
      if (_topChart.isNotEmpty) ...[
        const SizedBox(height: 16),
        const Text("Топ по прослушиваниям", style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
        const SizedBox(height: 10),
        ..._topChart.asMap().entries.map((e) => _trackTile(e.value, _topChart, e.key)),
      ],
    ]);
  }

  Widget _buildFavs() {
    final filtered = _favQuery.isEmpty ? _favs : _favs.where((t) => t.title.toLowerCase().contains(_favQuery) || t.artist.toLowerCase().contains(_favQuery)).toList();
    return ListView(children: [
      Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [Text("Мне нравится (${_favs.length})", style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold)), IconButton(icon: const Icon(Icons.sync_rounded), onPressed: _initSession)]),
      const SizedBox(height: 8),
      liquidGlass(r: _radius * 0.75, pad: const EdgeInsets.symmetric(horizontal: 14, vertical: 2), child: TextField(controller: _favFilterCtrl, decoration: const InputDecoration(hintText: "Фильтр по моим трекам...", border: InputBorder.none, icon: Icon(Icons.search_rounded, size: 20)), onChanged: (v) => setState(() => _favQuery = v.trim().toLowerCase()))),
      const SizedBox(height: 12),
      ...filtered.asMap().entries.map((e) => _trackTile(e.value, filtered, e.key, liked: true)),
    ]);
  }
  Widget _buildSettings() {
    const authUrl = 'https://oauth.yandex.ru/authorize?response_type=token&client_id=23cabbbdc6cd418abb4b39c32c41195d';
    return ListView(children: [
      const Text("Настройки и 120 Гц", style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
      const SizedBox(height: 14),
      liquidGlass(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text("Цветовая тема Liquid Glass", style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15)),
        const SizedBox(height: 10),
        Wrap(spacing: 10, runSpacing: 10, children: kThemes.asMap().entries.map((e) {
          final sel = e.key == _themeIdx;
          return GestureDetector(
            onTap: () { setState(() => _themeIdx = e.key); _saveUi(); },
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 250),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(color: sel ? e.value.accent.withOpacity(0.28) : Colors.white.withOpacity(0.06), borderRadius: BorderRadius.circular(14), border: Border.all(color: sel ? e.value.accent : Colors.white24, width: 1.5)),
              child: Row(mainAxisSize: MainAxisSize.min, children: [CircleAvatar(radius: 7, backgroundColor: e.value.accent), const SizedBox(width: 8), Text(e.value.name, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600))]),
            ),
          );
        }).toList()),
        const Divider(height: 24, color: Colors.white12),
        Text("Размытие стекла (Blur): ${_blur.toInt()}"),
        Slider(value: _blur, min: 0, max: 35, activeColor: _th.accent, onChanged: (v) { setState(() => _blur = v); _saveUi(); }),
        Text("Плотность стекла: ${(_opacity * 100).toInt()}%"),
        Slider(value: _opacity, min: 0.04, max: 0.30, activeColor: _th.accent, onChanged: (v) { setState(() => _opacity = v); _saveUi(); }),
        Text("Скругление углов: ${_radius.toInt()}"),
        Slider(value: _radius, min: 10, max: 34, activeColor: _th.accent, onChanged: (v) { setState(() => _radius = v); _saveUi(); }),
        Text("Свечение граней (Блик): ${(_glare * 100).toInt()}%"),
        Slider(value: _glare, min: 0.05, max: 0.70, activeColor: _th.accent, onChanged: (v) { setState(() => _glare = v); _saveUi(); }),
      ])),
      const SizedBox(height: 16),
      liquidGlass(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text("Экран и Звук", style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15)),
        SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text("Максимальная герцовка (120 Гц)"), activeColor: _th.accent, value: _highHz, onChanged: (v) { setState(() => _highHz = v); _saveUi(); }),
        SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text("Максимальный битрейт (320 kbps)"), activeColor: _th.accent, value: _hq, onChanged: (v) { setState(() => _hq = v); _saveUi(); }),
        SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text("Автозапуск Моей волны при входе"), activeColor: _th.accent, value: _autoWave, onChanged: (v) { setState(() => _autoWave = v); _saveUi(); }),
      ])),
      const SizedBox(height: 16),
      liquidGlass(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(_loggedIn ? "Аккаунт Яндекс ID: ${YandexApi.uid}" : "Авторизация Яндекс Музыки", style: TextStyle(fontWeight: FontWeight.w600, color: _loggedIn ? Colors.greenAccent : Colors.white)),
        const SizedBox(height: 8),
        ElevatedButton.icon(icon: const Icon(Icons.copy_rounded), label: const Text("Скопировать ссылку входа"), onPressed: () { Clipboard.setData(const ClipboardData(text: authUrl)); ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Ссылка скопирована!'))); }),
        TextField(controller: _tokenCtrl, decoration: const InputDecoration(hintText: "Токен y0_...")),
        const SizedBox(height: 8),
        ElevatedButton(onPressed: () => _saveToken(_tokenCtrl.text), child: const Text("Войти и синхронизировать")),
      ])),
    ]);
  }

  Widget _buildDock() {
    final alignX = _tab == 0 ? -1.0 : (_tab == 1 ? 0.0 : 1.0);
    return Column(mainAxisSize: MainAxisSize.min, children: [
      if (_current != null)
        liquidGlass(r: _radius * 0.85, pad: const EdgeInsets.all(8), onTap: _openFullPlayer, child: Row(children: [
          ClipRRect(borderRadius: BorderRadius.circular(10), child: Image.network(_current!.thumb, width: 44, height: 44, fit: BoxFit.cover)),
          const SizedBox(width: 10),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(_current!.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
            Text(_current!.artist, maxLines: 1, style: const TextStyle(color: Colors.white70, fontSize: 11)),
          ])),
          IconButton(icon: Icon(_favs.any((x) => x.id == _current!.id) ? Icons.favorite_rounded : Icons.favorite_border_rounded, color: _th.accent), onPressed: () => _toggleFav(_current!)),
          StreamBuilder<PlaybackState>(stream: _audioHandler.playbackState, builder: (_, snap) {
            final playing = snap.data?.playing ?? false;
            return IconButton(icon: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded, size: 30), onPressed: playing ? _audioHandler.pause : _audioHandler.play);
          }),
        ])),
      const SizedBox(height: 8),
      liquidGlass(
        r: 30, pad: const EdgeInsets.all(5),
        child: SizedBox(
          height: 54,
          child: Stack(children: [
            AnimatedAlign(
              duration: const Duration(milliseconds: 380),
              curve: Curves.easeOutBack,
              alignment: Alignment(alignX, 0),
              child: FractionallySizedBox(
                widthFactor: 0.333,
                child: Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(25),
                    gradient: LinearGradient(colors: [_th.accent.withOpacity(0.35), Colors.white.withOpacity(0.18)]),
                    border: Border.all(color: Colors.white.withOpacity(_glare + 0.15), width: 1.2),
                  ),
                ),
              ),
            ),
            Row(children: [
              _navBtn(Icons.home_rounded, "Меню", 0),
              _navBtn(Icons.favorite_rounded, "Любимое", 1),
              _navBtn(Icons.tune_rounded, "Настройки", 2),
            ]),
          ]),
        ),
      ),
    ]);
  }

  Widget _navBtn(IconData ico, String lbl, int idx) {
    final act = _tab == idx;
    return Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => setState(() => _tab = idx),
        child: AnimatedScale(
          scale: act ? 1.08 : 0.95,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOutBack,
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(ico, color: act ? _th.accent : Colors.white70, size: 22),
            Text(lbl, style: TextStyle(fontSize: 10, fontWeight: act ? FontWeight.bold : FontWeight.normal, color: act ? _th.accent : Colors.white70)),
          ]),
        ),
      ),
    );
  }
}
