/// Secure Voice Changer — Irreversible real-time voice anonymizer, vocoder,
/// and DAG DSP rack bundled with Audio Device Duplicator.
module app;

import core.atomic : atomicLoad, MemoryOrder;
import core.thread : Thread;
import core.time : dur;
import std.conv : to;
import std.file : exists, thisExePath;
import std.json;
import std.path : dirName;
import std.stdio : stderr, writefln, writeln;
import std.string : strip, toLower;

import prohelp.config : InterceptConfig;
import prohelp.intercept : intercept, interceptHelp;
import tgc.gcobj;

import add.core;
import add.win;
import svc.dsp;
import svc_ui;

private immutable string embeddedHelpKdl = import("help.kdl");

version (Windows)
{
    import core.sys.windows.windows : AttachConsole, ATTACH_PARENT_PROCESS,
        GetStdHandle, GetFileType, STD_INPUT_HANDLE, STD_OUTPUT_HANDLE,
        STD_ERROR_HANDLE, FILE_TYPE_UNKNOWN;
    import core.stdc.stdio : freopen, stdout, stderrC = stderr, stdin;

    private void attachParentConsoleIfPresent() @trusted nothrow
    {
        if (AttachConsole(ATTACH_PARENT_PROCESS))
        {
            if (GetFileType(GetStdHandle(STD_OUTPUT_HANDLE)) == FILE_TYPE_UNKNOWN)
                freopen("CONOUT$", "w", stdout);
            if (GetFileType(GetStdHandle(STD_ERROR_HANDLE)) == FILE_TYPE_UNKNOWN)
                freopen("CONOUT$", "w", stderrC);
            if (GetFileType(GetStdHandle(STD_INPUT_HANDLE)) == FILE_TYPE_UNKNOWN)
                freopen("CONIN$", "r", stdin);
        }
    }
}

private void cliLiveHook(float* samples, size_t frames, ushort channels, uint sampleRate, void* userData) @nogc nothrow
{
    if (userData is null)
        return;
    auto pipe = cast(DspPipeline*) userData;
    pipe.processInterleaved(samples, frames, channels);
}

int main(string[] args)
{
    version (SvcWindowed)
    {
        if (args.length < 2)
        {
            runWindowedApp();
            return 0;
        }
        version (Windows)
            attachParentConsoleIfPresent();
    }

    auto helpCfg = InterceptConfig.fromContent(embeddedHelpKdl, "help.kdl");
    if (args.length < 2)
    {
        intercept([args[0], "-help"], helpCfg);
        return 0;
    }
    auto helpResult = interceptHelp(args, helpCfg);
    if (helpResult.consumed)
        return helpResult.exitCode;

    string cmd = args[1].strip().toLower();
    string[] rest = args.length > 2 ? args[2 .. $] : [];

    try
    {
        switch (cmd)
        {
            case "--version":
            case "version":
                writeln(appVersionLine());
                return 0;
            case "--headless":
            case "headless":
                runHeadlessSmoke();
                return 0;
            case "presets":
                return runPresetsCommand(rest);
            case "audit":
                return runAuditCommand(rest);
            case "process":
                return runProcessCommand(rest);
            case "live":
                return runLiveCommand(rest);
            case "doctor":
                return runDoctorCommand(rest);
            default:
                stderr.writefln("Unknown command '%s'. Run `%s ?` for usage.", cmd, APP_NAME);
                return 2;
        }
    }
    catch (Exception e)
    {
        stderr.writefln("%s error: %s", APP_NAME, e.msg);
        return 1;
    }
}

private JSONValue auditToJson(const SecurityAuditReport rep) @safe
{
    JSONValue[] flagArr;
    foreach (f; rep.flags)
        flagArr ~= JSONValue(cast(string) f);
    JSONValue[] findArr;
    foreach (f; rep.findings)
        findArr ~= JSONValue(f);
    JSONValue[] remArr;
    foreach (r; rep.remediations)
        remArr ~= JSONValue(r);

    JSONValue j = JSONValue.emptyObject;
    j["presetId"] = rep.presetId;
    j["rating"] = securityRatingLabel(rep.rating);
    j["score"] = rep.score;
    j["headline"] = rep.headline;
    j["flags"] = JSONValue(flagArr);
    j["findings"] = JSONValue(findArr);
    j["remediations"] = JSONValue(remArr);
    return j;
}

private int runPresetsCommand(string[] args)
{
    bool asJson = false;
    foreach (a; args)
        if (a == "--json")
            asJson = true;

    auto list = builtinPresets();
    if (asJson)
    {
        JSONValue[] arr;
        foreach (ref p; list)
        {
            auto rep = auditGraphSecurity(p);
            JSONValue item = JSONValue.emptyObject;
            item["id"] = p.presetId;
            item["title"] = p.presetTitle;
            item["description"] = p.description;
            item["rating"] = securityRatingLabel(rep.rating);
            item["score"] = rep.score;
            arr ~= item;
        }
        JSONValue root = JSONValue.emptyObject;
        root["presets"] = JSONValue(arr);
        writeln(root.toPrettyString());
        return 0;
    }

    writeln("Available Anonymization Presets:");
    foreach (ref p; list)
    {
        auto rep = auditGraphSecurity(p);
        writefln("  %-20s | %-20s (%u/100) | %s",
            p.presetId, securityRatingLabel(rep.rating), rep.score, p.presetTitle);
    }
    return 0;
}

private int runAuditCommand(string[] args)
{
    string presetName = "journalist-shield";
    bool asJson = false;
    for (size_t i = 0; i < args.length; i++)
    {
        if (args[i] == "--preset" && i + 1 < args.length)
            presetName = args[++i];
        else if (args[i] == "--json")
            asJson = true;
    }

    auto cfg = findPreset(presetName);
    auto rep = auditGraphSecurity(cfg);
    if (asJson)
    {
        writeln(auditToJson(rep).toPrettyString());
        return 0;
    }

    writefln("Preset : %s (%s)", cfg.presetTitle, cfg.presetId);
    writefln("Rating : %s (%u/100)", securityRatingLabel(rep.rating), rep.score);
    writefln("Summary: %s", rep.headline);
    foreach (f; rep.findings)
        writeln("  + ", f);
    foreach (r; rep.remediations)
        writeln("  ! Remediation: ", r);
    return 0;
}

private int runProcessCommand(string[] args)
{
    string inPath, outPath, presetName = "journalist-shield";
    bool asJson = false;
    for (size_t i = 0; i < args.length; i++)
    {
        if (args[i] == "--in" && i + 1 < args.length)
            inPath = args[++i];
        else if (args[i] == "--out" && i + 1 < args.length)
            outPath = args[++i];
        else if (args[i] == "--preset" && i + 1 < args.length)
            presetName = args[++i];
        else if (args[i] == "--json")
            asJson = true;
    }

    if (!inPath.length || !outPath.length)
    {
        stderr.writeln("Missing --in <input.wav> and --out <output.wav>.");
        return 2;
    }
    if (!exists(inPath))
    {
        stderr.writefln("Input WAV not found: %s", inPath);
        return 1;
    }

    auto cfg = findPreset(presetName);
    auto rep = processWavFile(inPath, outPath, cfg);
    if (asJson)
    {
        JSONValue j = JSONValue.emptyObject;
        j["input"] = inPath;
        j["output"] = outPath;
        j["sampleRate"] = rep.sampleRate;
        j["channels"] = rep.channels;
        j["frames"] = rep.frames;
        j["durationSeconds"] = rep.durationSeconds;
        j["inputPeak"] = rep.inputPeak;
        j["outputPeak"] = rep.outputPeak;
        j["outputRms"] = rep.outputRms;
        j["audit"] = auditToJson(rep.securityAudit);
        writeln(j.toPrettyString());
        return 0;
    }

    writefln("Anonymized %s -> %s (%.2fs, %u Hz, rating=%s %u/100)",
        inPath, outPath, rep.durationSeconds, rep.sampleRate,
        securityRatingLabel(rep.securityAudit.rating), rep.securityAudit.score);
    return 0;
}

private int runLiveCommand(string[] args)
{
    string fromQ;
    string toQ = "Audio Device Duplicator";
    string presetName = "journalist-shield";
    uint seconds = 0;

    for (size_t i = 0; i < args.length; i++)
    {
        if (args[i] == "--from" && i + 1 < args.length)
            fromQ = args[++i];
        else if (args[i] == "--to" && i + 1 < args.length)
            toQ = args[++i];
        else if (args[i] == "--preset" && i + 1 < args.length)
            presetName = args[++i];
        else if (args[i] == "--seconds" && i + 1 < args.length)
            seconds = args[++i].to!uint;
    }

    auto devs = enumerateAudioDevices();
    ptrdiff_t srcIdx = fromQ.length ? findDeviceByQuery(devs, fromQ, EndpointFlow.capture, true) : -1;
    ptrdiff_t dstIdx = findDeviceByQuery(devs, toQ, EndpointFlow.render, true);
    if (srcIdx < 0 || dstIdx < 0)
    {
        stderr.writeln("Could not match --from and --to audio endpoints.");
        return 2;
    }

    const src = devs[srcIdx];
    const dst = devs[dstIdx];
    auto cfg = findPreset(presetName);
    auto rep = auditGraphSecurity(cfg);
    writefln("Live Shield [%s | %s %u/100]: %s -> %s",
        cfg.presetTitle, securityRatingLabel(rep.rating), rep.score,
        src.friendlyName, dst.friendlyName);

    DspPipeline pipe;
    const sr = dst.activeFormat.isValid() ? dst.activeFormat.sampleRate : 48_000;
    pipe.initPipeline(sr, cfg);

    auto session = new WasapiDuplicatorSession();
    if (!session.start(src.endpointId, dst.endpointId, MixdownMode.autoMatch, 1.0f,
            &cliLiveHook, cast(void*) &pipe))
    {
        stderr.writefln("Live bridge start failed: %s", session.telemetry.errorMessage);
        return 1;
    }
    scope (exit)
        session.stop();

    uint ticks = 0;
    while (seconds == 0 || ticks < seconds * 2)
    {
        Thread.sleep(dur!"msecs"(500));
        if (atomicLoad!(MemoryOrder.acq)(session.telemetry.failed))
        {
            stderr.writefln("Live bridge failed: %s", session.telemetry.errorMessage);
            return 1;
        }
        ticks++;
    }
    return 0;
}

private int runDoctorCommand(string[] args)
{
    bool asJson = false;
    foreach (a; args)
        if (a == "--json")
            asJson = true;

    auto devs = enumerateAudioDevices();
    auto cable = probeVirtualCableEnvironment(dirName(thisExePath()));
    auto defaultAudit = auditGraphSecurity(findPreset("journalist-shield"));

    if (asJson)
    {
        JSONValue j = JSONValue.emptyObject;
        j["app"] = APP_NAME;
        j["version"] = APP_VERSION;
        j["endpointCount"] = devs.length;
        j["virtualCablePresent"] = cable.virtualCablePresent;
        j["apoDllPresent"] = cable.apoDllPresent;
        j["guidance"] = cable.guidance;
        j["defaultPresetScore"] = defaultAudit.score;
        writeln(j.toPrettyString());
        return 0;
    }

    writeln(appVersionLine(), " — Doctor Report");
    writeln("  Endpoints detected   : ", devs.length);
    writeln("  Bundled Virtual Cable: ", cable.virtualCablePresent ? "ready" : "not detected");
    writeln("  Default Shield Audit : ", securityRatingLabel(defaultAudit.rating), " (", defaultAudit.score, "/100)");
    writeln("  Guidance             : ", cable.guidance);
    return 0;
}
