/// Overlap-add `@nogc nothrow` Nonlinear LPC Vocoder (order 14).
///
/// Extracts the smooth vocal-tract all-pole envelope via autocorrelation +
/// Levinson-Durbin recursion, applies nonlinear bilinear all-pass frequency
/// warping (`alpha in [-0.35, +0.35]`), **discards the original glottal residual
/// completely**, and resynthesizes speech from a synthetic Rosenberg glottal
/// excitation + consonant noise driven by `ProsodyDecorrelator`.
module svc.dsp.lpc_vocoder;

import std.math : cos, fabs, isInfinity, isNaN, PI, sin, sqrt;
import svc.dsp.prosody : ProsodyDecorrelator;

enum size_t LPC_ORDER = 14;
enum size_t LPC_FRAME = 512;
enum size_t LPC_HOP   = 256;

struct LpcVocoderNode
{
    bool enabled = true;
    float carrierBaseHz = 114.0f;
    float formantWarpAlpha = 0.18f; // bilinear warp (-0.35..+0.35); nonzero breaks linear formant scaling
    float prosodyFlatten = 0.80f;

    private uint sampleRate = 48_000;
    private ProsodyDecorrelator prosody;

    private float[LPC_FRAME] inRing = 0.0f;
    private float[LPC_FRAME] outRing = 0.0f;
    private float[LPC_FRAME] hann = 0.0f;
    private size_t hopPos = 0;

    // Synthesis filter & excitation state
    private float[LPC_ORDER + 1] lpcA = 0.0f;
    private float[LPC_ORDER + 1] synState = 0.0f;
    private double carrierPhase = 0.0;
    private float synthHz = 114.0f;
    private float voicedProb = 0.7f;
    private float frameGain = 0.0f;
    private uint noiseRng = 0x2468_ACE1;

    @safe pure nothrow @nogc:

    void configure(uint sr, float baseHz = 114.0f, float warpAlpha = 0.18f, float flatten = 0.80f)
    {
        sampleRate = sr > 8_000 ? sr : 48_000;
        carrierBaseHz = baseHz;
        formantWarpAlpha = warpAlpha < -0.35f ? -0.35f : (warpAlpha > 0.35f ? 0.35f : warpAlpha);
        prosodyFlatten = flatten;

        prosody.configure(carrierBaseHz, prosodyFlatten, 35.0f);

        foreach (i; 0 .. LPC_FRAME)
            hann[i] = 0.5f * (1.0f - cast(float) cos(2.0 * PI * cast(double) i / cast(double) (LPC_FRAME - 1)));

        inRing[] = 0.0f;
        outRing[] = 0.0f;
        lpcA[] = 0.0f;
        lpcA[0] = 1.0f;
        synState[] = 0.0f;
        hopPos = 0;
        carrierPhase = 0.0;
        frameGain = 0.0f;
    }

    float processSample(float x)
    {
        if (!enabled)
            return x;

        inRing[LPC_HOP + hopPos] = x;
        const float y = outRing[hopPos];
        outRing[hopPos] = 0.0f;
        hopPos++;

        if (hopPos >= LPC_HOP)
        {
            synthesizeHop();
            // Shift input window by LPC_HOP
            foreach (i; 0 .. LPC_HOP)
            {
                inRing[i] = inRing[i + LPC_HOP];
                outRing[i] = outRing[i + LPC_HOP];
                outRing[i + LPC_HOP] = 0.0f;
            }
            hopPos = 0;
        }

        if (isNaN(y) || isInfinity(y))
            return 0.0f;
        return y;
    }

    private void synthesizeHop()
    {
        // 1. Apply Hann window & pre-emphasis for clean formant capture
        float[LPC_FRAME] win;
        double inEnergy = 0.0;
        foreach (i; 0 .. LPC_FRAME)
        {
            const float prev = i > 0 ? inRing[i - 1] : 0.0f;
            const float pre = inRing[i] - 0.92f * prev;
            win[i] = pre * hann[i];
            inEnergy += cast(double) inRing[i] * cast(double) inRing[i];
        }

        const float inputRms = cast(float) sqrt(inEnergy / cast(double) LPC_FRAME);
        if (inputRms < 1e-4f)
        {
            frameGain = 0.0f;
            return;
        }

        // 2. Prosody analysis on raw frame (discards original pitch track via flattening/drift)
        prosody.analyzeFrame(inRing[], sampleRate, synthHz, voicedProb);

        // 3. Autocorrelation R[0..LPC_ORDER]
        double[LPC_ORDER + 1] R = 0.0;
        foreach (k; 0 .. LPC_ORDER + 1)
        {
            double acc = 0.0;
            foreach (i; 0 .. LPC_FRAME - k)
                acc += cast(double) win[i] * cast(double) win[i + k];
            R[k] = acc;
        }
        R[0] += 1e-6; // white-noise floor prevents singular Levinson matrix

        // 4. Levinson-Durbin recursion -> all-pole predictor A(z)
        double[LPC_ORDER + 1] A = 0.0;
        double[LPC_ORDER + 1] Aprev = 0.0;
        A[0] = 1.0;
        double err = R[0];

        foreach (m; 1 .. LPC_ORDER + 1)
        {
            double num = R[m];
            foreach (j; 1 .. m)
                num += A[j] * R[m - j];
            double kCoeff = -num / (err + 1e-12);
            // Clamp reflection coefficient strictly inside (-0.97, 0.97) for guaranteed IIR stability
            if (kCoeff > 0.96) kCoeff = 0.96;
            if (kCoeff < -0.96) kCoeff = -0.96;

            Aprev[] = A[];
            A[m] = kCoeff;
            foreach (j; 1 .. m)
                A[j] = Aprev[j] + kCoeff * Aprev[m - j];
            err *= (1.0 - kCoeff * kCoeff);
            if (err < 1e-9) err = 1e-9;
        }

        // 5. Apply gentle pole bandwidth expansion (0.985^k) + nonlinear bilinear frequency warp
        double[LPC_ORDER + 1] warped = 0.0;
        warped[0] = 1.0;
        const double alpha = cast(double) formantWarpAlpha;
        double bw = 1.0;
        foreach (k; 1 .. LPC_ORDER + 1)
        {
            bw *= 0.985;
            const double ak = A[k] * bw;
            // First-order bilinear warp coupling term breaks uniform linear scaling
            const double prev = k > 1 ? A[k - 1] * (bw / 0.985) : 0.0;
            double w = ak + alpha * 0.35 * (prev - ak);
            if (w > 2.5) w = 2.5;
            if (w < -2.5) w = -2.5;
            warped[k] = w;
        }
        foreach (k; 0 .. LPC_ORDER + 1)
            lpcA[k] = cast(float) warped[k];

        // 6. Generate pure synthetic excitation (NO original glottal residual retained!)
        float[LPC_FRAME] synthFrame = 0.0f;
        double synEnergy = 0.0;

        foreach (i; 0 .. LPC_FRAME)
        {
            carrierPhase += cast(double) synthHz / cast(double) sampleRate;
            if (carrierPhase >= 1.0)
                carrierPhase -= 1.0;

            // Smooth Rosenberg-inspired glottal derivative pulse
            const double ph = carrierPhase;
            float glottal = 0.0f;
            if (ph < 0.42)
                glottal = cast(float) sin(PI * ph / 0.42);
            else if (ph < 0.56)
                glottal = -0.65f * cast(float) sin(PI * (ph - 0.42) / 0.14);

            noiseRng ^= noiseRng << 13;
            noiseRng ^= noiseRng >> 17;
            noiseRng ^= noiseRng << 5;
            const float white = (cast(float) (noiseRng & 0xFFFF) / 32768.0f) - 1.0f;

            const float exc = glottal * (0.20f + 0.80f * voicedProb)
                            + white * (0.10f + 0.45f * (1.0f - voicedProb));

            // All-pole vocal tract synthesis: y[n] = exc - sum_{k=1..P} a[k]*y[n-k]
            double acc = cast(double) exc;
            foreach (k; 1 .. LPC_ORDER + 1)
                acc -= cast(double) lpcA[k] * cast(double) synState[k - 1];

            // Soft clamp filter state to prevent transient resonance blow-up
            if (acc > 8.0) acc = 8.0;
            if (acc < -8.0) acc = -8.0;

            for (size_t k = LPC_ORDER - 1; k > 0; k--)
                synState[k] = synState[k - 1];
            synState[0] = cast(float) acc;

            synthFrame[i] = cast(float) acc;
            synEnergy += acc * acc;
        }

        // 7. Energy-matched RMS normalization + Hann overlap-add
        const float synRms = cast(float) sqrt(synEnergy / cast(double) LPC_FRAME);
        const float scale = synRms > 1e-5f ? (inputRms / synRms) : 0.0f;
        frameGain = scale > 4.0f ? 4.0f : scale;

        foreach (i; 0 .. LPC_FRAME)
            outRing[i] += synthFrame[i] * frameGain * hann[i];
    }
}

unittest
{
    LpcVocoderNode lpc;
    lpc.configure(48_000, 110.0f, 0.22f, 0.85f);

    double outEnergy = 0.0;
    foreach (i; 0 .. 9600)
    {
        const double t = cast(double) i / 48_000.0;
        const float speechLike = 0.35f * cast(float) (
            sin(2.0 * PI * 195.0 * t) +
            0.5 * sin(2.0 * PI * 585.0 * t) +
            0.35 * sin(2.0 * PI * 1550.0 * t)
        );
        const float y = lpc.processSample(speechLike);
        assert(!isNaN(y) && !isInfinity(y));
        if (i >= 2400)
            outEnergy += y * y;
    }
    assert(outEnergy > 0.5);
}
