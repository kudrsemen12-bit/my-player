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
