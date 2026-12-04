/// Broadcast presence high-shelf + fast soft-clip brickwall peak limiter (`@nogc nothrow`).
module svc.dsp.limiter;

import std.math : fabs, tanh;
import svc.dsp.biquad : Biquad;

struct BroadcastLimiterNode
{
    bool enabled = true;
    float presenceBoostDb = 2.0f;
    float ceiling = 0.96f;
    float drive = 1.25f;

    private Biquad presenceShelf;
    private float env = 0.0f;

    @safe pure nothrow @nogc:

    void configure(uint sampleRate, float boostDb = 2.0f, float ceil = 0.96f)
    {
        presenceBoostDb = boostDb;
        ceiling = ceil > 0.1f && ceil <= 0.99f ? ceil : 0.96f;
        presenceShelf.setHighShelf(sampleRate > 0 ? sampleRate : 48_000, 2800.0, boostDb, 0.7);
        env = 0.0f;
    }

    float processSample(float x)
    {
        if (!enabled)
            return x;

        float y = presenceShelf.processSample(x) * drive;
        const float ay = fabs(y);
        if (ay > env)
            env = 0.25f * env + 0.75f * ay;
        else
            env = 0.9992f * env + 0.0008f * ay;

        if (env > ceiling)
            y *= ceiling / (env + 1e-6f);

        // Smooth saturator guarantees strict [-ceiling, +ceiling] bound
        return ceiling * cast(float) tanh(cast(double) y / cast(double) ceiling);
    }
}

unittest
{
    BroadcastLimiterNode lim;
    lim.configure(48_000, 2.5f, 0.95f);
    foreach (i; 0 .. 1000)
    {
        const float outp = lim.processSample(4.0f * ((i & 1) ? 1.0f : -1.0f));
        assert(fabs(outp) <= 0.955f);
    }
}
