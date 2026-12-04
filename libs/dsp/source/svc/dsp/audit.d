/// Anti-reversibility and biometric leakage auditor (`auditGraphSecurity`).
///
/// Prevents journalists and interviewers from accidentally relying on a
/// reversible linear pitch shift by explicitly scoring glottal-residual erasure,
/// nonlinear vocal-tract warping, ENF mains-hum removal, prosody flattening,
/// and room-tail gating.
module svc.dsp.audit;

import std.math : fabs;
import svc.dsp.dag : DspGraphConfig, VocoderMode, findPreset;

enum SecurityRating : ubyte
{
    irreversible = 0,
    partiallyReversible = 1,
    reversibleWarning = 2,
}

enum BiometricLeakageFlag : string
{
    linearPitchOnly = "LinearPitchOnly",
    originalGlottalExcitationPresent = "OriginalGlottalExcitationPresent",
    linearFormantsUnwarped = "LinearFormantsUnwarped",
    enfMainsHumUnscrubbed = "EnfMainsHumUnscrubbed",
    prosodyContourPreserved = "ProsodyContourPreserved",
    roomReverbTailUnchecked = "RoomReverbTailUnchecked",
}

struct SecurityAuditReport
{
    string presetId;
    SecurityRating rating;
    uint score; // 0..100
    BiometricLeakageFlag[] flags;
    string headline;
    string[] findings;
    string[] remediations;
}

string securityRatingLabel(SecurityRating r) @safe pure nothrow @nogc
{
    final switch (r)
    {
        case SecurityRating.irreversible:        return "IRREVERSIBLE";
        case SecurityRating.partiallyReversible: return "PARTIALLY_REVERSIBLE";
        case SecurityRating.reversibleWarning:   return "REVERSIBLE_WARNING";
    }
}

/// Audit a `DspGraphConfig` for forensic reversibility & biometric leakage.
SecurityAuditReport auditGraphSecurity(const DspGraphConfig cfg) @safe pure
{
    SecurityAuditReport rep;
    rep.presetId = cfg.presetId;

    int score = 0;

    final switch (cfg.vocoderMode)
    {
        case VocoderMode.nonlinearLpc:
            score += 45;
            rep.findings ~= "Nonlinear LPC vocoder discards original glottal excitation residual completely.";
            if (fabs(cfg.formantWarp) >= 0.10f)
            {
                score += 15;
                rep.findings ~= "Bilinear all-pass formant warp is active (defeats linear formant grid-search).";
            }
            else
            {
                rep.flags ~= BiometricLeakageFlag.linearFormantsUnwarped;
                rep.remediations ~= "Increase |formantWarp| >= 0.12 to break linear formant spacing ratios.";
            }
            break;

        case VocoderMode.channel20Band:
            score += 55;
            rep.findings ~= "20-band channel vocoder discards phase & glottal excitation, keeping coarse spectral envelopes only.";
            if (fabs(cfg.formantWarp) < 0.08f)
            {
                rep.flags ~= BiometricLeakageFlag.linearFormantsUnwarped;
                rep.remediations ~= "Enable nonlinear band remapping (|formantWarp| >= 0.10).";
            }
            else
            {
                score += 10;
            }
            break;

        case VocoderMode.naivePitchOnly:
            rep.flags ~= BiometricLeakageFlag.linearPitchOnly;
            rep.flags ~= BiometricLeakageFlag.originalGlottalExcitationPresent;
            rep.findings ~= "WARNING: Naive delay-line pitch shifting preserves original vocal-tract ratios and glottal pulses — trivially invertible by pitch/formant restoration.";
            rep.remediations ~= "Switch vocoderMode to Nonlinear LPC or 20-Band Channel Vocoder.";
            break;

        case VocoderMode.none:
            rep.flags ~= BiometricLeakageFlag.originalGlottalExcitationPresent;
            rep.findings ~= "WARNING: No vocoder active; raw voice biometrics pass through.";
            rep.remediations ~= "Enable Nonlinear LPC or 20-Band Channel Vocoder.";
            break;
    }

    if (cfg.enfEnabled)
    {
        score += 15;
        rep.findings ~= "ENF mains-hum scrubber removes 50/60 Hz grid frequency and harmonics.";
    }
    else
    {
        rep.flags ~= BiometricLeakageFlag.enfMainsHumUnscrubbed;
        rep.remediations ~= "Enable ENF Scrubber to strip 50/60 Hz power-grid forensic timestamps.";
    }

    if (cfg.roomGateEnabled)
    {
        score += 10;
        rep.findings ~= "Room-sanitizer gate suppresses ambient room impulse response tails.";
    }
    else
    {
        rep.flags ~= BiometricLeakageFlag.roomReverbTailUnchecked;
        rep.remediations ~= "Enable Room Gate to mask room-geometry reverb fingerprints.";
    }

    if (cfg.prosodyFlatten >= 0.60f && (cfg.vocoderMode == VocoderMode.nonlinearLpc || cfg.vocoderMode == VocoderMode.channel20Band))
    {
        score += 15;
        rep.findings ~= "Prosody decorrelator flattens/quantizes F0 contour and injects synthetic drift.";
    }
    else
    {
        rep.flags ~= BiometricLeakageFlag.prosodyContourPreserved;
        rep.remediations ~= "Set prosodyFlatten >= 0.65 to decorrelate speaker pitch inflection.";
    }

    if (score < 0) score = 0;
    if (score > 100) score = 100;
    rep.score = cast(uint) score;

    if (cfg.vocoderMode == VocoderMode.naivePitchOnly || cfg.vocoderMode == VocoderMode.none || rep.score < 55)
    {
        rep.rating = SecurityRating.reversibleWarning;
        rep.headline = "INSECURE: Voice transform is reversible or leaks biometric glottal/pitch cues.";
    }
    else if (rep.score < 80 || rep.flags.length > 0)
    {
        rep.rating = SecurityRating.partiallyReversible;
        rep.headline = "CAUTION: Core vocoder active, but secondary forensic leakage flags remain.";
    }
    else
    {
        rep.rating = SecurityRating.irreversible;
        rep.headline = "PROTECTED: Original glottal excitation discarded; ENF, room tail, and prosody scrubbed.";
    }

    return rep;
}

unittest
{
    auto shieldRep = auditGraphSecurity(findPreset("journalist-shield"));
    assert(shieldRep.rating == SecurityRating.irreversible);
    assert(shieldRep.score >= 85);
    assert(shieldRep.flags.length == 0);

    auto hardRep = auditGraphSecurity(findPreset("whistleblower-hard"));
    assert(hardRep.rating == SecurityRating.irreversible);
    assert(hardRep.score >= 90);

    auto demoRep = auditGraphSecurity(findPreset("pitch-down-demo"));
    assert(demoRep.rating == SecurityRating.reversibleWarning);
    assert(demoRep.score < 55);
    assert(demoRep.flags.length >= 2);
}
