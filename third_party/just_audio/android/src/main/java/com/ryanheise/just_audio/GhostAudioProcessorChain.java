package com.ryanheise.just_audio;

import androidx.media3.common.PlaybackParameters;
import androidx.media3.common.audio.AudioProcessor;
import androidx.media3.common.audio.AudioProcessorChain;
import androidx.media3.common.audio.SonicAudioProcessor;

/** The standard Media3 processor chain with Ghost's music-safe detector. */
final class GhostAudioProcessorChain implements AudioProcessorChain {
    private final GhostSilenceSkippingAudioProcessor silenceSkippingAudioProcessor;
    private final SonicAudioProcessor sonicAudioProcessor;
    private final AudioProcessor[] audioProcessors;
    private final GhostKaraokeAudioProcessor karaokeAudioProcessor;

    GhostAudioProcessorChain() {
        karaokeAudioProcessor = new GhostKaraokeAudioProcessor();
        silenceSkippingAudioProcessor = GhostSilenceSkippingProfile.createProcessor();
        sonicAudioProcessor = new SonicAudioProcessor();
        audioProcessors = new AudioProcessor[] {
            karaokeAudioProcessor,
            silenceSkippingAudioProcessor,
            sonicAudioProcessor,
        };
    }

    GhostKaraokeAudioProcessor karaoke() {
        return karaokeAudioProcessor;
    }

    @Override
    public AudioProcessor[] getAudioProcessors() {
        return audioProcessors;
    }

    @Override
    public PlaybackParameters applyPlaybackParameters(PlaybackParameters playbackParameters) {
        sonicAudioProcessor.setSpeed(playbackParameters.speed);
        sonicAudioProcessor.setPitch(playbackParameters.pitch);
        return playbackParameters;
    }

    @Override
    public boolean applySkipSilenceEnabled(boolean skipSilenceEnabled) {
        silenceSkippingAudioProcessor.setEnabled(skipSilenceEnabled);
        return skipSilenceEnabled;
    }

    @Override
    public long getMediaDuration(long playoutDuration) {
        return sonicAudioProcessor.isActive()
            ? sonicAudioProcessor.getMediaDuration(playoutDuration)
            : playoutDuration;
    }

    @Override
    public long getSkippedOutputFrameCount() {
        return silenceSkippingAudioProcessor.getSkippedFrames();
    }
}
