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
  static String lastAudioError = '';
  static String userName = '';
  static bool highQuality = true;
  static Map<String, String> get _h => {'Authorization': 'OAuth $token', 'X-Yandex-Music-Client': 'YandexMusicAndroid/24023621', 'User-Agent': 'Yandex-Music-Android/24023621'};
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
    try {
      final ts = (DateTime.now().millisecondsSinceEpoch ~/ 1000).toString();
      final paramStr = "${ts}${trackId}mp3";
      final key = utf8.encode("p93jhgh689SBReK6ghtw62");
      final sign = base64Encode(Hmac(sha256, key).convert(utf8.encode(paramStr)).bytes);
      final resInfo = await http.get(
        Uri.https("api.music.yandex.net", "/get-file-info", {
          "ts": ts,
          "trackId": trackId,
          "quality": highQuality ? "hq" : "nq",
          "codecs": "mp3",
          "transports": "raw",
          "sign": sign,
        }),
        headers: _h,
      );
      if (resInfo.statusCode == 200) {
        final data = jsonDecode(utf8.decode(resInfo.bodyBytes));
        final info = data["result"]?["downloadInfo"];
        if (info != null) {
          if (info["url"] != null && info["url"].toString().isNotEmpty) {
            return info["url"].toString();
          }
          final urls = info["urls"] as List?;
          if (urls != null && urls.isNotEmpty) {
            return urls.first.toString();
          }
        }
      }
    } catch (e) {
      debugPrint("get-file-info err: $e");
    }

    try {
      final res = await http.get(_u("/tracks/$trackId/download-info"), headers: _h);
      if (res.statusCode != 200) return null;
      final list = (jsonDecode(utf8.decode(res.bodyBytes))["result"] as List?) ?? [];
      if (list.isEmpty) return null;
      final mp3List = list.where((e) => e["codec"] == "mp3").toList();
      final target = mp3List.isNotEmpty ? mp3List : list;
      target.sort((a, b) => ((b["bitrateInKbps"] as num?) ?? 0).compareTo((a["bitrateInKbps"] as num?) ?? 0));
      final chosen = highQuality ? target.first : target.last;
      final xml = utf8.decode((await http.get(Uri.parse("${chosen["downloadInfoUrl"]}&format=json"), headers: _h)).bodyBytes);
      final j = jsonDecode(xml);
      final sign = md5.convert(utf8.encode("XGRlBW9FXlekgbPrRHuSiA${j["path"].substring(1)}${j["s"]}")).toString();
      return "https://${j["host"]}/get-mp3/$sign/${j["ts"]}${j["path"]}";
    } catch (e) {
      debugPrint("download-info err: $e");
      return null;
    }
  }

  static final Set<String> _sessionPlayedIds = {};
  static String waveMood = 'all';
  static String waveDiversity = 'default';

  static Future<List<LyricLine>> getLyrics(String trackId) async {
    try {
      final ts = (DateTime.now().millisecondsSinceEpoch ~/ 1000).toString();
      final msg = utf8.encode('$trackId$ts');
      final key = utf8.encode('p93jhgh689SBReK6ghtw62');
      final sign = base64Encode(Hmac(sha256, key).convert(msg).bytes);
      final signRes = await http.get(
        Uri.parse('https://' + 'api.music.yandex.net/tracks/$trackId/lyrics?format=LRC&timeStamp=$ts&sign=${Uri.encodeComponent(sign)}'),
        headers: _h,
      );
      if (signRes.statusCode == 200) {
        final d = jsonDecode(utf8.decode(signRes.bodyBytes));
        final url = d['result']?['downloadUrl']?.toString() ?? '';
        if (url.isNotEmpty) {
          final txtRes = await http.get(Uri.parse(url));
          if (txtRes.statusCode == 200) {
            final raw = utf8.decode(txtRes.bodyBytes);
            final lines = <LyricLine>[];
            final reg = RegExp(r'\[(\d+):(\d+(?:\.\d+)?)\](.*)');
            for (final line in raw.split('\n')) {
              final m = reg.firstMatch(line.trim());
              if (m != null) {
                final min = int.parse(m.group(1)!);
                final sec = double.parse(m.group(2)!);
                final text = m.group(3)!.trim();
                if (text.isNotEmpty) lines.add(LyricLine(Duration(milliseconds: ((min * 60 + sec) * 1000).toInt()), text));
              } else if (line.trim().isNotEmpty && !line.trim().startsWith('[')) {
                lines.add(LyricLine(Duration.zero, line.trim()));
              }
            }
            if (lines.isNotEmpty) return lines;
          }
        }
      }
      final supRes = await http.get(Uri.parse('https://' + 'api.music.yandex.net/tracks/$trackId/supplement'), headers: _h);
      if (supRes.statusCode == 200) {
        final d = jsonDecode(utf8.decode(supRes.bodyBytes));
        final full = d['result']?['lyrics']?['fullLyrics']?.toString() ?? '';
        if (full.isNotEmpty) {
          return full.split('\n').where((l) => l.trim().isNotEmpty).map((l) => LyricLine(Duration.zero, l.trim())).toList();
        }
      }
    } catch (_) {}
    return [];
  }

  static Future<List<YTrack>> getWave({String station = 'user:onyourwave', String? lastId}) async {
    try {
      String st = station;
      if (st == 'user:onyourwave') {
        if (waveMood != 'all') st = 'mood:$waveMood';
        else if (waveDiversity != 'default') st = 'setting:$waveDiversity';
      }
      final q = lastId != null ? '?settings2=true&queue=$lastId' : '?settings2=true';
      final res = await http.get(Uri.parse('https://' + 'api.music.yandex.net/rotor/station/$st/tracks$q'), headers: _h);
      if (res.statusCode == 200) {
        final d = jsonDecode(utf8.decode(res.bodyBytes));
        final seq = (d['result']?['sequence'] as List?) ?? [];
        final list = seq.map((e) => YTrack.fromJson(e['track'] ?? e)).where((t) => t.id.isNotEmpty).toList();
        final fresh = list.where((t) => !_sessionPlayedIds.contains(t.id)).toList();
        final out = fresh.isNotEmpty ? fresh : list;
        for (final t in out) { _sessionPlayedIds.add(t.id); }
        if (_sessionPlayedIds.length > 200) _sessionPlayedIds.clear();
        return out;
      }
    } catch (_) {}
    return [];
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
    if (url != null) {
      try {
        lastAudioError = 'Загрузка MP3...';
        await player.setUrl(url);
        lastAudioError = '';
        await player.play();
      } catch (e) {
        lastAudioError = 'Err: $e';
      }
    } else {
      lastAudioError = 'API: ссылка пустая (null)';
    }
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
