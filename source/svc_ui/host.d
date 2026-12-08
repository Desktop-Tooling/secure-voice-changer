/// Headless (CI/smoke) and GPU windowed (GLFW + Vello) host for Secure Voice Changer.
module svc_ui.host;

import core.atomic : atomicLoad, MemoryOrder;
import std.stdio : stderr, writeln;

import dew;
import dui;
import tgc.region : Region;

import add.core;
import add.win;
import svc.dsp;
import svc_ui.model;
import svc_ui.theme;
import svc_ui.ui;
import svc_ui.versioninfo;

private void svcAudioHook(float* samples, size_t frames, ushort channels, uint sampleRate, void* userData) @nogc nothrow
{
    if (userData is null)
        return;
    auto pipe = cast(DspPipeline*) userData;
    pipe.processInterleaved(samples, frames, channels);
}

void runHeadlessSmoke() @trusted
{
    writeln(appVersionLine());
    SvcSession s;
    s.model.initDefaults();

    DuiApp app;
    app.theme.current = shieldStudioTokens();
    bindSvcStates(app, s);
    app.init((ref UiBuilder ui) { return buildSvcRoot(s); }, new SoftwareBackend(1160, 740));
    app.theme.current = shieldStudioTokens();
    app.dew.resize(1160, 740);
    renderSvcFrame(app, s);
    writeln("headless OK; preset=", s.model.graph.presetId,
        " rating=", securityRatingLabel(s.model.audit.rating),
        " cmds=", app.dew.list.cmds.length);
}

version (SvcWindowed)
{
    import glfw3.api;

    version (Windows)
    {
        import core.sys.windows.windows;
        extern (C) HWND glfwGetWin32Window(GLFWwindow* window);
    }

    private bool attachVelloBackend(VelloRenderBackend gpu, GLFWwindow* window, uint w, uint h) @trusted
    {
        version (Windows)
        {
            HWND hwnd = glfwGetWin32Window(window);
            HINSTANCE hinstance = GetModuleHandleA(null);
            gpu.attach(cast(void*) hwnd, cast(void*) hinstance, w, h);
            return gpu.attached;
        }
        else
        {
            return false;
        }
    }

    void runWindowedApp() @trusted
    {
        if (!glfwInit())
        {
            stderr.writeln("glfwInit failed");
            return;
        }
        scope (exit)
            glfwTerminate();

        glfwWindowHint(GLFW_CLIENT_API, GLFW_NO_API);
        enum int winW = 1180;
        enum int winH = 740;
        auto window = glfwCreateWindow(winW, winH, "Secure Voice Changer", null, null);
        if (window is null)
        {
            stderr.writeln("glfwCreateWindow failed");
            return;
        }
        scope (exit)
            glfwDestroyWindow(window);

        auto gpu = new VelloRenderBackend();
        if (!attachVelloBackend(gpu, window, winW, winH))
        {
            stderr.writeln("Vello GPU surface attach failed on this platform.");
            return;
        }
        scope (exit)
            gpu.shutdown();

        auto swapRegion = Region.create();
        swapRegion.attach();

        auto bridge = new WasapiDuplicatorSession();
        scope (exit)
            bridge.stop();

        DspPipeline pipeline;
        SvcSession session;
        session.model.initDefaults();
        pipeline.initPipeline(48_000, session.model.graph);

        auto sPtr = &session;
        auto pPtr = &pipeline;

        session.onConfigChanged = () @trusted {
            auto sc = swapRegion.enter();
            auto cfgCopy = new DspGraphConfig;
            *cfgCopy = sPtr.model.graph;
            pPtr.publishConfigSwap(cfgCopy);
        };

        session.onRefreshDevices = () @trusted {
            sPtr.model.loadDevices(enumerateAudioDevices());
            sPtr.model.cableStatus = probeVirtualCableEnvironment();
            sPtr.model.appendLog("[svc] Refreshed endpoints.");
            sPtr.bump();
        };

        session.onToggleLive = () @trusted {
            if (bridge.isRunning())
            {
                bridge.stop();
                sPtr.model.liveRunning = false;
                sPtr.model.statusMessage = "Live voice shield stopped";
                sPtr.model.appendLog("[live] Stopped.");
            }
            else
            {
                const src = sPtr.model.activeSource();
                const dst = sPtr.model.activeTarget();
                if (src is null || dst is null)
                {
                    sPtr.model.appendLog("[live] Select both microphone and target device.");
                }
                else
                {
                    const targetSr = dst.activeFormat.isValid() ? dst.activeFormat.sampleRate : 48_000;
                    pPtr.initPipeline(targetSr, sPtr.model.graph);
                    if (bridge.start(src.endpointId, dst.endpointId, MixdownMode.autoMatch, 1.0f,
                            &svcAudioHook, cast(void*) pPtr))
                    {
                        sPtr.model.liveRunning = true;
                        sPtr.model.statusMessage = "Protecting -> " ~ dst.friendlyName;
                        sPtr.model.appendLog("[live] Active: " ~ src.friendlyName ~ " -> " ~ dst.friendlyName);
                    }
                    else
                    {
                        sPtr.model.appendLog("[live] Failed: " ~ bridge.telemetry.errorMessage);
                    }
                }
            }
            sPtr.bump();
        };

        DuiApp app;
        app.theme.current = shieldStudioTokens();
        bindSvcStates(app, session);
        session.essentials.onBeforeApplyUpdate = () @trusted {
            bridge.stop();
        };
        session.essentials.onRequestQuit = () @trusted {
            glfwSetWindowShouldClose(window, 1);
        };
        app.init((ref UiBuilder ui) { return buildSvcRoot(session); }, gpu);
        app.theme.current = shieldStudioTokens();

        extern (C) void scaleThunk(void* win, float* sx, float* sy) nothrow @nogc
        {
            glfwGetWindowContentScale(cast(GLFWwindow*) win, sx, sy);
        }

        {
            int fbW, fbH;
            glfwGetFramebufferSize(window, &fbW, &fbH);
            auto scale = contentScaleFromGlfw(cast(void*) window, cast(GlfwContentScaleFn) &scaleThunk);
            app.dew.syncFromFramebuffer(fbW, fbH, scale);
        }
        renderSvcFrame(app, session);

        bool mouseWasDown;
        double lastMx = -1, lastMy = -1;
        while (!glfwWindowShouldClose(window))
        {
            glfwWaitEventsTimeout(0.033);

            if (bridge.isRunning())
            {
                foreach (i; 0 .. 5)
                    session.model.stagePeaks[i] = atomicLoad!(MemoryOrder.acq)(pipeline.telemetry.stagePeaks[i]);
                session.model.framesProcessed = atomicLoad!(MemoryOrder.acq)(bridge.telemetry.framesProcessed);
                app.requestRebuild();
            }

            int fbW, fbH;
            glfwGetFramebufferSize(window, &fbW, &fbH);
            if (fbW <= 0 || fbH <= 0)
                continue;
            float sx, sy;
            glfwGetWindowContentScale(window, &sx, &sy);
            app.dew.syncFromFramebuffer(fbW, fbH, ScaleFactor(sx, sy));

            double mx, my;
            glfwGetCursorPos(window, &mx, &my);
            const down = glfwGetMouseButton(window, GLFW_MOUSE_BUTTON_LEFT) == GLFW_PRESS;
            if (down != mouseWasDown || mx != lastMx || my != lastMy)
            {
                PointerEvent ev;
                ev.x = cast(float) mx;
                ev.y = cast(float) my;
                ev.kind = PointerKind.Mouse;
                ev.phase = (down != mouseWasDown)
                    ? (down ? PointerPhase.Down : PointerPhase.Up)
                    : PointerPhase.Move;
                ev.button = PointerButton.Left;
                ev.pressed = down;
                ev.primary = true;
                app.pointer(ev);
                if (down != mouseWasDown)
                    app.requestRebuild();
            }
            mouseWasDown = down;
            lastMx = mx;
            lastMy = my;

            renderSvcFrame(app, session);
        }
    }
}
else
{
    void runWindowedApp() @trusted
    {
        stderr.writeln("Built without GPU windowing (use `-c windowed`). Running headless check.");
        runHeadlessSmoke();
    }
}
