/// Room-reverb and ambient noise sanitizer gate (`@nogc nothrow`).
///
/// Suppresses low-level room impulse response tails, fan hum, and background
/// acoustic fingerprints between words before vocoder envelope extraction.
module svc.dsp.room_gate;

import std.math : exp, fabs, pow;

struct RoomSanitizerGateNode
{
    bool enabled = true;
    float thresholdDb = -42.0f;
    float floorGain = 0.02f;
    float ratio = 4.0f;

    private float env = 0.0f;
    private float gain = 1.0f;
    private float attackCoeff = 0.0f;
    private float releaseCoeff = 0.0f;

    @safe pure nothrow @nogc:

    void configure(uint sampleRate, float threshDb = -42.0f, float expRatio = 4.0f)
    {
        thresholdDb = threshDb;
        ratio = expRatio > 1.0f ? expRatio : 2.0f;
        const double sr = sampleRate > 0 ? cast(double) sampleRate : 48_000.0;
        attackCoeff = cast(float) exp(-1.0 / (0.004 * sr));  // 4 ms fast open
        releaseCoeff = cast(float) exp(-1.0 / (0.065 * sr)); // 65 ms tail suppress
        env = 0.0f;
        gain = 1.0f;
    }

    float processSample(float x)
    {
        if (!enabled)
            return x;

        const float ax = fabs(x);
        if (ax > env)
            env = attackCoeff * env + (1.0f - attackCoeff) * ax;
        else
            env = releaseCoeff * env + (1.0f - releaseCoeff) * ax;

        const float threshLin = cast(float) pow(10.0, cast(double) thresholdDb / 20.0);
        float targetGain = 1.0f;
        if (env < threshLin)
        {
            const float rel = env / (threshLin + 1e-9f);
            targetGain = cast(float) pow(cast(double) rel, cast(double) (ratio - 1.0f));
            if (targetGain < floorGain)
                targetGain = floorGain;
        }

        if (targetGain > gain)
            gain = attackCoeff * gain + (1.0f - attackCoeff) * targetGain;
        else
            gain = releaseCoeff * gain + (1.0f - releaseCoeff) * targetGain;

        return x * gain;
    }
}

unittest
{
    RoomSanitizerGateNode gate;
    gate.configure(48_000, -36.0f, 4.0f);

    // Feed quiet -60 dB room noise
    float last = 1.0f;
    foreach (i; 0 .. 9600)
        last = gate.processSample(0.001f * ((i & 1) ? 1.0f : -1.0f));
    assert(fabs(last) < 0.0002f);

    // Feed loud 0.4 speech level
    foreach (i; 0 .. 2000)
        last = gate.processSample(0.4f * ((i & 1) ? 1.0f : -1.0f));
    assert(fabs(last) > 0.35f);
}
