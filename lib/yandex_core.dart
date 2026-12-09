import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:just_audio/just_audio.dart';
import 'package:audio_service/audio_service.dart';
import 'package:webview_flutter/webview_flutter.dart';

class YTrack {
  String get cover => thumb;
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


class YPlaylist {
  final String kind;
  final String ownerUid;
  final String title;
  final String cover;
  final int trackCount;
  YPlaylist({required this.kind, required this.ownerUid, required this.title, required this.cover, required this.trackCount});
}

class LyricLine {
  int get timeMs => time.inMilliseconds;
  final Duration time;
  final String text;
  LyricLine(this.time, this.text);
}

class YandexApi {
  static String token = '';
  static String uid = '';
  static String userName = '';
  static bool highQuality = true;
  static Map<String, String> get _h => {'Authorization': 'OAuth $token', 'X-Yandex-Music-Client': 'YandexMusicAndroid/24023621', 'User-Agent': 'Yandex-Music-API'};
  static Uri _u(String path, [Map<String, String>? q]) => Uri.https('api.music.yandex.net', path, q);

  static Future<bool> initAccount(String t) async {
    token = t.trim();
    if (token.isEmpty) return false;
    final res = await http.get(_u('/account/status'), headers: _h);
    if (res.statusCode == 200) {
      final acc = jsonDecode(utf8.decode(res.bodyBytes))['result']?['account'];
      uid = acc?['uid']?.toString() ?? '';
      userName = acc?['displayName']?.toString() ?? acc?['login']?.toString() ?? 'Пользователь';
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
  static Future<List<YPlaylist>> fetchPlaylists() async {
    if (uid.isEmpty) return [];
    final res = await http.get(Uri.parse('https://api.music.yandex.net/users/$uid/playlists/list'), headers: {'Authorization': 'OAuth $token'});
    if (res.statusCode != 200) return [];
    final data = jsonDecode(utf8.decode(res.bodyBytes));
    final list = (data?['result'] as List?) ?? [];
    return list.map((p) {
      String cov = '';
      if (p['cover'] != null && p['cover']['uri'] != null) cov = 'https://${p['cover']['uri'].toString().replaceAll('%%', '400x400')}';
      return YPlaylist(kind: (p['kind'] ?? '').toString(), ownerUid: (p['owner']?['uid'] ?? uid).toString(), title: (p['title'] ?? 'Плейлист').toString(), cover: cov, trackCount: (p['trackCount'] ?? 0) as int);
    }).toList();
  }
  static Future<List<YTrack>> fetchPlaylistTracks(String ownerUid, String kind) async {
    final res = await http.get(Uri.parse('https://api.music.yandex.net/users/$ownerUid/playlists/$kind'), headers: {'Authorization': 'OAuth $token'});
    if (res.statusCode != 200) return [];
    final data = jsonDecode(utf8.decode(res.bodyBytes));
    final raw = (data?['result']?['tracks'] as List?) ?? [];
    return raw.map((e) => YTrack.fromJson(e['track'] ?? e)).where((t) => t.id.isNotEmpty).toList();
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
    androidCompactActionIndices: const <int>[0, 1, 2],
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
  @override Future<void> skipToNext() async {
    if (curIdx + 1 < queueList.length) {
      curIdx++;
      await playTrack(queueList[curIdx]);
    } else if (queueList.isNotEmpty) {
      final more = await YandexApi.getWave(lastId: queueList.last.id);
      if (more.isNotEmpty) {
        queueList.addAll(more);
        curIdx++;
        await playTrack(queueList[curIdx]);
      }
    }
  }
  @override Future<void> skipToPrevious() async { if (curIdx - 1 >= 0) { curIdx--; await playTrack(queueList[curIdx]); } }
}

class YandexBrowserLoginPage extends StatefulWidget {
  final String authUrl;
  const YandexBrowserLoginPage({super.key, required this.authUrl});
  @override
  State<YandexBrowserLoginPage> createState() => _YandexBrowserLoginPageState();
}

class _YandexBrowserLoginPageState extends State<YandexBrowserLoginPage> {
  late final WebViewController _ctrl;
  @override
  void initState() {
    super.initState();
    _ctrl = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(NavigationDelegate(onUrlChange: (c) => _checkUrl(c.url), onPageStarted: (u) => _checkUrl(u)))
      ..loadRequest(Uri.parse(widget.authUrl));
  }

  void _checkUrl(String? url) {
    if (url != null && url.contains('access_token=')) {
      final m = RegExp(r'access_token=([^&]+)').firstMatch(url);
      if (m != null && mounted) Navigator.pop(context, m.group(1));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(appBar: AppBar(title: const Text("Вход через Яндекс ID"), backgroundColor: const Color(0xFF0D0E12)), body: WebViewWidget(controller: _ctrl));
  }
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
