package com.ryanheise.just_audio;

import android.content.Context;

/** Public media-device bridge without exposing Media3 types to the host app. */
public final class GhostAudioOutput {
    private GhostAudioOutput() {}

    public static Integer getPreferredDeviceId() {
        return AudioPlayer.getGhostPreferredAudioDeviceId();
    }

    public static boolean setPreferredDevice(Context context, Integer deviceId) {
        return AudioPlayer.setGhostPreferredAudioDevice(context, deviceId);
    }
}
