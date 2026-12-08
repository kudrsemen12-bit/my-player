import 'dart:convert';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';
import 'package:audio_service/audio_service.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart';
import 'package:shared_preferences/shared_preferences.dart';

late AudioHandler _audioHandler;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  _audioHandler = await AudioService.init(
    builder: () => MyAudioHandler(),
    config: const AudioServiceConfig(
      androidNotificationChannelId: 'com.liquidglass.music.channel',
      androidNotificationChannelName: 'Liquid Glass Music',
      androidNotificationOngoing: true,
    ),
  );
  runApp(const LiquidGlassApp());
}

class TrackItem {
  final String id, title, artist, thumb;
  TrackItem({required this.id, required this.title, required this.artist, required this.thumb});
  Map<String, dynamic> toJson() => {'id': id, 'title': title, 'artist': artist, 'thumb': thumb};
  factory TrackItem.fromJson(Map<String, dynamic> j) => TrackItem(id: j['id'], title: j['title'], artist: j['artist'], thumb: j['thumb']);
}

class MyAudioHandler extends BaseAudioHandler with SeekHandler {
  final _player = AudioPlayer();
  final _yt = YoutubeExplode();
  List<TrackItem> queueList = [];
  int curIdx = -1;

  MyAudioHandler() {
    _player.playbackEventStream.map(_transformEvent).pipe(playbackState);
    _player.processingStateStream.listen((state) {
      if (state == ProcessingState.completed) skipToNext();
    });
  }

  PlaybackState _transformEvent(PlaybackEvent event) {
    return PlaybackState(
      controls: [MediaControl.skipToPrevious, if (_player.playing) MediaControl.pause else MediaControl.play, MediaControl.skipToNext],
      systemActions: const {MediaAction.seek, MediaAction.seekForward, MediaAction.seekBackward},
      androidCompactActionIndices: const [0, 1, 2],
      processingState: const {
        ProcessingState.idle: AudioProcessingState.idle,
        ProcessingState.loading: AudioProcessingState.loading,
        ProcessingState.buffering: AudioProcessingState.buffering,
        ProcessingState.ready: AudioProcessingState.ready,
        ProcessingState.completed: AudioProcessingState.completed,
      }[_player.processingState]!,
      playing: _player.playing,
      updatePosition: _player.position,
      bufferedPosition: _player.bufferedPosition,
      speed: _player.speed,
    );
  }

  Future<void> playTrack(TrackItem item, {List<TrackItem>? newQueue, int index = 0}) async {
    if (newQueue != null) {
      queueList = newQueue;
      curIdx = index;
    }
    mediaItem.add(MediaItem(id: item.id, title: item.title, artist: item.artist, artUri: Uri.parse(item.thumb)));
    try {
      final manifest = await _yt.videos.streamsClient.getManifest(item.id);
      final audioStream = manifest.audioOnly.withHighestBitrate();
      await _player.setUrl(audioStream.url.toString());
      _player.play();
    } catch (e) {
      debugPrint("Stream error: $e");
    }
  }

  @override
  Future<void> play() => _player.play();
  @override
  Future<void> pause() => _player.pause();
  @override
  Future<void> seek(Duration position) => _player.seek(position);
  @override
  Future<void> skipToNext() async {
    if (curIdx + 1 < queueList.length) {
      curIdx++;
      await playTrack(queueList[curIdx]);
    }
  }
  @override
  Future<void> skipToPrevious() async {
    if (curIdx - 1 >= 0) {
      curIdx--;
      await playTrack(queueList[curIdx]);
    }
  }
}
class LiquidGlassApp extends StatelessWidget {
  const LiquidGlassApp({super.key});
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark(useMaterial3: true),
      home: const MainScreen(),
    );
  }
}

class MainScreen extends StatefulWidget {
  const MainScreen({super.key});
  @override
  State<MainScreen> createState() => _MainScreenState();
}

class _MainScreenState extends State<MainScreen> {
  final _yt = YoutubeExplode();
  final _searchCtrl = TextEditingController();
  int _tab = 0;
  double _blur = 20;
  double _opacity = 0.12;
  Color _accent = const Color(0xFFFF2D55);
  List<Color> _bg = [const Color(0xFF0B0F19), const Color(0xFF2A0E24), const Color(0xFF0D1B2A)];
  List<TrackItem> _favs = [];
  List<TrackItem> _searchRes = [];
  TrackItem? _current;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _loadPrefs();
    _audioHandler.mediaItem.listen((m) {
      if (m != null && mounted) {
        setState(() => _current = TrackItem(id: m.id, title: m.title, artist: m.artist ?? '', thumb: m.artUri.toString()));
      }
    });
  }

  Future<void> _loadPrefs() async {
    final p = await SharedPreferences.getInstance();
    final raw = p.getStringList('favs') ?? [];
    setState(() => _favs = raw.map((e) => TrackItem.fromJson(jsonDecode(e))).toList());
  }

  Future<void> _toggleFav(TrackItem t) async {
    final p = await SharedPreferences.getInstance();
    setState(() {
      if (_favs.any((x) => x.id == t.id)) {
        _favs.removeWhere((x) => x.id == t.id);
      } else {
        _favs.insert(0, t);
      }
    });
    await p.setStringList('favs', _favs.map((e) => jsonEncode(e.toJson())).toList());
  }

  Future<void> _search(String q, {bool autoPlay = false}) async {
    if (q.trim().isEmpty) return;
    setState(() => _loading = true);
    try {
      final res = await _yt.search.search(q);
      final list = res.take(15).map((v) => TrackItem(
        id: v.id.value,
        title: v.title,
        artist: v.author,
        thumb: v.thumbnails.highResUrl,
      )).toList();
      setState(() {
        _searchRes = list;
        _loading = false;
      });
      if (autoPlay && list.isNotEmpty) {
        (_audioHandler as MyAudioHandler).playTrack(list[0], newQueue: list, index: 0);
      }
    } catch (e) {
      setState(() => _loading = false);
    }
  }

  Widget glassBox({required Widget child, double radius = 22, EdgeInsets? pad, VoidCallback? onTap}) {
    return GestureDetector(
      onTap: onTap,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: _blur, sigmaY: _blur),
          child: Container(
            padding: pad ?? const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white.withOpacity(_opacity),
              borderRadius: BorderRadius.circular(radius),
              border: Border.all(color: Colors.white.withOpacity(0.22), width: 1),
            ),
            child: child,
          ),
        ),
      ),
    );
  }

  void _openFullPlayer() {
    if (_current == null) return;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => StatefulBuilder(
        builder: (ctx, setModal) => Container(
          height: MediaQuery.of(context).size.height * 0.92,
          decoration: BoxDecoration(
            gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: _bg),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(32)),
          ),
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  IconButton(icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 32), onPressed: () => Navigator.pop(ctx)),
                  const Text("Моя волна", style: TextStyle(fontWeight: FontWeight.w600, fontSize: 16)),
                  const SizedBox(width: 40),
                ],
              ),
              ClipRRect(borderRadius: BorderRadius.circular(24), child: Image.network(_current!.thumb, width: 280, height: 280, fit: BoxFit.cover)),
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(_current!.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
                        Text(_current!.artist, maxLines: 1, style: const TextStyle(fontSize: 15, color: Colors.white70)),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: Icon(_favs.any((x) => x.id == _current!.id) ? Icons.favorite_rounded : Icons.favorite_border_rounded, color: _accent, size: 30),
                    onPressed: () { _toggleFav(_current!); setModal(() {}); },
                  ),
                ],
              ),
              StreamBuilder<PlaybackState>(
                stream: _audioHandler.playbackState,
                builder: (_, snap) {
                  final playing = snap.data?.playing ?? false;
                  return Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      IconButton(icon: const Icon(Icons.skip_previous_rounded, size: 42), onPressed: _audioHandler.skipToPrevious),
                      CircleAvatar(
                        radius: 36,
                        backgroundColor: Colors.white,
                        child: IconButton(
                          icon: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded, color: Colors.black, size: 40),
                          onPressed: playing ? _audioHandler.pause : _audioHandler.play,
                        ),
                      ),
                      IconButton(icon: const Icon(Icons.skip_next_rounded, size: 42), onPressed: _audioHandler.skipToNext),
                    ],
                  );
                },
              ),
              glassBox(
                onTap: () { Navigator.pop(ctx); _search("${_current!.title} mix", autoPlay: true); },
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [const Icon(Icons.auto_awesome), const SizedBox(width: 8), Text("Волна по треку: ${_current!.title}", maxLines: 1, overflow: TextOverflow.ellipsis)],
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
    return Scaffold(
      body: Container(
        decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: _bg)),
        child: SafeArea(
          child: Stack(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 145),
                child: _tab == 0 ? _buildHome() : (_tab == 1 ? _buildFavs() : _buildSettings()),
              ),
              Positioned(left: 16, right: 16, bottom: 10, child: _buildDock()),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHome() {
    return ListView(
      children: [
        Row(
          children: [
            Expanded(
              child: glassBox(
                radius: 16,
                pad: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                child: TextField(
                  controller: _searchCtrl,
                  decoration: const InputDecoration(hintText: "Поиск в YouTube Music...", border: InputBorder.none),
                  onSubmitted: (v) => _search(v),
                ),
              ),
            ),
            const SizedBox(width: 8),
            glassBox(radius: 16, onTap: () => _search(_searchCtrl.text), child: const Icon(Icons.search_rounded)),
          ],
        ),
        const SizedBox(height: 16),
        glassBox(
          radius: 26,
          pad: const EdgeInsets.all(20),
          onTap: () => _search(_favs.isNotEmpty ? "${_favs[0].artist} mix" : "top hits electronic phonk mix", autoPlay: true),
          child: Row(
            children: [
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [Icon(Icons.auto_awesome), SizedBox(width: 8), Text("Моя волна", style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold))]),
                    SizedBox(height: 4),
                    Text("Нативный ExoPlayer + HyperIsland", style: TextStyle(color: Colors.white70, fontSize: 13)),
                  ],
                ),
              ),
              const CircleAvatar(radius: 26, backgroundColor: Colors.white, child: Icon(Icons.play_arrow_rounded, color: Colors.black, size: 32)),
            ],
          ),
        ),
        if (_loading) const Padding(padding: EdgeInsets.all(20), child: Center(child: CircularProgressIndicator())),
        const SizedBox(height: 16),
        ..._searchRes.asMap().entries.map((e) => Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: glassBox(
            radius: 16,
            pad: const EdgeInsets.all(10),
            onTap: () => (_audioHandler as MyAudioHandler).playTrack(e.value, newQueue: _searchRes, index: e.key),
            child: Row(
              children: [
cat << 'EOF' >> lib/main.dart
              ClipRRect(borderRadius: BorderRadius.circular(10), child: Image.network(e.value.thumb, width: 48, height: 48, fit: BoxFit.cover)),
              const SizedBox(width: 12),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(e.value.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
                Text(e.value.artist, maxLines: 1, style: const TextStyle(color: Colors.white70, fontSize: 12)),
              ])),
              const Icon(Icons.play_arrow_rounded),
            ],
          ),
        ),
      )),
    ],
  );
}

Widget _buildFavs() {
  return ListView(
    children: [
      const Text("Понравившаяся музыка", style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
      const SizedBox(height: 12),
      ..._favs.asMap().entries.map((e) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: glassBox(
          radius: 16,
          pad: const EdgeInsets.all(10),
          onTap: () => (_audioHandler as MyAudioHandler).playTrack(e.value, newQueue: _favs, index: e.key),
          child: Row(
            children: [
              ClipRRect(borderRadius: BorderRadius.circular(10), child: Image.network(e.value.thumb, width: 48, height: 48, fit: BoxFit.cover)),
              const SizedBox(width: 12),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(e.value.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
                Text(e.value.artist, maxLines: 1, style: const TextStyle(color: Colors.white70, fontSize: 12)),
              ])),
              Icon(Icons.favorite_rounded, color: _accent),
            ],
          ),
        ),
      )),
    ],
  );
}
Widget _buildSettings() {
  return ListView(
    children: [
      const Text("Настройки Liquid Glass", style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
      const SizedBox(height: 14),
      glassBox(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text("Размытие стекла (Blur): ${_blur.toInt()}"),
            Slider(value: _blur, min: 0, max: 35, activeColor: _accent, onChanged: (v) => setState(() => _blur = v)),
            Text("Плотность стекла: ${(_opacity * 100).toInt()}%"),
            Slider(value: _opacity, min: 0.04, max: 0.30, activeColor: _accent, onChanged: (v) => setState(() => _opacity = v)),
          ],
        ),
      ),
    ],
  );
}

Widget _buildDock() {
  return Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      if (_current != null)
        glassBox(
          radius: 20,
          pad: const EdgeInsets.all(8),
          onTap: _openFullPlayer,
          child: Row(
            children: [
              ClipRRect(borderRadius: BorderRadius.circular(10), child: Image.network(_current!.thumb, width: 44, height: 44, fit: BoxFit.cover)),
              const SizedBox(width: 10),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(_current!.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
                Text(_current!.artist, maxLines: 1, style: const TextStyle(color: Colors.white70, fontSize: 11)),
              ])),
              IconButton(icon: Icon(_favs.any((x) => x.id == _current!.id) ? Icons.favorite_rounded : Icons.favorite_border_rounded, color: _accent), onPressed: () => _toggleFav(_current!)),
              StreamBuilder<PlaybackState>(
                stream: _audioHandler.playbackState,
                builder: (_, snap) {
                  final playing = snap.data?.playing ?? false;
                  return IconButton(icon: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded, size: 30), onPressed: playing ? _audioHandler.pause : _audioHandler.play);
                },
              ),
            ],
          ),
        ),
      const SizedBox(height: 8),
      glassBox(
        radius: 26,
        pad: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceAround,
          children: [
            _navBtn(Icons.home_rounded, "Меню", 0),
            _navBtn(Icons.favorite_rounded, "Любимое", 1),
            _navBtn(Icons.tune_rounded, "Настройки", 2),
          ],
        ),
      ),
    ],
  );
}

Widget _navBtn(IconData ico, String lbl, int idx) {
  final act = _tab == idx;
  return GestureDetector(
    onTap: () => setState(() => _tab = idx),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(ico, color: act ? _accent : Colors.white70),
        Text(lbl, style: TextStyle(fontSize: 11, color: act ? _accent : Colors.white70)),
      ],
    ),
  );
}
}
