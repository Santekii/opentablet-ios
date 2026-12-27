// Wacom tablet support for osu!lazer on iOS (OpenTablet-OSU overlay).
// Licensed under the MIT licence (same as osu!).

using System;

namespace osu.iOS.WacomTablet
{
    /// <summary>
    /// Maps raw CTL-672 pen coordinates to absolute game-window pixel coordinates.
    /// </summary>
    /// <remarks>
    /// Pipeline: raw -> millimetres on the active surface -> translate to the centre of the configured tablet zone
    /// -> rotate clockwise by <see cref="WacomConfig.Rotation"/> -> normalise the rotated zone into 0..1
    /// -> stretch onto the configured output area of the current window -> clamp to the window.
    /// Because the output area is recomputed from the live window size, the mapping automatically follows
    /// rotation between portrait and landscape.
    /// </remarks>
    public static class WacomMapper
    {
        public static (double X, double Y) Map(double rawX, double rawY, WacomConfig config, double windowWidth, double windowHeight)
        {
            if (!(windowWidth > 0) || !(windowHeight > 0) || config == null)
                return (0, 0);

            var tabletArea = config.TabletArea;
            var outputArea = config.OutputArea;

            if (tabletArea == null || outputArea == null)
                return (0, 0);

            // Raw tablet units -> millimetres, clamped to the physical active surface.
            double mmX = Math.Clamp(rawX, 0, WacomConfig.MaxX) * (WacomConfig.ActiveWidthMm / WacomConfig.MaxX);
            double mmY = Math.Clamp(rawY, 0, WacomConfig.MaxY) * (WacomConfig.ActiveHeightMm / WacomConfig.MaxY);

            // Offset from the centre of the active tablet zone.
            double u = mmX - tabletArea.X;
            double v = mmY - tabletArea.Y;

            // Physically rotating the tablet clockwise by R turns a local point (u, v) into
            // (u*cosR - v*sinR, u*sinR + v*cosR) from the player's point of view.
            double radians = config.Rotation * Math.PI / 180.0;
            double cos = Math.Cos(radians);
            double sin = Math.Sin(radians);

            double rotatedX = u * cos - v * sin;
            double rotatedY = u * sin + v * cos;

            // Bounding box half-extents of the rotated tablet zone (works for arbitrary angles, exact for 0/90/180/270).
            double halfWidth = tabletArea.Width / 2.0;
            double halfHeight = tabletArea.Height / 2.0;
            double halfBoxX = Math.Abs(halfWidth * cos) + Math.Abs(halfHeight * sin);
            double halfBoxY = Math.Abs(halfWidth * sin) + Math.Abs(halfHeight * cos);

            if (!(halfBoxX > 0) || !(halfBoxY > 0))
                return (0, 0);

            double normalisedX = Math.Clamp((rotatedX + halfBoxX) / (2 * halfBoxX), 0, 1);
            double normalisedY = Math.Clamp((rotatedY + halfBoxY) / (2 * halfBoxY), 0, 1);

            // Output rectangle in window pixels.
            double outputWidth = windowWidth * outputArea.Width;
            double outputHeight = windowHeight * outputArea.Height;
            double left = windowWidth * outputArea.X - outputWidth / 2.0;
            double top = windowHeight * outputArea.Y - outputHeight / 2.0;

            double x = left + normalisedX * outputWidth;
            double y = top + normalisedY * outputHeight;

            return (Math.Clamp(x, 0, windowWidth), Math.Clamp(y, 0, windowHeight));
        }
    }
}
