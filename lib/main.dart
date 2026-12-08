import 'dart:convert';
import 'dart:ui';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:just_audio/just_audio.dart';
import 'package:audio_service/audio_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

late AudioHandler _audioHandler;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  _audioHandler = await AudioService.init(
    builder: () => YandexAudioHandler(),
    config: const AudioServiceConfig(
      androidNotificationChannelId: 'com.liquidglass.ymusic.channel',
      androidNotificationChannelName: 'Liquid Glass Music',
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
    final thumbUrl = cover.isNotEmpty ? 'https://${cover.replaceAll('%%', '400x400')}' : 'https://yandex.ru';
    return YTrack(
      id: t['id'].toString(),
      albumId: albId,
      title: t['title']?.toString() ?? 'Без названия',
      artist: artists,
      thumb: thumbUrl,
      durationMs: (t['durationMs'] as num?)?.toInt() ?? 0,
    );
  }
}
class YandexApi {
  static String token = '';
  static String uid = '';
  static String batchId = '';

  static Map<String, String> get _headers => {
    'Authorization': 'OAuth $token',
    'X-Yandex-Music-Client': 'YandexMusicAndroid/24023621',
    'User-Agent': 'Yandex-Music-API',
  };

  static Future<bool> initAccount(String t) async {
    token = t.trim();
    if (token.isEmpty) return false;
    final res = await http.get(Uri.parse('https://api.music.yandex.net/account/status'), headers: _headers);
    if (res.statusCode == 200) {
      final data = jsonDecode(utf8.decode(res.bodyBytes));
      uid = data['result']?['account']?['uid']?.toString() ?? '';
      return uid.isNotEmpty;
    }
    return false;
  }

  static Future<String?> getDirectAudioUrl(String trackId) async {
    final infoRes = await http.get(Uri.parse('https://api.music.yandex.net/tracks/$trackId/download-info'), headers: _headers);
    if (infoRes.statusCode != 200) return null;
    final list = (jsonDecode(utf8.decode(infoRes.bodyBytes))['result'] as List?) ?? [];
    if (list.isEmpty) return null;
    list.sort((a, b) => ((b['bitrateInKbps'] as num?) ?? 0).compareTo((a['bitrateInKbps'] as num?) ?? 0));
    final dlInfoUrl = list[0]['downloadInfoUrl'];
    final xmlRes = await http.get(Uri.parse('$dlInfoUrl&format=json'), headers: _headers);
    final xmlData = jsonDecode(utf8.decode(xmlRes.bodyBytes));
    final host = xmlData['host'];
    final path = xmlData['path'];
    final ts = xmlData['ts'];
    final s = xmlData['s'];
    final sign = md5.convert(utf8.encode('XGRlBW9FXlekgbPrRHuSiA${path.substring(1)}$s')).toString();
    return 'https://$host/get-mp3/$sign/$ts$path';
  }

  static Future<List<YTrack>> getMyWave({String? lastTrackId}) async {
    final q = lastTrackId != null ? '?queue=$lastTrackId' : '';
    final res = await http.get(Uri.parse('https://api.music.yandex.net/rotor/station/user:onyourwave/tracks$q'), headers: _headers);
    if (res.statusCode != 200) return [];
    final data = jsonDecode(utf8.decode(res.bodyBytes))['result'];
    batchId = data['batchId']?.toString() ?? '';
    final seq = (data['sequence'] as List?) ?? [];
    return seq.map((e) => YTrack.fromJson(e)).toList();
  }

  static Future<List<YTrack>> getLikes() async {
    if (uid.isEmpty) return [];
    final res = await http.get(Uri.parse('https://api.music.yandex.net/users/$uid/likes/tracks'), headers: _headers);
    if (res.statusCode != 200) return [];
    final tracks = (jsonDecode(utf8.decode(res.bodyBytes))['result']?['library']?['tracks'] as List?) ?? [];
    final ids = tracks.take(40).map((e) => '${e['id']}:${e['albumId']}').join(',');
    if (ids.isEmpty) return [];
    final fullRes = await http.post(Uri.parse('https://api.music.yandex.net/tracks'), headers: _headers, body: {'track-ids': ids});
    if (fullRes.statusCode != 200) return [];
    final fullList = (jsonDecode(utf8.decode(fullRes.bodyBytes))['result'] as List?) ?? [];
    return fullList.map((e) => YTrack.fromJson(e)).toList();
  }

  static Future<void> toggleLike(YTrack t, bool add) async {
    if (uid.isEmpty) return;
    final act = add ? 'add-multiple' : 'remove';
    await http.post(Uri.parse('https://api.music.yandex.net/users/$uid/likes/tracks/$act'), headers: _headers, body: {'track-ids': '${t.id}:${t.albumId}'});
  }

  static Future<List<YTrack>> search(String query) async {
    final uri = Uri.https('api.music.yandex.net', '/search', {'text': query, 'page': '0', 'type': 'track'});
    final res = await http.get(uri, headers: _headers);
    if (res.statusCode != 200) return [];
    final list = (jsonDecode(utf8.decode(res.bodyBytes))['result']?['tracks']?['results'] as List?) ?? [];
    return list.map((e) => YTrack.fromJson(e)).toList();
  }
}

class YandexAudioHandler extends BaseAudioHandler with SeekHandler {
  final player = AudioPlayer();
  List<YTrack> queueList = [];
  int curIdx = -1;
  String lastError = '';

  YandexAudioHandler() {
    player.playbackEventStream.map(_transform).pipe(playbackState);
    player.processingStateStream.listen((s) {
      if (s == ProcessingState.completed) skipToNext();
    });
  }

  PlaybackState _transform(PlaybackEvent e) => PlaybackState(
    controls: [MediaControl.skipToPrevious, if (player.playing) MediaControl.pause else MediaControl.play, MediaControl.skipToNext],
    systemActions: const {MediaAction.seek, MediaAction.seekForward, MediaAction.seekBackward},
    androidCompactActionIndices: <int>[0, 1, 2],
    processingState: const {
      ProcessingState.idle: AudioProcessingState.idle,
      ProcessingState.loading: AudioProcessingState.loading,
      ProcessingState.buffering: AudioProcessingState.buffering,
      ProcessingState.ready: AudioProcessingState.ready,
      ProcessingState.completed: AudioProcessingState.completed,
    }[player.processingState]!,
    playing: player.playing,
    updatePosition: player.position,
    bufferedPosition: player.bufferedPosition,
    speed: player.speed,
  );

  Future<void> playTrack(YTrack item, {List<YTrack>? newQueue, int index = 0}) async {
    if (newQueue != null) { queueList = newQueue; curIdx = index; }
    lastError = '';
    mediaItem.add(MediaItem(id: item.id, title: item.title, artist: item.artist, artUri: Uri.parse(item.thumb), duration: Duration(milliseconds: item.durationMs)));
    try {
      final url = await YandexApi.getDirectAudioUrl(item.id);
      if (url == null) { lastError = 'Не удалось получить поток (проверьте токен)'; return; }
      await player.setUrl(url, headers: {'User-Agent': 'Yandex-Music-API'});
      player.play();
    } catch (e) {
      lastError = e.toString();
    }
  }

  @override Future<void> play() => player.play();
  @override Future<void> pause() => player.pause();
  @override Future<void> seek(Duration pos) => player.seek(pos);
  @override Future<void> skipToNext() async { if (curIdx + 1 < queueList.length) { curIdx++; await playTrack(queueList[curIdx]); } }
  @override Future<void> skipToPrevious() async { if (curIdx - 1 >= 0) { curIdx--; await playTrack(queueList[curIdx]); } }
}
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
  final _tokenCtrl = TextEditingController();
  int _tab = 0;
  double _blur = 20, _opacity = 0.12;
  final Color _accent = const Color(0xFFFFCC00);
  final List<Color> _bg = [const Color(0xFF0E0E12), const Color(0xFF2B2108), const Color(0xFF121520)];
  List<YTrack> _favs = [], _searchRes = [];
  YTrack? _current;
  bool _loading = false, _loggedIn = false;

  @override
  void initState() {
    super.initState();
    _initSession();
    _audioHandler.mediaItem.listen((m) {
      if (m != null && mounted) {
        setState(() => _current = YTrack(id: m.id, albumId: '', title: m.title, artist: m.artist ?? '', thumb: m.artUri.toString(), durationMs: m.duration?.inMilliseconds ?? 0));
      }
    });
  }

  Future<void> _initSession() async {
    final p = await SharedPreferences.getInstance();
    final savedToken = p.getString('ym_token') ?? '';
    if (savedToken.isNotEmpty) {
      _tokenCtrl.text = savedToken;
      final ok = await YandexApi.initAccount(savedToken);
      if (ok) {
        final likes = await YandexApi.getLikes();
        setState(() { _loggedIn = true; _favs = likes; });
      }
    }
  }

  Future<void> _saveToken(String t) async {
    setState(() => _loading = true);
    final ok = await YandexApi.initAccount(t);
    if (ok) {
      final p = await SharedPreferences.getInstance();
      await p.setString('ym_token', t.trim());
      final likes = await YandexApi.getLikes();
      setState(() { _loggedIn = true; _favs = likes; _loading = false; _tab = 0; });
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

  Future<void> _playWave() async {
    if (!_loggedIn) { setState(() => _tab = 2); return; }
    setState(() => _loading = true);
    final wave = await YandexApi.getMyWave(lastTrackId: _current?.id);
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

  Widget glassBox({required Widget child, double radius = 22, EdgeInsets? pad, VoidCallback? onTap}) {
    return GestureDetector(
      onTap: onTap,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: _blur, sigmaY: _blur),
          child: Container(
            padding: pad ?? const EdgeInsets.all(14),
            decoration: BoxDecoration(color: Colors.white.withOpacity(_opacity), borderRadius: BorderRadius.circular(radius), border: Border.all(color: Colors.white.withOpacity(0.22), width: 1)),
            child: child,
          ),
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
          decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: _bg), borderRadius: const BorderRadius.vertical(top: Radius.circular(32))),
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
              IconButton(icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 32), onPressed: () => Navigator.pop(ctx)),
              const Text("Моя волна • Яндекс", style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15)),
              const SizedBox(width: 40),
            ]),
            ClipRRect(borderRadius: BorderRadius.circular(24), child: Image.network(_current!.thumb, width: 280, height: 280, fit: BoxFit.cover)),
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
                return Column(children: [
                  Slider(value: pos.inMilliseconds.clamp(0, maxMs.toInt()).toDouble(), min: 0, max: maxMs, activeColor: Colors.white, onChanged: (v) => p.seek(Duration(milliseconds: v.toInt()))),
                  Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [Text(_fmtDur(pos), style: const TextStyle(fontSize: 12, color: Colors.white70)), Text(_fmtDur(tot), style: const TextStyle(fontSize: 12, color: Colors.white70))]),
                ]);
              },
            ),
            StreamBuilder<PlaybackState>(
              stream: _audioHandler.playbackState,
              builder: (_, snap) {
                final playing = snap.data?.playing ?? false;
                return Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
                  IconButton(icon: const Icon(Icons.skip_previous_rounded, size: 42), onPressed: _audioHandler.skipToPrevious),
                  CircleAvatar(radius: 36, backgroundColor: Colors.white, child: IconButton(icon: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded, color: Colors.black, size: 40), onPressed: playing ? _audioHandler.pause : _audioHandler.play)),
                  IconButton(icon: const Icon(Icons.skip_next_rounded, size: 42), onPressed: _audioHandler.skipToNext),
                ]);
              },
            ),
            glassBox(onTap: () { Navigator.pop(ctx); _playWave(); }, child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [Icon(Icons.auto_awesome, color: _accent), const SizedBox(width: 8), const Text("Дальше по Моей волне")])),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Container(
        decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: _bg)),
        child: SafeArea(child: Stack(children: [
          Padding(padding: const EdgeInsets.fromLTRB(16, 12, 16, 145), child: _tab == 0 ? _buildHome() : (_tab == 1 ? _buildFavs() : _buildSettings())),
          Positioned(left: 16, right: 16, bottom: 10, child: _buildDock()),
        ])),
      ),
    );
  }

  Widget _trackTile(YTrack t, List<YTrack> q, int idx, {bool liked = false}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: glassBox(
        radius: 16, pad: const EdgeInsets.all(10),
        onTap: () => (_audioHandler as YandexAudioHandler).playTrack(t, newQueue: q, index: idx),
        child: Row(children: [
          ClipRRect(borderRadius: BorderRadius.circular(10), child: Image.network(t.thumb, width: 48, height: 48, fit: BoxFit.cover)),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(t.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
            Text(t.artist, maxLines: 1, style: const TextStyle(color: Colors.white70, fontSize: 12)),
          ])),
          Icon(liked ? Icons.favorite_rounded : Icons.play_arrow_rounded, color: liked ? _accent : Colors.white),
        ]),
      ),
    );
  }

  Widget _buildHome() {
    return ListView(children: [
      if (!_loggedIn)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: glassBox(onTap: () => setState(() => _tab = 2), child: Row(children: [Icon(Icons.login_rounded, color: _accent), const SizedBox(width: 12), const Expanded(child: Text("Нажмите, чтобы войти в аккаунт Яндекс Музыки и включить синхронизацию", style: TextStyle(fontWeight: FontWeight.w600)))])),
        ),
      Row(children: [
cat << 'EOF' >> lib/main.dart
          Expanded(child: glassBox(radius: 16, pad: const EdgeInsets.symmetric(horizontal: 14, vertical: 4), child: TextField(controller: _searchCtrl, decoration: const InputDecoration(hintText: "Поиск в Яндекс Музыке...", border: InputBorder.none), onSubmitted: _doSearch))),
          const SizedBox(width: 8),
          glassBox(radius: 16, onTap: () => _doSearch(_searchCtrl.text), child: const Icon(Icons.search_rounded)),
        ]),
        const SizedBox(height: 16),
        glassBox(
          radius: 26, pad: const EdgeInsets.all(20), onTap: _playWave,
          child: Row(children: [
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [Icon(Icons.auto_awesome, color: _accent), const SizedBox(width: 8), const Text("Моя волна", style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold))]),
              const SizedBox(height: 4),
              Text(_loggedIn ? "Синхронизировано с Яндекс ID (${YandexApi.uid})" : "Требуется вход в Яндекс", style: const TextStyle(color: Colors.white70, fontSize: 13)),
            ])),
            CircleAvatar(radius: 26, backgroundColor: _accent, child: const Icon(Icons.play_arrow_rounded, color: Colors.black, size: 32)),
          ]),
        ),
        if (_loading) const Padding(padding: EdgeInsets.all(20), child: Center(child: CircularProgressIndicator())),
        const SizedBox(height: 16),
        ..._searchRes.asMap().entries.map((e) => _trackTile(e.value, _searchRes, e.key)),
      ],
    );
  }

  Widget _buildFavs() {
    return ListView(children: [
      Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
        const Text("Мне нравится", style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
        IconButton(icon: const Icon(Icons.sync_rounded), onPressed: _initSession),
      ]),
      const SizedBox(height: 12),
      ..._favs.asMap().entries.map((e) => _trackTile(e.value, _favs, e.key, liked: true)),
    ]);
  }
  Widget _buildSettings() {
    const authUrl = 'https://oauth.yandex.ru/authorize?response_type=token&client_id=23cabbb63f51476fa51b33617d51f279';
    return ListView(children: [
      const Text("Аккаунт Яндекс Музыки", style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
      const SizedBox(height: 14),
      glassBox(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(_loggedIn ? "Подключен аккаунт ID: ${YandexApi.uid}" : "1. Скопируйте ссылку авторизации, откройте в браузере и войдите в Яндекс:", style: TextStyle(color: _loggedIn ? Colors.greenAccent : Colors.white)),
        const SizedBox(height: 8),
        ElevatedButton.icon(
          icon: const Icon(Icons.copy_rounded),
          label: const Text("Скопировать ссылку входа Яндекс"),
          onPressed: () {
            Clipboard.setData(const ClipboardData(text: authUrl));
            ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Ссылка скопирована! Откройте её в браузере, войдите и скопируйте token из адресной строки')));
          },
        ),
        const SizedBox(height: 12),
        const Text("2. Вставьте полученный токен (y0_AgA...):", style: TextStyle(fontSize: 13, color: Colors.white70)),
        TextField(controller: _tokenCtrl, decoration: const InputDecoration(hintText: "y0_AgAAAA...")),
        const SizedBox(height: 10),
        ElevatedButton(onPressed: () => _saveToken(_tokenCtrl.text), child: const Text("Войти и синхронизировать")),
      ])),
      const SizedBox(height: 16),
      glassBox(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text("Размытие Liquid Glass: ${_blur.toInt()}"),
        Slider(value: _blur, min: 0, max: 35, activeColor: _accent, onChanged: (v) => setState(() => _blur = v)),
        Text("Плотность стекла: ${(_opacity * 100).toInt()}%"),
        Slider(value: _opacity, min: 0.04, max: 0.30, activeColor: _accent, onChanged: (v) => setState(() => _opacity = v)),
      ])),
    ]);
  }

  Widget _buildDock() {
    return Column(mainAxisSize: MainAxisSize.min, children: [
      if (_current != null)
        glassBox(radius: 20, pad: const EdgeInsets.all(8), onTap: _openFullPlayer, child: Row(children: [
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
      glassBox(radius: 26, pad: const EdgeInsets.symmetric(vertical: 6), child: Row(mainAxisAlignment: MainAxisAlignment.spaceAround, children: [
        _navBtn(Icons.home_rounded, "Меню", 0),
        _navBtn(Icons.favorite_rounded, "Любимое", 1),
        _navBtn(Icons.tune_rounded, "Настройки", 2),
      ])),
    ]);
  }

  Widget _navBtn(IconData ico, String lbl, int idx) {
    final act = _tab == idx;
    return GestureDetector(
      onTap: () => setState(() => _tab = idx),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Icon(ico, color: act ? _accent : Colors.white70),
        Text(lbl, style: TextStyle(fontSize: 11, color: act ? _accent : Colors.white70)),
      ]),
    );
  }
}
