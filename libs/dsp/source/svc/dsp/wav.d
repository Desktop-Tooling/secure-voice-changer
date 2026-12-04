/// Zero-dependency PCM 16-bit and IEEE Float 32-bit WAV reader/writer and
/// offline interview anonymization processor (`processWavFile`).
module svc.dsp.wav;

import std.bitmanip : littleEndianToNative, nativeToLittleEndian;
import std.exception : enforce;
import std.file : read, write;
import std.math : fabs, sqrt;

import svc.dsp.audit : SecurityAuditReport, auditGraphSecurity;
import svc.dsp.dag : DspGraphConfig, DspPipeline;

struct WavAudio
{
    uint sampleRate = 48_000;
    ushort channels = 1;
    ushort bitsPerSample = 32;
    bool isFloat = true;
    float[] samples; // interleaved [-1, 1]
}

struct WavProcessReport
{
    uint sampleRate;
    ushort channels;
    size_t frames;
    double durationSeconds;
    float inputPeak;
    float outputPeak;
    float outputRms;
    SecurityAuditReport securityAudit;
}

WavAudio readWavFile(string path) @safe
{
    auto bytes = cast(const(ubyte)[]) read(path);
    enforce(bytes.length >= 44, "WAV file too small");
    enforce(bytes[0 .. 4] == cast(const(ubyte)[]) "RIFF", "Missing RIFF header");
    enforce(bytes[8 .. 12] == cast(const(ubyte)[]) "WAVE", "Missing WAVE header");

    WavAudio wav;
    ushort audioFormat = 0;
    bool foundFmt = false;
    bool foundData = false;
    size_t dataOffset = 0;
    uint dataSize = 0;

    size_t pos = 12;
    while (pos + 8 <= bytes.length)
    {
        auto id = bytes[pos .. pos + 4];
        const uint chunkSize = littleEndianToNative!uint(bytes[pos + 4 .. pos + 8][0 .. 4]);
        pos += 8;
        if (pos + chunkSize > bytes.length)
            break;

        if (id == cast(const(ubyte)[]) "fmt " && chunkSize >= 16)
        {
            audioFormat = littleEndianToNative!ushort(bytes[pos .. pos + 2][0 .. 2]);
            wav.channels = littleEndianToNative!ushort(bytes[pos + 2 .. pos + 4][0 .. 2]);
            wav.sampleRate = littleEndianToNative!uint(bytes[pos + 4 .. pos + 8][0 .. 4]);
            wav.bitsPerSample = littleEndianToNative!ushort(bytes[pos + 14 .. pos + 16][0 .. 2]);
            wav.isFloat = (audioFormat == 3);
            foundFmt = true;
        }
        else if (id == cast(const(ubyte)[]) "data")
        {
            dataOffset = pos;
            dataSize = chunkSize;
            foundData = true;
            break;
        }

        pos += chunkSize + (chunkSize & 1);
    }

    enforce(foundFmt && foundData, "WAV missing fmt or data chunk");
    enforce(wav.channels >= 1 && wav.sampleRate >= 8_000, "Invalid WAV stream format");

    const bytesPerSample = wav.bitsPerSample / 8;
    enforce(bytesPerSample == 2 || bytesPerSample == 4, "Only 16-bit PCM or 32-bit float/PCM WAV supported");
    const size_t totalSamples = dataSize / bytesPerSample;
    wav.samples = new float[totalSamples];

    if (audioFormat == 1 && wav.bitsPerSample == 16)
    {
        enum float inv16 = 1.0f / 32768.0f;
        foreach (i; 0 .. totalSamples)
        {
            const s = littleEndianToNative!short(bytes[dataOffset + i * 2 .. dataOffset + i * 2 + 2][0 .. 2]);
            wav.samples[i] = cast(float) s * inv16;
        }
    }
    else if (audioFormat == 3 && wav.bitsPerSample == 32)
    {
        foreach (i; 0 .. totalSamples)
            wav.samples[i] = littleEndianToNative!float(bytes[dataOffset + i * 4 .. dataOffset + i * 4 + 4][0 .. 4]);
    }
    else
    {
        enforce(false, "Unsupported WAV encoding (expected PCM-16 or IEEE-float-32)");
    }

    return wav;
}

void writeWavFloat32(string path, const WavAudio wav) @safe
{
    const uint dataBytes = cast(uint) (wav.samples.length * 4);
    const uint riffSize = 36 + dataBytes;
    ubyte[] outBuf;
    outBuf.reserve(44 + dataBytes);

    outBuf ~= cast(const(ubyte)[]) "RIFF";
    outBuf ~= nativeToLittleEndian(riffSize);
    outBuf ~= cast(const(ubyte)[]) "WAVE";

    // fmt chunk (16 bytes, IEEE float)
    outBuf ~= cast(const(ubyte)[]) "fmt ";
    outBuf ~= nativeToLittleEndian(16u);
    outBuf ~= nativeToLittleEndian(cast(ushort) 3); // WAVE_FORMAT_IEEE_FLOAT
    outBuf ~= nativeToLittleEndian(wav.channels);
    outBuf ~= nativeToLittleEndian(wav.sampleRate);
    const uint byteRate = wav.sampleRate * wav.channels * 4;
    outBuf ~= nativeToLittleEndian(byteRate);
    const ushort blockAlign = cast(ushort) (wav.channels * 4);
    outBuf ~= nativeToLittleEndian(blockAlign);
    outBuf ~= nativeToLittleEndian(cast(ushort) 32);

    // data chunk
    outBuf ~= cast(const(ubyte)[]) "data";
    outBuf ~= nativeToLittleEndian(dataBytes);
    foreach (s; wav.samples)
        outBuf ~= nativeToLittleEndian(s);

    write(path, outBuf);
}

WavProcessReport processWavFile(string inPath, string outPath, const DspGraphConfig cfg) @trusted
{
    auto wav = readWavFile(inPath);
    const size_t frames = wav.samples.length / wav.channels;

    float inPeak = 0.0f;
    foreach (s; wav.samples)
    {
        const a = fabs(s);
        if (a > inPeak) inPeak = a;
    }

    DspPipeline pipe;
    pipe.initPipeline(wav.sampleRate, cfg);
    pipe.processInterleaved(wav.samples.ptr, frames, wav.channels);

    float outPeak = 0.0f;
    double sumSq = 0.0;
    foreach (s; wav.samples)
    {
        const a = fabs(s);
        if (a > outPeak) outPeak = a;
        sumSq += cast(double) s * cast(double) s;
    }

    writeWavFloat32(outPath, wav);

    WavProcessReport rep;
    rep.sampleRate = wav.sampleRate;
    rep.channels = wav.channels;
    rep.frames = frames;
    rep.durationSeconds = cast(double) frames / cast(double) wav.sampleRate;
    rep.inputPeak = inPeak;
    rep.outputPeak = outPeak;
    rep.outputRms = wav.samples.length ? cast(float) sqrt(sumSq / cast(double) wav.samples.length) : 0.0f;
    rep.securityAudit = auditGraphSecurity(cfg);
    return rep;
}

unittest
{
    import std.file : exists, remove, tempDir;
    import std.math : PI, sin;
    import std.path : buildPath;
    import svc.dsp.dag : findPreset;

    auto tmpIn = buildPath(tempDir(), "svc_test_in.wav");
    auto tmpOut = buildPath(tempDir(), "svc_test_out.wav");
    scope (exit)
    {
        if (exists(tmpIn)) remove(tmpIn);
        if (exists(tmpOut)) remove(tmpOut);
    }

    WavAudio src;
    src.sampleRate = 48_000;
    src.channels = 1;
    src.samples = new float[9600];
    foreach (i; 0 .. src.samples.length)
    {
        const double t = cast(double) i / 48_000.0;
        src.samples[i] = 0.4f * cast(float) (sin(2.0 * PI * 190.0 * t) + 0.3 * sin(2.0 * PI * 60.0 * t));
    }
    writeWavFloat32(tmpIn, src);

    auto rep = processWavFile(tmpIn, tmpOut, findPreset("journalist-shield"));
    assert(rep.frames == 9600);
    assert(rep.outputPeak > 0.05f && rep.outputPeak <= 0.98f);
    assert(rep.securityAudit.score >= 85);

    auto readBack = readWavFile(tmpOut);
    assert(readBack.samples.length == 9600);
}
