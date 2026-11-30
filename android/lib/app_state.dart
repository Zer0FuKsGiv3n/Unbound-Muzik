// Unbound Muzik — the app's shared state.
//
// One ChangeNotifier holds the library (liked songs, real history,
// playlists, settings) and the current search / recommendation / radio
// results. Playback itself lives in UnboundAudioHandler; this class
// listens to the handler's UI state and re-notifies, so the screens
// redraw when playback changes. Mirrors the web app's App.tsx state,
// minus the player (which is the handler here).

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:share_plus/share_plus.dart';

import '../models/track.dart';
import 'services/audio_handler.dart';
import 'services/downloads_service.dart';
import 'services/recommendations.dart';
import 'services/storage_service.dart';
import 'services/youtube_service.dart';

class AppState extends ChangeNotifier {
  AppState({
    required this.storage,
    required this.youtube,
    required this.downloads,
    required this.handler,
  }) {
    _liked = storage.loadLiked();
    _recentlyPlayed = storage.loadRecentlyPlayed();
    _playlists = storage.loadPlaylists();
    _repeatOn = storage.loadRepeat();
    _externalRecs = storage.loadExternalRecommendations();
    _radioAutoPlay = storage.loadRadioAutoPlay();
    _handlerSub = handler.uiState.listen((state) {
      _playback = state;
      // History only grows on confirmed plays; reload it when it changes.
      _recentlyPlayed = storage.loadRecentlyPlayed();
      notifyListeners();
    });
    _playback = handler.currentUiState;
    unawaited(loadRecommendations());
  }

  final StorageService storage;
  final YoutubeService youtube;
  final DownloadsService downloads;
  final UnboundAudioHandler handler;

  late final StreamSubscription<PlaybackUiState> _handlerSub;

  // --- Library ---

  List<Track> _liked = [];
  List<Track> get liked => _liked;

  List<Track> _recentlyPlayed = [];
  List<Track> get recentlyPlayed => _recentlyPlayed;

  List<Playlist> _playlists = [];
  List<Playlist> get playlists => _playlists;

  Map<String, Track> get trackCache => storage.loadTrackCache();

  // --- Settings ---

  bool _repeatOn = true;
  bool get repeatOn => _repeatOn;

  bool _externalRecs = false;
  bool get externalRecs => _externalRecs;

  bool _radioAutoPlay = false;
  bool get radioAutoPlay => _radioAutoPlay;

  // --- Playback snapshot (from the handler) ---

  late PlaybackUiState _playback;
  PlaybackUiState get playback => _playback;

  // --- Navigation requests (from the 3-dot menu) ---
  //
  // A song row lives deep inside a tab; it cannot switch tabs
  // itself. It asks AppState, and HomeShell (the only place that
  // owns the tab) acts on the request. The request is consumed
  // once, by the shell, so a rebuild does not re-fire it.

  TabKey? _tabRequest;
  TabKey? get tabRequest => _tabRequest;

  /// When [tab] is Search, an artist name to search for once the
  /// tab opens (menu: "Go to artist"). Null otherwise.
  String? _artistSearchRequest;
  String? get artistSearchRequest => _artistSearchRequest;

  void requestTab(TabKey tab, {String? artistSearch}) {
    _tabRequest = tab;
    _artistSearchRequest = artistSearch;
    notifyListeners();
  }

  void clearTabRequest() {
    _tabRequest = null;
    _artistSearchRequest = null;
  }

  void clearArtistSearchRequest() {
    _artistSearchRequest = null;
  }

  // --- Search ---

  SearchState _searchState = const SearchIdle();
  SearchState get searchState => _searchState;

  String _searchQuery = '';
  String get searchQuery => _searchQuery;

  // --- Recommendations ---

  List<Track> _recommendations = [];
  List<Track> get recommendations => _recommendations;

  bool _recsLoading = false;
  bool get recsLoading => _recsLoading;

  // --- Radio ---

  bool _radioLoading = false;
  bool get radioLoading => _radioLoading;

  // --- Notices ---

  String? _notice;
  String? get notice => _notice;

  void dismissNotice() {
    _notice = null;
    notifyListeners();
  }

  // --- Library actions ---

  void toggleLike(Track track) {
    final isLiked = _liked.any((t) => t.id == track.id);
    _liked = isLiked
        ? _liked.where((t) => t.id != track.id).toList()
        : [track, ..._liked];
    storage.saveLiked(_liked);
    storage.registerTracks([track]);
    notifyListeners();
  }

  bool isLiked(Track track) => _liked.any((t) => t.id == track.id);

  void toggleRepeat() {
    _repeatOn = !_repeatOn;
    storage.saveRepeat(_repeatOn);
    handler.setRepeat(_repeatOn);
    notifyListeners();
  }

  void toggleExternalRecs(bool value) {
    _externalRecs = value;
    storage.saveExternalRecommendations(value);
    unawaited(loadRecommendations());
    notifyListeners();
  }

  void toggleRadioAutoPlay(bool value) {
    _radioAutoPlay = value;
    storage.saveRadioAutoPlay(value);
    handler.setRadioAutoPlay(value);
    notifyListeners();
  }

  Future<void> saveQueueAsPlaylist(String name) async {
    final trimmed = name.trim();
    // A previewed station saves its staged list; otherwise the
    // live queue. (A staged list is never empty — a build that
    // finds nothing errors out instead of staging.)
    final tracks = _playback.stagedRadioTracks ?? _playback.queue;
    if (tracks.isEmpty) {
      _notice = 'The queue is empty — play something first, then save it.';
      notifyListeners();
      return;
    }
    if (trimmed.isEmpty) {
      _notice = 'Give the playlist a name first.';
      notifyListeners();
      return;
    }
    final playlist = Playlist(
      id: '${DateTime.now().millisecondsSinceEpoch.toRadixString(36)}-'
          '${DateTime.now().microsecondsSinceEpoch % 100000}',
      title: trimmed,
      trackIds: tracks.map((t) => t.id).toList(),
      createdAt: DateTime.now().millisecondsSinceEpoch,
    );
    _playlists = [playlist, ..._playlists];
    storage.savePlaylists(_playlists);
    _notice = 'Saved "$trimmed" with ${tracks.length} songs.';
    notifyListeners();
  }

  Future<void> playPlaylist(Playlist playlist) async {
    final cache = trackCache;
    final tracks = playlist.trackIds
        .map((id) => cache[id])
        .whereType<Track>()
        .toList();
    if (tracks.isEmpty) {
      _notice =
          'Those songs are not on this phone yet — play them from Search or Home first, then the playlist will work.';
      notifyListeners();
      return;
    }
    await handler.playAt(0, list: tracks);
  }

  void deletePlaylist(String id) {
    _playlists = _playlists.where((p) => p.id != id).toList();
    storage.savePlaylists(_playlists);
    notifyListeners();
  }

  // --- YouTube playlist import (paste a link) ---

  bool _importLoading = false;
  bool get importLoading => _importLoading;

  /// Library: "Import" — fetch a YouTube playlist from a pasted
  /// link and save it as a local playlist (v7, Daniel 2026-11-30).
  /// Public or unlisted only; private playlists and Liked Songs
  /// need a sign-in, which Unbound doesn't do. The imported tracks
  /// are registered in the track cache first, or the playlist
  /// would have nothing to play. True when the import landed.
  Future<bool> importPlaylist(String link) async {
    final input = link.trim();
    if (input.isEmpty) {
      _notice = 'Paste a YouTube playlist link first.';
      notifyListeners();
      return false;
    }
    _importLoading = true;
    notifyListeners();
    try {
      final result = await youtube.fetchUserPlaylist(input);
      if (result == null) {
        _notice =
            'Couldn\'t read that link — check it\'s a public or unlisted YouTube playlist link.';
        return false;
      }
      storage.registerTracks(result.tracks);
      final title = result.title.trim().isEmpty
          ? 'Imported playlist'
          : result.title.trim();
      final playlist = Playlist(
        id: '${DateTime.now().millisecondsSinceEpoch.toRadixString(36)}-'
            '${DateTime.now().microsecondsSinceEpoch % 100000}',
        title: title,
        trackIds: result.tracks.map((t) => t.id).toList(),
        createdAt: DateTime.now().millisecondsSinceEpoch,
      );
      _playlists = [playlist, ..._playlists];
      storage.savePlaylists(_playlists);
      _notice = 'Imported "$title" with ${result.tracks.length} songs.';
      return true;
    } finally {
      _importLoading = false;
      notifyListeners();
    }
  }

  // --- Search ---

  Future<void> handleSearch(String query) async {
    final q = query.trim();
    if (q.isEmpty) return;
    _searchQuery = q;
    _searchState = const SearchLoading();
    notifyListeners();
    try {
      final tracks = await youtube.searchTracks(q);
      if (tracks.isEmpty) {
        _searchState = SearchEmpty(q);
      } else {
        storage.registerTracks(tracks);
        _searchState = SearchReady(tracks);
      }
    } catch (e) {
      _searchState = SearchError(_plainSearchError(e));
    }
    notifyListeners();
  }

  String _plainSearchError(Object e) {
    final message = e.toString();
    if (message.contains('403')) {
      return 'Search was refused (403). YouTube may have changed something — try again later.';
    }
    if (message.contains('TimeoutException') ||
        message.contains('timed out')) {
      return 'Search took too long — check your connection and try again.';
    }
    return 'Search failed. Try again in a moment.';
  }

  // --- Recommendations ---

  Future<void> loadRecommendations() async {
    _recsLoading = true;
    notifyListeners();
    try {
      final playlistTracks = _playlists
          .expand((p) => p.trackIds)
          .map((id) => trackCache[id])
          .whereType<Track>()
          .toList();
      final recs = await getRecommendedTracks(
        youtube,
        external: _externalRecs,
        liked: _liked,
        recentlyPlayed: _recentlyPlayed,
        playlistTracks: playlistTracks,
        stats: storage.allListeningStats,
        isLiked: (t) => _liked.any((l) => l.id == t.id),
      );
      storage.registerTracks(recs);
      _recommendations = recs;
    } catch (_) {
      // External recommendations failing must never break Home — fall
      // back to the local mix, which needs no network at all.
      _recommendations =
          getOwnRecommendations(_liked, _recentlyPlayed, []);
    } finally {
      _recsLoading = false;
      notifyListeners();
    }
  }

  // --- Radio ---

  Future<void> startRadio(String artist) async {
    _radioLoading = true;
    notifyListeners();
    try {
      await handler.startRadio(artist);
      // v5: the station is staged for preview — open the Radio tab
      // so the listener sees the pull instead of staying put.
      if (handler.stagedRadioTracks != null) {
        requestTab(TabKey.radio);
      }
    } finally {
      _radioLoading = false;
      notifyListeners();
    }
  }

  /// Menu: "Go to song radio" — a station about one specific song.
  /// The seed is the song itself, not the artist's top track.
  /// v6 (Daniel, 2026-11-30): this only stages the station. It
  /// no longer opens the Radio tab — the caller pushes the song
  /// radio's own page (SongRadioScreen) when staging succeeded.
  /// Refresh calls this too, and the page is already showing then.
  Future<void> startSongRadio(Track track) async {
    _radioLoading = true;
    notifyListeners();
    try {
      await handler.startSongRadio(track);
    } finally {
      _radioLoading = false;
      notifyListeners();
    }
  }

  /// Radio tab: "Play station" (or tapping a previewed song) —
  /// the staged station becomes the live queue and plays.
  Future<void> playStagedRadio({int index = 0}) =>
      handler.playStagedRadio(index: index);

  /// Radio tab: "Refresh" — rebuild the current station from its
  /// own seed. A song radio re-runs from the seed song; an artist
  /// radio re-runs from the seed artist.
  Future<void> refreshStation() async {
    final seed = playback.radioSeedTrack;
    if (seed == null) return;
    if (playback.radioSeedIsSong) {
      await startSongRadio(seed);
    } else {
      await startRadio(seed.artist);
    }
  }

  // --- 3-dot menu actions ---

  /// Menu: "Play next" — the song plays right after the current one.
  Future<void> playNext(Track track) async {
    await handler.playNext(track);
    _notice = '"${track.title}" plays next.';
    notifyListeners();
  }

  /// Menu: "Add to queue" — the song joins the end of the queue.
  Future<void> addToQueue(Track track) async {
    await handler.addToQueue(track);
    _notice = 'Added "${track.title}" to the queue.';
    notifyListeners();
  }

  /// Menu: "Go to Queue" — show the queue tab.
  void goToQueue() => requestTab(TabKey.queue);

  /// Menu: "Go to artist" — open Search with the artist's name.
  /// Unbound has no artist page (Musify does); a search for the
  /// artist is the honest equivalent — it shows the artist's songs.
  void goToArtist(String artist) =>
      requestTab(TabKey.search, artistSearch: artist);

  /// Menu: "Hide from this station" — the song is skipped and never
  /// refilled into the current radio station.
  Future<void> hideFromStation(Track track) async {
    await handler.hideFromStation(track);
    _notice = 'Hidden from this station.';
    notifyListeners();
  }

  /// Menu: "Share" — the YouTube link for the song, through the
  /// system share sheet. Only for YouTube tracks; a downloaded
  /// local file has no link to share.
  Future<void> shareTrack(Track track) async {
    if (track.source != TrackSource.youtube) return;
    await Share.share(
      'Check out "${track.title}" by ${track.artist} — '
      'https://www.youtube.com/watch?v=${track.id}',
    );
  }

  /// Menu: "Add to playlist" — append the song to an existing
  /// playlist. A song already in the playlist is not duplicated.
  void addTrackToPlaylist(Track track, String playlistId) {
    final index = _playlists.indexWhere((p) => p.id == playlistId);
    if (index < 0) return;
    final playlist = _playlists[index];
    if (playlist.trackIds.contains(track.id)) {
      _notice = '"${track.title}" is already in "${playlist.title}".';
      notifyListeners();
      return;
    }
    final updated = Playlist(
      id: playlist.id,
      title: playlist.title,
      trackIds: [...playlist.trackIds, track.id],
      createdAt: playlist.createdAt,
    );
    _playlists = [
      ..._playlists.sublist(0, index),
      updated,
      ..._playlists.sublist(index + 1),
    ];
    storage.savePlaylists(_playlists);
    _notice = 'Added "${track.title}" to "${playlist.title}".';
    notifyListeners();
  }

  /// Menu: "Add to playlist" → new playlist — create a playlist
  /// with this song as its first track.
  void createPlaylistWithTrack(String name, Track track) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) {
      _notice = 'Give the playlist a name first.';
      notifyListeners();
      return;
    }
    final playlist = Playlist(
      id: '${DateTime.now().millisecondsSinceEpoch.toRadixString(36)}-'
          '${DateTime.now().microsecondsSinceEpoch % 100000}',
      title: trimmed,
      trackIds: [track.id],
      createdAt: DateTime.now().millisecondsSinceEpoch,
    );
    _playlists = [playlist, ..._playlists];
    storage.savePlaylists(_playlists);
    _notice = 'Created "$trimmed" with "${track.title}".';
    notifyListeners();
  }

  // --- Downloads ---

  Future<void> downloadTrack(Track track) async {
    try {
      await downloads.downloadTrack(track);
      _notice = 'Downloaded "${track.title}". It is a real file now.';
    } catch (e) {
      _notice = 'Could not download "${track.title}". Try again in a moment.';
    }
    notifyListeners();
  }

  Future<void> deleteDownload(Track track) async {
    await downloads.deleteDownload(track);
    notifyListeners();
  }

  @override
  void dispose() {
    _handlerSub.cancel();
    super.dispose();
  }
}
