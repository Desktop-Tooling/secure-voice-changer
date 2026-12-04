/// Embedded version metadata read from `VERSION` at compile time.
module svc_ui.versioninfo;

import std.string : strip;

enum string APP_NAME = "secure-voice-changer";
enum string APP_DISPLAY_NAME = "Secure Voice Changer";
enum string APP_TAGLINE = "Irreversible Voice Anonymizer, Vocoder & DAG Rack (Bundles Audio Device Duplicator)";
enum string APP_VERSION = strip(import("VERSION"));
enum string APP_REPO_URL = "https://github.com/Desktop-Tooling/secure-voice-changer";

string appVersionLine() @safe pure nothrow
{
    return APP_NAME ~ " " ~ APP_VERSION;
}

unittest
{
    assert(APP_VERSION.length > 0);
    assert(appVersionLine() == "secure-voice-changer " ~ APP_VERSION);
}
