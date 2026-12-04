/// Electrical Network Frequency (ENF) mains-hum scrubber.
///
/// Strips 50 Hz / 60 Hz grid hum and their 2nd/3rd harmonics (100/120/150/180 Hz)
/// plus sub-85 Hz rumble so forensic grid-frequency matching cannot timestamp or
/// geolocate the anonymous speaker's recording.
module svc.dsp.enf_scrubber;

import svc.dsp.biquad : Biquad;

struct EnfHumScrubberNode
{
    bool enabled = true;
    float highPassHz = 88.0f;
    float notchQ = 12.0f;

    private Biquad hp1;
    private Biquad hp2;
    private Biquad n50, n100, n150;
    private Biquad n60, n120, n180;

    @safe pure nothrow @nogc:

    void configure(uint sampleRate, float hpHz = 88.0f, float q = 12.0f)
    {
        highPassHz = hpHz;
        notchQ = q;
        const double sr = sampleRate > 0 ? cast(double) sampleRate : 48_000.0;
        hp1.setHighPass(sr, highPassHz, 0.70710678);
        hp2.setHighPass(sr, highPassHz, 0.70710678);
        n50.setNotch(sr, 50.0, notchQ);
        n100.setNotch(sr, 100.0, notchQ);
        n150.setNotch(sr, 150.0, notchQ);
        n60.setNotch(sr, 60.0, notchQ);
        n120.setNotch(sr, 120.0, notchQ);
        n180.setNotch(sr, 180.0, notchQ);
    }

    void reset()
    {
        hp1.reset();
        hp2.reset();
        n50.reset(); n100.reset(); n150.reset();
        n60.reset(); n120.reset(); n180.reset();
    }

    float processSample(float x)
    {
        if (!enabled)
            return x;
        float y = hp1.processSample(x);
        y = hp2.processSample(y);
        y = n50.processSample(y);
        y = n60.processSample(y);
        y = n100.processSample(y);
        y = n120.processSample(y);
        y = n150.processSample(y);
        y = n180.processSample(y);
        return y;
    }
}

unittest
{
    import std.math : PI, sin, sqrt;
    EnfHumScrubberNode scrubber;
    scrubber.configure(48_000);

    double inEnergy = 0.0;
    double outEnergy = 0.0;
    foreach (i; 0 .. 24_000)
    {
        const float hum = 0.5f * cast(float) sin(2.0 * PI * 60.0 * cast(double) i / 48_000.0);
        const float y = scrubber.processSample(hum);
        if (i >= 14_400)
        {
            inEnergy += hum * hum;
            outEnergy += y * y;
        }
    }
    const double ratio = sqrt(outEnergy / inEnergy);
    // > 25 dB attenuation (ratio < 0.056)
    assert(ratio < 0.04);
}
