/// Strictly `@nogc nothrow` Direct-Form-II Transposed biquad filter with
/// denormal suppression for real-time speech DSP.
module svc.dsp.biquad;

import std.math : cos, PI, pow, sin, sqrt;

struct Biquad
{
    private double b0 = 1.0, b1 = 0.0, b2 = 0.0;
    private double a1 = 0.0, a2 = 0.0;
    private double z1 = 0.0, z2 = 0.0;

    @safe pure nothrow @nogc:

    void reset()
    {
        z1 = 0.0;
        z2 = 0.0;
    }

    float processSample(float x)
    {
        const double xd = cast(double) x;
        const double y = b0 * xd + z1;
        z1 = b1 * xd - a1 * y + z2;
        z2 = b2 * xd - a2 * y;
        // Flush denormals
        if (z1 > -1e-24 && z1 < 1e-24) z1 = 0.0;
        if (z2 > -1e-24 && z2 < 1e-24) z2 = 0.0;
        return cast(float) y;
    }

    void setHighPass(double sampleRate, double freqHz, double q = 0.70710678)
    {
        const double sr = sampleRate > 100.0 ? sampleRate : 48_000.0;
        const double f = clampFreq(freqHz, sr);
        const double w0 = 2.0 * PI * f / sr;
        const double cw = cos(w0);
        const double sw = sin(w0);
        const double alpha = sw / (2.0 * (q > 0.05 ? q : 0.70710678));
        const double a0 = 1.0 + alpha;

        b0 = ((1.0 + cw) * 0.5) / a0;
        b1 = (-(1.0 + cw)) / a0;
        b2 = ((1.0 + cw) * 0.5) / a0;
        a1 = (-2.0 * cw) / a0;
        a2 = (1.0 - alpha) / a0;
    }

    void setLowPass(double sampleRate, double freqHz, double q = 0.70710678)
    {
        const double sr = sampleRate > 100.0 ? sampleRate : 48_000.0;
        const double f = clampFreq(freqHz, sr);
        const double w0 = 2.0 * PI * f / sr;
        const double cw = cos(w0);
        const double sw = sin(w0);
        const double alpha = sw / (2.0 * (q > 0.05 ? q : 0.70710678));
        const double a0 = 1.0 + alpha;

        b0 = ((1.0 - cw) * 0.5) / a0;
        b1 = (1.0 - cw) / a0;
        b2 = ((1.0 - cw) * 0.5) / a0;
        a1 = (-2.0 * cw) / a0;
        a2 = (1.0 - alpha) / a0;
    }

    void setBandPass(double sampleRate, double freqHz, double q)
    {
        const double sr = sampleRate > 100.0 ? sampleRate : 48_000.0;
        const double f = clampFreq(freqHz, sr);
        const double w0 = 2.0 * PI * f / sr;
        const double cw = cos(w0);
        const double sw = sin(w0);
        const double alpha = sw / (2.0 * (q > 0.05 ? q : 1.0));
        const double a0 = 1.0 + alpha;

        b0 = alpha / a0;
        b1 = 0.0;
        b2 = -alpha / a0;
        a1 = (-2.0 * cw) / a0;
        a2 = (1.0 - alpha) / a0;
    }

    void setNotch(double sampleRate, double freqHz, double q = 25.0)
    {
        const double sr = sampleRate > 100.0 ? sampleRate : 48_000.0;
        const double f = clampFreq(freqHz, sr);
        const double w0 = 2.0 * PI * f / sr;
        const double cw = cos(w0);
        const double sw = sin(w0);
        const double alpha = sw / (2.0 * (q > 0.5 ? q : 25.0));
        const double a0 = 1.0 + alpha;

        b0 = 1.0 / a0;
        b1 = (-2.0 * cw) / a0;
        b2 = 1.0 / a0;
        a1 = (-2.0 * cw) / a0;
        a2 = (1.0 - alpha) / a0;
    }

    void setHighShelf(double sampleRate, double freqHz, double gainDb, double slope = 0.8)
    {
        const double sr = sampleRate > 100.0 ? sampleRate : 48_000.0;
        const double f = clampFreq(freqHz, sr);
        const double A = pow(10.0, gainDb / 40.0);
        const double w0 = 2.0 * PI * f / sr;
        const double cw = cos(w0);
        const double sw = sin(w0);
        const double alpha = (sw * 0.5) * sqrt((A + 1.0 / A) * (1.0 / slope - 1.0) + 2.0);
        const double twoSqrtAAlpha = 2.0 * sqrt(A) * alpha;
        const double a0 = (A + 1.0) - (A - 1.0) * cw + twoSqrtAAlpha;

        b0 = (A * ((A + 1.0) + (A - 1.0) * cw + twoSqrtAAlpha)) / a0;
        b1 = (-2.0 * A * ((A - 1.0) + (A + 1.0) * cw)) / a0;
        b2 = (A * ((A + 1.0) + (A - 1.0) * cw - twoSqrtAAlpha)) / a0;
        a1 = (2.0 * ((A - 1.0) - (A + 1.0) * cw)) / a0;
        a2 = ((A + 1.0) - (A - 1.0) * cw - twoSqrtAAlpha) / a0;
    }

    private static double clampFreq(double f, double sr)
    {
        if (f < 5.0) return 5.0;
        const double nyq = sr * 0.45;
        return f > nyq ? nyq : f;
    }
}

unittest
{
    Biquad notch;
    notch.setNotch(48_000.0, 60.0, 12.0);
    double peakOut = 0.0;
    foreach (i; 0 .. 24_000)
    {
        const float x = cast(float) sin(2.0 * PI * 60.0 * cast(double) i / 48_000.0);
        const float y = notch.processSample(x);
        if (i > 14_400)
        {
            const ay = y < 0.0f ? -y : y;
            if (ay > peakOut) peakOut = ay;
        }
    }
    assert(peakOut < 0.05);
}
