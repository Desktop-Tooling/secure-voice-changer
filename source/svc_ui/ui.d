/// Declarative `dui` + `dew` DAG Rack & Threat-Model UI for Secure Voice Changer.
module svc_ui.ui;

import std.format : format;

import app_essentials;
import dew;
import dew.layout;
import dui;
import dui.theme;
import dui.theme_paint;
import dui.updates_diagnostics;

import add.core;
import add.win;
import svc.dsp;
import svc_ui.model;
import svc_ui.theme;
import svc_ui.versioninfo;

struct SvcLayoutHooks
{
    NodeId threatBanner;
    NodeId[5] stageMeters;
    NodeId logWell;

    void reset() @safe nothrow
    {
        threatBanner = NodeId.init;
        foreach (ref m; stageMeters)
            m = NodeId.init;
        logWell = NodeId.init;
    }
}

struct SvcSession
{
    SvcUiModel model;
    SvcLayoutHooks hooks;
    State!int tick = State!int(0);
    State!bool updAutoCheck = State!bool(true);
    State!bool updVerboseLogs = State!bool(false);
    State!string updFeedback = State!string("");
    State!float updScrollY = State!float(0);
    bool showSettings;
    AppEssentials essentials;

    void delegate() @safe onConfigChanged;
    void delegate() @safe onToggleLive;
    void delegate() @safe onRefreshDevices;

    void bump() @safe
    {
        tick = tick.value + 1;
    }

    void ensureEssentials() @trusted
    {
        if (essentials !is null)
            return;
        BuildInfo info;
        info.appId = APP_NAME;
        info.appName = APP_DISPLAY_NAME;
        info.appVersion = APP_VERSION;
        info.toolkit = "D + dui / dew / tgc";
        info.repoSlug = "Desktop-Tooling/secure-voice-changer";
        info.issuesUrl = APP_REPO_URL ~ "/issues";
        essentials = new AppEssentials(info, false);
        auto selfPtr = &this;
        essentials.daemonStatusProvider = () @trusted {
            return format("live=%s, preset=%s, rating=%s",
                selfPtr.model.liveRunning ? "active" : "stopped",
                selfPtr.model.graph.presetId,
                securityRatingLabel(selfPtr.model.audit.rating));
        };
    }
}

void bindSvcStates(ref DuiApp app, ref SvcSession s) @trusted
{
    app.bind(s.tick);
    app.bind(s.updAutoCheck);
    app.bind(s.updVerboseLogs);
    app.bind(s.updFeedback);
    app.bind(s.updScrollY);
    s.ensureEssentials();
}

private string truncateText(string text, size_t maxChars) @safe
{
    if (text.length <= maxChars || maxChars < 4)
        return text;
    return text[0 .. maxChars - 3] ~ "...";
}

Widget buildSvcRoot(ref SvcSession s) @trusted
{
    s.hooks.reset();
    s.ensureEssentials();

    auto sPtr = &s;
    auto header = HStack(
        Spacer(),
        StyledButton(
            s.showSettings ? "Back to Rack" : "Settings",
            s.showSettings ? ButtonVariant.accent : ButtonVariant.bordered,
            () @trusted {
                sPtr.showSettings = !sPtr.showSettings;
                sPtr.bump();
            }
        ).height(28)
    ).padding(10).width(Length.percent(100)).height(50).alignItems(AlignItems.Center);
    auto bodyContent = s.showSettings ? buildSettingsView(s) : buildMainRack(s);
    auto footer = buildFooterBar(s);

    return hintSurface(
        VStack(header, bodyContent, footer)
            .width(Length.percent(100))
            .height(Length.percent(100))
            .alignItems(AlignItems.Stretch),
        SurfaceRole.window);
}

private Widget buildSettingsView(ref SvcSession s) @trusted
{
    s.ensureEssentials();
    auto snap = s.essentials.snapshot();
    if (snap.autoCheckEnabled != s.updAutoCheck.value)
        s.essentials.setAutoCheck(s.updAutoCheck.value);
    if (snap.verboseLogging != s.updVerboseLogs.value)
        s.essentials.setVerboseLogging(s.updVerboseLogs.value);

    UpdatesDiagnosticsModel m;
    m.appName = snap.appName;
    m.currentVersion = snap.currentVersion;
    m.buildId = snap.buildId;
    m.installChannel = snap.installChannel;
    m.updatePolicy = snap.updatePolicy;
    m.updateStatus = snap.updateStatus;
    m.statusMessage = snap.statusMessage;
    m.latestVersion = snap.latestVersion;
    m.managedCommand = snap.managedCommand;
    m.releaseNotesUrl = snap.releaseNotesUrl;
    m.canApply = snap.canApply;
    m.busy = snap.busy;
    m.osVersion = snap.osVersion;
    m.toolkit = snap.toolkit;
    m.daemonStatus = snap.daemonStatus;
    m.configDir = snap.configDir;
    m.dataDir = snap.dataDir;
    m.executablePath = snap.executablePath;
    m.logFilePath = snap.logFilePath;
    m.logsDir = snap.logsDir;
    m.feedbackMessage = s.updFeedback.value;

    auto sPtr = &s;
    UpdatesDiagnosticsActions acts;
    acts.onCheckForUpdates = () @trusted {
        sPtr.essentials.checkForUpdates();
        sPtr.bump();
    };
    acts.onInstallUpdate = () @trusted {
        sPtr.essentials.installUpdate();
        sPtr.bump();
    };
    acts.onOpenReleaseNotes = () @trusted {
        import std.process : browse;
        auto cur = sPtr.essentials.snapshot();
        if (cur.releaseNotesUrl.length)
            browse(cur.releaseNotesUrl);
    };
    acts.onCopyDebugInfo = () @trusted {
        const ok = sPtr.essentials.copyDebugInfo();
        sPtr.updFeedback = ok ? "Copied redacted debug information." : "Clipboard copy unavailable.";
    };
    acts.onExportDebugDump = () @trusted {
        auto p = sPtr.essentials.exportDebugDumpFile();
        sPtr.updFeedback = "Exported debug dump to " ~ p;
    };
    acts.onOpenLogFile = () @trusted { sPtr.essentials.openLogFile(); };
    acts.onOpenLogsFolder = () @trusted { sPtr.essentials.openLogsFolder(); };
    acts.onSendFeedback = () @trusted {
        import std.process : browse;
        browse(APP_REPO_URL ~ "/issues");
    };

    auto section = UpdatesDiagnosticsSection(m, acts, s.updAutoCheck, s.updVerboseLogs);
    return ScrollPanel(s.updScrollY, 540, Container(section).padding(16).width(Length.percent(100)))
        .width(Length.percent(100))
        .flexGrow(1);
}

private Widget buildFooterBar(ref SvcSession s) @trusted
{
    string left = s.model.cableStatus.virtualCablePresent
        ? "Bundled Audio Device Duplicator: Virtual Cable READY"
        : "Bundled Audio Device Duplicator: Using fallback endpoint";
    string right = s.model.statusMessage.length ? s.model.statusMessage : APP_REPO_URL;

    return hintSurface(
        HStack(
            Label(left, LabelStyle.caption).height(16),
            Spacer(),
            Label(truncateText(right, 60), LabelStyle.caption).height(16)
        ).padding(6).width(Length.percent(100)).height(28).alignItems(AlignItems.Center),
        SurfaceRole.muted);
}

private Widget buildMainRack(ref SvcSession s) @trusted
{
    auto sPtr = &s;

    // 1. Top Threat-Model & Anti-Reversibility Banner anchor
    auto bannerWell = Container().width(Length.percent(100)).height(56);
    s.hooks.threatBanner = bannerWell.id;

    // 2. Preset selector strip
    Widget[] presetBtns;
    foreach (i, ref p; s.model.presets)
    {
        const idx = i;
        const active = s.model.graph.presetId == p.presetId;
        const isWarn = p.presetId == "pitch-down-demo";
        presetBtns ~= StyledButton(
            p.presetTitle,
            active ? (isWarn ? ButtonVariant.destructive : ButtonVariant.accent) : ButtonVariant.bordered,
            () @trusted {
                sPtr.model.selectPreset(idx);
                if (sPtr.onConfigChanged !is null) sPtr.onConfigChanged();
                sPtr.bump();
            }
        ).flexGrow(1).height(32);
    }
    auto presetStrip = HStack(presetBtns).spacing(8).width(Length.percent(100)).height(34).alignItems(AlignItems.Center);

    // 3. 5-Stage Visual DAG Rack
    auto m0 = Container().width(Length.percent(100)).height(12);
    auto m1 = Container().width(Length.percent(100)).height(12);
    auto m2 = Container().width(Length.percent(100)).height(12);
    auto m3 = Container().width(Length.percent(100)).height(12);
    auto m4 = Container().width(Length.percent(100)).height(12);
    s.hooks.stageMeters[0] = m0.id;
    s.hooks.stageMeters[1] = m1.id;
    s.hooks.stageMeters[2] = m2.id;
    s.hooks.stageMeters[3] = m3.id;
    s.hooks.stageMeters[4] = m4.id;

    auto stage1 = hintSurface(
        VStack(
            Label("STAGE 1: ENF SCRUB", LabelStyle.caption).height(15),
            Label(s.model.graph.enfEnabled ? "50/60Hz Notch + 88Hz HP" : "BYPASSED (Risk!)", LabelStyle.body).height(18),
            m0,
            StyledButton(
                s.model.graph.enfEnabled ? "Active" : "Bypassed",
                s.model.graph.enfEnabled ? ButtonVariant.accent : ButtonVariant.destructive,
                () @trusted {
                    sPtr.model.graph.enfEnabled = !sPtr.model.graph.enfEnabled;
                    sPtr.model.reaudit();
                    if (sPtr.onConfigChanged !is null) sPtr.onConfigChanged();
                    sPtr.bump();
                }
            ).width(Length.percent(100)).height(28)
        ).spacing(8).padding(12).flexGrow(1).height(132).alignItems(AlignItems.Stretch),
        SurfaceRole.card, true);

    auto stage2 = hintSurface(
        VStack(
            Label("STAGE 2: ROOM GATE", LabelStyle.caption).height(15),
            Label(format("Thresh: %.0f dB", s.model.graph.roomGateThresholdDb), LabelStyle.body).height(18),
            m1,
            StyledButton(
                s.model.graph.roomGateEnabled ? "Active" : "Bypassed",
                s.model.graph.roomGateEnabled ? ButtonVariant.accent : ButtonVariant.bordered,
                () @trusted {
                    sPtr.model.graph.roomGateEnabled = !sPtr.model.graph.roomGateEnabled;
                    sPtr.model.reaudit();
                    if (sPtr.onConfigChanged !is null) sPtr.onConfigChanged();
                    sPtr.bump();
                }
            ).width(Length.percent(100)).height(28)
        ).spacing(8).padding(12).flexGrow(1).height(132).alignItems(AlignItems.Stretch),
        SurfaceRole.card, true);

    string vocLabel = "Nonlinear LPC";
    if (s.model.graph.vocoderMode == VocoderMode.channel20Band) vocLabel = "20-Band Vocoder";
    else if (s.model.graph.vocoderMode == VocoderMode.naivePitchOnly) vocLabel = "NAIVE PITCH (UNSAFE)";
    else if (s.model.graph.vocoderMode == VocoderMode.none) vocLabel = "NONE (UNSAFE)";

    auto stage3 = hintSurface(
        VStack(
            Label("STAGE 3: VOCODER CORE", LabelStyle.caption).height(15),
            Label(vocLabel, LabelStyle.headline).height(18),
            m2,
            HStack(
                StyledButton("-Warp", ButtonVariant.bordered, () @trusted {
                    sPtr.model.graph.formantWarp -= 0.04f;
                    sPtr.model.reaudit();
                    if (sPtr.onConfigChanged !is null) sPtr.onConfigChanged();
                    sPtr.bump();
                }).flexGrow(1).height(28),
                StyledButton("+Warp", ButtonVariant.bordered, () @trusted {
                    sPtr.model.graph.formantWarp += 0.04f;
                    sPtr.model.reaudit();
                    if (sPtr.onConfigChanged !is null) sPtr.onConfigChanged();
                    sPtr.bump();
                }).flexGrow(1).height(28)
            ).spacing(6).width(Length.percent(100)).height(28)
        ).spacing(8).padding(12).flexGrow(1).height(132).alignItems(AlignItems.Stretch),
        SurfaceRole.card, true);

    auto stage4 = hintSurface(
        VStack(
            Label("STAGE 4: PROSODY", LabelStyle.caption).height(15),
            Label(format("F0 %.0f Hz · Flat %.0f%%", s.model.graph.carrierBaseHz, s.model.graph.prosodyFlatten * 100.0f), LabelStyle.body).height(18),
            m3,
            HStack(
                StyledButton("-Hz", ButtonVariant.bordered, () @trusted {
                    sPtr.model.graph.carrierBaseHz -= 6.0f;
                    if (sPtr.model.graph.carrierBaseHz < 70.0f) sPtr.model.graph.carrierBaseHz = 70.0f;
                    sPtr.model.reaudit();
                    if (sPtr.onConfigChanged !is null) sPtr.onConfigChanged();
                    sPtr.bump();
                }).flexGrow(1).height(28),
                StyledButton("+Hz", ButtonVariant.bordered, () @trusted {
                    sPtr.model.graph.carrierBaseHz += 6.0f;
                    if (sPtr.model.graph.carrierBaseHz > 220.0f) sPtr.model.graph.carrierBaseHz = 220.0f;
                    sPtr.model.reaudit();
                    if (sPtr.onConfigChanged !is null) sPtr.onConfigChanged();
                    sPtr.bump();
                }).flexGrow(1).height(28)
            ).spacing(6).width(Length.percent(100)).height(28)
        ).spacing(8).padding(12).flexGrow(1).height(132).alignItems(AlignItems.Stretch),
        SurfaceRole.card, true);

    auto stage5 = hintSurface(
        VStack(
            Label("STAGE 5: LIMITER", LabelStyle.caption).height(15),
            Label(s.model.graph.limiterEnabled ? "Broadcast -0.3 dBFS" : "Bypassed", LabelStyle.body).height(18),
            m4,
            StyledButton(
                s.model.graph.limiterEnabled ? "Active" : "Bypassed",
                s.model.graph.limiterEnabled ? ButtonVariant.accent : ButtonVariant.bordered,
                () @trusted {
                    sPtr.model.graph.limiterEnabled = !sPtr.model.graph.limiterEnabled;
                    if (sPtr.onConfigChanged !is null) sPtr.onConfigChanged();
                    sPtr.bump();
                }
            ).width(Length.percent(100)).height(28)
        ).spacing(8).padding(12).flexGrow(1).height(132).alignItems(AlignItems.Stretch),
        SurfaceRole.card, true);

    auto dagRow = HStack(stage1, stage2, stage3, stage4, stage5)
        .spacing(10).width(Length.percent(100)).height(134).alignItems(AlignItems.Stretch);

    // 4. Bundled Audio Device Duplicator Routing Strip + Live Log
    const src = s.model.activeSource();
    const dst = s.model.activeTarget();
    string srcLabel = src !is null ? truncateText(src.friendlyName, 32) : "No capture mic";
    string dstLabel = dst !is null ? truncateText(dst.friendlyName, 32) : "No target device";

    auto logWell = Container().width(Length.percent(100)).flexGrow(1);
    s.hooks.logWell = logWell.id;

    auto routingCard = hintSurface(
        VStack(
            Label("BUNDLED AUDIO DEVICE DUPLICATOR — LIVE VIRTUAL CABLE ROUTING", LabelStyle.caption).height(16),
            Separator(false),
            HStack(
                Label("Mic: " ~ srcLabel, LabelStyle.body).flexGrow(1).height(20),
                Label("->  Auto-Mixdown & Resample  ->", LabelStyle.tertiary).width(220).height(20),
                Label("Out: " ~ dstLabel, LabelStyle.headline).flexGrow(1).height(20)
            ).spacing(8).width(Length.percent(100)).height(24).alignItems(AlignItems.Center),
            HStack(
                StyledButton(
                    s.model.liveRunning ? "Stop Live Voice Shield" : "Start Live Voice Shield",
                    s.model.liveRunning ? ButtonVariant.destructive : ButtonVariant.accent,
                    () @trusted {
                        if (sPtr.onToggleLive !is null) sPtr.onToggleLive();
                    }
                ).width(240).height(34),
                StyledButton("Refresh Endpoints", ButtonVariant.bordered, () @trusted {
                    if (sPtr.onRefreshDevices !is null) sPtr.onRefreshDevices();
                }).width(160).height(34),
                Spacer()
            ).spacing(10).width(Length.percent(100)).height(36).alignItems(AlignItems.Center),
            logWell
        ).spacing(8).padding(14).width(Length.percent(100)).flexGrow(1).alignItems(AlignItems.Stretch),
        SurfaceRole.card, true);

    return VStack(bannerWell, presetStrip, dagRow, routingCard)
        .spacing(10)
        .padding(14)
        .width(Length.percent(100))
        .flexGrow(1)
        .alignItems(AlignItems.Stretch);
}

void renderSvcFrame(ref DuiApp app, ref SvcSession s) @trusted
{
    if (app.needsRebuild)
        app.rebuild();

    if (app.dew.scaleSource !is null)
        app.dew.contentScale = app.dew.scaleSource.contentScale();

    layoutTree(app.dew.ui.store, app.dew.root, app.dew.width, app.dew.height);
    app.dew.list.clear();

    auto interaction = PaintInteractionState(app.dew.focused, app.hoveredNode, app.pressedNode);
    paintThemedTree(app.dew.ui.store, app.dew.root, app.dew.list, app.theme.current, app.paintHints, interaction);

    paintSvcOverlays(app.dew.ui.store, app.dew.list, s);

    app.dew.list.applyContentScale(app.dew.contentScale);
    if (app.dew.backend !is null)
        app.dew.backend.present(app.dew.list, cast(uint) app.dew.physicalWidth, cast(uint) app.dew.physicalHeight);
}

private void paintSvcOverlays(ref NodeStore store, ref DisplayList list, ref SvcSession s) @trusted
{
    const float w = store[NodeId(0)].w;

    // Header dark toolbar
    list.fillRect(0, 0, w, 50, ColorRgba.rgb(22, 24, 29));
    list.fillRect(0, 49, w, 1.5f, ColorRgba.rgb(10, 12, 16));
    const badgeCol = ratingColor(s.model.audit.rating);
    list.fillRoundedRect(18, 19, 12, 12, 6, badgeCol);
    list.textRun(40, 30, 14, true, "SECURE VOICE CHANGER", ColorRgba.rgb(244, 247, 250));
    list.textRun(245, 29, 11, false, "//  Irreversible Anonymization Rack", ColorRgba.rgb(148, 158, 170));
    if (w > 540)
        list.textRun(w - 300, 29, 11, false, "v" ~ APP_VERSION ~ "  |  D + tgc", ColorRgba.rgb(140, 150, 162));

    // Threat-Model / Anti-Reversibility Banner
    if (s.hooks.threatBanner.valid)
    {
        ref Node bn = store[s.hooks.threatBanner];
        paintRecessedWell(list, bn.x, bn.y, bn.w, bn.h, 5, ColorRgba.rgb(18, 22, 27));
        list.fillRect(bn.x + 3, bn.y + 4, 6, bn.h - 8, badgeCol);
        const title = format("%s  [Score: %u/100]",
            securityRatingLabel(s.model.audit.rating), s.model.audit.score);
        list.textRun(bn.x + 18, bn.y + 22, 12.5f, true, title, badgeCol);
        list.textRun(bn.x + 18, bn.y + 42, 11.0f, false,
            truncateText(s.model.audit.headline, 112), ColorRgba.rgb(220, 226, 232));
    }

    // Stage meters
    foreach (i, mid; s.hooks.stageMeters)
    {
        if (!mid.valid)
            continue;
        ref Node mn = store[mid];
        paintStageMeter(list, mn.x, mn.y, mn.w, mn.h, s.model.stagePeaks[i], badgeCol);
    }

    // Live audit & routing log well
    if (s.hooks.logWell.valid)
    {
        ref Node ln = store[s.hooks.logWell];
        paintRecessedWell(list, ln.x, ln.y, ln.w, ln.h, 4, ColorRgba.rgb(12, 15, 20));
        list.clipPush(ln.x + 8, ln.y + 8, ln.w - 16, ln.h - 16);
        const float lineH = 15.0f;
        const size_t maxVis = ln.h > 24 ? cast(size_t) ((ln.h - 16) / lineH) : 5;
        const size_t start = s.model.eventLogs.length > maxVis ? s.model.eventLogs.length - maxVis : 0;
        float ly = ln.y + 20.0f;
        foreach (line; s.model.eventLogs[start .. $])
        {
            list.textRun(ln.x + 10, ly, 10.5f, false, line, ColorRgba.rgb(125, 226, 178));
            ly += lineH;
        }
        list.clipPop();
    }
}

unittest
{
    SvcSession s;
    s.model.initDefaults();

    DuiApp app;
    app.theme.current = shieldStudioTokens();
    bindSvcStates(app, s);
    app.init((ref UiBuilder ui) { return buildSvcRoot(s); }, new SoftwareBackend(1160, 740));
    app.theme.current = shieldStudioTokens();
    app.dew.resize(1160, 740);
    renderSvcFrame(app, s);
    assert(app.dew.list.cmds.length > 0);
    assert(s.hooks.threatBanner.valid);
    assert(s.hooks.logWell.valid);
}
