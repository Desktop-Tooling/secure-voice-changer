/// Investigative Studio & Shield theme tokens and layered physical shading helpers.
module svc_ui.theme;

import std.algorithm : max, min;
import dew;
import dui.theme;
import svc.dsp.audit : SecurityRating;

ThemeTokens shieldStudioTokens() @safe @nogc pure nothrow
{
    ThemeTokens t;
    t.colors.windowBackground          = ColorRgba.rgb(228, 231, 235);
    t.colors.controlBackground         = ColorRgba.rgb(244, 246, 249);
    t.colors.groupedBackground         = ColorRgba.rgb(216, 220, 226);
    t.colors.sidebarBackground         = ColorRgba.rgb(235, 238, 242);
    t.colors.toolbarBackground         = ColorRgba.rgb(22, 24, 29);
    t.colors.label                     = ColorRgba.rgb(22, 25, 30);
    t.colors.secondaryLabel            = ColorRgba.rgb(78, 84, 94);
    t.colors.tertiaryLabel             = ColorRgba.rgb(112, 118, 128);
    t.colors.quaternaryLabel           = ColorRgba.rgb(154, 160, 170);
    t.colors.separator                 = ColorRgba.rgba(144, 150, 160, 145);
    t.colors.accent                    = ColorRgba.rgb(16, 128, 92); // Shield Emerald
    t.colors.accentPressed             = ColorRgba.rgb(12, 98, 70);
    t.colors.onAccent                  = ColorRgba.rgb(250, 255, 252);
    t.colors.controlBorder             = ColorRgba.rgba(156, 162, 172, 195);
    t.colors.focusRing                 = ColorRgba.rgba(16, 128, 92, 185);
    t.colors.destructive               = ColorRgba.rgb(190, 28, 28);
    t.colors.onDestructive             = ColorRgba.rgb(255, 250, 250);
    t.colors.textFieldBackground       = ColorRgba.rgb(20, 22, 28);
    t.colors.searchFieldBackground     = ColorRgba.rgb(20, 22, 28);
    t.colors.selectedContentBackground = ColorRgba.rgb(16, 128, 92);
    t.colors.selectedText              = ColorRgba.rgb(255, 255, 255);
    t.colors.checkboxStroke            = ColorRgba.rgb(92, 100, 110);
    t.colors.checkboxFill              = ColorRgba.rgb(16, 128, 92);
    t.colors.switchTrackOff            = ColorRgba.rgb(38, 42, 48);
    t.colors.switchTrackOn             = ColorRgba.rgb(16, 185, 129);
    t.colors.switchThumb               = ColorRgba.rgb(242, 245, 248);

    t.colors.cardBackground            = ColorRgba.rgb(238, 241, 245);
    t.colors.cardBorder                = ColorRgba.rgba(174, 180, 190, 190);
    t.colors.popoverBackground         = ColorRgba.rgb(246, 248, 250);
    t.colors.mutedBackground           = ColorRgba.rgb(214, 218, 224);
    t.colors.hoverBackground           = ColorRgba.rgb(248, 250, 252);
    t.colors.pressedBackground         = ColorRgba.rgb(204, 208, 216);
    t.colors.disabledBackground        = ColorRgba.rgb(212, 216, 220);
    t.colors.disabledLabel             = ColorRgba.rgb(142, 148, 156);
    t.colors.success                   = ColorRgba.rgb(16, 185, 129);
    t.colors.warning                   = ColorRgba.rgb(245, 158, 11);
    t.colors.backdrop                  = ColorRgba.rgba(12, 14, 18, 215);

    t.metrics.radiusControl = 4;
    t.metrics.radiusGroup   = 6;
    t.metrics.radiusSheet   = 8;
    return t;
}

ColorRgba ratingColor(SecurityRating r) @safe pure nothrow @nogc
{
    final switch (r)
    {
        case SecurityRating.irreversible:        return ColorRgba.rgb(16, 185, 129);
        case SecurityRating.partiallyReversible: return ColorRgba.rgb(245, 158, 11);
        case SecurityRating.reversibleWarning:   return ColorRgba.rgb(220, 38, 38);
    }
}

void paintRecessedWell(ref DisplayList list, float x, float y, float w, float h,
    float radius = 4, ColorRgba fill = ColorRgba.rgb(18, 20, 26)) @safe nothrow
{
    list.fillRoundedRect(x, y + 1, w, h, radius, ColorRgba.rgba(255, 255, 255, 130));
    list.fillRoundedRect(x, y, w, h, radius, fill);
    list.fillRect(x + 2, y + 1, w - 4, 2.5f, ColorRgba.rgba(0, 0, 0, 145));
    list.fillRect(x + 1, y + 2, 2.0f, h - 4, ColorRgba.rgba(0, 0, 0, 90));
}

void paintStageMeter(ref DisplayList list, float x, float y, float w, float h,
    float level, ColorRgba barColor) @safe nothrow
{
    paintRecessedWell(list, x, y, w, h, 3, ColorRgba.rgb(14, 16, 22));
    const float clamped = min(1.0f, max(0.0f, level));
    const float fillW = (w - 6) * clamped;
    if (fillW > 1.0f)
        list.fillRoundedRect(x + 3, y + 3, fillW, h - 6, 2, barColor);
}
