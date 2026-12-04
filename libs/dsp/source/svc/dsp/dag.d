/// Composable DSP DAG graph, lock-free atomic snapshot swap, and built-in
/// anonymization presets.
module svc.dsp.dag;

import core.atomic : atomicLoad, atomicStore, MemoryOrder;
import std.math : fabs, sqrt;

import svc.dsp.channel_vocoder : ChannelVocoderNode;
import svc.dsp.enf_scrubber : EnfHumScrubberNode;
import svc.dsp.limiter : BroadcastLimiterNode;
import svc.dsp.lpc_vocoder : LpcVocoderNode;
import svc.dsp.naive_pitch : NaivePitchShiftNode;
import svc.dsp.room_gate : RoomSanitizerGateNode;

enum VocoderMode : ubyte
{
    none = 0,
    nonlinearLpc = 1,
    channel20Band = 2,
    naivePitchOnly = 3, // Intentionally reversible for educational warning demo
}

/// Declarative configuration of the 5-stage anonymization DAG.
struct DspGraphConfig
{
    string presetId = "journalist-shield";
    string presetTitle = "Journalist Shield (Irreversible LPC)";
    string description = "Strips 50/60 Hz ENF hum, gates room tails, discards glottal residual via nonlinear bilinear-warped LPC resynthesis + prosody decorrelation, and limits broadcast peaks.";

    // Stage 1: ENF mains hum scrubber
    bool enfEnabled = true;
    float enfHighPassHz = 88.0f;

    // Stage 2: Room reverb & ambient noise gate
    bool roomGateEnabled = true;
    float roomGateThresholdDb = -42.0f;

    // Stage 3 & 4: Vocoder core + prosody decorrelator
    VocoderMode vocoderMode = VocoderMode.nonlinearLpc;
    float carrierBaseHz = 112.0f;
    float formantWarp = 0.22f;
    float prosodyFlatten = 0.82f;
    float naivePitchRatio = 0.78f;

    // Stage 5: Broadcast clarity & peak limiter
    bool limiterEnabled = true;
    float presenceBoostDb = 2.0f;
}

/// Built-in presets shipped with Secure Voice Changer.
DspGraphConfig[] builtinPresets() @safe pure
{
    DspGraphConfig shield;
    shield.presetId = "journalist-shield";
    shield.presetTitle = "Journalist Shield";
    shield.description = "Recommended for anonymous sources: ENF scrub + room gate + nonlinear warped LPC vocoder (no original glottal residual) + prosody decorrelator.";
    shield.vocoderMode = VocoderMode.nonlinearLpc;
    shield.carrierBaseHz = 112.0f;
    shield.formantWarp = 0.22f;
    shield.prosodyFlatten = 0.82f;

    DspGraphConfig hard;
    hard.presetId = "whistleblower-hard";
    hard.presetTitle = "Whistleblower Hard";
    hard.description = "Maximum biometric erasure: aggressive room gate + 20-band log channel vocoder with synthetic carrier + nonlinear band remapping.";
    hard.roomGateThresholdDb = -36.0f;
    hard.vocoderMode = VocoderMode.channel20Band;
    hard.carrierBaseHz = 104.0f;
    hard.formantWarp = -0.22f;
    hard.prosodyFlatten = 0.90f;

    DspGraphConfig studio;
    studio.presetId = "studio-anon";
    studio.presetTitle = "Studio Anon (Clear Broadcast)";
    studio.description = "High-intelligibility broadcast anonymization for long-form documentary interviews.";
    studio.roomGateThresholdDb = -45.0f;
    studio.vocoderMode = VocoderMode.nonlinearLpc;
    studio.carrierBaseHz = 124.0f;
    studio.formantWarp = -0.16f;
    studio.prosodyFlatten = 0.75f;
    studio.presenceBoostDb = 3.0f;

    DspGraphConfig insecureDemo;
    insecureDemo.presetId = "pitch-down-demo";
    insecureDemo.presetTitle = "Pitch-Down Demo (Insecure!)";
    insecureDemo.description = "Educational anti-example: naive linear pitch shift WITHOUT vocoding. Triggers live reversibility alert to show why pitch-down fails.";
    insecureDemo.enfEnabled = false;
    insecureDemo.roomGateEnabled = false;
    insecureDemo.vocoderMode = VocoderMode.naivePitchOnly;
    insecureDemo.naivePitchRatio = 0.78f;
    insecureDemo.prosodyFlatten = 0.0f;

    return [shield, hard, studio, insecureDemo];
}

DspGraphConfig findPreset(string idOrName) @safe pure
{
    foreach (p; builtinPresets())
    {
        if (p.presetId == idOrName)
            return p;
    }
    return builtinPresets()[0];
}

/// Per-stage telemetry read atomically by the UI.
struct StageTelemetry
{
    shared float[5] stagePeaks = 0.0f;
}

/// Real-time `@nogc nothrow` DSP pipeline executing an active `DspGraphConfig`
/// with lock-free atomic config swaps from the UI/control plane.
struct DspPipeline
{
    private DspGraphConfig activeCfg;
    private uint sampleRate = 48_000;

    private EnfHumScrubberNode enf;
    private RoomSanitizerGateNode gate;
    private LpcVocoderNode lpc;
    private ChannelVocoderNode chanVoc;
    private NaivePitchShiftNode naivePitch;
    private BroadcastLimiterNode limiter;

    // Interleaved multi-channel processing operates on mono speech sum -> broadcast to all output channels
    private shared size_t pendingConfigAddr = 0;
    StageTelemetry telemetry;

    void initPipeline(uint sr, DspGraphConfig cfg) @trusted nothrow @nogc
    {
        sampleRate = sr > 8_000 ? sr : 48_000;
        applyConfigImmediate(cfg);
    }

    /// Control-plane thread calls this after allocating `cfgCopy` in a stable region/heap.
    void publishConfigSwap(const(DspGraphConfig)* cfgCopy) @trusted nothrow @nogc
    {
        atomicStore!(MemoryOrder.rel)(pendingConfigAddr, cast(size_t) cfgCopy);
    }

    void applyConfigImmediate(DspGraphConfig cfg) @safe pure nothrow @nogc
    {
        activeCfg = cfg;
        enf.enabled = cfg.enfEnabled;
        enf.configure(sampleRate, cfg.enfHighPassHz, 24.0f);

        gate.enabled = cfg.roomGateEnabled;
        gate.configure(sampleRate, cfg.roomGateThresholdDb, 4.0f);

        lpc.enabled = (cfg.vocoderMode == VocoderMode.nonlinearLpc);
        lpc.configure(sampleRate, cfg.carrierBaseHz, cfg.formantWarp, cfg.prosodyFlatten);

        chanVoc.enabled = (cfg.vocoderMode == VocoderMode.channel20Band);
        chanVoc.configure(sampleRate, cfg.carrierBaseHz, cfg.formantWarp, 0.16f);

        naivePitch.enabled = (cfg.vocoderMode == VocoderMode.naivePitchOnly);
        naivePitch.configure(cfg.naivePitchRatio);

        limiter.enabled = cfg.limiterEnabled;
        limiter.configure(sampleRate, cfg.presenceBoostDb, 0.96f);
    }

    /// Strictly `@nogc nothrow` interleaved audio processing hook.
    void processInterleaved(float* samples, size_t frames, ushort channels) @trusted nothrow @nogc
    {
        if (samples is null || frames == 0 || channels == 0)
            return;

        const nextAddr = atomicLoad!(MemoryOrder.acq)(pendingConfigAddr);
        if (nextAddr != 0)
        {
            auto nextCfg = cast(const(DspGraphConfig)*) nextAddr;
            applyConfigImmediate(*nextCfg);
            atomicStore!(MemoryOrder.rel)(pendingConfigAddr, cast(size_t) 0);
        }

        float p0 = 0, p1 = 0, p2 = 0, p3 = 0, p4 = 0;

        foreach (f; 0 .. frames)
        {
            const size_t base = f * channels;
            // Fold interleaved channels to mono analysis stream
            float x = samples[base];
            if (channels > 1)
                x = 0.5f * (x + samples[base + 1]);

            const float s1 = enf.processSample(x);
            const float s2 = gate.processSample(s1);

            float s3 = s2;
            if (activeCfg.vocoderMode == VocoderMode.nonlinearLpc)
                s3 = lpc.processSample(s2);
            else if (activeCfg.vocoderMode == VocoderMode.channel20Band)
                s3 = chanVoc.processSample(s2);
            else if (activeCfg.vocoderMode == VocoderMode.naivePitchOnly)
                s3 = naivePitch.processSample(s2);

            const float s4 = limiter.processSample(s3);

            foreach (c; 0 .. channels)
                samples[base + c] = s4;

            const float a0 = fabs(x);  if (a0 > p0) p0 = a0;
            const float a1 = fabs(s1); if (a1 > p1) p1 = a1;
            const float a2 = fabs(s2); if (a2 > p2) p2 = a2;
            const float a3 = fabs(s3); if (a3 > p3) p3 = a3;
            const float a4 = fabs(s4); if (a4 > p4) p4 = a4;
        }

        atomicStore!(MemoryOrder.rel)(telemetry.stagePeaks[0], p0);
        atomicStore!(MemoryOrder.rel)(telemetry.stagePeaks[1], p1);
        atomicStore!(MemoryOrder.rel)(telemetry.stagePeaks[2], p2);
        atomicStore!(MemoryOrder.rel)(telemetry.stagePeaks[3], p3);
        atomicStore!(MemoryOrder.rel)(telemetry.stagePeaks[4], p4);
    }
}

unittest
{
    import std.math : PI, sin;
    DspPipeline pipe;
    pipe.initPipeline(48_000, findPreset("journalist-shield"));

    float[9600] stereo = 0.0f;
    foreach (f; 0 .. 4800)
    {
        const double t = cast(double) f / 48_000.0;
        const float v = 0.35f * cast(float) (sin(2.0 * PI * 180.0 * t) + 0.5 * sin(2.0 * PI * 620.0 * t));
        stereo[f * 2] = v;
        stereo[f * 2 + 1] = v;
    }
    pipe.processInterleaved(stereo.ptr, 4800, 2);
    assert(atomicLoad!(MemoryOrder.acq)(pipe.telemetry.stagePeaks[4]) > 0.05f);
}
