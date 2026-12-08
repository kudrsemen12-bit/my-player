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


