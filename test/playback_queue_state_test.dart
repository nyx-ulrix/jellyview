import 'dart:math';

import 'package:flutter_test/flutter_test.dart';

import 'package:fladder/models/media_playback_model.dart';
import 'package:fladder/models/playback/playback_queue_state.dart';

import 'next_episode_at_end_test.dart' show episode;

void main() {
  List<String> ids(Iterable<dynamic> items) => [for (final item in items) item.id as String];

  test('a change of track keeps what happened to the queue meanwhile', () {
    final from = PlaybackQueueState.fromQueue([episode(1), episode(2)], initialItemId: 'ep1');
    final step = from.nextTransition('ep1')!;
    final latest = from.appendToQueue([episode(3)]).addToNextUp([episode(9)]).withRepeatMode(AudioRepeatMode.all);
    final result = step.state.onto(latest, from: from, to: step.item);
    expect(ids(result.queue), ['ep1', 'ep2', 'ep3']);
    expect(ids(result.nextUpQueue), ['ep9']);
    expect(result.repeatMode, AudioRepeatMode.all);
    expect(result.mainQueueCurrentId, 'ep2');
  });

  test('shuffling during a change of track leaves every other track to play', () {
    final from = PlaybackQueueState.fromQueue([for (var i = 1; i <= 8; i++) episode(i)], initialItemId: 'ep1');
    final step = from.nextTransition('ep1')!;
    for (var seed = 0; seed < 20; seed++) {
      final latest = from.withShuffleEnabled(true, currentId: 'ep1', random: Random(seed));
      expect(ids(step.state.onto(latest, from: from, to: step.item).queue).take(2), ['ep1', 'ep2']);
    }
  });

  test('a track from the play-next list is used up once, also when it is in there twice', () {
    final from = PlaybackQueueState.fromQueue([episode(1)], initialItemId: 'ep1')
        .addToNextUp([episode(7), episode(7), episode(8)]);
    final first = from.nextTransition('ep1')!;
    final playing = first.state.onto(from, from: from, to: first.item);
    expect(ids(playing.nextUpQueue), ['ep7', 'ep7', 'ep8']);
    final second = playing.nextTransition('ep7')!;
    expect(ids(second.state.onto(playing, from: playing, to: second.item).nextUpQueue), ['ep7', 'ep8']);

    // Skipped through before the server answered: both are used up.
    final third = first.state.advanceFromCurrentTo('ep7', 'ep7').advanceFromCurrentTo('ep7', 'ep8');
    expect(ids(third.onto(from, from: from, to: episode(8)).nextUpQueue), ['ep8']);

    // Removed while it was being opened: it plays, and the one after it is still to come.
    final removed = from.removeSectionItem(AudioQueueSection.nextUp, 0).removeSectionItem(AudioQueueSection.nextUp, 0);
    expect(ids(first.state.onto(removed, from: from, to: first.item).nextUpQueue), ['ep7', 'ep8']);
  });
}
