// Wacom tablet support for osu!lazer on iOS (OpenTablet-OSU overlay).
// Licensed under the MIT licence (same as osu!).

using System;

namespace osu.iOS.WacomTablet
{
    /// <summary>
    /// One decoded CTL-672 pen report.
    /// </summary>
    public readonly struct WacomReport
    {
        /// <summary>Pen X on the active surface (0..21600 = 0..216 mm).</summary>
        public int RawX { get; init; }

        /// <summary>Pen Y on the active surface (0..13500 = 0..135 mm).</summary>
        public int RawY { get; init; }

        /// <summary>Raw pressure (0..2047). Informational only; clicks are driven by <see cref="Tip"/>.</summary>
        public int Pressure { get; init; }

        /// <summary>The pen tip switch (the "left mouse button" of the pen).</summary>
        public bool Tip { get; init; }

        public bool Eraser { get; init; }

        /// <summary>Range bit (status 0x80): pen is detected above the surface.</summary>
        public bool InRange { get; init; }

        /// <summary>Proximity bit (status 0x40): X/Y are valid and the pen is close enough to track.</summary>
        public bool InProximity { get; init; }

        public int HoverDistance { get; init; }
    }

    /// <summary>
    /// Parser for Wacom CTL-672 (056A:037B) pen input reports.
    /// Layout mirrors Linux <c>wacom_bpt_pen</c> and OpenTabletDriver's <c>IntuosReportParser</c>:
    /// <c>[reportId=0x02][status][x lo][x hi][y lo][y hi][pressure lo][pressure hi][distance][pad]</c>.
    /// </summary>
    /// <remarks>
    /// <c>IOHIDDevice</c>/<c>IOHIDManager</c> input-report callbacks deliver the report with its report ID as the first byte
    /// (10 bytes for the CTL-672; OpenTabletDriver's Windows path sees the same length). For robustness the parser also
    /// accepts payloads with the report ID stripped (starting directly with the status byte, 8 bytes).
    /// Status bits: 0x80 range, 0x40 in proximity, 0x20 ready, 0x01 tip, 0x02/0x04 pen buttons, 0x08 eraser.
    /// Reports for other report IDs (express keys / pad) are ignored.
    /// </remarks>
    public static class WacomReportParser
    {
        public const byte PenReportId = 0x02;

        private const byte status_range = 0x80;
        private const byte status_proximity = 0x40;
        private const byte status_ready = 0x20;
        private const byte status_tip = 0x01;
        private const byte status_eraser = 0x08;

        // status + X (2) + Y (2) + pressure (2) + hover distance (1)
        private const int payload_length = 8;

        // Report ID (1) + payload (8). Trailing padding bytes (10-byte reports) are ignored.
        private const int minimum_report_length = 1 + payload_length;

        public static bool TryParse(ReadOnlySpan<byte> report, out WacomReport result)
        {
            result = default;

            if (report.Length == 0)
                return false;

            if (report[0] == PenReportId)
            {
                // The normal IOHID case: report ID included as the first byte.
                if (report.Length >= minimum_report_length)
                    return TryCreate(report[1], report.Slice(1, payload_length), true, out result);

                // Report ID with a truncated payload: only usable if it says "pen left" (e.g. a short out-of-range report).
                if (report.Length >= 2)
                    return TryCreate(report[1], default, false, out result);

                return false;
            }

            // Fallback for callers that strip the report ID: the buffer starts with the status byte.
            // A real report ID is a small number without the range/proximity bits set, so requiring one of those
            // bits avoids misinterpreting reports for other report IDs as pen data.
            if ((report[0] & (status_range | status_proximity)) != 0)
            {
                bool hasPayload = report.Length >= payload_length;
                return TryCreate(report[0], hasPayload ? report.Slice(0, payload_length) : default, hasPayload, out result);
            }

            return false;
        }

        private static bool TryCreate(byte status, ReadOnlySpan<byte> payload, bool hasPayload, out WacomReport result)
        {
            result = default;

            bool inRange = (status & status_range) != 0;
            bool inProximity = (status & status_proximity) != 0;
            bool ready = (status & status_ready) != 0;

            if (!inProximity)
            {
                // Pen left proximity (with or without the range bit): position and buttons are no longer valid.
                // This is the normal way the tablet reports the pen being lifted away / put down.
                result = new WacomReport
                {
                    InRange = inRange,
                    InProximity = false,
                };
                return true;
            }

            // In proximity needs the full payload (status + X + Y + pressure + distance); otherwise X/Y are unknown.
            if (!hasPayload)
                return false;

            result = new WacomReport
            {
                RawX = payload[1] | (payload[2] << 8),
                RawY = payload[3] | (payload[4] << 8),
                Pressure = ready ? payload[5] | (payload[6] << 8) : 0,
                Tip = ready && (status & status_tip) != 0,
                Eraser = (status & status_eraser) != 0,
                InRange = inRange,
                InProximity = true,
                HoverDistance = payload[7],
            };
            return true;
        }
    }
}
