using System;
using System.Collections.Generic;
using System.Globalization;
using osu.iOS.WacomTablet;

namespace WacomLogicTests
{
    internal static class Program
    {
        private static int failures;
        private static int checks;

        private static int Main()
        {
            Console.WriteLine("Wacom logic tests");

            TestParser();
            TestConfig();
            TestMapper();
            TestHandlerDecision();

            Console.WriteLine();
            Console.WriteLine(failures == 0 ? $"OK: {checks} checks passed" : $"FAILED: {failures} of {checks} checks failed");
            return failures == 0 ? 0 : 1;
        }

        // ------------------------------------------------------------------ helpers

        private static void Check(bool condition, string name)
        {
            checks++;

            if (!condition)
            {
                failures++;
                Console.WriteLine($"  FAIL {name}");
            }
        }

        private static void Near(double actual, double expected, string name, double tolerance = 1e-6)
        {
            checks++;

            if (double.IsNaN(actual) || Math.Abs(actual - expected) > tolerance)
            {
                failures++;
                Console.WriteLine($"  FAIL {name}: expected {expected.ToString(CultureInfo.InvariantCulture)}, got {actual.ToString(CultureInfo.InvariantCulture)}");
            }
        }

        private static byte[] Report(byte status, int x, int y, int pressure, int distance = 0, byte pad = 0)
        {
            return new[]
            {
                (byte)0x02,
                status,
                (byte)(x & 0xFF),
                (byte)((x >> 8) & 0xFF),
                (byte)(y & 0xFF),
                (byte)((y >> 8) & 0xFF),
                (byte)(pressure & 0xFF),
                (byte)((pressure >> 8) & 0xFF),
                (byte)distance,
                pad,
            };
        }

        private const byte RANGE = 0x80;
        private const byte PROX = 0x40;
        private const byte READY = 0x20;
        private const byte TIP = 0x01;

        // ------------------------------------------------------------------ parser

        private static void TestParser()
        {
            Console.WriteLine("- parser");

            const int x = 10800; // centre: 108 mm
            const int y = 6750;  // centre: 67.5 mm

            // full report, pen in range and in proximity, hovering
            Check(WacomReportParser.TryParse(Report(RANGE | PROX | READY, x, y, 0, 12), out var r), "hover parsed");
            Check(r.InRange && r.InProximity, "hover range/prox");
            Check(r.RawX == x && r.RawY == y, "hover x/y");
            Check(!r.Tip, "hover tip false");
            Check(r.Pressure == 0, "hover pressure 0");
            Check(r.HoverDistance == 12, "hover distance 12");

            // tip down
            Check(WacomReportParser.TryParse(Report(RANGE | PROX | READY | TIP, x, y, 1024, 0), out r), "tip parsed");
            Check(r.Tip, "tip true");
            Check(r.Pressure == 1024, "pressure 1024");
            Check(!r.Eraser, "not eraser");

            // pressure with high bit set (2047 = 0x07FF) and 16-bit little-endian x/y
            Check(WacomReportParser.TryParse(Report(RANGE | PROX | READY | TIP, 0xFFFF, 0x8001, 2047), out r), "extreme parsed");
            Check(r.RawX == 0xFFFF && r.RawY == 0x8001, "little-endian x/y");
            Check(r.Pressure == 2047, "pressure 2047");

            // tip bit without the ready bit is ignored (matches Linux wacom_bpt_pen)
            Check(WacomReportParser.TryParse(Report(RANGE | PROX | TIP, x, y, 2047), out r), "no-ready parsed");
            Check(!r.Tip && r.Pressure == 0, "no-ready ignores tip and pressure");

            // eraser
            Check(WacomReportParser.TryParse(Report(RANGE | PROX | READY | 0x08, x, y, 10), out r) && r.Eraser, "eraser flag");

            // 11-byte report with trailing pad bytes still parses the standard layout
            var eleven = new byte[11];
            Array.Copy(Report(RANGE | PROX | READY | TIP, x, y, 5), eleven, 10);
            Check(WacomReportParser.TryParse(eleven, out r) && r.Tip && r.RawX == x, "11-byte report");

            // out of proximity, range bit still set: must produce a report with InProximity=false
            Check(WacomReportParser.TryParse(Report(RANGE, 0, 0, 0), out r), "out-of-prox(range) parsed");
            Check(!r.InProximity && r.InRange, "out-of-prox(range) flags");
            Check(!r.Tip, "out-of-prox tip false");

            // out of range entirely (status 0x00) still comes as a pen report id: InProximity=false, InRange=false
            Check(WacomReportParser.TryParse(Report(0x00, 0, 0, 0), out r), "out-of-range parsed");
            Check(!r.InProximity && !r.InRange, "out-of-range flags");

            // short out-of-proximity report [0x02][0x80]
            Check(WacomReportParser.TryParse(new byte[] { 0x02, RANGE }, out r) && !r.InProximity, "short out-of-prox");

            // truncated payload while claiming proximity is rejected
            Check(!WacomReportParser.TryParse(new byte[] { 0x02, RANGE | PROX | READY, 0x10, 0x20, 0x30 }, out _), "truncated prox rejected");
            Check(!WacomReportParser.TryParse(new byte[] { 0x02 }, out _), "report id only rejected");
            Check(!WacomReportParser.TryParse(Array.Empty<byte>(), out _), "empty rejected");

            // other report IDs (express keys / pad) are ignored
            var padReport = new byte[10];
            padReport[0] = 0x01;
            padReport[1] = RANGE | PROX | READY | TIP; // even with suspicious bits in the payload
            Check(!WacomReportParser.TryParse(padReport, out _), "report id 0x01 ignored");
            padReport[0] = 0x03;
            Check(!WacomReportParser.TryParse(padReport, out _), "report id 0x03 ignored");
            padReport[0] = 0x0C;
            padReport[1] = 0x02;
            Check(!WacomReportParser.TryParse(padReport, out _), "report id 0x0C ignored");

            // payload with the report ID stripped (8 bytes starting at status)
            var stripped = new byte[8];
            Array.Copy(Report(RANGE | PROX | READY | TIP, x, y, 77, 3), 1, stripped, 0, 8);
            Check(WacomReportParser.TryParse(stripped, out r), "id-less parsed");
            Check(r.Tip && r.RawX == x && r.RawY == y && r.Pressure == 77 && r.HoverDistance == 3, "id-less values");

            // id-less but truncated while in proximity
            Check(!WacomReportParser.TryParse(new byte[] { RANGE | PROX | READY, 0x10, 0x20 }, out _), "id-less truncated rejected");

            // id-less out-of-proximity with range bit
            Check(WacomReportParser.TryParse(new byte[] { RANGE, 0, 0, 0, 0, 0, 0, 0 }, out r) && !r.InProximity, "id-less out-of-prox");

            // a bare small byte (not a status) is not pen data
            Check(!WacomReportParser.TryParse(new byte[] { 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00 }, out _), "id-less zero status rejected");
            Check(!WacomReportParser.TryParse(new byte[] { 0x05, 0x00 }, out _), "id-less short rejected");
        }

        // ------------------------------------------------------------------ config

        private static void TestConfig()
        {
            Console.WriteLine("- config");

            // empty object -> all defaults
            Check(WacomConfig.TryParse("{}", out var c, out string err, out var warnings), "empty object parses: " + err);
            Check(c.VendorId == 1386 && c.ProductId == 891, "default ids");
            Check(c.Rotation == 0, "default rotation");
            Near(c.TabletArea.X, 108, "default tablet x");
            Near(c.TabletArea.Y, 67.5, "default tablet y");
            Near(c.TabletArea.Width, 216, "default tablet w");
            Near(c.TabletArea.Height, 135, "default tablet h");
            Near(c.OutputArea.X, 0.5, "default output x");
            Near(c.OutputArea.Y, 0.5, "default output y");
            Near(c.OutputArea.Width, 1, "default output w");
            Near(c.OutputArea.Height, 1, "default output h");
            Check(warnings.Count == 0, "defaults produce no warnings");

            // full config: comments, trailing commas, case-insensitive names and numbers-as-strings
            const string json = @"{
                // my tablet config
                ""vendorId"": ""1386"",
                ""productId"": 891,
                ""rotation"": 90,
                ""tabletArea"": { ""x"": 50, ""y"": 40, ""width"": 80, ""height"": 60, },
                ""outputArea"": { ""x"": 0.5, ""y"": 0.5, ""width"": 0.8, ""height"": 0.6 },
            }";

            Check(WacomConfig.TryParse(json, out c, out err, out warnings), "full config parses: " + err);
            Check(warnings.Count == 0, "full config no warnings");
            Check(c.VendorId == 1386 && c.ProductId == 891, "explicit ids");
            Check(c.Rotation == 90, "rotation 90");
            Near(c.TabletArea.X, 50, "tablet x");
            Near(c.TabletArea.Y, 40, "tablet y");
            Near(c.TabletArea.Width, 80, "tablet w");
            Near(c.TabletArea.Height, 60, "tablet h");
            Near(c.OutputArea.Width, 0.8, "output w");
            Near(c.OutputArea.Height, 0.6, "output h");

            // pascal case property names also accepted
            Check(WacomConfig.TryParse(@"{ ""Rotation"": 270, ""TabletArea"": { ""Width"": 100, ""Height"": 50 } }", out c, out err, out _) && c.Rotation == 270 && c.TabletArea.Width == 100 && c.TabletArea.Height == 50, "pascal case names");
            // partially specified area keeps defaults for the other fields
            Near(c.TabletArea.X, 108, "partial area keeps default x");
            Near(c.TabletArea.Y, 67.5, "partial area keeps default y");

            // clamps
            Check(WacomConfig.TryParse(@"{ ""rotation"": -90, ""vendorId"": 0, ""productId"": 999999,
                                           ""tabletArea"": { ""x"": 0, ""y"": 0, ""width"": 999, ""height"": -5 },
                                           ""outputArea"": { ""x"": 2, ""y"": -1, ""width"": 0, ""height"": 3 } }", out c, out err, out warnings), "clamp config parses");
            Check(warnings.Count > 0, "clamps reported as warnings");
            Check(c.Rotation == 270, "negative rotation normalised");
            Check(c.VendorId == 1386 && c.ProductId == 891, "bad ids fall back");
            Near(c.TabletArea.Width, 216, "tablet width clamped to max");
            Near(c.TabletArea.Height, 1, "tablet height clamped to min");
            Near(c.TabletArea.X, 108, "tablet x kept inside for full width");
            Near(c.TabletArea.Y, 0.5, "tablet y kept inside for min height");
            Near(c.OutputArea.Width, 0.01, "output width clamped to min");
            Near(c.OutputArea.Height, 1, "output height clamped to max");
            Near(c.OutputArea.X, 0.995, "output x clamped to keep rect inside");
            Near(c.OutputArea.Y, 0.5, "output y kept inside");

            // rotation over 360 wraps
            Check(WacomConfig.TryParse(@"{ ""rotation"": 450 }", out c, out _, out _) && c.Rotation == 90, "rotation wraps 450 -> 90");
            Check(WacomConfig.TryParse(@"{ ""rotation"": 360 }", out c, out _, out _) && c.Rotation == 0, "rotation wraps 360 -> 0");

            // invalid json -> error, config still usable default
            Check(!WacomConfig.TryParse("{ not json", out c, out err, out _), "invalid json rejected");
            Check(!string.IsNullOrEmpty(err), "invalid json error text");
            Near(c.TabletArea.Width, 216, "failed parse returns usable default");
            Check(!WacomConfig.TryParse("null", out c, out err, out _) && !string.IsNullOrEmpty(err), "null root rejected");

            // round trip
            Check(WacomConfig.TryParse(c.ToJson(), out var c2, out err, out _), "round trip parses: " + err);
            Check(c2.VendorId == c.VendorId && c2.ProductId == c.ProductId && c2.Rotation == c.Rotation, "round trip top-level");
        }

        // ------------------------------------------------------------------ mapper

        private static void TestMapper()
        {
            Console.WriteLine("- mapper");

            var cfg = WacomConfig.CreateDefault();

            // identity mapping on a 1000 x 500 window
            var p = WacomMapper.Map(0, 0, cfg, 1000, 500);
            Near(p.X, 0, "full area raw 0,0 -> x 0");
            Near(p.Y, 0, "full area raw 0,0 -> y 0");

            p = WacomMapper.Map(21600, 13500, cfg, 1000, 500);
            Near(p.X, 1000, "full area raw max -> x 1000");
            Near(p.Y, 500, "full area raw max -> y 500");

            p = WacomMapper.Map(10800, 6750, cfg, 1000, 500);
            Near(p.X, 500, "centre -> x 500");
            Near(p.Y, 250, "centre -> y 250");

            p = WacomMapper.Map(5400, 3375, cfg, 1000, 500);
            Near(p.X, 250, "quarter -> x 250");
            Near(p.Y, 125, "quarter -> y 125");

            // raw values outside the digitizer clamp to the window edges
            p = WacomMapper.Map(-500, 99999, cfg, 1000, 500);
            Near(p.X, 0, "raw below min clamps x");
            Near(p.Y, 500, "raw above max clamps y");

            // rotation 90 clockwise: native top-left goes to top-right
            cfg = WacomConfig.CreateDefault();
            cfg.Rotation = 90;
            p = WacomMapper.Map(0, 0, cfg, 1000, 500);
            Near(p.X, 1000, "rot90 native top-left -> x right");
            Near(p.Y, 0, "rot90 native top-left -> y top");

            p = WacomMapper.Map(0, 13500, cfg, 1000, 500);
            Near(p.X, 0, "rot90 native bottom-left -> x left");
            Near(p.Y, 0, "rot90 native bottom-left -> y top");

            p = WacomMapper.Map(21600, 13500, cfg, 1000, 500);
            Near(p.X, 0, "rot90 native bottom-right -> x left");
            Near(p.Y, 500, "rot90 native bottom-right -> y bottom");

            p = WacomMapper.Map(21600, 0, cfg, 1000, 500);
            Near(p.X, 1000, "rot90 native top-right -> x right");
            Near(p.Y, 500, "rot90 native top-right -> y bottom");

            p = WacomMapper.Map(10800, 6750, cfg, 1000, 500);
            Near(p.X, 500, "rot90 centre -> x 500");
            Near(p.Y, 250, "rot90 centre -> y 250");

            // rotation 270 clockwise: native top-left goes to bottom-left
            cfg.Rotation = 270;
            p = WacomMapper.Map(0, 0, cfg, 1000, 500);
            Near(p.X, 0, "rot270 native top-left -> x left");
            Near(p.Y, 500, "rot270 native top-left -> y bottom");

            // rotation 180: native top-left goes to bottom-right
            cfg.Rotation = 180;
            p = WacomMapper.Map(0, 0, cfg, 1000, 500);
            Near(p.X, 1000, "rot180 native top-left -> x right");
            Near(p.Y, 500, "rot180 native top-left -> y bottom");

            // output area: centre-anchored fraction sub-rectangle
            cfg = WacomConfig.CreateDefault();
            cfg.OutputArea = new OutputAreaConfig { X = 0.25, Y = 0.5, Width = 0.5, Height = 0.5 };
            // 1000x500: centre at (250, 250), size 500 x 250 -> rect left=0, top=125, right=500, bottom=375
            p = WacomMapper.Map(0, 0, cfg, 1000, 500);
            Near(p.X, 0, "output rect raw 0,0 -> left");
            Near(p.Y, 125, "output rect raw 0,0 -> top");

            p = WacomMapper.Map(21600, 13500, cfg, 1000, 500);
            Near(p.X, 500, "output rect raw max -> right");
            Near(p.Y, 375, "output rect raw max -> bottom");

            p = WacomMapper.Map(10800, 6750, cfg, 1000, 500);
            Near(p.X, 250, "output rect centre -> cx");
            Near(p.Y, 250, "output rect centre -> cy");

            // same config follows window size / orientation changes
            p = WacomMapper.Map(10800, 6750, cfg, 500, 1000);
            Near(p.X, 125, "portrait window centre -> x 125");
            Near(p.Y, 500, "portrait window centre -> y 500");

            // partial tablet area: left half horizontally (0..108 mm), middle band vertically (33.75..101.25 mm)
            cfg = WacomConfig.CreateDefault();
            cfg.TabletArea = new TabletAreaConfig { X = 54, Y = 67.5, Width = 108, Height = 67.5 };

            p = WacomMapper.Map(0, 3375, cfg, 1000, 500);
            Near(p.X, 0, "partial area left-top -> x 0");
            Near(p.Y, 0, "partial area left-top -> y 0");

            p = WacomMapper.Map(10800, 10125, cfg, 1000, 500);
            Near(p.X, 1000, "partial area right-bottom -> x 1000");
            Near(p.Y, 500, "partial area right-bottom -> y 500");

            // the middle of the active area's left edge maps to the middle of the output's left edge
            p = WacomMapper.Map(0, 6750, cfg, 1000, 500);
            Near(p.X, 0, "partial area left-middle -> x 0");
            Near(p.Y, 250, "partial area left-middle -> y 250");

            // pen outside the active area clamps to its edges
            p = WacomMapper.Map(21600, 13500, cfg, 1000, 500);
            Near(p.X, 1000, "outside area clamps to right");
            Near(p.Y, 500, "outside area clamps to bottom");

            p = WacomMapper.Map(10800, 6750, cfg, 1000, 500);
            Near(p.X, 1000, "tablet centre is on the right edge of the left-half area");

            // partial tablet area rotated 90 degrees: the left edge of the area becomes the top edge
            cfg.Rotation = 90;
            p = WacomMapper.Map(0, 3375, cfg, 1000, 500);
            Near(p.X, 1000, "partial rot90 area top-left -> right-top x");
            Near(p.Y, 0, "partial rot90 area top-left -> right-top y");

            p = WacomMapper.Map(10800, 10125, cfg, 1000, 500);
            Near(p.X, 0, "partial rot90 area bottom-right -> left-bottom x");
            Near(p.Y, 500, "partial rot90 area bottom-right -> left-bottom y");

            // degenerate inputs
            p = WacomMapper.Map(100, 100, cfg, 0, 0);
            Check(p.X == 0 && p.Y == 0, "zero window returns origin");
            p = WacomMapper.Map(100, 100, null!, 100, 100);
            Check(p.X == 0 && p.Y == 0, "null config returns origin");
        }

        // ------------------------------------------------------------------ handler decision logic

        /// <summary>
        /// Mirrors the tiny state machine in WacomTabletHandler (tip -> left button edges, proximity loss releases).
        /// The handler itself calls exactly the same rule; this keeps the behaviour documented by a test.
        /// </summary>
        private static void TestHandlerDecision()
        {
            Console.WriteLine("- handler state machine");

            bool held = false;

            bool Process(WacomReport report, bool active = true)
            {
                bool tip = active && report.InProximity && report.Tip;
                bool change = tip != held;
                held = tip;
                return change;
            }

            // hover -> no click
            Check(!Process(new WacomReport { InProximity = true, Tip = false }), "hover no press");
            // tip down -> press edge only once
            Check(Process(new WacomReport { InProximity = true, Tip = true }), "tip down press edge");
            Check(held, "held after tip down");
            Check(!Process(new WacomReport { InProximity = true, Tip = true }), "tip held no repeat");
            // lift the pen while tip is still down -> release
            Check(Process(new WacomReport { InProximity = false, Tip = false }), "leave proximity releases");
            Check(!held, "released after leaving proximity");
            // out of range while nothing held -> no event
            Check(!Process(new WacomReport { InProximity = false, Tip = false }), "out of range idle no event");
            // tip down then leave window -> release without emitting new press
            Check(Process(new WacomReport { InProximity = true, Tip = true }), "press before deactivate");
            Check(Process(new WacomReport { InProximity = true, Tip = true }, active: false), "inactive releases held button");
            Check(!held, "not held after deactivation");
            // coming back with the pen still physically down: fresh press edge
            Check(Process(new WacomReport { InProximity = true, Tip = true }), "reactivate with pen down presses again");
            Check(Process(new WacomReport { InProximity = true, Tip = false }), "tip up releases");

            // a release/removal call releases exactly once
            held = true;
            Check(Process(new WacomReport { InProximity = false, Tip = false }), "forced release emits");
            Check(!Process(new WacomReport { InProximity = false, Tip = false }), "second forced release silent");
        }
    }
}
