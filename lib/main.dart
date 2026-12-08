import 'dart:convert';
import 'dart:math' as math;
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

class YandexApi {
  static String token = '';
  static String uid = '';
  static Map<String, String> get _h => {'Authorization': 'OAuth $token', 'X-Yandex-Music-Client': 'YandexMusicAndroid/24023621', 'User-Agent': 'Yandex-Music-API'};

  static Future<bool> initAccount(String t) async {
    token = t.trim();
    if (token.isEmpty) return false;
    final res = await http.get(Uri.parse('https://api.music.yandex.net/account/status'), headers: _h);
    if (res.statusCode == 200) {
      uid = jsonDecode(utf8.decode(res.bodyBytes))['result']?['account']?['uid']?.toString() ?? '';
      return uid.isNotEmpty;
    }
    return false;
  }

  static Future<String?> getDirectAudioUrl(String trackId) async {
    final res = await http.get(Uri.parse('https://api.music.yandex.net/tracks/$trackId/download-info'), headers: _h);
    if (res.statusCode != 200) return null;
    final list = (jsonDecode(utf8.decode(res.bodyBytes))['result'] as List?) ?? [];
    if (list.isEmpty) return null;
    list.sort((a, b) => ((b['bitrateInKbps'] as num?) ?? 0).compareTo((a['bitrateInKbps'] as num?) ?? 0));
    final xml = jsonDecode(utf8.decode((await http.get(Uri.parse('${list[0]['downloadInfoUrl']}&format=json'), headers: _h)).bodyBytes));
    final sign = md5.convert(utf8.encode('XGRlBW9FXlekgbPrRHuSiA${xml['path'].substring(1)}${xml['s']}')).toString();
    return 'https://${xml['host']}/get-mp3/$sign/${xml['ts']}${xml['path']}';
  }

  static Future<List<YTrack>> getMyWave({String? lastId}) async {
    final q = lastId != null ? '?queue=$lastId' : '';
    final res = await http.get(Uri.parse('https://api.music.yandex.net/rotor/station/user:onyourwave/tracks$q'), headers: _h);
    if (res.statusCode != 200) return [];
    return ((jsonDecode(utf8.decode(res.bodyBytes))['result']?['sequence'] as List?) ?? []).map((e) => YTrack.fromJson(e)).toList();
  }

  static Future<List<YTrack>> getLikes() async {
    if (uid.isEmpty) return [];
    final res = await http.get(Uri.parse('https://api.music.yandex.net/users/$uid/likes/tracks'), headers: _h);
    if (res.statusCode != 200) return [];
    final ids = ((jsonDecode(utf8.decode(res.bodyBytes))['result']?['library']?['tracks'] as List?) ?? []).take(40).map((e) => '${e['id']}:${e['albumId']}').join(',');
    if (ids.isEmpty) return [];
    final full = await http.post(Uri.parse('https://api.music.yandex.net/tracks'), headers: _h, body: {'track-ids': ids});
    return full.statusCode == 200 ? ((jsonDecode(utf8.decode(full.bodyBytes))['result'] as List?) ?? []).map((e) => YTrack.fromJson(e)).toList() : [];
  }

  static Future<void> toggleLike(YTrack t, bool add) async {
    if (uid.isNotEmpty) await http.post(Uri.parse('https://api.music.yandex.net/users/$uid/likes/tracks/${add ? 'add-multiple' : 'remove'}'), headers: _h, body: {'track-ids': '${t.id}:${t.albumId}'});
  }

  static Future<List<YTrack>> search(String q) async {
    final res = await http.get(Uri.https('api.music.yandex.net', '/search', {'text': q, 'page': '0', 'type': 'track'}), headers: _h);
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
      liquidGlass(pad: const EdgeInsets.all(20), onTap: _playWave, child: Row(children: [
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Row(children: [Icon(Icons.auto_awesome, color: _th.accent), const SizedBox(width: 8), const Text("Моя волна", style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold))]), const SizedBox(height: 4), Text(_loggedIn ? "Поток Яндекс ID • ${_th.name}" : "Требуется вход в Яндекс", style: const TextStyle(color: Colors.white70, fontSize: 13))])),
        CircleAvatar(radius: 26, backgroundColor: _th.accent, child: const Icon(Icons.play_arrow_rounded, color: Colors.black, size: 32)),
      ])),
      if (_loading) const Padding(padding: EdgeInsets.all(20), child: Center(child: CircularProgressIndicator())),
      const SizedBox(height: 16),
      ..._searchRes.asMap().entries.map((e) => _trackTile(e.value, _searchRes, e.key)),
    ]);
  }

  Widget _buildFavs() {
    return ListView(children: [
      Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [const Text("Мне нравится", style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold)), IconButton(icon: const Icon(Icons.sync_rounded), onPressed: _initSession)]),
      const SizedBox(height: 12),
      ..._favs.asMap().entries.map((e) => _trackTile(e.value, _favs, e.key, liked: true)),
    ]);
  }
  Widget _buildSettings() {
    const authUrl = 'https://oauth.yandex.ru/authorize?response_type=token&client_id=23cabbbdc6cd418abb4b39c32c41195d';
    return ListView(children: [
      const Text("Кастомизация Liquid Glass", style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
      const SizedBox(height: 14),
      liquidGlass(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text("Цветовая тема интерфейса", style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15)),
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
        Slider(value: _blur, min: 0, max: 40, activeColor: _th.accent, onChanged: (v) { setState(() => _blur = v); _saveUi(); }),
        Text("Плотность стекла: ${(_opacity * 100).toInt()}%"),
        Slider(value: _opacity, min: 0.04, max: 0.30, activeColor: _th.accent, onChanged: (v) { setState(() => _opacity = v); _saveUi(); }),
        Text("Скругление углов: ${_radius.toInt()}"),
        Slider(value: _radius, min: 10, max: 34, activeColor: _th.accent, onChanged: (v) { setState(() => _radius = v); _saveUi(); }),
        Text("Свечение граней (Блик): ${(_glare * 100).toInt()}%"),
        Slider(value: _glare, min: 0.05, max: 0.70, activeColor: _th.accent, onChanged: (v) { setState(() => _glare = v); _saveUi(); }),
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
