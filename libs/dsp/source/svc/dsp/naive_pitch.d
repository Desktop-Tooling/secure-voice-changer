/// Intentionally reversible naive delay-line pitch shifter (`isReversible = true`).
///
/// Included exclusively for the `pitch-down-demo` educational preset so
/// journalists and interviewers can compare an insecure pitch shift against
/// irreversible vocoding and see the live anti-reversibility warning trigger.
module svc.dsp.naive_pitch;

import std.math : fabs;

struct NaivePitchShiftNode
{
    enum bool isReversible = true;

    bool enabled = false;
    float pitchRatio = 0.78f; // e.g. -4 semitones

    private float[4096] ring = 0.0f;
    private size_t writePos = 0;
    private double phase = 0.0;

    @safe pure nothrow @nogc:

    void configure(float ratio = 0.78f)
    {
        pitchRatio = ratio < 0.5f ? 0.5f : (ratio > 1.8f ? 1.8f : ratio);
        writePos = 0;
        phase = 0.0;
        ring[] = 0.0f;
    }

    float processSample(float x)
    {
        if (!enabled)
            return x;

        enum size_t N = 2048;
        ring[writePos] = x;

        const double rateDelta = (1.0 - cast(double) pitchRatio) / cast(double) N;
        phase += rateDelta;
        if (phase >= 1.0) phase -= 1.0;
        if (phase < 0.0) phase += 1.0;

        const double phase2 = phase >= 0.5 ? phase - 0.5 : phase + 0.5;
        const float y1 = readLinear(phase * N);
        const float y2 = readLinear(phase2 * N);

        // Triangular crossfade window
        const float w1 = cast(float) (1.0 - 2.0 * fabs(phase - 0.5));
        const float w2 = 1.0f - w1;

        writePos = (writePos + 1) & (ring.length - 1);
        return y1 * w1 + y2 * w2;
    }

    private float readLinear(double delaySamples) const
    {
        const size_t mask = ring.length - 1;
        const size_t d0 = cast(size_t) delaySamples;
        const float frac = cast(float) (delaySamples - cast(double) d0);
        const size_t idx0 = (writePos + ring.length - d0) & mask;
        const size_t idx1 = (idx0 + ring.length - 1) & mask;
        return ring[idx0] * (1.0f - frac) + ring[idx1] * frac;
    }
}

unittest
{
    NaivePitchShiftNode np;
    np.enabled = true;
    np.configure(0.75f);
    float y = 0.0f;
    foreach (i; 0 .. 2048)
        y = np.processSample(0.5f);
    assert(y > 0.4f && y < 0.6f);
}
