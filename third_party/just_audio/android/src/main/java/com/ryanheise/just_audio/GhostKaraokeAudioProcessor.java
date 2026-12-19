package com.ryanheise.just_audio;

import androidx.media3.common.C;
import androidx.media3.common.audio.BaseAudioProcessor;
import java.nio.ByteBuffer;

/**
 * GhostMusic: "Cantar" (karaoke). Se quita todo el centro de la canción (ahí
 * va la voz principal, y así se cancela exacto) y se le devuelven solo los
 * graves (bajo y bombo) y los agudos (platillos) del centro. La canción
 * sigue en estéreo y no se le suma volumen, así no se satura.
 *
 * Con "Cantar con cámara" también se copia aquí la música tal como suena.
 */
public final class GhostKaraokeAudioProcessor extends BaseAudioProcessor {
    private static volatile boolean enabled = false;
    private static volatile float vocals = 0.15f;

    public static void setEnabled(boolean value) {
        enabled = value;
    }

    public static boolean isEnabled() {
        return enabled;
    }

    /** Cuánta voz queda (0 = nada, 1 = toda). */
    public static void setVocals(float value) {
        vocals = Math.max(0f, Math.min(1f, value));
    }

    private float loB0, loB1, loB2, loA1, loA2, loZ1, loZ2;
    private float hiB0, hiB1, hiB2, hiA1, hiA2, hiZ1, hiZ2;
    private float[] scratch = new float[0];
    /** Segundo de la canción (µs) del pedazo que entra ahora. */
    private long bufferPtsUs = Long.MIN_VALUE;
    private long framesIntoBuffer = 0;

    /** El reproductor avisa el tiempo de cada pedazo antes de pasarlo. */
    void onSinkBuffer(long presentationTimeUs) {
        if (presentationTimeUs != bufferPtsUs) {
            bufferPtsUs = presentationTimeUs;
            framesIntoBuffer = 0;
        }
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
        design(inputAudioFormat.sampleRate);
        return inputAudioFormat;
    }

    private void design(int rate) {
        float fs = rate > 0 ? rate : 44100f;
        float[] lo = biquad(120f, fs, false);
        loB0 = lo[0]; loB1 = lo[1]; loB2 = lo[2]; loA1 = lo[3]; loA2 = lo[4];
        float[] hi = biquad(10000f, fs, true);
        hiB0 = hi[0]; hiB1 = hi[1]; hiB2 = hi[2]; hiA1 = hi[3]; hiA2 = hi[4];
        loZ1 = loZ2 = hiZ1 = hiZ2 = 0f;
    }

    private static float[] biquad(float freq, float rate, boolean highpass) {
        double w0 = 2 * Math.PI * Math.min(freq, rate * 0.45f) / rate;
        double cosw = Math.cos(w0);
        double alpha = Math.sin(w0) / (2 * 0.7071);
        double a0 = 1 + alpha;
        double b0 = (highpass ? (1 + cosw) : (1 - cosw)) / 2 / a0;
        double b1 = (highpass ? -(1 + cosw) : (1 - cosw)) / a0;
        return new float[] {
            (float) b0, (float) b1, (float) b0, (float) (-2 * cosw / a0), (float) ((1 - alpha) / a0)
        };
    }

    /** La parte del centro donde va la voz. */
    private float band(float mid) {
        float hi = hiB0 * mid + hiZ1;
        hiZ1 = hiB1 * mid - hiA1 * hi + hiZ2;
        hiZ2 = hiB2 * mid - hiA2 * hi;
        float lo = loB0 * mid + loZ1;
        loZ1 = loB1 * mid - loA1 * lo + loZ2;
        loZ2 = loB2 * mid - loA2 * lo;
        return mid - lo - hi;
    }

    @Override
    protected void onFlush() {
        loZ1 = loZ2 = hiZ1 = hiZ2 = 0f;
        bufferPtsUs = Long.MIN_VALUE;
        framesIntoBuffer = 0;
    }

    @Override
    protected void onReset() {
        loZ1 = loZ2 = hiZ1 = hiZ2 = 0f;
        bufferPtsUs = Long.MIN_VALUE;
        framesIntoBuffer = 0;
    }

    @Override
    public void queueInput(ByteBuffer inputBuffer) {
        int remaining = inputBuffer.remaining();
        if (remaining == 0) {
            return;
        }
        ByteBuffer out = replaceOutputBuffer(remaining);
        boolean on = enabled;
        float cut = 1f - vocals;
        boolean pcm16 = inputAudioFormat.encoding == C.ENCODING_PCM_16BIT;
        boolean capture = GhostSingTap.wants(this);
        int frames = remaining / (pcm16 ? 4 : 8);
        int rate = inputAudioFormat.sampleRate > 0 ? inputAudioFormat.sampleRate : 44100;
        long chunkPtsUs = bufferPtsUs == Long.MIN_VALUE
            ? Long.MIN_VALUE
            : bufferPtsUs + framesIntoBuffer * 1_000_000L / rate;
        framesIntoBuffer += frames;
        if (capture && scratch.length < frames * 2) {
            scratch = new float[frames * 2];
        }
        int n = 0;
        if (pcm16) {
            while (inputBuffer.remaining() >= 4) {
                short left = inputBuffer.getShort();
                short right = inputBuffer.getShort();
                if (on) {
                    float l = left / 32768f;
                    float r = right / 32768f;
                    float c = band((l + r) * 0.5f) * cut;
                    l -= c;
                    r -= c;
                    left = toShort(l);
                    right = toShort(r);
                }
                out.putShort(left);
                out.putShort(right);
                if (capture) {
                    scratch[n++] = left / 32768f;
                    scratch[n++] = right / 32768f;
                }
            }
        } else {
            while (inputBuffer.remaining() >= 8) {
                float l = inputBuffer.getFloat();
                float r = inputBuffer.getFloat();
                if (on) {
                    float c = band((l + r) * 0.5f) * cut;
                    l = Math.max(-1f, Math.min(1f, l - c));
                    r = Math.max(-1f, Math.min(1f, r - c));
                }
                out.putFloat(l);
                out.putFloat(r);
                if (capture) {
                    scratch[n++] = l;
                    scratch[n++] = r;
                }
            }
        }
        // Bytes sueltos (no debería haber): se descartan.
        inputBuffer.position(inputBuffer.limit());
        out.flip();
        if (capture && n > 0) {
            GhostSingTap.write(this, inputAudioFormat.sampleRate, chunkPtsUs, scratch, n);
        }
    }

    private static short toShort(float value) {
        int v = Math.round(value * 32767f);
        if (v > Short.MAX_VALUE) v = Short.MAX_VALUE;
        if (v < Short.MIN_VALUE) v = Short.MIN_VALUE;
        return (short) v;
    }
}
