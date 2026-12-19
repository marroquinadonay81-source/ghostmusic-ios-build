package com.ryanheise.just_audio;

/**
 * GhostMusic: guarda la música que sale (ya sin voz) mientras te grabás
 * cantando, desde donde va la canción. Junto con la música se guarda en qué
 * segundo de la canción empieza y cuándo se oye, para cuadrarla con la
 * cámara y tu voz (igual que en iPhone).
 */
public final class GhostSingTap {
    private static final int CAPACITY = 48000 * 2 * 12;
    private static final Object lock = new Object();
    private static volatile boolean armed = false;
    private static volatile Object owner = null;
    private static float[] ring = new float[0];
    private static long written = 0;
    private static long consumed = 0;
    private static int rate = 0;
    private static long firstPtsUs = Long.MIN_VALUE;
    // Reloj: en el momento clockNanos (System.nanoTime) se oía clockPtsUs.
    private static volatile long clockNanos = 0;
    private static volatile long clockPtsUs = Long.MIN_VALUE;

    private GhostSingTap() {}

    public static void arm() {
        synchronized (lock) {
            if (ring.length != CAPACITY) ring = new float[CAPACITY];
            written = 0;
            consumed = 0;
            rate = 0;
            owner = null;
            firstPtsUs = Long.MIN_VALUE;
            clockNanos = 0;
            clockPtsUs = Long.MIN_VALUE;
            armed = true;
        }
    }

    public static void disarm() {
        synchronized (lock) {
            armed = false;
            owner = null;
        }
    }

    static boolean isArmed() {
        return armed;
    }

    /** ¿Este reproductor es el que se está guardando (o lo puede ser)? */
    static boolean wants(GhostKaraokeAudioProcessor processor) {
        if (!armed) return false;
        Object current = owner;
        return current == null || current == processor;
    }

    static boolean mayClock(GhostKaraokeAudioProcessor processor) {
        Object current = owner;
        return current == null || current == processor;
    }

    static void clock(GhostKaraokeAudioProcessor processor, long nanos, long heardPtsUs) {
        Object current = owner;
        if (current != null && current != processor) return;
        clockPtsUs = heardPtsUs;
        clockNanos = nanos;
    }

    static void write(GhostKaraokeAudioProcessor processor, int sampleRate, long ptsUs, float[] data, int count) {
        synchronized (lock) {
            if (!armed) return;
            if (owner == null) {
                // Sin saber en qué segundo va, no se puede cuadrar: se espera.
                if (ptsUs == Long.MIN_VALUE) return;
                owner = processor;
                rate = sampleRate;
                firstPtsUs = ptsUs;
            }
            if (owner != processor) return;
            if (written - consumed + count > CAPACITY) return;
            for (int i = 0; i < count; i++) {
                ring[(int) ((written + i) % CAPACITY)] = data[i];
            }
            written += count;
        }
    }

    /** Lo que llegó desde la última vez (estéreo intercalado). */
    public static float[] drain() {
        synchronized (lock) {
            int available = (int) (written - consumed);
            float[] out = new float[Math.max(0, available)];
            for (int i = 0; i < available; i++) {
                out[i] = ring[(int) ((consumed + i) % CAPACITY)];
            }
            consumed += available;
            return out;
        }
    }

    /** Frecuencia de la música guardada (0 = todavía no llegó nada). */
    public static int sampleRate() {
        return rate;
    }

    /**
     * Cuándo (System.nanoTime) se oyó el primer pedazo guardado de música.
     * 0 = no se sabe.
     */
    public static long musicStartNanos() {
        long first = firstPtsUs;
        long pts = clockPtsUs;
        long nanos = clockNanos;
        if (first == Long.MIN_VALUE || pts == Long.MIN_VALUE || nanos == 0) return 0;
        return nanos + (first - pts) * 1000L;
    }
}
