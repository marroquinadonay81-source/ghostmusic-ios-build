package gm.lab;

import android.media.audiofx.BassBoost;
import android.media.audiofx.DynamicsProcessing;
import android.media.audiofx.Equalizer;
import android.media.audiofx.LoudnessEnhancer;
import android.media.audiofx.Virtualizer;
import android.os.Build;
import android.util.Log;


import java.util.HashMap;
import java.util.List;
import java.util.Map;

import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;

/**
 * Audio Lab de GhostMusic (Android). Se engancha a la sesión de audio de cada
 * reproductor (incluido el segundo del crossfade) y aplica:
 * ecualizador de 10 bandas reales (DynamicsProcessing, Android 9+; en
 * teléfonos viejos el ecualizador del sistema), preamp, normalizador
 * (limitador), bajos, sonido 3D y volumen extra.
 */
public class GhostAudioLabPlugin implements FlutterPlugin, MethodChannel.MethodCallHandler {
    private static final String TAG = "GhostAudioLab";
    private static final int[] CENTERS = {32, 64, 125, 250, 500, 1000, 2000, 4000, 8000, 16000};

    private MethodChannel channel;
    private final Map<Integer, Chain> chains = new HashMap<>();
    private Map<?, ?> params = new HashMap<>();

    @Override
    public void onAttachedToEngine(FlutterPluginBinding binding) {
        channel = new MethodChannel(binding.getBinaryMessenger(), "ghost_music/audio_lab");
        channel.setMethodCallHandler(this);
    }

    @Override
    public void onDetachedFromEngine(FlutterPluginBinding binding) {
        if (channel != null) channel.setMethodCallHandler(null);
        for (Chain chain : chains.values()) chain.release();
        chains.clear();
    }

    @Override
    public void onMethodCall(MethodCall call, MethodChannel.Result result) {
        try {
            switch (call.method) {
                case "attach": {
                    Integer session = call.argument("session");
                    if (session == null || session <= 0) {
                        result.success(false);
                        return;
                    }
                    Chain chain = chains.get(session);
                    if (chain == null) {
                        chain = new Chain(session);
                        chains.put(session, chain);
                    }
                    chain.apply(params);
                    result.success(true);
                    return;
                }
                case "detach": {
                    Integer session = call.argument("session");
                    Chain chain = session == null ? null : chains.remove(session);
                    if (chain != null) chain.release();
                    result.success(null);
                    return;
                }
                case "setParams": {
                    Object args = call.arguments;
                    if (args instanceof Map) params = (Map<?, ?>) args;
                    for (Chain chain : chains.values()) chain.apply(params);
                    result.success(null);
                    return;
                }
                case "info": {
                    Map<String, Object> info = new HashMap<>();
                    info.put("sdk", Build.VERSION.SDK_INT);
                    info.put("tenBands", Build.VERSION.SDK_INT >= Build.VERSION_CODES.P);
                    info.put("sessions", chains.size());
                    result.success(info);
                    return;
                }
                default:
                    result.notImplemented();
            }
        } catch (Throwable error) {
            Log.w(TAG, "Error en " + call.method, error);
            result.success(null);
        }
    }

    private static boolean flag(Map<?, ?> p, String key) {
        Object v = p.get(key);
        return v instanceof Boolean && (Boolean) v;
    }

    private static double num(Map<?, ?> p, String key, double fallback) {
        Object v = p.get(key);
        return v instanceof Number ? ((Number) v).doubleValue() : fallback;
    }

    private static double[] gains(Map<?, ?> p) {
        double[] out = new double[CENTERS.length];
        Object v = p.get("eqGains");
        if (v instanceof List) {
            List<?> list = (List<?>) v;
            for (int i = 0; i < out.length && i < list.size(); i++) {
                Object g = list.get(i);
                if (g instanceof Number) out[i] = ((Number) g).doubleValue();
            }
        }
        return out;
    }

    /** Efectos de una sesión de audio. */
    private static final class Chain {
        final int session;
        DynamicsProcessing dynamics;
        Equalizer equalizer;
        BassBoost bass;
        Virtualizer virtualizer;
        LoudnessEnhancer loudness;

        Chain(int session) {
            this.session = session;
        }

        void apply(Map<?, ?> p) {
            boolean on = flag(p, "enabled");
            boolean eqOn = on && flag(p, "eqEnabled");
            boolean normalize = on && flag(p, "normalize");
            double preamp = num(p, "preamp", 0);
            double[] g = gains(p);
            applyEq(eqOn, normalize, preamp, g);
            applyBass(on ? num(p, "bass", 0) : 0);
            applySpatial(on ? num(p, "spatial", 0) : 0);
            applyLoudness(on ? num(p, "loudnessDb", 0) : 0);
        }

        private void applyEq(boolean eqOn, boolean normalize, double preamp, double[] g) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                try {
                    if ((eqOn || normalize) && dynamics == null) {
                        DynamicsProcessing.Config config = new DynamicsProcessing.Config.Builder(
                                DynamicsProcessing.VARIANT_FAVOR_FREQUENCY_RESOLUTION,
                                2,
                                true, CENTERS.length,
                                false, 0,
                                false, 0,
                                true).build();
                        dynamics = new DynamicsProcessing(0, session, config);
                    }
                    if (dynamics == null) return;
                    for (int i = 0; i < CENTERS.length; i++) {
                        float cutoff = i + 1 < CENTERS.length
                                ? (float) Math.sqrt((double) CENTERS[i] * CENTERS[i + 1])
                                : 20000f;
                        dynamics.setPreEqBandAllChannelsTo(i,
                                new DynamicsProcessing.EqBand(eqOn, cutoff, eqOn ? (float) g[i] : 0f));
                    }
                    dynamics.setInputGainAllChannelsTo(eqOn ? (float) preamp : 0f);
                    // Normalizador: limitador suave que evita saturar y empareja el volumen.
                    dynamics.setLimiterAllChannelsTo(new DynamicsProcessing.Limiter(
                            true, normalize, 0, 1f, 80f, 6f, -3f, normalize ? 2f : 0f));
                    dynamics.setEnabled(eqOn || normalize);
                    return;
                } catch (Throwable error) {
                    Log.w(TAG, "DynamicsProcessing no disponible, uso el ecualizador del sistema", error);
                    releaseDynamics();
                }
            }
            try {
                if (eqOn && equalizer == null) equalizer = new Equalizer(0, session);
                if (equalizer == null) return;
                equalizer.setEnabled(eqOn);
                if (!eqOn) return;
                short bands = equalizer.getNumberOfBands();
                short[] range = equalizer.getBandLevelRange();
                for (short b = 0; b < bands; b++) {
                    double hz = equalizer.getCenterFreq(b) / 1000.0;
                    double total = 0, weight = 0;
                    for (int i = 0; i < CENTERS.length; i++) {
                        double d = Math.abs(Math.log(CENTERS[i]) - Math.log(Math.max(1, hz)));
                        double w = 1 / (1 + d * d * 4);
                        total += g[i] * w;
                        weight += w;
                    }
                    double db = (weight == 0 ? 0 : total / weight) + preamp;
                    int mb = (int) Math.round(db * 100);
                    mb = Math.max(range[0], Math.min(range[1], mb));
                    equalizer.setBandLevel(b, (short) mb);
                }
            } catch (Throwable error) {
                Log.w(TAG, "Equalizer", error);
            }
        }

        private void applyBass(double amount) {
            try {
                if (amount > 0.001 && bass == null) bass = new BassBoost(0, session);
                if (bass == null) return;
                bass.setEnabled(amount > 0.001);
                if (amount > 0.001 && bass.getStrengthSupported()) {
                    bass.setStrength((short) Math.round(Math.min(1, amount) * 1000));
                }
            } catch (Throwable error) {
                Log.w(TAG, "BassBoost", error);
            }
        }

        private void applySpatial(double amount) {
            try {
                if (amount > 0.001 && virtualizer == null) virtualizer = new Virtualizer(0, session);
                if (virtualizer == null) return;
                virtualizer.setEnabled(amount > 0.001);
                if (amount > 0.001 && virtualizer.getStrengthSupported()) {
                    virtualizer.setStrength((short) Math.round(Math.min(1, amount) * 1000));
                }
            } catch (Throwable error) {
                Log.w(TAG, "Virtualizer", error);
            }
        }

        private void applyLoudness(double db) {
            try {
                if (db > 0.05 && loudness == null) loudness = new LoudnessEnhancer(session);
                if (loudness == null) return;
                loudness.setTargetGain((int) Math.round(Math.max(0, Math.min(12, db)) * 100));
                loudness.setEnabled(db > 0.05);
            } catch (Throwable error) {
                Log.w(TAG, "LoudnessEnhancer", error);
            }
        }

        private void releaseDynamics() {
            if (dynamics != null) {
                try { dynamics.release(); } catch (Throwable ignored) { }
                dynamics = null;
            }
        }

        void release() {
            releaseDynamics();
            if (equalizer != null) { try { equalizer.release(); } catch (Throwable ignored) { } equalizer = null; }
            if (bass != null) { try { bass.release(); } catch (Throwable ignored) { } bass = null; }
            if (virtualizer != null) { try { virtualizer.release(); } catch (Throwable ignored) { } virtualizer = null; }
            if (loudness != null) { try { loudness.release(); } catch (Throwable ignored) { } loudness = null; }
        }
    }
}
