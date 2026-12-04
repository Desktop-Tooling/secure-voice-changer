# Secure Voice Changer

**Secure Voice Changer** is an open-source, **irreversible real-time voice anonymizer, vocoder, and DAG DSP rack** built in **D** (`ldc2` + `tgc` + `dui` + `dew` + `vello-d`) for journalists, documentary producers, and anonymous sources.

**Why simple pitch shifting fails anonymous sources:** Many interviewers simply pitch a source's voice down 3–5 semitones and assume anonymity is protected. Linear pitch shifting preserves both the speaker's glottal excitation residual and vocal-tract formant spacing ratios, making it straightforward to invert via pitch/formant restoration.

Secure Voice Changer solves this by discarding the original glottal excitation completely and pairing the vocoder with [Audio Device Duplicator](https://github.com/Desktop-Tooling/audio-device-duplicator) (**bundled by default** in the Suite installer) so users get a working virtual audio cable out of the box.

---

## Threat Model & Multi-Stage Anonymization DAG

1. **ENF Mains-Hum Scrubber (`EnfHumScrubberNode`):** 88 Hz high-pass + narrow Q=24 notches at `50/100/150 Hz` and `60/120/180 Hz` to erase Electrical Network Frequency grid timestamps.
2. **Room Sanitizer Gate (`RoomSanitizerGateNode`):** Smooth downward expander suppressing room reverb tails and ambient acoustic fingerprints.
3. **Irreversible Vocoder Core:**
   * **Nonlinear LPC Vocoder (`LpcVocoderNode`, order 14):** Extracts smoothed all-pole vocal-tract envelopes, applies nonlinear bilinear all-pass frequency warping (`formantWarp`), **discards the original glottal residual**, and resynthesizes using a synthetic Rosenberg glottal pulse train + shaped consonant noise.
   * **20-Band Channel Vocoder (`ChannelVocoderNode`):** Log-spaced `120 Hz–7.2 kHz` envelope-only analysis/synthesis with nonlinear band remapping.
4. **Prosody Decorrelator (`ProsodyDecorrelator`):** Flattens and 2-semitone-quantizes F0 contours with slow pseudo-random drift.
5. **Broadcast Limiter (`BroadcastLimiterNode`):** Clarity presence shelf + soft-clip peak ceiling (`-0.3 dBFS`).
6. **Live Anti-Reversibility Auditor (`auditGraphSecurity`):** Scores active presets (`0–100`) and emits a live `REVERSIBLE_WARNING` banner if naive linear pitch shifting is selected (`pitch-down-demo`).

---

## Distribution: Suite (Recommended) vs. Solo

* **Suite (`SecureVoiceChanger-Suite-<version>-x64.msi`, Default):** Bundles **Audio Device Duplicator** (`audio-device-duplicator.exe`, `audio-device-duplicator-gui.exe`, `add_apo.dll`, and `driver/`) so virtual audio cable routing works immediately.
* **Solo (`SecureVoiceChanger-Solo-<version>-x64.msi`):** Standalone installer for offline interview WAV anonymization or machines that already have Audio Device Duplicator installed.

---

## Quick Start

### Library Usage (DUB)

```sdl
dependency "secure-voice-changer:dsp" version="~>0.1.0"
```

### Build & Test (LDC2)

```powershell
dub test :dsp --compiler=ldc2
dub test --compiler=ldc2
dub build --compiler=ldc2 --build=release
```

### CLI Usage

```powershell
.\bin\secure-voice-changer.exe ?
.\bin\secure-voice-changer.exe presets --json
.\bin\secure-voice-changer.exe audit --preset journalist-shield --json
.\bin\secure-voice-changer.exe audit --preset pitch-down-demo --json
.\bin\secure-voice-changer.exe process --in raw.wav --out anon.wav --preset journalist-shield
.\bin\secure-voice-changer.exe live --from "Microphone" --to "Cable Input" --preset journalist-shield
.\bin\secure-voice-changer.exe doctor
```

---

## Changelog

See [CHANGELOG.adoc](CHANGELOG.adoc).

## License

MIT — see [LICENSE](LICENSE).
