import 'package:ghost_music/features/music/presentation/providers/music_providers.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('player style codes are stable and decode defensively', () {
    expect(PlayerStyle.ghostMusic.code, 'ghostMusic');
    expect(PlayerStyle.appleMusic.code, 'appleMusic');
    expect(PlayerStyle.classicVinyl.code, 'classicVinyl');
    expect(PlayerStyle.fromCode('ghostMusic'), PlayerStyle.ghostMusic);
    expect(PlayerStyle.fromCode('appleMusic'), PlayerStyle.appleMusic);
    expect(PlayerStyle.fromCode('classicVinyl'), PlayerStyle.classicVinyl);
    expect(PlayerStyle.fromCode(null), defaultPlayerStyle);
    expect(PlayerStyle.fromCode('futureStyle'), defaultPlayerStyle);
    expect(defaultPlayerStyle, PlayerStyle.ghostMusic);
  });
}
