// Wacom tablet support for osu!lazer on iOS (OpenTablet-OSU overlay).
// Licensed under the MIT licence (same as osu!).

using System;
using System.Collections.Generic;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace osu.iOS.WacomTablet
{
    /// <summary>
    /// User-editable configuration, stored as JSON in the app's Documents folder (<c>wacom-tablet.json</c>).
    /// </summary>
    public sealed class WacomConfig
    {
        public const int DefaultVendorId = 1386; // 0x056A Wacom
        public const int DefaultProductId = 891; // 0x037B CTL-672

        public const double ActiveWidthMm = 216.0;
        public const double ActiveHeightMm = 135.0;
        public const int MaxX = 21600;
        public const int MaxY = 13500;

        /// <summary>Set to <c>false</c> to turn the tablet off without uninstalling anything (touch input keeps working).</summary>
        public bool Enabled { get; set; } = true;

        public int VendorId { get; set; } = DefaultVendorId;

        public int ProductId { get; set; } = DefaultProductId;

        /// <summary>
        /// Clockwise rotation of the physical tablet relative to the player, in degrees (0, 90, 180 or 270 for the usual setups).
        /// </summary>
        public double Rotation { get; set; }

        public TabletAreaConfig TabletArea { get; set; } = new TabletAreaConfig();

        public OutputAreaConfig OutputArea { get; set; } = new OutputAreaConfig();

        internal static readonly JsonSerializerOptions JsonOptions = new JsonSerializerOptions
        {
            PropertyNamingPolicy = JsonNamingPolicy.CamelCase,
            PropertyNameCaseInsensitive = true,
            ReadCommentHandling = JsonCommentHandling.Skip,
            AllowTrailingCommas = true,
            NumberHandling = JsonNumberHandling.AllowReadingFromString,
            WriteIndented = true,
        };

        public static WacomConfig CreateDefault()
        {
            var config = new WacomConfig();
            config.Normalize();
            return config;
        }

        public string ToJson() => JsonSerializer.Serialize(this, JsonOptions);

        /// <summary>
        /// Parses a JSON configuration. On success <paramref name="config"/> is always fully normalised (safe to use for mapping).
        /// </summary>
        public static bool TryParse(string json, out WacomConfig config, out string error, out IReadOnlyList<string> warnings)
        {
            try
            {
                var parsed = JsonSerializer.Deserialize<WacomConfig>(json, JsonOptions);

                if (parsed == null)
                {
                    config = CreateDefault();
                    error = "JSON root is not an object";
                    warnings = Array.Empty<string>();
                    return false;
                }

                warnings = parsed.Normalize();
                config = parsed;
                error = string.Empty;
                return true;
            }
            catch (Exception e)
            {
                config = CreateDefault();
                error = e.Message;
                warnings = Array.Empty<string>();
                return false;
            }
        }

        /// <summary>
        /// Clamps every value into a sane range so mapping always produces usable coordinates.
        /// </summary>
        public IReadOnlyList<string> Normalize()
        {
            var warnings = new List<string>();

            if (!double.IsFinite(Rotation))
            {
                warnings.Add("rotation: not a finite number, using 0");
                Rotation = 0;
            }

            Rotation = ((Rotation % 360) + 360) % 360;

            if (VendorId is <= 0 or > 0xFFFF)
            {
                warnings.Add($"vendorId: out of range, using {DefaultVendorId}");
                VendorId = DefaultVendorId;
            }

            if (ProductId is <= 0 or > 0xFFFF)
            {
                warnings.Add($"productId: out of range, using {DefaultProductId}");
                ProductId = DefaultProductId;
            }

            TabletArea ??= new TabletAreaConfig();
            OutputArea ??= new OutputAreaConfig();

            // Tablet area: millimetres on the 216 x 135 mm active surface, kept fully inside the active surface
            // so every part of the configured output area is actually reachable.
            double tabletWidth = sanitize(TabletArea.Width, 1, ActiveWidthMm, ActiveWidthMm, "tabletArea.width", warnings);
            double tabletHeight = sanitize(TabletArea.Height, 1, ActiveHeightMm, ActiveHeightMm, "tabletArea.height", warnings);

            TabletArea.X = sanitize(TabletArea.X, tabletWidth / 2, ActiveWidthMm - tabletWidth / 2, ActiveWidthMm / 2, "tabletArea.x", warnings);
            TabletArea.Y = sanitize(TabletArea.Y, tabletHeight / 2, ActiveHeightMm - tabletHeight / 2, ActiveHeightMm / 2, "tabletArea.y", warnings);
            TabletArea.Width = tabletWidth;
            TabletArea.Height = tabletHeight;

            // Output area: fractions (0..1) of the current game window, kept fully inside it.
            double outputWidth = sanitize(OutputArea.Width, 0.01, 1.0, 1.0, "outputArea.width", warnings);
            double outputHeight = sanitize(OutputArea.Height, 0.01, 1.0, 1.0, "outputArea.height", warnings);

            OutputArea.X = sanitize(OutputArea.X, outputWidth / 2, 1.0 - outputWidth / 2, 0.5, "outputArea.x", warnings);
            OutputArea.Y = sanitize(OutputArea.Y, outputHeight / 2, 1.0 - outputHeight / 2, 0.5, "outputArea.y", warnings);
            OutputArea.Width = outputWidth;
            OutputArea.Height = outputHeight;

            return warnings;
        }

        private static double sanitize(double value, double min, double max, double fallback, string name, List<string> warnings)
        {
            if (!double.IsFinite(value))
            {
                warnings.Add($"{name}: not a finite number, using {fallback}");
                return fallback;
            }

            if (value < min)
            {
                warnings.Add($"{name}: {value} is below {min}, clamped");
                return min;
            }

            if (value > max)
            {
                warnings.Add($"{name}: {value} is above {max}, clamped");
                return max;
            }

            return value;
        }
    }

    /// <summary>
    /// Active tablet zone in millimetres. <see cref="X"/> and <see cref="Y"/> are the centre of the zone,
    /// measured from the top-left corner of the tablet's active surface in its native (landscape, 216 x 135 mm) position.
    /// </summary>
    public sealed class TabletAreaConfig
    {
        public double X { get; set; } = WacomConfig.ActiveWidthMm / 2;

        public double Y { get; set; } = WacomConfig.ActiveHeightMm / 2;

        public double Width { get; set; } = WacomConfig.ActiveWidthMm;

        public double Height { get; set; } = WacomConfig.ActiveHeightMm;
    }

    /// <summary>
    /// Part of the game window the tablet maps onto. <see cref="X"/> and <see cref="Y"/> are the centre,
    /// <see cref="Width"/> and <see cref="Height"/> the size, all expressed as fractions (0..1) of the current window.
    /// </summary>
    public sealed class OutputAreaConfig
    {
        public double X { get; set; } = 0.5;

        public double Y { get; set; } = 0.5;

        public double Width { get; set; } = 1.0;

        public double Height { get; set; } = 1.0;
    }
}
