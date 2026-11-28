package com.ryanheise.just_audio;

import androidx.media3.common.C;
import androidx.media3.common.audio.BaseAudioProcessor;
import java.nio.ByteBuffer;

/**
 * GhostMusic: modo karaoke. Resta el canal derecho al izquierdo; lo que suena
 * igual en los dos lados (casi siempre la voz principal) se cancela.
 * Siempre está en la cadena (estéreo), pero solo cambia el audio si está activo.
 */
public final class GhostKaraokeAudioProcessor extends BaseAudioProcessor {
    private static volatile boolean enabled = false;

    public static void setEnabled(boolean value) {
        enabled = value;
    }

    public static boolean isEnabled() {
        return enabled;
    }

    @Override
    protected AudioFormat onConfigure(AudioFormat inputAudioFormat)
            throws UnhandledAudioFormatException {
        if (inputAudioFormat.channelCount != 2) {
            return AudioFormat.NOT_SET;
        }
        if (inputAudioFormat.encoding != C.ENCODING_PCM_16BIT
                && inputAudioFormat.encoding != C.ENCODING_PCM_FLOAT) {
            return AudioFormat.NOT_SET;
        }
        return inputAudioFormat;
    }

    @Override
    public void queueInput(ByteBuffer inputBuffer) {
        int remaining = inputBuffer.remaining();
        if (remaining == 0) {
            return;
        }
        ByteBuffer out = replaceOutputBuffer(remaining);
        boolean on = enabled;
        if (inputAudioFormat.encoding == C.ENCODING_PCM_16BIT) {
            while (inputBuffer.remaining() >= 4) {
                short left = inputBuffer.getShort();
                short right = inputBuffer.getShort();
                if (on) {
                    int diff = left - right;
                    if (diff > Short.MAX_VALUE) diff = Short.MAX_VALUE;
                    if (diff < Short.MIN_VALUE) diff = Short.MIN_VALUE;
                    out.putShort((short) diff);
                    out.putShort((short) diff);
                } else {
                    out.putShort(left);
                    out.putShort(right);
                }
            }
        } else {
            while (inputBuffer.remaining() >= 8) {
                float left = inputBuffer.getFloat();
                float right = inputBuffer.getFloat();
                if (on) {
                    float diff = Math.max(-1f, Math.min(1f, left - right));
                    out.putFloat(diff);
                    out.putFloat(diff);
                } else {
                    out.putFloat(left);
                    out.putFloat(right);
                }
            }
        }
        // Bytes sueltos (no debería haber): se descartan.
        inputBuffer.position(inputBuffer.limit());
        out.flip();
    }
}
