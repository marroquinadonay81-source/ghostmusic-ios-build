package com.ryanheise.just_audio;

import androidx.media3.exoplayer.audio.AudioSink;
import androidx.media3.exoplayer.audio.ForwardingAudioSink;
import java.nio.ByteBuffer;

/**
 * GhostMusic: le dice al karaoke en qué segundo de la canción va cada pedazo
 * de audio (y cuándo se oye), para que "Cantar con cámara" grabe desde donde
 * va la canción, sin regresarla al inicio (igual que en iPhone).
 */
final class GhostTimedAudioSink extends ForwardingAudioSink {
    private final GhostKaraokeAudioProcessor karaoke;

    GhostTimedAudioSink(AudioSink sink, GhostKaraokeAudioProcessor karaoke) {
        super(sink);
        this.karaoke = karaoke;
    }

    @Override
    public boolean handleBuffer(ByteBuffer buffer, long presentationTimeUs, int encodedAccessUnitCount)
            throws InitializationException, WriteException {
        karaoke.onSinkBuffer(presentationTimeUs);
        if (GhostSingTap.isArmed() && GhostSingTap.mayClock(karaoke)) {
            long heard = getCurrentPositionUs(false);
            if (heard != AudioSink.CURRENT_POSITION_NOT_SET) {
                GhostSingTap.clock(karaoke, System.nanoTime(), heard);
            }
        }
        return super.handleBuffer(buffer, presentationTimeUs, encodedAccessUnitCount);
    }
}
