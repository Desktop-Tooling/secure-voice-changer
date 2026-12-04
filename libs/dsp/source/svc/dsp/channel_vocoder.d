/// 20-band log-spaced (120 Hz .. 7200 Hz) `@nogc nothrow` Channel Vocoder.
///
/// Extracts ONLY smoothed spectral band envelopes, completely discarding
/// original glottal excitation & phase, and excites the synthesis filterbank
/// with a synthetic band-limited glottal pulse train + shaped consonant noise
/// with nonlinear formant-band remapping.
module svc.dsp.channel_vocoder;

import std.math : exp, fabs, isNaN, PI, pow, sin;
import svc.dsp.biquad : Biquad;
import svc.dsp.prosody : ProsodyDecorrelator;

enum size_t VOCODER_BANDS = 20;

struct ChannelVocoderNode
{
    bool enabled = true;
    float carrierBaseHz = 108.0f;
    float formantWarp = -0.18f; // negative shifts formants down nonlinearly, positive shifts up
    float noiseMix = 0.16f;

    private uint sampleRate = 48_000;
    private Biquad[VOCODER_BANDS] anaFilter;
    private Biquad[VOCODER_BANDS] synFilter;
    private float[VOCODER_BANDS] env = 0.0f;
    private float envAttack = 0.0f;
    private float envRelease = 0.0f;

    private ProsodyDecorrelator prosody;
    private float[256] frameBuf = 0.0f;
    private size_t framePos = 0;
    private float synthHz = 108.0f;
    private float voicedProb = 0.7f;
    private double carrierPhase = 0.0;
    private uint noiseRng = 0x1357_9BDF;

    @safe pure nothrow @nogc:

    void configure(uint sr, float baseHz = 108.0f, float warp = -0.18f, float nMix = 0.16f)
    {
        sampleRate = sr > 8_000 ? sr : 48_000;
        carrierBaseHz = baseHz;
        formantWarp = warp < -0.45f ? -0.45f : (warp > 0.45f ? 0.45f : warp);
        noiseMix = nMix < 0.02f ? 0.02f : (nMix > 0.5f ? 0.5f : nMix);

        prosody.configure(carrierBaseHz, 0.85f, 35.0f);
        envAttack = cast(float) exp(-1.0 / (0.006 * cast(double) sampleRate));
        envRelease = cast(float) exp(-1.0 / (0.028 * cast(double) sampleRate));

        enum double fMin = 120.0;
        enum double fMax = 7200.0;
        foreach (b; 0 .. VOCODER_BANDS)
        {
            const double t = cast(double) b / cast(double) (VOCODER_BANDS - 1);
            const double fAna = fMin * pow(fMax / fMin, t);
            // Nonlinear warp of synthesis center frequencies
            const double tWarp = t + cast(double) formantWarp * (0.45 + 0.55 * sin(PI * t));
            const double tc = tWarp < 0.0 ? 0.0 : (tWarp > 1.0 ? 1.0 : tWarp);
            const double fSyn = fMin * pow(fMax / fMin, tc);

            anaFilter[b].setBandPass(cast(double) sampleRate, fAna, 4.8);
            synFilter[b].setBandPass(cast(double) sampleRate, fSyn, 4.8);
            env[b] = 0.0f;
        }
        framePos = 0;
        frameBuf[] = 0.0f;
        carrierPhase = 0.0;
    }

    float processSample(float x)
    {
        if (!enabled)
            return x;

        // Track frame for prosody F0 & voiced/unvoiced decision
        frameBuf[framePos++] = x;
        if (framePos >= frameBuf.length)
        {
            prosody.analyzeFrame(frameBuf[], sampleRate, synthHz, voicedProb);
            framePos = 0;
        }

        // Synthetic band-limited pulse-train carrier + consonant noise
        carrierPhase += cast(double) synthHz / cast(double) sampleRate;
        if (carrierPhase >= 1.0)
            carrierPhase -= 1.0;

        // Summed low-order harmonics for rich, natural glottal excitation without aliasing
        const double p = 2.0 * PI * carrierPhase;
        const float pulse = cast(float) (
            0.42 * sin(p) +
            0.28 * sin(2.0 * p) +
            0.18 * sin(3.0 * p) +
            0.12 * sin(4.0 * p) +
            0.08 * sin(5.0 * p) +
            0.05 * sin(6.0 * p)
        );

        noiseRng ^= noiseRng << 13;
        noiseRng ^= noiseRng >> 17;
        noiseRng ^= noiseRng << 5;
        const float white = (cast(float) (noiseRng & 0xFFFF) / 32768.0f) - 1.0f;

        const float vMix = voicedProb * (1.0f - noiseMix);
        const float uMix = (1.0f - voicedProb) * 0.65f + noiseMix;
        const float excitation = pulse * vMix + white * uMix;

        float acc = 0.0f;
        foreach (b; 0 .. VOCODER_BANDS)
        {
            const float bandSig = anaFilter[b].processSample(x);
            const float ab = fabs(bandSig);
            if (ab > env[b])
                env[b] = envAttack * env[b] + (1.0f - envAttack) * ab;
            else
                env[b] = envRelease * env[b] + (1.0f - envRelease) * ab;

            const float syn = synFilter[b].processSample(excitation);
            acc += syn * env[b];
        }

        // Makeup gain calibrated for 20-band bank
        float y = acc * 3.8f;
        if (isNaN(y)) y = 0.0f;
        return y;
    }
}

unittest
{
    import std.math : isInfinity;
    ChannelVocoderNode cv;
    cv.configure(48_000, 105.0f, -0.20f, 0.16f);

    double sumSq = 0.0;
    foreach (i; 0 .. 9600)
    {
        const double t = cast(double) i / 48_000.0;
        const float speechLike = 0.35f * cast(float) (
            sin(2.0 * PI * 180.0 * t) +
            0.6 * sin(2.0 * PI * 540.0 * t) +
            0.4 * sin(2.0 * PI * 1650.0 * t)
        );
        const float y = cv.processSample(speechLike);
        assert(!isNaN(y) && !isInfinity(y));
        if (i > 1200)
            sumSq += y * y;
    }
    assert(sumSq > 1.0);
}
