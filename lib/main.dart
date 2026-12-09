import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:just_audio/just_audio.dart';
import 'package:audio_service/audio_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

late AudioHandler _audioHandler;
ui.FragmentProgram? _convxProgram;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try { _convxProgram = await ui.FragmentProgram.fromAsset('shaders/convx_glass.frag'); } catch (_) {}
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

Future<Color?> extractDominantColor(String url) async {
  try {
    final res = await http.get(Uri.parse(url));
    if (res.statusCode != 200) return null;
    final codec = await ui.instantiateImageCodec(res.bodyBytes, targetWidth: 24, targetHeight: 24);
    final frame = await codec.getNextFrame();
    final data = await frame.image.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (data == null) return null;
    int r = 0, g = 0, b = 0, count = 0;
    for (int i = 0; i < data.lengthInBytes; i += 4) {
      final pr = data.getUint8(i), pg = data.getUint8(i + 1), pb = data.getUint8(i + 2);
      if (pr + pg + pb > 60 && pr + pg + pb < 680) { r += pr; g += pg; b += pb; count++; }
    }
    if (count == 0) return null;
    final hsl = HSLColor.fromColor(Color.fromARGB(255, r ~/ count, g ~/ count, b ~/ count));
    return hsl.withSaturation((hsl.saturation * 1.35).clamp(0.45, 0.95)).withLightness(0.55).toColor();
  } catch (_) { return null; }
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

class LyricLine {
  final Duration time;
  final String text;
  LyricLine(this.time, this.text);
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

  static Future<List<LyricLine>> getLyrics(String trackId) async {
    try {
      final ts = (DateTime.now().millisecondsSinceEpoch ~/ 1000).toString();
      final sign = base64Encode(Hmac(sha256, utf8.encode('p93jhgh689SBReK6ghtw62')).convert(utf8.encode('$trackId$ts')).bytes);
      final res = await http.get(_u('/tracks/$trackId/lyrics', {'format': 'LRC', 'timeStamp': ts, 'sign': sign}), headers: _h);
      if (res.statusCode == 200) {
        final dlUrl = jsonDecode(utf8.decode(res.bodyBytes))['result']?['downloadUrl']?.toString();
        if (dlUrl != null && dlUrl.isNotEmpty) {
          final raw = utf8.decode((await http.get(Uri.parse(dlUrl))).bodyBytes);
          final List<LyricLine> lines = [];
          final reg = RegExp(r'\[(\d+):(\d+)\.(\d+)\](.*)');
          for (final l in raw.split('\n')) {
            final m = reg.firstMatch(l);
            if (m != null) {
              final text = m.group(4)!.trim();
              if (text.isNotEmpty) lines.add(LyricLine(Duration(minutes: int.parse(m.group(1)!), seconds: int.parse(m.group(2)!), milliseconds: int.parse(m.group(3)!.padRight(3, '0').substring(0, 3))), text));
            } else if (l.trim().isNotEmpty && !l.startsWith('[')) {
              lines.add(LyricLine(Duration.zero, l.trim()));
            }
          }
          if (lines.isNotEmpty) return lines;
        }
      }
      final sup = await http.get(_u('/tracks/$trackId/supplement'), headers: _h);
      if (sup.statusCode == 200) {
        final txt = jsonDecode(utf8.decode(sup.bodyBytes))['result']?['lyrics']?['fullLyrics']?.toString() ?? '';
        if (txt.isNotEmpty) return txt.split('\n').where((e) => e.trim().isNotEmpty).map((e) => LyricLine(Duration.zero, e.trim())).toList();
      }
      return [];
    } catch (_) { return []; }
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
    return res.statusCode == 200 ? ((jsonDecode(utf8.decode(res.bodyBytes))['result']?['sequence'] as List?) ?? []).map((e) => YTrack.fromJson(e)).toList() : [];
  }

  static Future<List<YTrack>> getAllLikes() async {
    if (uid.isEmpty) return [];
    final res = await http.get(_u('/users/$uid/likes/tracks'), headers: _h);
    if (res.statusCode != 200) return [];
    final allIds = ((jsonDecode(utf8.decode(res.bodyBytes))['result']?['library']?['tracks'] as List?) ?? []).map((e) => '${e['id']}:${e['albumId']}').toList();
    final List<YTrack> result = [];
    for (var i = 0; i < allIds.length; i += 100) {
      final full = await http.post(_u('/tracks'), headers: _h, body: {'track-ids': allIds.sublist(i, math.min(i + 100, allIds.length)).join(',')});
      if (full.statusCode == 200) result.addAll(((jsonDecode(utf8.decode(full.bodyBytes))['result'] as List?) ?? []).map((e) => YTrack.fromJson(e)));
    }
    return result;
  }

  static Future<List<YArtist>> getFavArtists() async {
    if (uid.isEmpty) return [];
    final res = await http.get(_u('/users/$uid/likes/artists'), headers: _h);
    return res.statusCode == 200 ? ((jsonDecode(utf8.decode(res.bodyBytes))['result'] as List?) ?? []).map((e) => YArtist.fromJson(e)).toList() : [];
  }

  static Future<List<YTrack>> getTopChart() async {
    final res = await http.get(_u('/landing3/chart'), headers: _h);
    return res.statusCode == 200 ? ((jsonDecode(utf8.decode(res.bodyBytes))['result']?['chart']?['tracks'] as List?) ?? []).take(20).map((e) => YTrack.fromJson(e)).toList() : [];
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

class LiquidGlassSlider extends StatelessWidget {
  final double progress;
  final Color accent;
  final ValueChanged<double> onChanged;
  final ValueChanged<double> onChangeEnd;
  const LiquidGlassSlider({super.key, required this.progress, required this.accent, required this.onChanged, required this.onChangeEnd});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (_, box) {
      final w = box.maxWidth;
      final p = progress.clamp(0.0, 1.0);
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragUpdate: (d) => onChanged((d.localPosition.dx / w).clamp(0.0, 1.0)),
        onHorizontalDragEnd: (_) => onChangeEnd(p),
        onTapDown: (d) => onChangeEnd((d.localPosition.dx / w).clamp(0.0, 1.0)),
        child: SizedBox(
          height: 36,
          child: Stack(alignment: Alignment.centerLeft, children: [
            Container(
              height: 12,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(10),
                color: Colors.white.withOpacity(0.10),
                border: Border.all(color: Colors.white.withOpacity(0.28), width: 1.2),
                boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.35), blurRadius: 8, offset: const Offset(0, 3))],
              ),
            ),
            Container(
              width: (w * p).clamp(12.0, w),
              height: 12,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(10),
                gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Colors.white.withOpacity(0.75), accent, accent.withOpacity(0.7)]),
                border: Border.all(color: Colors.white.withOpacity(0.55), width: 1),
                boxShadow: [BoxShadow(color: accent.withOpacity(0.55), blurRadius: 12)],
              ),
            ),
            Positioned(
              left: (w * p - 12).clamp(0.0, w - 24),
              child: Container(
                width: 24, height: 24,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(center: const Alignment(-0.3, -0.3), colors: [Colors.white.withOpacity(0.95), accent.withOpacity(0.75), Colors.white.withOpacity(0.25)]),
                  border: Border.all(color: Colors.white, width: 1.6),
                  boxShadow: [BoxShadow(color: accent.withOpacity(0.65), blurRadius: 14), BoxShadow(color: Colors.black.withOpacity(0.45), blurRadius: 6, offset: const Offset(0, 3))],
                ),
              ),
            ),
          ]),
        ),
      );
    });
  }
}

class SoundCloudWave extends StatelessWidget {
  final double progress;
  final Color activeColor;
  final ValueChanged<double> onSeek;
  const SoundCloudWave({super.key, required this.progress, required this.activeColor, required this.onSeek});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (_, box) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragUpdate: (d) => onSeek((d.localPosition.dx / box.maxWidth).clamp(0.0, 1.0)),
        onTapDown: (d) => onSeek((d.localPosition.dx / box.maxWidth).clamp(0.0, 1.0)),
        child: SizedBox(
          height: 52,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: List.generate(40, (i) {
              final h = 12.0 + (math.sin(i * 0.7).abs() * 24) + (math.cos(i * 1.9).abs() * 14);
              final passed = (i / 40.0) <= progress;
              return Container(
                width: 4.2, height: h,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(4),
                  color: passed ? activeColor : Colors.white.withOpacity(0.24),
                  boxShadow: passed ? [BoxShadow(color: activeColor.withOpacity(0.5), blurRadius: 6)] : null,
                ),
              );
            }),
          ),
        ),
      );
    });
  }
}

class GlassTheme {
  final String name;
  final Color accent;
  final List<Color> bg;
  const GlassTheme(this.name, this.accent, this.bg);
}

const kThemes = [
  GlassTheme("Convx Авто", Color(0xFF64D2FF), [Color(0xFF06090F), Color(0xFF0E2238), Color(0xFF070C14)]),
  GlassTheme("Яндекс Золото", Color(0xFFFFCC00), [Color(0xFF0A0A0E), Color(0xFF362505), Color(0xFF121622)]),
  GlassTheme("iOS Океан", Color(0xFF0A84FF), [Color(0xFF040A14), Color(0xFF0B2C4F), Color(0xFF07182B)]),
  GlassTheme("Неон Киберпанк", Color(0xFFFF2D55), [Color(0xFF0B0612), Color(0xFF3A0A2A), Color(0xFF130E2B)]),
  GlassTheme("Изумруд", Color(0xFF30D158), [Color(0xFF05100A), Color(0xFF0D3622), Color(0xFF071C15)]),
  GlassTheme("Аметист", Color(0xFFBF5AF2), [Color(0xFF0D0617), Color(0xFF2E1050), Color(0xFF130C26)]),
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

class _MainScreenState extends State<MainScreen> {
  final _searchCtrl = TextEditingController();
  final _favFilterCtrl = TextEditingController();
  final _tokenCtrl = TextEditingController();
  int _tab = 0, _themeIdx = 0, _playerStyle = 0;
  double _blur = 14, _opacity = 0.08, _radius = 28, _glare = 0.55;
  double _refractAmount = 24, _refractHeight = 22, _chromatic = 1.0, _depth3d = 1.0;
  double _dockDragX = -1.0;
  bool _dockDragging = false;
  String _waveMood = 'all', _waveDiv = 'default', _waveLang = 'any', _favQuery = '';
  bool _loading = false, _loggedIn = false, _autoWave = false, _hq = true, _autoScrollLyrics = true, _dynamicColor = true;
  Color? _coverAccent;
  List<YTrack> _favs = [], _searchRes = [], _topChart = [];
  List<YArtist> _artists = [];
  List<LyricLine> _lyrics = [];
  YTrack? _current;

  GlassTheme get _baseTh => kThemes[_themeIdx];
  Color get _accent => (_dynamicColor && _coverAccent != null) ? _coverAccent! : _baseTh.accent;
  List<Color> get _bg => (_dynamicColor && _coverAccent != null)
      ? [Color.lerp(const Color(0xFF06070A), _coverAccent!, 0.14)!, Color.lerp(const Color(0xFF0D1017), _coverAccent!, 0.28)!, const Color(0xFF07080C)]
      : _baseTh.bg;

  @override
  void initState() {
    super.initState();
    _initSession();
    _audioHandler.mediaItem.listen((m) async {
      if (m != null && mounted) {
        final art = m.artUri.toString();
        setState(() {
          _current = YTrack(id: m.id, albumId: '', title: m.title, artist: m.artist ?? '', thumb: art, durationMs: m.duration?.inMilliseconds ?? 0);
          _lyrics = [];
        });
        if (_dynamicColor) {
          extractDominantColor(art).then((c) { if (c != null && mounted && _current?.id == m.id) setState(() => _coverAccent = c); });
        }
        final lyr = await YandexApi.getLyrics(m.id);
        if (mounted && _current?.id == m.id) setState(() => _lyrics = lyr);
      }
    });
  }

  Future<void> _initSession() async {
    final p = await SharedPreferences.getInstance();
    setState(() {
      _themeIdx = p.getInt('th') ?? 0; _playerStyle = p.getInt('pstyle') ?? 0;
      _blur = p.getDouble('blur') ?? 14; _opacity = p.getDouble('op') ?? 0.08;
      _radius = p.getDouble('rad') ?? 28; _glare = p.getDouble('glare') ?? 0.55;
      _refractAmount = p.getDouble('ramt') ?? 24; _refractHeight = p.getDouble('rhgt') ?? 22;
      _chromatic = p.getDouble('chr') ?? 1.0; _depth3d = p.getDouble('d3d') ?? 1.0;
      _autoWave = p.getBool('auto') ?? false; _hq = p.getBool('hq') ?? true;
      _autoScrollLyrics = p.getBool('aslyr') ?? true; _dynamicColor = p.getBool('dyn') ?? true;
      YandexApi.highQuality = _hq;
    });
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
    await p.setInt('th', _themeIdx); await p.setInt('pstyle', _playerStyle);
    await p.setDouble('blur', _blur); await p.setDouble('op', _opacity);
    await p.setDouble('rad', _radius); await p.setDouble('glare', _glare);
    await p.setDouble('ramt', _refractAmount); await p.setDouble('rhgt', _refractHeight);
    await p.setDouble('chr', _chromatic); await p.setDouble('d3d', _depth3d);
    await p.setBool('auto', _autoWave); await p.setBool('hq', _hq);
    await p.setBool('aslyr', _autoScrollLyrics); await p.setBool('dyn', _dynamicColor);
    YandexApi.highQuality = _hq;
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

  Widget convxGlass({required Widget child, double? r, EdgeInsets? pad, VoidCallback? onTap, bool glow = false, double? mult}) {
    final rad = r ?? _radius;
    final m = mult ?? 1.0;
    return RepaintBoundary(
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(rad),
            boxShadow: [
              BoxShadow(color: Colors.black.withOpacity((0.40 * _depth3d).clamp(0.1, 0.85)), blurRadius: 22 * _depth3d, offset: Offset(0, 8 * _depth3d)),
              if (glow) BoxShadow(color: _accent.withOpacity((0.25 * _depth3d).clamp(0.05, 0.6)), blurRadius: 26, spreadRadius: -2),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(rad),
            child: LayoutBuilder(builder: (_, box) {
              ui.ImageFilter filter = ui.ImageFilter.blur(sigmaX: _blur, sigmaY: _blur);
              if (_convxProgram != null && ui.ImageFilter.isShaderFilterSupported && box.maxWidth.isFinite && box.maxHeight.isFinite) {
                final sh = _convxProgram!.fragmentShader();
                sh.setFloat(0, box.maxWidth);
                sh.setFloat(1, box.maxHeight);
                sh.setFloat(2, 0.0);
                sh.setFloat(3, 0.0);
                sh.setFloat(4, _refractAmount * m);
                sh.setFloat(5, _refractHeight * m);
                sh.setFloat(6, _chromatic * m);
                sh.setFloat(7, _depth3d * m);
                sh.setFloat(8, _glare);
                sh.setFloat(9, rad);
                sh.setFloat(10, _accent.r);
                sh.setFloat(11, _accent.g);
                sh.setFloat(12, _accent.b);
                sh.setFloat(13, _opacity);
                filter = ui.ImageFilter.compose(outer: ui.ImageFilter.shader(sh), inner: filter);
              }
              return BackdropFilter(
                filter: filter,
                child: Container(
                  padding: pad ?? const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(rad),
                    border: Border.all(color: Colors.white.withOpacity((_glare + 0.12).clamp(0.15, 0.90)), width: 1.3),
                  ),
                  child: child,
                ),
              );
            }),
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
          decoration: BoxDecoration(gradient: LinearGradient(colors: _bg), borderRadius: const BorderRadius.vertical(top: Radius.circular(30))),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text("Настройка Моей волны", style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
            const SizedBox(height: 12),
            const Text("Настроение", style: TextStyle(color: Colors.white70, fontSize: 13)),
            Wrap(spacing: 8, children: {'all': 'Любое', 'active': 'Бодрое', 'fun': 'Веселое', 'calm': 'Спокойное', 'sad': 'Грустное'}.entries.map((e) => ChoiceChip(label: Text(e.value), selected: _waveMood == e.key, selectedColor: _accent.withOpacity(0.4), onSelected: (_) { setState(() => _waveMood = e.key); setM(() {}); })).toList()),
            const SizedBox(height: 10),
            const Text("Характер", style: TextStyle(color: Colors.white70, fontSize: 13)),
            Wrap(spacing: 8, children: {'default': 'По умолчанию', 'favorite': 'Любимое', 'discover': 'Незнакомое', 'popular': 'Популярное'}.entries.map((e) => ChoiceChip(label: Text(e.value), selected: _waveDiv == e.key, selectedColor: _accent.withOpacity(0.4), onSelected: (_) { setState(() => _waveDiv = e.key); setM(() {}); })).toList()),
            const SizedBox(height: 10),
            const Text("Язык", style: TextStyle(color: Colors.white70, fontSize: 13)),
            Wrap(spacing: 8, children: {'any': 'Любой', 'russian': 'Русский', 'not-russian': 'Иностранный', 'without-words': 'Без слов'}.entries.map((e) => ChoiceChip(label: Text(e.value), selected: _waveLang == e.key, selectedColor: _accent.withOpacity(0.4), onSelected: (_) { setState(() => _waveLang = e.key); setM(() {}); })).toList()),
            const SizedBox(height: 14),
            SizedBox(width: double.infinity, child: ElevatedButton(style: ElevatedButton.styleFrom(backgroundColor: _accent, foregroundColor: Colors.black), onPressed: () { Navigator.pop(ctx); _playWave(); }, child: const Text("Запустить с этим вайбом", style: TextStyle(fontWeight: FontWeight.bold)))),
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
    int lastScrolledIdx = -1;

    showModalBottomSheet(
      context: context, isScrollControlled: true, backgroundColor: Colors.transparent,
      builder: (_) => StatefulBuilder(
        builder: (ctx, setModal) => Container(
          height: MediaQuery.of(context).size.height * 0.94,
          decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: _bg), borderRadius: const BorderRadius.vertical(top: Radius.circular(36))),
          child: Stack(children: [
            Positioned.fill(child: Opacity(opacity: 0.25, child: ClipRRect(borderRadius: const BorderRadius.vertical(top: Radius.circular(36)), child: Image.network(_current!.thumb, fit: BoxFit.cover)))),
            Positioned.fill(child: BackdropFilter(filter: ui.ImageFilter.blur(sigmaX: 48, sigmaY: 48), child: Container(color: Colors.black.withOpacity(0.32)))),
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 16, 22, 24),
              child: Column(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                  IconButton(icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 32), onPressed: () => Navigator.pop(ctx)),
                  Row(children: [
                    _styleChip("Convx", 0, _playerStyle, (v) { setState(() => _playerStyle = v); _saveUi(); setModal(() {}); }),
                    const SizedBox(width: 6),
                    _styleChip("Wave", 1, _playerStyle, (v) { setState(() => _playerStyle = v); _saveUi(); setModal(() {}); }),
                    const SizedBox(width: 6),
                    _styleChip("3D", 2, _playerStyle, (v) { setState(() => _playerStyle = v); _saveUi(); setModal(() {}); }),
                  ]),
                  IconButton(icon: Icon(Icons.lyrics_rounded, color: showLyrics ? _accent : Colors.white), onPressed: () { lastScrolledIdx = -1; setModal(() => showLyrics = !showLyrics); }),
                ]),
                if (showLyrics)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: convxGlass(
                        r: 28, pad: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                        child: _lyrics.isEmpty
                            ? const Center(child: Text("Текст для этого трека не найден", style: TextStyle(color: Colors.white70)))
                            : StreamBuilder<Duration>(
                                stream: p.positionStream,
                                builder: (_, snap) {
                                  final pos = snap.data ?? Duration.zero;
                                  final tot = p.duration ?? Duration(milliseconds: _current!.durationMs);
                                  final hasTimed = _lyrics.any((e) => e.time > Duration.zero);
                                  int activeIdx = 0;
                                  if (hasTimed) {
                                    for (int i = 0; i < _lyrics.length; i++) { if (_lyrics[i].time <= pos) activeIdx = i; }
                                  } else if (tot.inMilliseconds > 0) {
                                    activeIdx = ((pos.inMilliseconds / tot.inMilliseconds) * _lyrics.length).floor().clamp(0, _lyrics.length - 1);
                                  }
                                  if (_autoScrollLyrics && activeIdx != lastScrolledIdx && lyrCtrl.hasClients) {
                                    lastScrolledIdx = activeIdx;
                                    final targetOffset = (activeIdx * 54.0 - 110.0).clamp(0.0, lyrCtrl.position.maxScrollExtent);
                                    lyrCtrl.animateTo(targetOffset, duration: const Duration(milliseconds: 350), curve: Curves.easeOutCubic);
                                  }
                                  return ListView.builder(
                                    controller: lyrCtrl, padding: const EdgeInsets.symmetric(vertical: 80), itemCount: _lyrics.length,
                                    itemBuilder: (_, i) {
                                      final act = i == activeIdx;
                                      return GestureDetector(
                                        onTap: () { if (_lyrics[i].time > Duration.zero) p.seek(_lyrics[i].time); },
                                        child: Container(
                                          height: 54, alignment: Alignment.centerLeft,
                                          child: AnimatedDefaultTextStyle(
                                            duration: const Duration(milliseconds: 220),
                                            style: TextStyle(fontSize: act ? 21 : 16, fontWeight: act ? FontWeight.bold : FontWeight.w500, color: act ? Colors.white : Colors.white.withOpacity(0.35)),
                                            child: Text(_lyrics[i].text, maxLines: 2, overflow: TextOverflow.ellipsis),
                                          ),
                                        ),
                                      );
                                    },
                                  );
                                },
                              ),
                      ),
                    ),
                  )
                else
                  Transform(
                    alignment: Alignment.center,
                    transform: _playerStyle == 2 ? (Matrix4.identity()..setEntry(3, 2, 0.001)..rotateX(-0.07)..rotateY(0.07)) : Matrix4.identity(),
                    child: Container(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(_radius + 4),
                        boxShadow: [BoxShadow(color: _accent.withOpacity(0.42), blurRadius: 40, spreadRadius: -4, offset: const Offset(0, 14)), BoxShadow(color: Colors.black.withOpacity(0.55), blurRadius: 28, offset: const Offset(0, 16))],
                      ),
                      child: ClipRRect(borderRadius: BorderRadius.circular(_radius + 4), child: Image.network(_current!.thumb, width: 270, height: 270, fit: BoxFit.cover)),
                    ),
                  ),
                Row(children: [
                  Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(_current!.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
                    Text(_current!.artist, maxLines: 1, style: const TextStyle(fontSize: 15, color: Colors.white70)),
                  ])),
                  IconButton(icon: Icon(_favs.any((x) => x.id == _current!.id) ? Icons.favorite_rounded : Icons.favorite_border_rounded, color: _accent, size: 30), onPressed: () { _toggleFav(_current!); setModal(() {}); }),
                ]),
                StreamBuilder<Duration>(
                  stream: p.positionStream,
                  builder: (_, snap) {
                    final pos = snap.data ?? Duration.zero;
                    final tot = p.duration ?? Duration(milliseconds: _current!.durationMs);
                    final maxMs = tot.inMilliseconds > 0 ? tot.inMilliseconds.toDouble() : 1.0;
                    final ratio = (dragRatio ?? (pos.inMilliseconds / maxMs)).clamp(0.0, 1.0);
                    return Column(children: [
                      if (_playerStyle == 1)
                        SoundCloudWave(progress: ratio, activeColor: _accent, onSeek: (r) { setModal(() => dragRatio = r); p.seek(Duration(milliseconds: (r * maxMs).toInt())); Future.delayed(const Duration(milliseconds: 220), () { if (ctx.mounted) setModal(() => dragRatio = null); }); })
                      else
                        LiquidGlassSlider(progress: ratio, accent: _accent, onChanged: (r) => setModal(() => dragRatio = r), onChangeEnd: (r) { p.seek(Duration(milliseconds: (r * maxMs).toInt())); setModal(() => dragRatio = null); }),
                      Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                        Text(_fmtDur(Duration(milliseconds: (ratio * maxMs).toInt())), style: const TextStyle(fontSize: 12, color: Colors.white70)),
                        Text(_fmtDur(tot), style: const TextStyle(fontSize: 12, color: Colors.white70)),
                      ]),
                    ]);
                  },
                ),
                StreamBuilder<PlaybackState>(
                  stream: _audioHandler.playbackState,
                  builder: (_, snap) {
                    final playing = snap.data?.playing ?? false;
                    return Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
                      IconButton(icon: const Icon(Icons.skip_previous_rounded, size: 42), onPressed: _audioHandler.skipToPrevious),
                      Container(
                        decoration: BoxDecoration(shape: BoxShape.circle, boxShadow: [BoxShadow(color: _accent.withOpacity(0.45), blurRadius: 22)]),
                        child: CircleAvatar(radius: 36, backgroundColor: _accent, child: IconButton(icon: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded, color: Colors.black, size: 40), onPressed: playing ? _audioHandler.pause : _audioHandler.play)),
                      ),
                      IconButton(icon: const Icon(Icons.skip_next_rounded, size: 42), onPressed: _audioHandler.skipToNext),
                    ]);
                  },
                ),
                convxGlass(glow: true, onTap: () { Navigator.pop(ctx); _playWave('track:${_current!.id}'); }, child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [Icon(Icons.auto_awesome, color: _accent), const SizedBox(width: 8), Flexible(child: Text("Волна по треку: ${_current!.title}", maxLines: 1, overflow: TextOverflow.ellipsis))])),
              ]),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _styleChip(String lbl, int val, int cur, ValueChanged<int> onTap) {
    final sel = val == cur;
    return GestureDetector(
      onTap: () => onTap(val),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(color: sel ? _accent : Colors.white12, borderRadius: BorderRadius.circular(12)),
        child: Text(lbl, style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: sel ? Colors.black : Colors.white)),
      ),
    );
  }

@override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (_, box) {
      final w = box.maxWidth;
      final p = progress.clamp(0.0, 1.0);
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragUpdate: (d) => onChanged((d.localPosition.dx / w).clamp(0.0, 1.0)),
        onHorizontalDragEnd: (_) => onChangeEnd(p),
        onTapDown: (d) => onChangeEnd((d.localPosition.dx / w).clamp(0.0, 1.0)),
        child: SizedBox(
          height: 36,
          child: Stack(alignment: Alignment.centerLeft, children: [
            Container(
              height: 12,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(10),
                color: Colors.white.withOpacity(0.10),
                border: Border.all(color: Colors.white.withOpacity(0.28), width: 1.2),
                boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.35), blurRadius: 8, offset: const Offset(0, 3))],
              ),
            ),
            Container(
              width: (w * p).clamp(12.0, w),
              height: 12,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(10),
                gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Colors.white.withOpacity(0.75), accent, accent.withOpacity(0.7)]),
                border: Border.all(color: Colors.white.withOpacity(0.55), width: 1),
                boxShadow: [BoxShadow(color: accent.withOpacity(0.55), blurRadius: 12)],
              ),
            ),
            Positioned(
              left: (w * p - 12).clamp(0.0, w - 24),
              child: Container(
                width: 24, height: 24,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(center: const Alignment(-0.3, -0.3), colors: [Colors.white.withOpacity(0.95), accent.withOpacity(0.75), Colors.white.withOpacity(0.25)]),
                  border: Border.all(color: Colors.white, width: 1.6),
                  boxShadow: [BoxShadow(color: accent.withOpacity(0.65), blurRadius: 14), BoxShadow(color: Colors.black.withOpacity(0.45), blurRadius: 6, offset: const Offset(0, 3))],
                ),
              ),
            ),
          ]),
        ),
      );
    });
  }
}

class SoundCloudWave extends StatelessWidget {
  final double progress;
  final Color activeColor;
  final ValueChanged<double> onSeek;
  const SoundCloudWave({super.key, required this.progress, required this.activeColor, required this.onSeek});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (_, box) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragUpdate: (d) => onSeek((d.localPosition.dx / box.maxWidth).clamp(0.0, 1.0)),
        onTapDown: (d) => onSeek((d.localPosition.dx / box.maxWidth).clamp(0.0, 1.0)),
        child: SizedBox(
          height: 52,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: List.generate(40, (i) {
              final h = 12.0 + (math.sin(i * 0.7).abs() * 24) + (math.cos(i * 1.9).abs() * 14);
              final passed = (i / 40.0) <= progress;
              return Container(
                width: 4.2, height: h,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(4),
                  color: passed ? activeColor : Colors.white.withOpacity(0.24),
                  boxShadow: passed ? [BoxShadow(color: activeColor.withOpacity(0.5), blurRadius: 6)] : null,
                ),
              );
            }),
          ),
        ),
      );
    });
  }
}

class GlassTheme {
  final String name;
  final Color accent;
  final List<Color> bg;
  const GlassTheme(this.name, this.accent, this.bg);
}

const kThemes = [
  GlassTheme("Convx Авто", Color(0xFF64D2FF), [Color(0xFF06090F), Color(0xFF0E2238), Color(0xFF070C14)]),
  GlassTheme("Яндекс Золото", Color(0xFFFFCC00), [Color(0xFF0A0A0E), Color(0xFF362505), Color(0xFF121622)]),
  GlassTheme("iOS Океан", Color(0xFF0A84FF), [Color(0xFF040A14), Color(0xFF0B2C4F), Color(0xFF07182B)]),
  GlassTheme("Неон Киберпанк", Color(0xFFFF2D55), [Color(0xFF0B0612), Color(0xFF3A0A2A), Color(0xFF130E2B)]),
  GlassTheme("Изумруд", Color(0xFF30D158), [Color(0xFF05100A), Color(0xFF0D3622), Color(0xFF071C15)]),
  GlassTheme("Аметист", Color(0xFFBF5AF2), [Color(0xFF0D0617), Color(0xFF2E1050), Color(0xFF130C26)]),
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

class _MainScreenState extends State<MainScreen> {
  final _searchCtrl = TextEditingController();
  final _favFilterCtrl = TextEditingController();
  final _tokenCtrl = TextEditingController();
  int _tab = 0, _themeIdx = 0, _playerStyle = 0;
  double _blur = 14, _opacity = 0.08, _radius = 28, _glare = 0.55;
  double _refractAmount = 24, _refractHeight = 22, _chromatic = 1.0, _depth3d = 1.0;
  double _dockDragX = -1.0;
  bool _dockDragging = false;
  String _waveMood = 'all', _waveDiv = 'default', _waveLang = 'any', _favQuery = '';
  bool _loading = false, _loggedIn = false, _autoWave = false, _hq = true, _autoScrollLyrics = true, _dynamicColor = true;
  Color? _coverAccent;
  List<YTrack> _favs = [], _searchRes = [], _topChart = [];
  List<YArtist> _artists = [];
  List<LyricLine> _lyrics = [];
  YTrack? _current;

  GlassTheme get _baseTh => kThemes[_themeIdx];
  Color get _accent => (_dynamicColor && _coverAccent != null) ? _coverAccent! : _baseTh.accent;
  List<Color> get _bg => (_dynamicColor && _coverAccent != null)
      ? [Color.lerp(const Color(0xFF06070A), _coverAccent!, 0.14)!, Color.lerp(const Color(0xFF0D1017), _coverAccent!, 0.28)!, const Color(0xFF07080C)]
      : _baseTh.bg;

  @override
  void initState() {
    super.initState();
    _initSession();
    _audioHandler.mediaItem.listen((m) async {
      if (m != null && mounted) {
        final art = m.artUri.toString();
        setState(() {
          _current = YTrack(id: m.id, albumId: '', title: m.title, artist: m.artist ?? '', thumb: art, durationMs: m.duration?.inMilliseconds ?? 0);
          _lyrics = [];
        });
        if (_dynamicColor) {
          extractDominantColor(art).then((c) { if (c != null && mounted && _current?.id == m.id) setState(() => _coverAccent = c); });
        }
        final lyr = await YandexApi.getLyrics(m.id);
        if (mounted && _current?.id == m.id) setState(() => _lyrics = lyr);
      }
    });
  }

  Future<void> _initSession() async {
    final p = await SharedPreferences.getInstance();
    setState(() {
      _themeIdx = p.getInt('th') ?? 0; _playerStyle = p.getInt('pstyle') ?? 0;
      _blur = p.getDouble('blur') ?? 14; _opacity = p.getDouble('op') ?? 0.08;
      _radius = p.getDouble('rad') ?? 28; _glare = p.getDouble('glare') ?? 0.55;
      _refractAmount = p.getDouble('ramt') ?? 24; _refractHeight = p.getDouble('rhgt') ?? 22;
      _chromatic = p.getDouble('chr') ?? 1.0; _depth3d = p.getDouble('d3d') ?? 1.0;
      _autoWave = p.getBool('auto') ?? false; _hq = p.getBool('hq') ?? true;
      _autoScrollLyrics = p.getBool('aslyr') ?? true; _dynamicColor = p.getBool('dyn') ?? true;
      YandexApi.highQuality = _hq;
    });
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
    await p.setInt('th', _themeIdx); await p.setInt('pstyle', _playerStyle);
    await p.setDouble('blur', _blur); await p.setDouble('op', _opacity);
    await p.setDouble('rad', _radius); await p.setDouble('glare', _glare);
    await p.setDouble('ramt', _refractAmount); await p.setDouble('rhgt', _refractHeight);
    await p.setDouble('chr', _chromatic); await p.setDouble('d3d', _depth3d);
    await p.setBool('auto', _autoWave); await p.setBool('hq', _hq);
    await p.setBool('aslyr', _autoScrollLyrics); await p.setBool('dyn', _dynamicColor);
    YandexApi.highQuality = _hq;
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

  Widget convxGlass({required Widget child, double? r, EdgeInsets? pad, VoidCallback? onTap, bool glow = false, double? mult}) {
    final rad = r ?? _radius;
    final m = mult ?? 1.0;
    return RepaintBoundary(
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(rad),
            boxShadow: [
              BoxShadow(color: Colors.black.withOpacity((0.40 * _depth3d).clamp(0.1, 0.85)), blurRadius: 22 * _depth3d, offset: Offset(0, 8 * _depth3d)),
              if (glow) BoxShadow(color: _accent.withOpacity((0.25 * _depth3d).clamp(0.05, 0.6)), blurRadius: 26, spreadRadius: -2),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(rad),
            child: LayoutBuilder(builder: (_, box) {
              ui.ImageFilter filter = ui.ImageFilter.blur(sigmaX: _blur, sigmaY: _blur);
              if (_convxProgram != null && ui.ImageFilter.isShaderFilterSupported && box.maxWidth.isFinite && box.maxHeight.isFinite) {
                final sh = _convxProgram!.fragmentShader();
                sh.setFloat(0, box.maxWidth);
                sh.setFloat(1, box.maxHeight);
                sh.setFloat(2, 0.0);
                sh.setFloat(3, 0.0);
                sh.setFloat(4, _refractAmount * m);
                sh.setFloat(5, _refractHeight * m);
                sh.setFloat(6, _chromatic * m);
                sh.setFloat(7, _depth3d * m);
                sh.setFloat(8, _glare);
                sh.setFloat(9, rad);
                sh.setFloat(10, _accent.r);
                sh.setFloat(11, _accent.g);
                sh.setFloat(12, _accent.b);
                sh.setFloat(13, _opacity);
                filter = ui.ImageFilter.compose(outer: ui.ImageFilter.shader(sh), inner: filter);
              }
              return BackdropFilter(
                filter: filter,
                child: Container(
                  padding: pad ?? const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(rad),
                    border: Border.all(color: Colors.white.withOpacity((_glare + 0.12).clamp(0.15, 0.90)), width: 1.3),
                  ),
                  child: child,
                ),
              );
            }),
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
          decoration: BoxDecoration(gradient: LinearGradient(colors: _bg), borderRadius: const BorderRadius.vertical(top: Radius.circular(30))),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text("Настройка Моей волны", style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
            const SizedBox(height: 12),
            const Text("Настроение", style: TextStyle(color: Colors.white70, fontSize: 13)),
            Wrap(spacing: 8, children: {'all': 'Любое', 'active': 'Бодрое', 'fun': 'Веселое', 'calm': 'Спокойное', 'sad': 'Грустное'}.entries.map((e) => ChoiceChip(label: Text(e.value), selected: _waveMood == e.key, selectedColor: _accent.withOpacity(0.4), onSelected: (_) { setState(() => _waveMood = e.key); setM(() {}); })).toList()),
            const SizedBox(height: 10),
            const Text("Характер", style: TextStyle(color: Colors.white70, fontSize: 13)),
            Wrap(spacing: 8, children: {'default': 'По умолчанию', 'favorite': 'Любимое', 'discover': 'Незнакомое', 'popular': 'Популярное'}.entries.map((e) => ChoiceChip(label: Text(e.value), selected: _waveDiv == e.key, selectedColor: _accent.withOpacity(0.4), onSelected: (_) { setState(() => _waveDiv = e.key); setM(() {}); })).toList()),
            const SizedBox(height: 10),
            const Text("Язык", style: TextStyle(color: Colors.white70, fontSize: 13)),
            Wrap(spacing: 8, children: {'any': 'Любой', 'russian': 'Русский', 'not-russian': 'Иностранный', 'without-words': 'Без слов'}.entries.map((e) => ChoiceChip(label: Text(e.value), selected: _waveLang == e.key, selectedColor: _accent.withOpacity(0.4), onSelected: (_) { setState(() => _waveLang = e.key); setM(() {}); })).toList()),
            const SizedBox(height: 14),
            SizedBox(width: double.infinity, child: ElevatedButton(style: ElevatedButton.styleFrom(backgroundColor: _accent, foregroundColor: Colors.black), onPressed: () { Navigator.pop(ctx); _playWave(); }, child: const Text("Запустить с этим вайбом", style: TextStyle(fontWeight: FontWeight.bold)))),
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
    int lastScrolledIdx = -1;

    showModalBottomSheet(
      context: context, isScrollControlled: true, backgroundColor: Colors.transparent,
      builder: (_) => StatefulBuilder(
        builder: (ctx, setModal) => Container(
          height: MediaQuery.of(context).size.height * 0.94,
          decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: _bg), borderRadius: const BorderRadius.vertical(top: Radius.circular(36))),
          child: Stack(children: [
            Positioned.fill(child: Opacity(opacity: 0.25, child: ClipRRect(borderRadius: const BorderRadius.vertical(top: Radius.circular(36)), child: Image.network(_current!.thumb, fit: BoxFit.cover)))),
            Positioned.fill(child: BackdropFilter(filter: ui.ImageFilter.blur(sigmaX: 48, sigmaY: 48), child: Container(color: Colors.black.withOpacity(0.32)))),
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 16, 22, 24),
              child: Column(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                  IconButton(icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 32), onPressed: () => Navigator.pop(ctx)),
                  Row(children: [
                    _styleChip("Convx", 0, _playerStyle, (v) { setState(() => _playerStyle = v); _saveUi(); setModal(() {}); }),
                    const SizedBox(width: 6),
                    _styleChip("Wave", 1, _playerStyle, (v) { setState(() => _playerStyle = v); _saveUi(); setModal(() {}); }),
                    const SizedBox(width: 6),
                    _styleChip("3D", 2, _playerStyle, (v) { setState(() => _playerStyle = v); _saveUi(); setModal(() {}); }),
                  ]),
                  IconButton(icon: Icon(Icons.lyrics_rounded, color: showLyrics ? _accent : Colors.white), onPressed: () { lastScrolledIdx = -1; setModal(() => showLyrics = !showLyrics); }),
                ]),
                if (showLyrics)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: convxGlass(
                        r: 28, pad: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                        child: _lyrics.isEmpty
                            ? const Center(child: Text("Текст для этого трека не найден", style: TextStyle(color: Colors.white70)))
                            : StreamBuilder<Duration>(
                                stream: p.positionStream,
                                builder: (_, snap) {
                                  final pos = snap.data ?? Duration.zero;
                                  final tot = p.duration ?? Duration(milliseconds: _current!.durationMs);
                                  final hasTimed = _lyrics.any((e) => e.time > Duration.zero);
                                  int activeIdx = 0;
                                  if (hasTimed) {
                                    for (int i = 0; i < _lyrics.length; i++) { if (_lyrics[i].time <= pos) activeIdx = i; }
                                  } else if (tot.inMilliseconds > 0) {
                                    activeIdx = ((pos.inMilliseconds / tot.inMilliseconds) * _lyrics.length).floor().clamp(0, _lyrics.length - 1);
                                  }
                                  if (_autoScrollLyrics && activeIdx != lastScrolledIdx && lyrCtrl.hasClients) {
                                    lastScrolledIdx = activeIdx;
                                    final targetOffset = (activeIdx * 54.0 - 110.0).clamp(0.0, lyrCtrl.position.maxScrollExtent);
                                    lyrCtrl.animateTo(targetOffset, duration: const Duration(milliseconds: 350), curve: Curves.easeOutCubic);
                                  }
                                  return ListView.builder(
                                    controller: lyrCtrl, padding: const EdgeInsets.symmetric(vertical: 80), itemCount: _lyrics.length,
                                    itemBuilder: (_, i) {
                                      final act = i == activeIdx;
                                      return GestureDetector(
                                        onTap: () { if (_lyrics[i].time > Duration.zero) p.seek(_lyrics[i].time); },
                                        child: Container(
                                          height: 54, alignment: Alignment.centerLeft,
                                          child: AnimatedDefaultTextStyle(
                                            duration: const Duration(milliseconds: 220),
                                            style: TextStyle(fontSize: act ? 21 : 16, fontWeight: act ? FontWeight.bold : FontWeight.w500, color: act ? Colors.white : Colors.white.withOpacity(0.35)),
                                            child: Text(_lyrics[i].text, maxLines: 2, overflow: TextOverflow.ellipsis),
                                          ),
                                        ),
                                      );
                                    },
                                  );
                                },
                              ),
                      ),
                    ),
                  )
                else
                  Transform(
                    alignment: Alignment.center,
                    transform: _playerStyle == 2 ? (Matrix4.identity()..setEntry(3, 2, 0.001)..rotateX(-0.07)..rotateY(0.07)) : Matrix4.identity(),
                    child: Container(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(_radius + 4),
                        boxShadow: [BoxShadow(color: _accent.withOpacity(0.42), blurRadius: 40, spreadRadius: -4, offset: const Offset(0, 14)), BoxShadow(color: Colors.black.withOpacity(0.55), blurRadius: 28, offset: const Offset(0, 16))],
                      ),
                      child: ClipRRect(borderRadius: BorderRadius.circular(_radius + 4), child: Image.network(_current!.thumb, width: 270, height: 270, fit: BoxFit.cover)),
                    ),
                  ),
                Row(children: [
                  Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(_current!.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
                    Text(_current!.artist, maxLines: 1, style: const TextStyle(fontSize: 15, color: Colors.white70)),
                  ])),
                  IconButton(icon: Icon(_favs.any((x) => x.id == _current!.id) ? Icons.favorite_rounded : Icons.favorite_border_rounded, color: _accent, size: 30), onPressed: () { _toggleFav(_current!); setModal(() {}); }),
                ]),
                StreamBuilder<Duration>(
                  stream: p.positionStream,
                  builder: (_, snap) {
                    final pos = snap.data ?? Duration.zero;
                    final tot = p.duration ?? Duration(milliseconds: _current!.durationMs);
  Widget _islandTile(IconData ico, String title, String sub, VoidCallback onTap) {
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Container(padding: const EdgeInsets.all(10), decoration: BoxDecoration(color: _accent.withOpacity(0.18), borderRadius: BorderRadius.circular(14)), child: Icon(ico, color: _accent, size: 22)),
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15)),
      subtitle: Text(sub, style: const TextStyle(color: Colors.white60, fontSize: 12)),
      trailing: const Icon(Icons.chevron_right_rounded, color: Colors.white54),
      onTap: onTap,
    );
  }

  void _openGlassSheet(String mode) {
    showModalBottomSheet(
      context: context, backgroundColor: Colors.transparent, isScrollControlled: true,
      builder: (_) => StatefulBuilder(
        builder: (ctx, setM) => Container(
          padding: const EdgeInsets.all(22),
          decoration: BoxDecoration(gradient: LinearGradient(colors: _bg), borderRadius: const BorderRadius.vertical(top: Radius.circular(30))),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(mode == 'dock' ? "Convx Liquid Glass Engine" : "Полноэкранный плеер и Текст", style: const TextStyle(fontSize: 19, fontWeight: FontWeight.bold)),
            const SizedBox(height: 14),
            if (mode == 'dock') ...[
              Text("Lens Refraction Amount (Сила преломления): ${_refractAmount.toInt()}"),
              Slider(value: _refractAmount, min: 0, max: 60, activeColor: _accent, onChanged: (v) { setState(() => _refractAmount = v); _saveUi(); setM(() {}); }),
              Text("Lens Refraction Height (Высота линзы): ${_refractHeight.toInt()}"),
              Slider(value: _refractHeight, min: 4, max: 45, activeColor: _accent, onChanged: (v) { setState(() => _refractHeight = v); _saveUi(); setM(() {}); }),
              Text("Chromatic Aberration (Радужная призма): ${(_chromatic * 100).toInt()}%"),
              Slider(value: _chromatic, min: 0, max: 2.0, activeColor: _accent, onChanged: (v) { setState(() => _chromatic = v); _saveUi(); setM(() {}); }),
              Text("Depth Effect (Глубина 3D): ${(_depth3d * 100).toInt()}%"),
              Slider(value: _depth3d, min: 0.2, max: 1.8, activeColor: _accent, onChanged: (v) { setState(() => _depth3d = v); _saveUi(); setM(() {}); }),
              Text("Blur Radius (Размытие): ${_blur.toInt()}"),
              Slider(value: _blur, min: 0, max: 35, activeColor: _accent, onChanged: (v) { setState(() => _blur = v); _saveUi(); setM(() {}); }),
              Text("Specular Highlight (Блик): ${(_glare * 100).toInt()}%"),
              Slider(value: _glare, min: 0.10, max: 0.90, activeColor: _accent, onChanged: (v) { setState(() => _glare = v); _saveUi(); setM(() {}); }),
            ] else ...[
              SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text("Автопрокрутка текста по центру"), activeColor: _accent, value: _autoScrollLyrics, onChanged: (v) { setState(() => _autoScrollLyrics = v); _saveUi(); setM(() {}); }),
              Text("Скругление обложки и карточек: ${_radius.toInt()}"),
              Slider(value: _radius, min: 10, max: 34, activeColor: _accent, onChanged: (v) { setState(() => _radius = v); _saveUi(); setM(() {}); }),
            ],
          ]),
        ),
      ),
    );
  }

  Widget _buildSettings() {
    const authUrl = 'https://oauth.yandex.ru/authorize?response_type=token&client_id=23cabbbdc6cd418abb4b39c32c41195d';
    return ListView(children: [
      const Center(child: Text("Настройки", style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold))),
      const SizedBox(height: 16),
      const Text("Appearance • Convx Glass", style: TextStyle(color: Colors.white60, fontSize: 13, fontWeight: FontWeight.w600)),
      const SizedBox(height: 8),
      convxGlass(glow: true, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text("Цвет интерфейса от обложки трека"), activeColor: _accent, value: _dynamicColor, onChanged: (v) { setState(() => _dynamicColor = v); _saveUi(); }),
        Wrap(spacing: 8, runSpacing: 8, children: kThemes.asMap().entries.map((e) {
          final sel = e.key == _themeIdx && !_dynamicColor;
          return GestureDetector(
            onTap: () { setState(() { _themeIdx = e.key; _dynamicColor = false; }); _saveUi(); },
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
              decoration: BoxDecoration(color: sel ? e.value.accent.withOpacity(0.28) : Colors.white.withOpacity(0.06), borderRadius: BorderRadius.circular(14), border: Border.all(color: sel ? e.value.accent : Colors.white24, width: 1.5)),
              child: Row(mainAxisSize: MainAxisSize.min, children: [CircleAvatar(radius: 6, backgroundColor: e.value.accent), const SizedBox(width: 7), Text(e.value.name, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600))]),
            ),
          );
        }).toList()),
        const Divider(height: 20, color: Colors.white12),
        _islandTile(Icons.blur_on_rounded, "Liquid Glass Shader", "Преломление ${_refractAmount.toInt()} • Призма ${(_chromatic * 100).toInt()}%", () => _openGlassSheet('dock')),
        _islandTile(Icons.album_rounded, "Полноэкранный плеер", "Стиль плеера и автоскролл текста", () => _openGlassSheet('player')),
      ])),
      const SizedBox(height: 16),
      const Text("Player & Audio", style: TextStyle(color: Colors.white60, fontSize: 13, fontWeight: FontWeight.w600)),
      const SizedBox(height: 8),
      convxGlass(child: Column(children: [
        SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text("Максимальный битрейт (320 kbps)"), activeColor: _accent, value: _hq, onChanged: (v) { setState(() => _hq = v); _saveUi(); }),
        SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text("Автозапуск Моей волны при входе"), activeColor: _accent, value: _autoWave, onChanged: (v) { setState(() => _autoWave = v); _saveUi(); }),
      ])),
      const SizedBox(height: 16),
      const Text("Account • Яндекс ID", style: TextStyle(color: Colors.white60, fontSize: 13, fontWeight: FontWeight.w600)),
      const SizedBox(height: 8),
      convxGlass(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(_loggedIn ? "Синхронизировано: ID ${YandexApi.uid}" : "Требуется авторизация", style: TextStyle(fontWeight: FontWeight.w600, color: _loggedIn ? Colors.greenAccent : Colors.white)),
        const SizedBox(height: 8),
        ElevatedButton.icon(icon: const Icon(Icons.copy_rounded), label: const Text("Скопировать ссылку входа"), onPressed: () { Clipboard.setData(const ClipboardData(text: authUrl)); ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Ссылка скопирована!'))); }),
        TextField(controller: _tokenCtrl, decoration: const InputDecoration(hintText: "Токен y0_...")),
        const SizedBox(height: 8),
        ElevatedButton(onPressed: () => _saveToken(_tokenCtrl.text), child: const Text("Войти и синхронизировать")),
      ])),
    ]);
  }
  Widget _buildDock() {
    final targetX = _tab == 0 ? -1.0 : (_tab == 1 ? 0.0 : 1.0);
    final curAlignX = _dockDragging ? _dockDragX : targetX;
    return Column(mainAxisSize: MainAxisSize.min, children: [
      if (_current != null)
        convxGlass(glow: true, r: _radius * 0.85, pad: const EdgeInsets.all(8), onTap: _openFullPlayer, child: Row(children: [
          ClipRRect(borderRadius: BorderRadius.circular(10), child: Image.network(_current!.thumb, width: 44, height: 44, fit: BoxFit.cover)),
          const SizedBox(width: 10),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(_current!.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
            Text(_current!.artist, maxLines: 1, style: const TextStyle(color: Colors.white70, fontSize: 11)),
          ])),
          IconButton(icon: Icon(_favs.any((x) => x.id == _current!.id) ? Icons.favorite_rounded : Icons.favorite_border_rounded, color: _accent), onPressed: () => _toggleFav(_current!)),
          StreamBuilder<PlaybackState>(stream: _audioHandler.playbackState, builder: (_, snap) {
            final playing = snap.data?.playing ?? false;
            return IconButton(icon: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded, size: 30), onPressed: playing ? _audioHandler.pause : _audioHandler.play);
          }),
        ])),
      const SizedBox(height: 8),
      LayoutBuilder(builder: (_, box) {
        final w = box.maxWidth;
        return GestureDetector(
          onHorizontalDragStart: (d) => setState(() { _dockDragging = true; _dockDragX = ((d.localPosition.dx / w) * 2 - 1).clamp(-1.0, 1.0); }),
          onHorizontalDragUpdate: (d) {
            final nx = ((d.localPosition.dx / w) * 2 - 1).clamp(-1.0, 1.0);
            final newTab = nx < -0.33 ? 0 : (nx < 0.33 ? 1 : 2);
            setState(() { _dockDragX = nx; _tab = newTab; });
          },
          onHorizontalDragEnd: (_) => setState(() => _dockDragging = false),
          child: convxGlass(
            glow: true, r: 34, pad: const EdgeInsets.all(6),
            child: SizedBox(
              height: 60,
              child: Stack(children: [
                AnimatedAlign(
                  duration: Duration(milliseconds: _dockDragging ? 40 : 280),
                  curve: Curves.easeOutCubic,
                  alignment: Alignment(curAlignX, 0),
                  child: FractionallySizedBox(
                    widthFactor: 0.333,
                    child: AnimatedScale(
                      scale: _dockDragging ? 1.18 : 1.05,
                      duration: const Duration(milliseconds: 180),
                      child: convxGlass(r: 28, pad: EdgeInsets.zero, mult: _dockDragging ? 1.6 : 1.25, child: const SizedBox.expand()),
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
        );
      }),
    ]);
  }

  Widget _navBtn(IconData ico, String lbl, int idx) {
    final act = _tab == idx;
    return Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => setState(() => _tab = idx),
        child: AnimatedScale(
          scale: act ? 1.15 : 0.92,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutBack,
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(ico, color: act ? Colors.white : Colors.white60, size: 24),
            Text(lbl, style: TextStyle(fontSize: 10, fontWeight: act ? FontWeight.bold : FontWeight.normal, color: act ? Colors.white : Colors.white60)),
          ]),
        ),
      ),
    );
  }
}
