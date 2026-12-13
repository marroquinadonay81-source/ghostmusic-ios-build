package gm.lab;

import android.Manifest;
import android.app.Activity;
import android.content.Context;
import android.content.pm.PackageManager;
import android.media.audiofx.BassBoost;
import android.media.audiofx.Visualizer;
import android.os.VibrationEffect;
import android.os.Vibrator;
import android.media.audiofx.DynamicsProcessing;
import android.media.audiofx.EnvironmentalReverb;
import android.media.audiofx.Equalizer;
import android.media.audiofx.LoudnessEnhancer;
import android.media.audiofx.PresetReverb;
import android.media.audiofx.Virtualizer;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;
import android.util.Log;


import java.util.HashMap;
import java.util.List;
import java.util.Map;

import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.embedding.engine.plugins.activity.ActivityAware;
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding;
import io.flutter.plugin.common.PluginRegistry;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;

/**
 * Audio Lab de GhostMusic (Android). Se engancha a la sesión de audio de cada
 * reproductor (incluido el segundo del crossfade) y aplica:
 * ecualizador de 10 bandas reales (DynamicsProcessing, Android 9+; en
 * teléfonos viejos el ecualizador del sistema), preamp, normalizador
 * (limitador), bajos, sonido 3D, volumen extra, sala (reverb) y sonido 8D
 * (la música da vueltas: se mueve el balance de cada canal muchas veces por
 * segundo).
 */
public class GhostAudioLabPlugin implements FlutterPlugin, MethodChannel.MethodCallHandler,
        ActivityAware, PluginRegistry.RequestPermissionsResultListener {
    private static final int PERMISSION_CODE = 4127;
    private static final String TAG = "GhostAudioLab";
    private static final int[] CENTERS = {32, 64, 125, 250, 500, 1000, 2000, 4000, 8000, 16000};

    private MethodChannel channel;
    private final Map<Integer, Chain> chains = new HashMap<>();
    private Map<?, ?> params = new HashMap<>();
    private final Handler handler = new Handler(Looper.getMainLooper());
    private boolean orbitRunning = false;
    private final Runnable orbitTick = new Runnable() {
        @Override
        public void run() {
            if (!orbitRunning) return;
            double hz = num(params, "orbitHz", 0.15);
            double phase = (SystemClock.elapsedRealtime() / 1000.0 * hz) % 1.0;
            for (Chain chain : chains.values()) chain.orbitStep(phase);
            handler.postDelayed(this, 30);
        }
    };

    // ---- Vibración al ritmo -------------------------------------------------
    private Context appContext;
    private Activity activity;
    private ActivityPluginBinding activityBinding;
    private MethodChannel.Result pendingPermission;
    private boolean hapticsOn = false;
    private double hapticStrength = 0.7;
    private double hapticSensitivity = 0.5;
    private long lastBeat = 0;

    private boolean hasRecordPermission() {
        if (appContext == null) return false;
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return true;
        return appContext.checkSelfPermission(Manifest.permission.RECORD_AUDIO)
                == PackageManager.PERMISSION_GRANTED;
    }

    /** Lo llama el Visualizer de cada sesión cuando encuentra un golpe. */
    void onBeat(double intensity) {
        long now = SystemClock.elapsedRealtime();
        if (now - lastBeat < 200) return;
        lastBeat = now;
        double level = Math.max(0.15, Math.min(1, intensity * (0.35 + hapticStrength * 0.65)));
        try {
            Vibrator vibrator = appContext == null ? null : (Vibrator) appContext.getSystemService(Context.VIBRATOR_SERVICE);
            if (vibrator != null && vibrator.hasVibrator()) {
                long ms = Math.round(14 + 26 * level);
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    int amp = vibrator.hasAmplitudeControl() ? (int) Math.round(40 + 215 * level) : VibrationEffect.DEFAULT_AMPLITUDE;
                    vibrator.vibrate(VibrationEffect.createOneShot(ms, amp));
                } else {
                    vibrator.vibrate(ms);
                }
            }
        } catch (Throwable error) {
            Log.w(TAG, "Vibrar", error);
        }
        final double sent = intensity;
        handler.post(() -> {
            if (channel != null) channel.invokeMethod("beat", sent);
        });
    }

    private boolean analysisOn = false;

    private void updateHaptics() {
        boolean permission = hasRecordPermission();
        boolean want = (hapticsOn || analysisOn) && permission;
        for (Chain chain : chains.values()) {
            chain.hapticsWanted = hapticsOn;
            chain.analysisWanted = analysisOn;
            chain.setBeat(want ? this : null, hapticSensitivity);
        }
    }

    /** Modo DJ: ritmo y volumen de una sesión. */
    void onTempo(int session, double bpm, double confidence, double loud, double beatAgo) {
        final Map<String, Object> report = new HashMap<>();
        report.put("session", session);
        report.put("beatAgo", beatAgo);
        report.put("bpm", bpm);
        report.put("confidence", confidence);
        report.put("loud", loud);
        handler.post(() -> {
            if (channel != null) channel.invokeMethod("tempo", report);
        });
    }

    @Override
    public void onAttachedToActivity(ActivityPluginBinding binding) {
        activity = binding.getActivity();
        activityBinding = binding;
        binding.addRequestPermissionsResultListener(this);
    }

    @Override
    public void onDetachedFromActivityForConfigChanges() {
        onDetachedFromActivity();
    }

    @Override
    public void onReattachedToActivityForConfigChanges(ActivityPluginBinding binding) {
        onAttachedToActivity(binding);
    }

    @Override
    public void onDetachedFromActivity() {
        if (activityBinding != null) activityBinding.removeRequestPermissionsResultListener(this);
        activityBinding = null;
        activity = null;
    }

    @Override
    public boolean onRequestPermissionsResult(int requestCode, String[] permissions, int[] grantResults) {
        if (requestCode != PERMISSION_CODE) return false;
        boolean ok = grantResults.length > 0 && grantResults[0] == PackageManager.PERMISSION_GRANTED;
        if (pendingPermission != null) {
            pendingPermission.success(ok);
            pendingPermission = null;
        }
        updateHaptics();
        return true;
    }

    private void updateOrbit() {
        boolean want = flag(params, "enabled") && flag(params, "orbit") && !chains.isEmpty();
        if (want && !orbitRunning) {
            orbitRunning = true;
            handler.post(orbitTick);
        } else if (!want && orbitRunning) {
            orbitRunning = false;
            handler.removeCallbacks(orbitTick);
        }
    }

    @Override
    public void onAttachedToEngine(FlutterPluginBinding binding) {
        channel = new MethodChannel(binding.getBinaryMessenger(), "ghost_music/audio_lab");
        appContext = binding.getApplicationContext();
        channel.setMethodCallHandler(this);
    }

    @Override
    public void onDetachedFromEngine(FlutterPluginBinding binding) {
        if (channel != null) channel.setMethodCallHandler(null);
        orbitRunning = false;
        handler.removeCallbacks(orbitTick);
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
                    updateOrbit();
                    updateHaptics();
                    result.success(true);
                    return;
                }
                case "detach": {
                    Integer session = call.argument("session");
                    Chain chain = session == null ? null : chains.remove(session);
                    if (chain != null) chain.release();
                    updateOrbit();
                    result.success(null);
                    return;
                }
                case "setParams": {
                    Object args = call.arguments;
                    if (args instanceof Map) params = (Map<?, ?>) args;
                    for (Chain chain : chains.values()) chain.apply(params);
                    updateOrbit();
                    result.success(null);
                    return;
                }
                case "setHaptics": {
                    Boolean on = call.argument("enabled");
                    Number strength = call.argument("strength");
                    Number sensitivity = call.argument("sensitivity");
                    hapticsOn = on != null && on;
                    if (strength != null) hapticStrength = strength.doubleValue();
                    if (sensitivity != null) hapticSensitivity = sensitivity.doubleValue();
                    updateHaptics();
                    result.success(hasRecordPermission());
                    return;
                }
                case "setAnalysis": {
                    Boolean on = call.argument("enabled");
                    analysisOn = on != null && on;
                    updateHaptics();
                    result.success(hasRecordPermission());
                    return;
                }
                case "setDeckTrim": {
                    // Modo DJ: bajos/agudos de un reproductor durante el cambio.
                    Integer session = call.argument("session");
                    Number low = call.argument("low");
                    Number high = call.argument("high");
                    Chain chain = session == null ? null : chains.get(session);
                    if (chain != null) {
                        chain.trimLow = low == null ? 0 : low.doubleValue();
                        chain.trimHigh = high == null ? 0 : high.doubleValue();
                        chain.apply(params);
                    }
                    result.success(null);
                    return;
                }
                case "ensureRecordPermission": {
                    if (hasRecordPermission()) {
                        result.success(true);
                        return;
                    }
                    if (activity == null || Build.VERSION.SDK_INT < Build.VERSION_CODES.M) {
                        result.success(false);
                        return;
                    }
                    if (pendingPermission != null) pendingPermission.success(false);
                    pendingPermission = result;
                    activity.requestPermissions(new String[]{Manifest.permission.RECORD_AUDIO}, PERMISSION_CODE);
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
        EnvironmentalReverb reverb;
        PresetReverb presetReverb;
        boolean reverbBroken = false;
        boolean orbitOn = false;
        float baseGain = 0f;
        double trimLow = 0;
        double trimHigh = 0;
        Visualizer visualizer;
        GhostAudioLabPlugin beatOwner;
        double beatThreshold = 1.6;
        boolean hapticsWanted = false;
        boolean analysisWanted = false;
        // Modo DJ: golpes de ~12 s para el BPM y volumen corto/promedio.
        final double[] flux = new double[256];
        int fluxPos = 0;
        int fluxCount = 0;
        double prevLog = 0;
        double loudShort = 0;
        double loudSum = 0;
        int loudCount = 0;
        long lastReport = 0;
        double blockDur = 0.05;
        double beatAverage = 0;
        double beatPrevious = 0;
        long beatLast = 0;

        /** Escucha los bajos de esta sesión (null = apagar). */
        void setBeat(GhostAudioLabPlugin owner, double sensitivity) {
            beatThreshold = 1.3 + (1 - sensitivity) * 0.7;
            beatOwner = owner;
            if (owner == null) {
                releaseVisualizer();
                return;
            }
            if (visualizer != null) return;
            try {
                Visualizer v = new Visualizer(session);
                v.setEnabled(false);
                int[] range = Visualizer.getCaptureSizeRange();
                v.setCaptureSize(Math.max(range[0], Math.min(range[1], 1024)));
                final int rate = v.getSamplingRate() / 1000;
                final int size = v.getCaptureSize();
                blockDur = 1000.0 / Math.max(1000, Visualizer.getMaxCaptureRate());
                fluxPos = 0;
                fluxCount = 0;
                loudSum = 0;
                loudCount = 0;
                v.setDataCaptureListener(new Visualizer.OnDataCaptureListener() {
                    @Override
                    public void onWaveFormDataCapture(Visualizer vis, byte[] waveform, int samplingRate) {
                        onWave(waveform);
                    }

                    @Override
                    public void onFftDataCapture(Visualizer vis, byte[] fft, int samplingRate) {
                        onFft(fft, rate, size);
                    }
                }, Visualizer.getMaxCaptureRate(), true, true);
                v.setEnabled(true);
                visualizer = v;
                beatAverage = 0;
            } catch (Throwable error) {
                Log.w(TAG, "Visualizer", error);
                releaseVisualizer();
            }
        }

        private void onFft(byte[] fft, int rate, int size) {
            GhostAudioLabPlugin owner = beatOwner;
            if (owner == null || fft == null || fft.length < 8 || rate <= 0) return;
            // Bajos: hasta ~150 Hz.
            int maxBin = Math.max(1, Math.min(fft.length / 2 - 1, (int) (150.0 * size / rate)));
            double e = 0;
            for (int k = 1; k <= maxBin; k++) {
                double re = fft[2 * k];
                double im = fft[2 * k + 1];
                e += re * re + im * im;
            }
            e /= maxBin;
            if (analysisWanted) analyze(owner, e);
            if (!hapticsWanted) return;
            double avg = beatAverage;
            beatAverage = avg == 0 ? e : avg + 0.06 * (e - avg);
            boolean rising = e > beatPrevious * 1.05;
            beatPrevious = e;
            long now = SystemClock.elapsedRealtime();
            if (avg <= 0 || e < 4 || !rising || e <= avg * beatThreshold || now - beatLast < 270) return;
            beatLast = now;
            double intensity = Math.max(0.25, Math.min(1, (e / avg - beatThreshold) / 1.5 + 0.4));
            owner.onBeat(intensity);
        }

        private void onWave(byte[] wave) {
            if (!analysisWanted || wave == null || wave.length == 0) return;
            double sum = 0;
            for (byte b : wave) {
                double x = ((b & 0xFF) - 128) / 128.0;
                sum += x * x;
            }
            double rms = Math.sqrt(sum / wave.length);
            loudShort += (rms - loudShort) * Math.min(1, blockDur / 1.5);
            if (rms > 0.002) {
                loudSum += rms;
                loudCount++;
            }
        }

        private void analyze(GhostAudioLabPlugin owner, double energy) {
            double log = Math.log(energy + 1e-3);
            flux[fluxPos] = Math.max(0, log - prevLog);
            prevLog = log;
            fluxPos = (fluxPos + 1) % flux.length;
            fluxCount = Math.min(flux.length, fluxCount + 1);
            long now = SystemClock.elapsedRealtime();
            if (now - lastReport < 2000) return;
            lastReport = now;
            double bpm = 0;
            double confidence = 0;
            // Beat-matching: hace cuánto sonó el último golpe (-1 = no se sabe).
            double beatAgo = -1;
            int n = fluxCount;
            int minLag = Math.max(2, (int) Math.floor(60 / (180 * blockDur)));
            int maxLag = (int) Math.ceil(60 / (70 * blockDur));
            if (n >= 128 && maxLag > minLag && maxLag + 1 < n) {
                double mean = 0;
                for (int i = 0; i < n; i++) mean += flux[i];
                mean /= n;
                int start = fluxPos - n + flux.length;
                double[] v = new double[n];
                for (int i = 0; i < n; i++) v[i] = flux[(start + i) % flux.length] - mean;
                double ac0 = 0;
                for (int i = 0; i < n; i++) ac0 += v[i] * v[i];
                double[] ac = new double[maxLag + 2];
                double best = 0;
                int bestLag = 0;
                for (int lag = minLag; lag <= maxLag + 1; lag++) {
                    double sum = 0;
                    for (int i = lag; i < n; i++) sum += v[i] * v[i - lag];
                    ac[lag] = sum;
                    if (lag <= maxLag && sum > best) {
                        best = sum;
                        bestLag = lag;
                    }
                }
                if (bestLag > minLag && ac0 > 0) {
                    double y0 = ac[bestLag - 1], y1 = best, y2 = ac[bestLag + 1];
                    double denom = y0 - 2 * y1 + y2;
                    double shift = Math.abs(denom) > 1e-9 ? 0.5 * (y0 - y2) / denom : 0;
                    double lag = bestLag + Math.max(-0.5, Math.min(0.5, shift));
                    bpm = 60 / (lag * blockDur);
                    confidence = best / ac0;
                    while (bpm > 0 && bpm < 85) bpm *= 2;
                    while (bpm > 175) bpm /= 2;
                    // Fase: el desfase cuya rejilla junta más golpes.
                    int bestPhase = 0;
                    double bestScore = -1;
                    for (int k = 0; k < bestLag; k++) {
                        double score = 0;
                        for (int i = n - 1 - k; i >= 0; i -= bestLag) {
                            score += flux[(start + i) % flux.length];
                        }
                        if (score > bestScore) {
                            bestScore = score;
                            bestPhase = k;
                        }
                    }
                    beatAgo = bestPhase * blockDur;
                }
            }
            double average = loudCount > 0 ? loudSum / loudCount : 0;
            double ratio = average > 0 ? loudShort / average : 1;
            owner.onTempo(session, bpm, confidence, ratio, beatAgo);
        }

        private void releaseVisualizer() {
            if (visualizer != null) {
                try { visualizer.setEnabled(false); } catch (Throwable ignored) { }
                try { visualizer.release(); } catch (Throwable ignored) { }
                visualizer = null;
            }
        }

        Chain(int session) {
            this.session = session;
        }

        void apply(Map<?, ?> p) {
            boolean on = flag(p, "enabled");
            boolean eqOn = on && flag(p, "eqEnabled");
            boolean normalize = on && flag(p, "normalize");
            double preamp = num(p, "preamp", 0);
            double[] g = gains(p);
            orbitOn = on && flag(p, "orbit");
            boolean trimOn = Math.abs(trimLow) > 0.05 || Math.abs(trimHigh) > 0.05;
            if (trimOn) {
                double[] lowW = {1, 0.9, 0.6, 0.2, 0, 0, 0, 0, 0, 0};
                double[] highW = {0, 0, 0, 0, 0, 0, 0.2, 0.5, 0.85, 1};
                for (int i = 0; i < g.length; i++) {
                    if (!eqOn) g[i] = 0;
                    g[i] = Math.max(-30, g[i] + trimLow * lowW[i] + trimHigh * highW[i]);
                }
            }
            applyEq(eqOn, trimOn, normalize, preamp, g);
            applyReverb(on ? num(p, "reverbMix", 0) : 0, num(p, "reverbSize", 0.5),
                    num(p, "reverbDamp", 0.5), num(p, "reverbPredelay", 0));
            applyBass(on ? num(p, "bass", 0) : 0);
            applySpatial(on ? num(p, "spatial", 0) : 0);
            applyLoudness(on ? num(p, "loudnessDb", 0) : 0);
        }

        private void applyEq(boolean eqUser, boolean trimOn, boolean normalize, double preamp, double[] g) {
            boolean eqOn = eqUser || trimOn;
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                try {
                    if ((eqOn || normalize || orbitOn) && dynamics == null) {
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
                    baseGain = eqUser ? (float) preamp : 0f;
                    dynamics.setInputGainAllChannelsTo(baseGain);
                    // Normalizador: limitador suave que evita saturar y empareja el volumen.
                    dynamics.setLimiterAllChannelsTo(new DynamicsProcessing.Limiter(
                            true, normalize, 0, 1f, 80f, 6f, -3f, normalize ? 2f : 0f));
                    dynamics.setEnabled(eqOn || normalize || orbitOn);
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
                    double db = (weight == 0 ? 0 : total / weight) + (eqUser ? preamp : 0);
                    int mb = (int) Math.round(db * 100);
                    mb = Math.max(range[0], Math.min(range[1], mb));
                    equalizer.setBandLevel(b, (short) mb);
                }
            } catch (Throwable error) {
                Log.w(TAG, "Equalizer", error);
            }
        }

        /** 8D: mueve el balance izquierda/derecha (y baja un poco por detrás). */
        void orbitStep(double phase) {
            if (!orbitOn || dynamics == null || Build.VERSION.SDK_INT < Build.VERSION_CODES.P) return;
            try {
                double angle = phase * Math.PI * 2;
                double pan = Math.sin(angle);
                double behind = 0.82 + 0.18 * Math.cos(angle);
                double theta = (pan + 1) * Math.PI / 4;
                double l = Math.max(0.12, Math.cos(theta) * 1.41) * behind;
                double r = Math.max(0.12, Math.sin(theta) * 1.41) * behind;
                dynamics.setInputGainbyChannel(0, baseGain + (float) (20 * Math.log10(l)));
                dynamics.setInputGainbyChannel(1, baseGain + (float) (20 * Math.log10(r)));
            } catch (Throwable error) {
                Log.w(TAG, "8D", error);
                orbitOn = false;
            }
        }

        private void applyReverb(double mix, double size, double damp, double predelayMs) {
            boolean want = mix > 0.01;
            if (reverbBroken) return;
            try {
                if (want && reverb == null && presetReverb == null) {
                    try {
                        reverb = new EnvironmentalReverb(0, session);
                    } catch (Throwable error) {
                        Log.w(TAG, "EnvironmentalReverb no disponible, uso PresetReverb", error);
                        presetReverb = new PresetReverb(0, session);
                    }
                }
                if (reverb != null) {
                    if (want) {
                        int decay = (int) Math.round(300 + size * 3700);
                        short level = (short) Math.max(-9000, Math.min(2000,
                                Math.round(2000 * Math.log10(Math.max(0.02, mix)) + 600)));
                        reverb.setRoomLevel((short) 0);
                        reverb.setRoomHFLevel((short) Math.round(-2000 * damp));
                        reverb.setDecayTime(decay);
                        reverb.setDecayHFRatio((short) Math.round(1500 - damp * 1000));
                        reverb.setReflectionsLevel((short) Math.round(-1500 + mix * 1200));
                        reverb.setReflectionsDelay((int) Math.round(Math.min(300, predelayMs)));
                        reverb.setReverbLevel(level);
                        reverb.setReverbDelay((int) Math.round(Math.min(100, 10 + predelayMs)));
                        reverb.setDiffusion((short) 1000);
                        reverb.setDensity((short) 1000);
                    }
                    reverb.setEnabled(want);
                } else if (presetReverb != null) {
                    if (want) {
                        short preset = size < 0.45 ? PresetReverb.PRESET_SMALLROOM
                                : size < 0.65 ? PresetReverb.PRESET_MEDIUMROOM
                                : size < 0.8 ? PresetReverb.PRESET_MEDIUMHALL
                                : size < 0.88 ? PresetReverb.PRESET_LARGEHALL
                                : PresetReverb.PRESET_PLATE;
                        presetReverb.setPreset(preset);
                    }
                    presetReverb.setEnabled(want);
                }
            } catch (Throwable error) {
                Log.w(TAG, "Reverb", error);
                reverbBroken = true;
                releaseReverb();
            }
        }

        private void releaseReverb() {
            if (reverb != null) { try { reverb.release(); } catch (Throwable ignored) { } reverb = null; }
            if (presetReverb != null) { try { presetReverb.release(); } catch (Throwable ignored) { } presetReverb = null; }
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
            releaseReverb();
            beatOwner = null;
            releaseVisualizer();
        }
    }
}
