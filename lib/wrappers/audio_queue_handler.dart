part of 'media_control_wrapper.dart';

extension AudioQueueHandler on MediaControlsWrapper {
  int get _pauses => _player is LibMPV ? (_player as LibMPV).pauses : 0;

  bool _pausedSince(int pauses) => _player is LibMPV && _pauses != pauses && (_player as LibMPV).musicPaused;

  Future<void> _openingPlaylist(Future<void> Function() open) async {
    _playlistOpens++;
    _playlistsOpening++;
    try {
      await open();
    } finally {
      _playlistsOpening--;
    }
  }

  Future<void> _report(Future<void>? report) async {
    try {
      await report;
    } catch (error) {
      log('Could not tell the server about the track', name: 'player', level: 900, error: error);
    }
  }

  void _updateQueueState(PlaybackQueueState Function(PlaybackQueueState) updater) {
    final model = ref.read(playBackModel);
    if (model == null) return;
    ref.read(playBackModel.notifier).update((_) => model.updatePlaybackQueue(updater(model.playbackQueue)));
    unawaited(_syncMpvPlaylist());
  }

  Future<void> applyReplayGain(ItemBaseModel item, {VideoPlayerSettingsModel? settings}) async {
    if (_player is LibMPV) {
      final libMPV = _player as LibMPV;
      if (settings != null) {
        await libMPV.updateSettings(settings);
      }
      await libMPV.applyReplayGainForItem(item);
    }
  }

  /// With [waits], one asked for during another follows it: a second quick skip was lost.
  Future<void> _withQueueTransition(Future<void> Function() op, {bool waits = false}) async {
    final starts = _queueStarts;
    final requests = stopRequests;
    final music = _isAudioQueueMode;
    // Paused just before a track ended, the next one stays paused. Skipping by hand plays.
    final player = _player;
    final paused = !waits && player is LibMPV && player.musicPaused;
    final pauses = paused ? _pauses - 1 : _pauses;
    Future<void> run() async {
      if (_isAudioQueueMode != music || _queueStarts != starts || stopRequests != requests) return;
      _transitionPauses = pauses;
      try {
        await op();
        // mpv can have gone on by itself meanwhile.
        if (_queueStarts == starts) await _followMpvPlaylist();
      } catch (error, stackTrace) {
        log('Queue transition error: $error\n$stackTrace');
      }
    }

    if (_audioQueueTransitioning) {
      if (waits) _waitingTransitions?.add(run);
      return;
    }
    _audioQueueTransitioning = true;
    final waiting = _waitingTransitions = [run];
    try {
      while (waiting.isNotEmpty) {
        await waiting.removeAt(0)();
      }
    } finally {
      // Closed and started again meanwhile, this can be another queue's.
      if (identical(_waitingTransitions, waiting)) {
        _waitingTransitions = null;
        _audioQueueTransitioning = false;
      }
    }
  }

  Future<void> loadAudioQueue(
    List<ItemBaseModel> queue,
    int initialIndex,
    Duration startPosition,
    bool startPlayback, {
    bool Function()? givesWay,
  }) async {
    await _openingPlaylist(
        () => _loadAudioQueue(queue, initialIndex, startPosition, startPlayback, givesWay: givesWay));
    unawaited(_syncMpvPlaylist());
  }

  Future<void> _loadAudioQueue(
    List<ItemBaseModel> queue,
    int initialIndex,
    Duration startPosition,
    bool startPlayback, {
    bool Function()? givesWay,
  }) async {
    // Closed, or something else was picked meanwhile. True when this is given up.
    Future<bool> givenUp() async {
      if (givesWay == null || !givesWay()) return false;
      if (_isAudioQueueMode) {
        _isAudioQueueMode = false;
        await _player?.stop();
        await _restorePreviousPlayer();
      }
      return true;
    }

    _queueStarts++;
    _isStopped = false; // So it can be closed from now on.
    if (!_isAudioQueueMode) {
      _audioQueueTransitioning = true;
      _waitingTransitions = null;
      try {
        _previousPlayer = _player;
        await _player?.stop();
        await setup(LibMPV());
        _isAudioQueueMode = true;
      } finally {
        _audioQueueTransitioning = false;
      }
    }

    if (await givenUp()) return;

    if (_player is LibMPV) {
      (_player as LibMPV).setMusicPlaybackMode(true);
    }

    final pauses = _pauses;
    _playlistIndexSub?.cancel();
    _prefetchBuffer?.invalidate();
    _prefetchBuffer = AudioPrefetchBuffer();
    _mpvPlaylistItems = [];
    _mpvPlaylistCurrentIndex = 0;
    _audioQueueRefillInProgress = false;
    _audioQueueSourceDepleted = false;
    _audioQueueNextStartIndex = queue.length;
    ref.read(mediaPlaybackProvider.notifier).update((state) => state.copyWith(queueRefilling: false));

    final resolver = AudioUrlResolver(ref);
    final currentItem = queue[initialIndex.clamp(0, queue.length - 1)];
    _prefetchBuffer!.prefetch(queue.sublist(initialIndex.clamp(0, queue.length - 1)), resolver);

    final firstUrl = await _prefetchBuffer!.getUrl(currentItem.id) ?? await AudioUrlResolver(ref).resolve(currentItem);
    if (await givenUp()) return;

    await applyReplayGain(currentItem);
    await _player?.loadVideo(firstUrl, false, startPosition: startPosition);
    if (await givenUp()) return;
    _mpvPlaylistItems = [currentItem];
    _player?.applySubtitleSettings(ref.read(subtitleSettingsProvider));

    _playlistIndexSub = (_player is LibMPV ? (_player as LibMPV).playlistIndexStream : const Stream<int>.empty())
        .listen(_onMpvPlaylistIndexChanged);

    final context = ref.read(localizationContextProvider);
    if (context != null) {
      ref.read(windowTitleProvider.notifier).setPlayTitle(currentItem.windowTitle(context.localized));
    }

    unawaited(ref.read(audioLyricsProvider.notifier).loadForTrack(currentItem.id));

    final playbackModel = ref.read(playBackModel);
    if (playbackModel != null) {
      await _refreshMediaControls(model: playbackModel, playing: false);
    }

    _isNewPlayback = true;
    if (startPlayback && !_pausedSince(pauses)) {
      await play();
    }
  }

  Future<void> setShuffleEnabled(bool enabled) async {
    final currentId = ref.read(playBackModel)?.item.id;
    _updateQueueState((qs) => qs.withShuffleEnabled(enabled, currentId: currentId));
    ref.read(mediaPlaybackProvider.notifier).update((state) => state.copyWith(shuffleEnabled: enabled));
  }

  Future<void> setAudioRepeatMode(AudioRepeatMode repeatMode) async {
    _updateQueueState((qs) => qs.withRepeatMode(repeatMode));
    ref.read(mediaPlaybackProvider.notifier).update((state) => state.copyWith(repeatMode: repeatMode));
  }

  Future<void> removeAudioQueueItem(String itemId) async {
    _updateQueueState((qs) => qs.removeItemById(itemId));
  }

  Future<void> removeAudioQueueSectionItem(AudioQueueSection section, int sectionIndex) async {
    _updateQueueState((qs) => qs.removeSectionItem(section, sectionIndex));
  }

  Future<void> reorderAudioQueueSection(AudioQueueSection section, int oldIndex, int newIndex) async {
    _updateQueueState((qs) => qs.reorderSection(section, oldIndex, newIndex));
  }

  List<ItemBaseModel> fullAudioQueue() {
    return ref.read(playBackModel)?.playbackQueue.queue ?? const <ItemBaseModel>[];
  }

  Future<void> addToTemporaryQueue(List<ItemBaseModel> items) async {
    if (items.isEmpty) return;
    _updateQueueState((qs) => qs.addToNextUp(items));
  }

  void clearTemporaryQueue() {
    _updateQueueState((qs) => qs.clearNextUp());
  }

  Future<void> _onAudioTrackCompleted() async {
    if (_playlistsOpening > 0) return; // The end of the track that is being replaced.
    final remainingItems = _mpvPlaylistItems.length - _mpvPlaylistCurrentIndex - 1;
    if (remainingItems > 0) return;
    final playbackModel = ref.read(playBackModel);
    if (playbackModel == null || !_isAudioQueueMode) return;

    if (playbackModel.playbackQueue.repeatMode == AudioRepeatMode.one) {
      await _withQueueTransition(() async {
        final replaced = _queueReplaced();
        final pauses = _transitionPauses;
        await applyReplayGain(playbackModel.item);
        final url = await AudioUrlResolver(ref).resolve(playbackModel.item);
        if (replaced(playbackModel)) return;
        await _openingPlaylist(() async {
          await _player?.loadVideo(url, !_pausedSince(pauses));
          if (replaced(playbackModel)) return;
          _mpvPlaylistItems = [playbackModel.item];
          _mpvPlaylistCurrentIndex = 0;
        });
      });
      await _syncMpvPlaylist();
      return;
    }

    await _playNextQueueItem();
  }

  Future<void> _playNextQueueItem({Duration startPosition = Duration.zero, bool manual = false}) async {
    await _withQueueTransition(() async {
      final playbackModel = ref.read(playBackModel);
      if (playbackModel == null) return;
      final fromId = playbackModel.item.id;
      final transition = playbackModel.playbackQueue.nextTransition(fromId);
      if (transition == null) {
        // The end of the queue: it would go on showing as playing.
        if (!manual) unawaited(pause());
        return;
      }
      await _applyQueueItem(transition.item, transition.state, playbackModel, startPosition, manual: manual);
    }, waits: manual);
    await _syncMpvPlaylist();
  }

  Future<void> _playPreviousQueueItem() async {
    await _withQueueTransition(() async {
      final playbackModel = ref.read(playBackModel);
      if (playbackModel == null) return;
      final transition = playbackModel.playbackQueue.previousTransition(playbackModel.item.id);
      if (transition == null) {
        await _player?.seek(Duration.zero);
        return;
      }
      await _applyQueueItem(transition.item, transition.state, playbackModel, Duration.zero, manual: true);
    }, waits: true);
    await _syncMpvPlaylist();
  }

  Future<void> jumpToQueueItem(ItemBaseModel item) async {
    await _withQueueTransition(() async {
      final playbackModel = ref.read(playBackModel);
      if (playbackModel == null) return;

      final newQueueState = playbackModel.playbackQueue.jumpToItem(item.id);

      await _applyQueueItem(item, newQueueState, playbackModel, Duration.zero);
    }, waits: true);
    await _syncMpvPlaylist();
  }

  bool _shouldCrossfade(ItemBaseModel current, ItemBaseModel next, {bool manual = false}) {
    if (!VideoPlayerSettingsModel.crossfadeSupportedOnCurrentPlatform) return false;
    if (!ref.read(videoPlayerSettingsProvider).enableCrossfade) return false;
    if (manual) return true;
    if (current is! AudioModel || next is! AudioModel) return false;
    final currentAlbumId = current.albumId;
    final nextAlbumId = next.albumId;
    if (currentAlbumId == null || currentAlbumId.isEmpty) return true;
    if (currentAlbumId != nextAlbumId) return true;
    final currentTrack = current.trackNumber;
    final nextTrack = next.trackNumber;
    if (currentTrack == null || nextTrack == null || currentTrack <= 0 || nextTrack <= 0) return true;
    return nextTrack != currentTrack + 1;
  }

  /// Whether the music was closed since, or something else started, so that the track asked for is not the one to play.
  bool Function(PlaybackModel playing) _queueReplaced() {
    final starts = _queueStarts;
    final requests = stopRequests;
    return (playing) =>
        !_isAudioQueueMode ||
        _queueStarts != starts ||
        stopRequests != requests ||
        ref.read(playBackModel)?.item.id != playing.item.id;
  }

  Future<void> _applyQueueItem(
    ItemBaseModel item,
    PlaybackQueueState newQueueState,
    PlaybackModel currentModel,
    Duration startPosition, {
    bool load = true,
    bool manual = false,
  }) async {
    final replaced = _queueReplaced();
    final pauses = _transitionPauses;
    final isChangingItem = currentModel.item.id != item.id;
    if (isChangingItem) {
      final stopPosition = _player?.lastState.position ?? Duration.zero;
      final stopDuration = _player?.lastState.duration ?? currentModel.item.overview.runTime;
      await _report(currentModel.playbackStopped(stopPosition, stopDuration, ref));
    }

    final nextModel = await ref.read(playbackModelHelper).createPlaybackModel(
          null,
          item,
          oldModel: currentModel,
          libraryQueue: newQueueState.queue,
          showPlaybackOptions: false,
          startPosition: startPosition,
        );
    if (replaced(currentModel)) return;
    if (nextModel == null) {
      // Nothing is left to play: it would show as playing in silence.
      if (load && _player?.lastState.completed == true) unawaited(pause());
      return;
    }

    final latest = ref.read(playBackModel)?.playbackQueue;
    final mergedQueueState =
        latest == null ? newQueueState : newQueueState.onto(latest, from: currentModel.playbackQueue, to: item);

    final updatedModel = nextModel.updatePlaybackQueue(mergedQueueState);
    ref.read(playBackModel.notifier).update((_) => updatedModel);

    if (load) {
      // Loaded paused, nothing else would move it.
      ref.read(mediaPlaybackProvider.notifier).update((state) => state.copyWith(position: startPosition));
      await _openingPlaylist(() async {
        final url = updatedModel.media?.url ?? '';
        if (_isAudioQueueMode &&
            _player is LibMPV &&
            !_pausedSince(pauses) &&
            _shouldCrossfade(currentModel.item, item, manual: manual)) {
          final mpvPlayer = _player as LibMPV;
          double? gainDb;
          if (item is AudioModel) {
            final gain = item.normalizationGain;
            if (gain != null && !gain.isNaN && !gain.isInfinite) {
              gainDb = gain.clamp(-60.0, 20.0).toDouble();
            }
          }
          await mpvPlayer.crossfadeToUrl(url, startPosition, replayGainDb: gainDb);
          if (replaced(updatedModel)) return;
          _playlistIndexSub?.cancel();
          _playlistIndexSub = mpvPlayer.playlistIndexStream.listen(_onMpvPlaylistIndexChanged);
        } else {
          await applyReplayGain(item);
          if (replaced(updatedModel)) return;
          await _player?.loadVideo(url, !_pausedSince(pauses), startPosition: startPosition);
          if (replaced(updatedModel)) return;
        }
        _player?.applySubtitleSettings(ref.read(subtitleSettingsProvider));
        if (_player is LibMPV) {
          _mpvPlaylistItems = [item];
          _mpvPlaylistCurrentIndex = 0;
        }
      });
      if (replaced(updatedModel)) return;
    }

    final context = ref.read(localizationContextProvider);
    if (context != null) {
      ref.read(windowTitleProvider.notifier).setPlayTitle(item.windowTitle(context.localized));
    }

    _isNewPlayback = false;
    await _report(updatedModel.playbackStarted(startPosition, ref));
    if (replaced(updatedModel)) return;
    unawaited(ref.read(audioLyricsProvider.notifier).loadForTrack(item.id));
    await _refreshMediaControls(model: updatedModel, playing: _player?.lastState.playing ?? true);
  }

  int? temporaryQueueStartInDisplay({required bool wrapAround}) {
    final playbackModel = ref.read(playBackModel);
    return playbackModel?.playbackQueue.nextUpStartInDisplay(playbackModel.item.id);
  }

  int? temporaryQueueCountInDisplay() {
    final playbackModel = ref.read(playBackModel);
    return playbackModel?.playbackQueue.nextUpCountInDisplay(playbackModel.item.id);
  }

  List<ItemBaseModel> audioQueueForDisplay({required bool wrapAround}) {
    final playbackModel = ref.read(playBackModel);
    if (playbackModel == null || playbackModel.playbackQueue.queue.isEmpty) {
      return const <ItemBaseModel>[];
    }
    return playbackModel.playbackQueue.queueForDisplay(playbackModel.item.id, wrapAround: wrapAround);
  }

  Future<void> _onMpvPlaylistIndexChanged(int newIndex) async {
    if (!_isAudioQueueMode) return;
    if (newIndex < 0 || newIndex >= _mpvPlaylistItems.length || newIndex == _mpvPlaylistCurrentIndex) return;

    _mpvPlaylistCurrentIndex = newIndex;
    if (_audioQueueTransitioning) return;

    final starts = _queueStarts;
    await _withQueueTransition(_followMpvPlaylist);
    await _syncMpvPlaylist();
    // The server didn't answer for this track.
    for (var tries = 0; tries < 3 && _behindMpv; tries++) {
      await Future.delayed(const Duration(seconds: 5));
      if (!_isAudioQueueMode || _queueStarts != starts) return;
      await _withQueueTransition(_followMpvPlaylist);
      await _syncMpvPlaylist();
    }
  }

  /// Whether mpv plays another track than the app shows.
  bool get _behindMpv =>
      _isAudioQueueMode &&
      _mpvPlaylistCurrentIndex < _mpvPlaylistItems.length &&
      _mpvPlaylistItems[_mpvPlaylistCurrentIndex].id != ref.read(playBackModel)?.item.id;

  /// Until it has caught up: it can be skipped once more meanwhile.
  Future<void> _followMpvPlaylist() async {
    _followingPlaylist = true;
    try {
      PlaybackModel? applied;
      while (_isAudioQueueMode && _mpvPlaylistCurrentIndex < _mpvPlaylistItems.length) {
        final playbackModel = ref.read(playBackModel);
        if (playbackModel == null || identical(playbackModel, applied)) return;
        applied = playbackModel;
        final newItem = _mpvPlaylistItems[_mpvPlaylistCurrentIndex];
        final fromId = playbackModel.item.id;
        if (newItem.id == fromId) return;
        // Through each track that was skipped: those from the play-next list are used up.
        final passed = _mpvPlaylistItems.sublist(0, _mpvPlaylistCurrentIndex + 1);
        final from = passed.lastIndexWhere((e) => e.id == fromId);
        var newQueueState = playbackModel.playbackQueue;
        var at = fromId;
        for (final item in from < 0 ? [newItem] : passed.skip(from + 1)) {
          newQueueState = newQueueState.advanceFromCurrentTo(at, item.id);
          at = item.id;
        }
        await _applyQueueItem(newItem, newQueueState, playbackModel, Duration.zero, load: false);
      }
    } finally {
      _followingPlaylist = false;
    }
  }

  Future<void> _syncMpvPlaylist() async {
    if (_syncingPlaylist) {
      _syncPlaylistPending = true;
      return;
    }
    // Opening a track and going on to another end with this.
    if (!_isAudioQueueMode || _player is! LibMPV || _playlistsOpening > 0 || _audioQueueTransitioning) return;
    final opens = _playlistOpens;
    bool replaced() => !_isAudioQueueMode || _playlistOpens != opens;
    _syncingPlaylist = true;
    try {
      final playbackModel = ref.read(playBackModel);
      if (playbackModel == null) return;
      final player = _player as LibMPV;

      if (_mpvPlaylistItems.isEmpty) {
        _mpvPlaylistCurrentIndex = 0;
        return;
      }
      if (_mpvPlaylistCurrentIndex >= _mpvPlaylistItems.length) {
        _mpvPlaylistCurrentIndex = _mpvPlaylistItems.length - 1;
      }
      // What mpv has lined up is right; the queue, still at an earlier track, would play this one twice.
      if (_behindMpv) return;

      for (var i = _mpvPlaylistItems.length - 1; i > _mpvPlaylistCurrentIndex; i--) {
        await player.removeFromPlaylist(i);
        if (replaced()) return;
      }
      _mpvPlaylistItems = _mpvPlaylistItems.sublist(0, _mpvPlaylistCurrentIndex + 1);

      if (playbackModel.playbackQueue.repeatMode == AudioRepeatMode.one) return;

      final buffer = _prefetchBuffer;
      if (buffer == null) return;
      await _tryRefillAudioQueue(playbackModel, buffer.bufferSize);
      if (replaced()) return;

      final refreshedModel = ref.read(playBackModel);
      if (refreshedModel == null) return;
      final resolver = AudioUrlResolver(ref);
      final queued = <String>{};

      for (final item in refreshedModel.playbackQueue.queueAheadForPrefetch()) {
        if (queued.contains(item.id)) continue;
        if (_mpvPlaylistItems.length - _mpvPlaylistCurrentIndex - 1 >= buffer.bufferSize) break;

        buffer.prefetch([item], resolver);
        final url = await buffer.getUrl(item.id);
        if (url == null || url.isEmpty || replaced()) break;

        await player.addToPlaylist(url);
        if (replaced()) break;
        _mpvPlaylistItems.add(item);
        queued.add(item.id);
      }
    } finally {
      _syncingPlaylist = false;
      if (_syncPlaylistPending) {
        _syncPlaylistPending = false;
        unawaited(_syncMpvPlaylist());
      }
    }
  }

  Future<void> _tryRefillAudioQueue(PlaybackModel playbackModel, int bufferSize) async {
    final queueSource = playbackModel.queueSource;
    if (queueSource == null || !queueSource.supportsRefill) return;
    if (_audioQueueRefillInProgress || _audioQueueSourceDepleted) return;

    final remaining = playbackModel.playbackQueue.queueAheadForPrefetch().length;
    if (remaining > bufferSize) return;

    final starts = _queueStarts;
    _audioQueueRefillInProgress = true;
    ref.read(mediaPlaybackProvider.notifier).update((state) => state.copyWith(queueRefilling: true));
    try {
      final fetchedItems = await queueSource.fetchQueue(
        ref.read,
        limit: queueSource.limit,
        startIndex: _audioQueueNextStartIndex,
      );
      // Another queue, or a video, by now.
      if (!_isAudioQueueMode || _queueStarts != starts) return;
      _audioQueueNextStartIndex += fetchedItems.length;
      if (fetchedItems.isEmpty) {
        _audioQueueSourceDepleted = true;
        return;
      }

      final currentModel = ref.read(playBackModel);
      if (currentModel == null) return;
      final updatedModel = currentModel.updatePlaybackQueue(
        currentModel.playbackQueue.appendToQueue(fetchedItems),
      );
      ref.read(playBackModel.notifier).update((_) => updatedModel);
    } catch (error, stackTrace) {
      log('Audio queue refill failed: $error\n$stackTrace');
    } finally {
      if (_queueStarts == starts) {
        _audioQueueRefillInProgress = false;
        ref.read(mediaPlaybackProvider.notifier).update((state) => state.copyWith(queueRefilling: false));
      }
    }
  }

  Future<bool> _disableRepeatOneForSkip() async {
    final playbackModel = ref.read(playBackModel);
    if (playbackModel?.playbackQueue.repeatMode == AudioRepeatMode.one) {
      await setAudioRepeatMode(AudioRepeatMode.all);
      return true;
    }
    return false;
  }
}
