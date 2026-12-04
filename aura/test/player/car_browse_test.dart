// Car browse tree: the shape Android Auto sees, and the handler hooks that
// serve it. The tree must stay shallow (two taps to audio) and must never
// throw into the platform channel.
import 'package:audio_service/audio_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:aura/player/aura_audio_handler.dart';
import 'package:aura/player/car_browse.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // AuraAudioHandler configures the platform audio session on construction.
  TestWidgetsFlutterBinding.ensureInitialized();

  group('CarBrowse root', () {
    test('root offers exactly the two browsable folders', () async {
      // Root is static, so the container is never read here.
      final browse = CarBrowse(ProviderContainer());
      final root = await browse.children(CarMediaIds.root);

      expect(root.map((m) => m.id),
          [CarMediaIds.continueListening, CarMediaIds.recentlyAdded]);
      expect(root.every((m) => m.playable == false), isTrue,
          reason: 'folders must be browsable, not playable');
    });

    test('unknown parent ids yield an empty list, not an error', () async {
      final browse = CarBrowse(ProviderContainer());
      expect(await browse.children('aura:nonsense'), isEmpty);
    });
  });

  group('AuraAudioHandler car hooks', () {
    test('getChildren delegates to the browse hook', () async {
      final handler = AuraAudioHandler();
      addTearDown(handler.disposePlayer);
      handler.browseChildren = (parent) async => [
            MediaItem(id: 'x-$parent', title: 'Item for $parent'),
          ];

      final children = await handler.getChildren('aura:continue');
      expect(children.single.id, 'x-aura:continue');
    });

    test('a throwing browse hook degrades to empty, never propagates',
        () async {
      final handler = AuraAudioHandler();
      addTearDown(handler.disposePlayer);
      handler.browseChildren = (_) async => throw StateError('server down');

      // A car client that receives an error shows a hard failure; empty is
      // the graceful degradation.
      expect(await handler.getChildren(CarMediaIds.continueListening), isEmpty);
    });

    test('getChildren with no hook wired returns empty', () async {
      final handler = AuraAudioHandler();
      addTearDown(handler.disposePlayer);
      expect(await handler.getChildren(CarMediaIds.root), isEmpty);
    });

    test('playFromMediaId passes the ABS item id through', () async {
      final handler = AuraAudioHandler();
      addTearDown(handler.disposePlayer);
      String? played;
      handler.playMediaId = (id) async => played = id;

      await handler.playFromMediaId('bk-123');
      expect(played, 'bk-123');
    });

    test('playFromSearch matches a title, falling back to the first item',
        () async {
      final handler = AuraAudioHandler();
      addTearDown(handler.disposePlayer);
      handler.browseChildren = (parent) async =>
          parent == CarMediaIds.continueListening
              ? const [
                  MediaItem(id: 'a', title: 'Snow Crash'),
                  MediaItem(id: 'b', title: 'The Diamond Age'),
                ]
              : const [];
      String? played;
      handler.playMediaId = (id) async => played = id;

      await handler.playFromSearch('diamond');
      expect(played, 'b', reason: 'case-insensitive title match');

      await handler.playFromSearch('something we do not have');
      expect(played, 'a', reason: 'falls back to the first candidate');
    });
  });
}
