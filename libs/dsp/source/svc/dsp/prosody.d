/// `@nogc nothrow` Prosody decorrelator: estimates voiced/unvoiced activity and
/// maps the synthetic carrier F0 away from the speaker's natural inflection
/// using flattening, semitone quantization, and deterministic random drift.
module svc.dsp.prosody;

import std.math : fabs, floor, log2, pow;

struct ProsodyDecorrelator
{
    bool enabled = true;
    float targetBaseHz = 112.0f;
    float flattenAmount = 0.80f;  // 1.0 = completely robotic monotone; 0.75 = natural-ish but flattened
    float driftCents = 35.0f;     // slow pseudo-random contour perturbation

    private uint rngState = 0x9E37_79B9;
    private float smoothedDrift = 0.0f;
    private float lastSynthHz = 112.0f;

    @safe pure nothrow @nogc:

    void configure(float baseHz = 112.0f, float flatten = 0.80f, float drift = 35.0f)
    {
        targetBaseHz = baseHz < 65.0f ? 65.0f : (baseHz > 280.0f ? 280.0f : baseHz);
        flattenAmount = flatten < 0.0f ? 0.0f : (flatten > 1.0f ? 1.0f : flatten);
        driftCents = drift < 0.0f ? 0.0f : (drift > 150.0f ? 150.0f : drift);
        lastSynthHz = targetBaseHz;
    }

    /// Analyze a short frame (e.g. 256-512 samples) to detect voicing & compute
    /// a decorrelated synthetic F0 in Hz. Zero allocations.
    void analyzeFrame(const(float)[] frame, uint sampleRate, out float outSynthHz, out float outVoicedProb)
    {
        const size_t n = frame.length;
        if (n < 64)
        {
            outSynthHz = targetBaseHz;
            outVoicedProb = 0.5f;
            return;
        }

        // Compute energy and zero-crossing rate for voiced/unvoiced classification
        double energy = 0.0;
        size_t zcr = 0;
        foreach (i; 0 .. n)
        {
            energy += cast(double) frame[i] * cast(double) frame[i];
            if (i > 0 && ((frame[i - 1] >= 0.0f) != (frame[i] >= 0.0f)))
                zcr++;
        }
        const double zcrRate = cast(double) zcr / cast(double) n;

        if (energy < 1e-7)
        {
            outSynthHz = targetBaseHz;
            outVoicedProb = 0.0f;
            return;
        }

        // Autocorrelation lag search across 75 Hz .. 350 Hz
        const size_t minLag = sampleRate / 350 > 8 ? sampleRate / 350 : 8;
        const size_t maxLag = sampleRate / 75 < (n - 4) ? sampleRate / 75 : (n - 4);
        double bestNormCorr = 0.0;
        size_t bestLag = minLag;

        foreach (lag; minLag .. maxLag)
        {
            double num = 0.0;
            double e1 = 0.0;
            double e2 = 0.0;
            const size_t lim = n - lag;
            foreach (i; 0 .. lim)
            {
                const double a = frame[i];
                const double b = frame[i + lag];
                num += a * b;
                e1 += a * a;
                e2 += b * b;
            }
            const double denom = e1 * e2;
            if (denom > 1e-12)
            {
                const double corr = (num * num) / denom;
                if (corr > bestNormCorr)
                {
                    bestNormCorr = corr;
                    bestLag = lag;
                }
            }
        }

        // Voiced when periodicity is clear and zero-crossing rate isn't pure fricative noise
        float voiced = cast(float) (bestNormCorr * (zcrRate < 0.25 ? 1.0 : 0.35));
        if (voiced > 1.0f) voiced = 1.0f;
        if (voiced < 0.0f) voiced = 0.0f;
        outVoicedProb = voiced;

        if (!enabled)
        {
            outSynthHz = bestLag > 0 ? cast(float) sampleRate / cast(float) bestLag : targetBaseHz;
            return;
        }

        // Map measured F0 relative to 150 Hz neutral center, flatten heavily, quantize to 2-semitone grid,
        // and add smooth pseudo-random contour drift
        const double measuredHz = bestLag > 0 ? cast(double) sampleRate / cast(double) bestLag : 150.0;
        const double semitoneOffset = 12.0 * log2((measuredHz > 50.0 ? measuredHz : 150.0) / 150.0);
        const double residual = semitoneOffset * (1.0 - cast(double) flattenAmount);
        // Quantize to 2-semitone steps to erase fine pitch signature
        const double quantized = floor(residual * 0.5 + 0.5) * 2.0;

        // Xorshift32 smooth random walk
        rngState ^= rngState << 13;
        rngState ^= rngState >> 17;
        rngState ^= rngState << 5;
        const float randUnit = (cast(float) (rngState & 0xFFFF) / 32768.0f) - 1.0f;
        smoothedDrift = smoothedDrift * 0.90f + randUnit * 0.10f;

        const double totalSemis = quantized + (cast(double) smoothedDrift * cast(double) driftCents / 100.0);
        const float target = targetBaseHz * cast(float) pow(2.0, totalSemis / 12.0);
        lastSynthHz = lastSynthHz * 0.65f + target * 0.35f;
        outSynthHz = lastSynthHz;
    }
}

unittest
{
    import std.math : PI, sin;
    ProsodyDecorrelator pd;
    pd.configure(108.0f, 0.85f, 30.0f);

    float[512] frame;
    foreach (i; 0 .. 512)
        frame[i] = 0.5f * cast(float) sin(2.0 * PI * 210.0 * cast(double) i / 48_000.0);

    float synthHz = 0.0f, voiced = 0.0f;
    pd.analyzeFrame(frame[], 48_000, synthHz, voiced);
    assert(voiced > 0.6f);
    assert(synthHz >= 75.0f && synthHz <= 160.0f);
}
