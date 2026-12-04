/// Reactive UI session model for Secure Voice Changer.
module svc_ui.model;

import add.core;
import add.win;
import svc.dsp;

struct SvcUiModel
{
    DspGraphConfig[] presets;
    DspGraphConfig graph;
    SecurityAuditReport audit;

    DeviceIdentity[] captureDevices;
    DeviceIdentity[] renderDevices;
    ptrdiff_t selectedCaptureIdx = -1;
    ptrdiff_t selectedRenderIdx = -1;
    DriverStatusReport cableStatus;

    bool liveRunning;
    float[5] stagePeaks = 0.0f;
    ulong framesProcessed = 0;

    string statusMessage;
    string[] eventLogs;

    void initDefaults() @trusted
    {
        presets = builtinPresets();
        graph = presets[0];
        audit = auditGraphSecurity(graph);
        loadDevices(enumerateAudioDevices());
        cableStatus = probeVirtualCableEnvironment();
        appendLog("[svc] Loaded preset '" ~ graph.presetTitle ~ "' (" ~ securityRatingLabel(audit.rating) ~ ")");
    }

    void selectPreset(size_t idx) @safe
    {
        if (idx >= presets.length)
            return;
        graph = presets[idx];
        audit = auditGraphSecurity(graph);
        appendLog("[svc] Preset -> " ~ graph.presetTitle ~ " (" ~ securityRatingLabel(audit.rating) ~ ")");
    }

    void reaudit() @safe
    {
        audit = auditGraphSecurity(graph);
    }

    const(DeviceIdentity)* activeSource() const @safe pure nothrow @nogc
    {
        if (selectedCaptureIdx >= 0 && selectedCaptureIdx < captureDevices.length)
            return &captureDevices[selectedCaptureIdx];
        return null;
    }

    const(DeviceIdentity)* activeTarget() const @safe pure nothrow @nogc
    {
        if (selectedRenderIdx >= 0 && selectedRenderIdx < renderDevices.length)
            return &renderDevices[selectedRenderIdx];
        return null;
    }

    void loadDevices(DeviceIdentity[] all) @safe
    {
        captureDevices.length = 0;
        renderDevices.length = 0;
        foreach (d; all)
        {
            if (d.flow == EndpointFlow.capture)
                captureDevices ~= d;
            else
                renderDevices ~= d;
        }
        if (selectedCaptureIdx < 0 && captureDevices.length > 0)
        {
            selectedCaptureIdx = 0;
            foreach (i, ref d; captureDevices)
            {
                if (d.isDefault)
                {
                    selectedCaptureIdx = cast(ptrdiff_t) i;
                    break;
                }
            }
        }
        if (selectedRenderIdx < 0 && renderDevices.length > 0)
        {
            selectedRenderIdx = 0;
            foreach (i, ref d; renderDevices)
            {
                if (d.isVirtualCable)
                {
                    selectedRenderIdx = cast(ptrdiff_t) i;
                    break;
                }
            }
        }
    }

    void appendLog(string line) @safe
    {
        if (!line.length)
            return;
        if (eventLogs.length >= 160)
            eventLogs = eventLogs[40 .. $];
        eventLogs ~= line;
    }
}
