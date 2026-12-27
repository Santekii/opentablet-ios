// Wacom tablet support for osu!lazer on iOS (OpenTablet-OSU overlay).
// Licensed under the MIT licence (same as osu!).

using System;
using System.Collections.Generic;
using System.IO;
using System.Text;
using System.Text.Json;
using Foundation;
using osu.Framework.Bindables;
using osu.Framework.Input.Handlers;
using osu.Framework.Input.StateChanges;
using osu.Framework.Logging;
using osu.Framework.Platform;
using osuTK;
using osuTK.Input;

namespace osu.iOS.WacomTablet
{
    /// <summary>
    /// osu! input handler that turns a USB Wacom CTL-672 into an absolute pointer with a left-click on the pen tip.
    /// </summary>
    /// <remarks>
    /// <para>
    /// The handler reads raw HID reports through <see cref="WacomHidManager"/> (private IOKit), maps the pen position onto
    /// the current game window (see <see cref="WacomMapper"/>) and enqueues <see cref="MousePositionAbsoluteInput"/> /
    /// <see cref="MouseButtonInput"/> so osu! treats the pen exactly like a mouse: absolute cursor + normal left button.
    /// </para>
    /// <para>
    /// Configuration lives in <c>Documents/wacom-tablet.json</c> and is hot-reloaded; a human readable diagnostic snapshot is
    /// written to <c>Documents/wacom-tablet-status.json</c>.
    /// </para>
    /// </remarks>
    public class WacomTabletHandler : InputHandler
    {
        public const string ConfigFileName = "wacom-tablet.json";
        public const string StatusFileName = "wacom-tablet-status.json";
        public const string LogFileName = "wacom-tablet-log.txt";

        private const long max_log_bytes = 128 * 1024;

        private const double timer_interval_ms = 500;
        private const double config_poll_min_interval_ms = 200;
        private const int hid_retry_ticks = 10; // retry a failed HID start about every 5 seconds
        private const int status_refresh_ticks = 4; // refresh the status file about every 2 seconds

        private const string default_config_template = @"// Конфигурация планшета Wacom CTL-672 для osu!lazer на iOS (OpenTablet-OSU).
// Файл читается автоматически: сохрани изменения — и они применятся в игре без перезапуска.
// Комментарии // и запятые в конце объектов разрешены.

{
  // false — полностью выключить планшет (игра останется на касаниях экрана).
  ""enabled"": true,

  // Идентификаторы USB-устройства: 1386 = 0x056A (Wacom), 891 = 0x037B (CTL-672).
  ""vendorId"": 1386,
  ""productId"": 891,

  // Поворот планшета по часовой стрелке в градусах: 0, 90, 180 или 270.
  // Пример: планшет лежит перед тобой, повёрнутый на 90° по часовой стрелке — ставь 90.
  ""rotation"": 0,

  // Активная зона планшета в миллиметрах (рабочая поверхность 216 x 135 мм).
  // x, y — центр зоны, от левого верхнего угла планшета в его обычном (ландшафтном) положении.
  ""tabletArea"": {
    ""x"": 108,
    ""y"": 67.5,
    ""width"": 216,
    ""height"": 135
  },

  // Область экрана, куда проецируется планшет: доли (0..1) от текущего окна игры.
  // x, y — центр области, width, height — её размер. По умолчанию — всё окно.
  ""outputArea"": {
    ""x"": 0.5,
    ""y"": 0.5,
    ""width"": 1,
    ""height"": 1
  }
}
";

        private IWindow? window;
        private WacomHidManager? hid;

        private string documentsDir = string.Empty;
        private string configPath = string.Empty;
        private string statusPath = string.Empty;
        private string logPath = string.Empty;
        private long logSize = -1;
        private string? logWriteError;

        // ---- configuration state
        private WacomConfig activeConfig = WacomConfig.CreateDefault();
        private bool hasLoadedGoodConfig;
        private bool configFileFound;
        private bool hasConfigStamp;
        private long configStampTicks;
        private long configStampLength;
        private DateTime configLastWriteUtc;
        private string? configError;
        private IReadOnlyList<string> configWarnings = Array.Empty<string>();
        private long lastConfigPollMs;

        // ---- HID / timer state
        private NSTimer? timer;
        private bool hidWanted;
        private int hidConfigVendorId = -1;
        private int hidConfigProductId = -1;
        private long failedStartTick = -1;
        private string? hidStartError;
        private long tickCount;
        private bool disposed;

        // ---- live input state
        private bool deviceConnected;
        private bool penInProximity;
        private bool tipHeld;
        private int lastRawX = -1;
        private int lastRawY = -1;
        private double lastMappedX = double.NaN;
        private double lastMappedY = double.NaN;
        private long reportsSeen;
        private long reportsMapped;
        private int pressCount;
        private string? statusWriteError;
        private bool statusDirty = true;

        public override string Description => "Wacom Tablet (USB)";

        /// <summary>
        /// Always <c>true</c>, like the regular mouse handler: the input manager skips disabled handlers entirely
        /// (<c>InputManager.GetPendingInputs</c>), and the handler must still be able to deliver a pending left-button
        /// release after it has been disabled, detached or backgrounded. Gating happens before inputs are queued.
        /// </summary>
        public override bool IsActive => true;

        public string ConfigPath => configPath;

        public override bool Initialize(GameHost host)
        {
            if (!base.Initialize(host))
                return false;

            try
            {
                window = host.Window;
            }
            catch (Exception e)
            {
                Log("window is not available: " + e.Message, LogLevel.Important);
                window = null;
            }

            if (window == null)
                return false;

            try
            {
                documentsDir = Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments);
            }
            catch (Exception e)
            {
                Log("could not resolve the Documents folder: " + e.Message, LogLevel.Important);
                documentsDir = string.Empty;
            }

            if (string.IsNullOrEmpty(documentsDir))
            {
                Log("Documents folder is unavailable; Wacom tablet handler disabled", LogLevel.Important);
                return false;
            }

            configPath = Path.Combine(documentsDir, ConfigFileName);
            statusPath = Path.Combine(documentsDir, StatusFileName);
            logPath = Path.Combine(documentsDir, LogFileName);

            Log($"[wacom] starting: config={configPath} status={statusPath}", LogLevel.Important);

            try
            {
                EnsureDefaultConfigFile();
            }
            catch (Exception e)
            {
                Log("[wacom] could not create the default config file: " + e.Message, LogLevel.Verbose);
            }

            ReloadConfig(force: true);

            hid = new WacomHidManager(OnPenReport, OnDevicesChanged, message => Log(message, LogLevel.Important));

            // Enabled.Value starts as true, so this also boots the HID manager and the housekeeping timer.
            Enabled.BindValueChanged(onEnabledChanged, true);

            return true;
        }

        private void onEnabledChanged(ValueChangedEvent<bool> e)
        {
            if (disposed)
                return;

            try
            {
                if (e.NewValue)
                {
                    StartTimer();
                    EnsureHid();
                }
                else
                {
                    StopTimer();
                    StopHid("input handler disabled");
                }
            }
            catch (Exception ex)
            {
                Log("[wacom] enabling/disabling failed: " + ex.Message, LogLevel.Important);
            }

            MarkStatusDirty();
            WriteStatusNow();
        }

        protected override void Dispose(bool disposing)
        {
            if (IsDisposed)
                return;

            disposed = true;

            // base.Dispose sets Enabled to false, which runs onEnabledChanged and stops the timer / HID manager.
            base.Dispose(disposing);

            try
            {
                StopTimer();
            }
            catch
            {
                // ignored
            }

            try
            {
                hid?.Dispose();
            }
            catch
            {
                // ignored
            }

            hid = null;
        }

        // ------------------------------------------------------------------ housekeeping

        private void StartTimer()
        {
            if (timer != null)
                return;

            timer = NSTimer.CreateRepeatingTimer(TimeSpan.FromMilliseconds(timer_interval_ms), _ => OnTimerTick());
            NSRunLoop.Main.AddTimer(timer, NSRunLoopMode.Common);
        }

        private void StopTimer()
        {
            NSTimer? t = timer;
            timer = null;

            if (t == null)
                return;

            try
            {
                t.Invalidate();
                t.Dispose();
            }
            catch
            {
                // ignored
            }
        }

        private void OnTimerTick()
        {
            if (disposed || !Enabled.Value)
                return;

            try
            {
                tickCount++;

                ReloadConfigIfChanged();
                EnsureHid();
                EnforceWindowActiveState();

                if (statusDirty || tickCount % status_refresh_ticks == 0)
                    WriteStatusNow();
            }
            catch (Exception e)
            {
                Log("[wacom] housekeeping failed: " + e.Message, LogLevel.Verbose);
            }
        }

        private void EnsureHid()
        {
            WacomHidManager? h = hid;

            if (h == null)
                return;

            WacomConfig cfg = activeConfig;
            bool want = Enabled.Value && cfg.Enabled;

            if (!want)
            {
                if (hidWanted)
                    StopHid(cfg.Enabled ? "handler disabled" : "disabled in config");
                return;
            }

            bool sameTarget = hidWanted && hidConfigVendorId == cfg.VendorId && hidConfigProductId == cfg.ProductId;

            if (sameTarget && h.IsRunning)
                return;

            if (hidWanted && !sameTarget)
                StopHid("device ids changed in config");

            if (failedStartTick >= 0 && tickCount - failedStartTick < hid_retry_ticks)
                return;

            hidWanted = true;
            hidConfigVendorId = cfg.VendorId;
            hidConfigProductId = cfg.ProductId;

            if (h.Start(cfg.VendorId, cfg.ProductId))
            {
                failedStartTick = -1;
                hidStartError = null;
                MarkStatusDirty();
            }
            else
            {
                failedStartTick = tickCount;
                hidStartError = h.LastError ?? "HID manager failed to start";
                MarkStatusDirty();
            }

            UpdateDeviceState();
        }

        private void StopHid(string reason)
        {
            bool wasActive = hidWanted && hid != null && hid.IsRunning;

            try
            {
                hid?.Stop();
            }
            catch (Exception e)
            {
                Log("[wacom] stopping HID failed: " + e.Message, LogLevel.Verbose);
            }

            hidWanted = false;
            failedStartTick = -1;
            hidStartError = null;

            if (wasActive)
                Log("[wacom] stopped: " + reason, LogLevel.Important);

            UpdateDeviceState();
            MarkStatusDirty();
        }

        private void OnDevicesChanged()
        {
            UpdateDeviceState();
            MarkStatusDirty();
        }

        private void UpdateDeviceState()
        {
            WacomHidManager? h = hid;
            bool connected = h != null && hidWanted && h.IsRunning && h.OpenedDeviceCount > 0;

            if (connected == deviceConnected)
                return;

            deviceConnected = connected;

            if (connected)
            {
                Log($"[wacom] tablet connected ({h!.OpenedDeviceCount} device(s))", LogLevel.Important);
            }
            else
            {
                Log("[wacom] tablet detached or unavailable", LogLevel.Important);
                penInProximity = false;
                SetTip(false);
            }

            MarkStatusDirty();
        }

        private void EnforceWindowActiveState()
        {
            if (!tipHeld && !penInProximity)
                return;

            if (IsWindowActive())
                return;

            // The app went to the background (or the window lost focus) without the tablet sending another report:
            // release the left button so it does not stay stuck.
            if (penInProximity)
            {
                penInProximity = false;
                MarkStatusDirty();
            }

            SetTip(false);
        }

        private bool IsWindowActive()
        {
            try
            {
                return window != null && window.IsActive.Value;
            }
            catch
            {
                return false;
            }
        }

        // ------------------------------------------------------------------ pen input

        private void OnPenReport(WacomReport report)
        {
            if (disposed)
                return;

            reportsSeen++;

            // Cheap hot-reload check, throttled so that even a 200 Hz pen only stats the config file a few times a second.
            long nowMs = Environment.TickCount64;

            if (nowMs - lastConfigPollMs >= config_poll_min_interval_ms)
            {
                lastConfigPollMs = nowMs;
                ReloadConfigIfChanged();
            }

            WacomConfig cfg = activeConfig;

            if (!Enabled.Value || !cfg.Enabled || !deviceConnected)
            {
                if (penInProximity)
                {
                    penInProximity = false;
                    MarkStatusDirty();
                }

                SetTip(false);
                return;
            }

            if (!report.InProximity)
            {
                // Pen lifted out of range: the tablet stops tracking position and the tip is no longer pressed.
                if (penInProximity)
                {
                    penInProximity = false;
                    MarkStatusDirty();
                }

                SetTip(false);
                return;
            }

            if (!penInProximity)
            {
                penInProximity = true;
                MarkStatusDirty();
            }

            IWindow? w = window;

            if (w == null)
                return;

            var size = w.ClientSize;
            (double mappedX, double mappedY) = WacomMapper.Map(report.RawX, report.RawY, cfg, size.Width, size.Height);

            lastRawX = report.RawX;
            lastRawY = report.RawY;
            lastMappedX = mappedX;
            lastMappedY = mappedY;

            if (!IsWindowActive())
            {
                // Do not feed input into a backgrounded window, but never leave the button held either.
                SetTip(false);
                return;
            }

            reportsMapped++;

            PendingInputs.Enqueue(new MousePositionAbsoluteInput
            {
                Position = new Vector2((float)mappedX, (float)mappedY),
            });

            SetTip(report.Tip);
        }

        /// <summary>
        /// Drives the left mouse button state. Only enqueues an input on an actual edge (press or release), so holding the
        /// pen tip down behaves like holding the left mouse button.
        /// </summary>
        private void SetTip(bool pressed)
        {
            if (pressed == tipHeld)
                return;

            tipHeld = pressed;

            if (pressed)
                pressCount++;

            PendingInputs.Enqueue(new MouseButtonInput(MouseButton.Left, pressed));

            MarkStatusDirty();
            Log(pressed ? "[wacom] tip down -> left button press" : "[wacom] tip up -> left button release", LogLevel.Verbose);
        }

        // ------------------------------------------------------------------ config

        private void EnsureDefaultConfigFile()
        {
            if (File.Exists(configPath))
                return;

            File.WriteAllText(configPath, default_config_template, new UTF8Encoding(false));
            Log("[wacom] created default " + ConfigFileName, LogLevel.Important);
        }

        private void ReloadConfigIfChanged() => ReloadConfig(force: false);

        private void ReloadConfig(bool force)
        {
            try
            {
                var info = new FileInfo(configPath);

                if (!info.Exists)
                {
                    if (force || configFileFound)
                    {
                        configFileFound = false;
                        hasConfigStamp = false;
                        ApplyConfig(WacomConfig.CreateDefault(), null, Array.Empty<string>());
                        Log("[wacom] config file not found; using defaults", LogLevel.Important);
                    }

                    return;
                }

                long stamp = info.LastWriteTimeUtc.Ticks;
                long length = info.Length;

                if (!force && configFileFound && hasConfigStamp && stamp == configStampTicks && length == configStampLength)
                    return;

                // Remember the stamp even when parsing fails: a broken file is not re-parsed on every report, and the
                // last known-good settings stay active until the user saves a fixed file (which changes the stamp).
                configFileFound = true;
                hasConfigStamp = true;
                configStampTicks = stamp;
                configStampLength = length;
                configLastWriteUtc = info.LastWriteTimeUtc;

                string text = ReadConfigText(configPath);

                if (WacomConfig.TryParse(text, out WacomConfig parsed, out string error, out IReadOnlyList<string> warnings))
                {
                    hasLoadedGoodConfig = true;
                    ApplyConfig(parsed, null, warnings);

                    string flat = parsed.ToJson().Replace("\r", string.Empty).Replace("\n", " ");
                    Log($"[wacom] config loaded: {flat}", LogLevel.Important);

                    foreach (string warning in warnings)
                        Log("[wacom] config warning: " + warning, LogLevel.Important);
                }
                else
                {
                    ApplyConfig(activeConfig, error, Array.Empty<string>());
                    Log($"[wacom] config error: {error}; keeping {(hasLoadedGoodConfig ? "the previous settings" : "default settings")}", LogLevel.Important);
                }
            }
            catch (Exception e)
            {
                configError = e.Message;
                MarkStatusDirty();
                Log("[wacom] config read error: " + e.Message, LogLevel.Important);
            }
        }

        private void ApplyConfig(WacomConfig cfg, string? error, IReadOnlyList<string> warnings)
        {
            activeConfig = cfg;
            configError = error;
            configWarnings = warnings ?? Array.Empty<string>();
            MarkStatusDirty();
        }

        private static string ReadConfigText(string path)
        {
            using var stream = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
            using var reader = new StreamReader(stream, Encoding.UTF8, detectEncodingFromByteOrderMarks: true);
            return reader.ReadToEnd();
        }

        // ------------------------------------------------------------------ status file

        // ------------------------------------------------------------------ diagnostics

        /// <summary>
        /// Same as <see cref="InputHandler.Log"/>, but important messages are also appended to
        /// <c>Documents/wacom-tablet-log.txt</c> so the tablet can be diagnosed straight from the Files app
        /// (osu!'s own logs live outside the folder that iOS exposes in Files).
        /// </summary>
        private new void Log(string message, LogLevel level = LogLevel.Verbose, Exception? exception = null)
        {
            base.Log(message, level, exception);

            if (level != LogLevel.Important && level != LogLevel.Error)
                return;

            AppendDiagnosticLog(message, exception);
        }

        private void AppendDiagnosticLog(string message, Exception? exception)
        {
            if (string.IsNullOrEmpty(logPath))
                return;

            try
            {
                string text = $"{DateTime.UtcNow:yyyy-MM-dd HH:mm:ss.fff}Z {message}{(exception != null ? " | " + exception.Message : string.Empty)}{Environment.NewLine}";
                int byteCount = Encoding.UTF8.GetByteCount(text);

                if (logSize < 0)
                    logSize = File.Exists(logPath) ? new FileInfo(logPath).Length : 0;

                if (logSize + byteCount > max_log_bytes)
                {
                    File.Delete(logPath);
                    logSize = 0;
                }

                File.AppendAllText(logPath, text, new UTF8Encoding(false));
                logSize += byteCount;
                logWriteError = null;
            }
            catch (Exception e)
            {
                logWriteError = e.Message;
            }
        }

        private void MarkStatusDirty() => statusDirty = true;

        private void WriteStatusNow()
        {
            statusDirty = false;

            try
            {
                WacomHidManager? h = hid;
                var devices = new List<StatusDevice>();

                if (h != null)
                {
                    foreach (WacomHidDeviceInfo d in h.Devices)
                    {
                        devices.Add(new StatusDevice
                        {
                            Product = d.Product,
                            VendorId = d.VendorId,
                            ProductId = d.ProductId,
                            UsagePage = d.UsagePage,
                            Usage = d.Usage,
                            MaxInputReportSize = d.MaxInputReportSize,
                            MaxFeatureReportSize = d.MaxFeatureReportSize,
                            OpenResult = d.OpenResult,
                        });
                    }
                }

                var snapshot = new StatusSnapshot
                {
                    UpdatedUtc = DateTime.UtcNow.ToString("O"),
                    HandlerEnabled = Enabled.Value,
                    ConfigPath = configPath,
                    ConfigFileFound = configFileFound,
                    ConfigError = configError,
                    ConfigWarnings = configWarnings,
                    ConfigLastWriteUtc = configFileFound ? configLastWriteUtc.ToString("O") : null,
                    Config = activeConfig,
                    HidRunning = h != null && h.IsRunning,
                    HidError = hidStartError ?? h?.LastError,
                    DeviceConnected = deviceConnected,
                    Devices = devices,
                    ReportsSeen = reportsSeen,
                    ReportsMapped = reportsMapped,
                    ReportsParsedByNative = h?.ReportsParsed ?? 0,
                    PressCount = pressCount,
                    PenInProximity = penInProximity,
                    TipHeld = tipHeld,
                    LastRawX = lastRawX,
                    LastRawY = lastRawY,
                    LastMappedX = double.IsNaN(lastMappedX) ? null : Math.Round(lastMappedX, 1),
                    LastMappedY = double.IsNaN(lastMappedY) ? null : Math.Round(lastMappedY, 1),
                    WindowWidth = window?.ClientSize.Width ?? 0,
                    WindowHeight = window?.ClientSize.Height ?? 0,
                    WindowActive = IsWindowActive(),
                    StatusWriteError = statusWriteError,
                    LogWriteError = logWriteError,
                };

                string json = JsonSerializer.Serialize(snapshot, WacomConfig.JsonOptions);
                string tmp = statusPath + ".tmp";

                File.WriteAllText(tmp, json, new UTF8Encoding(false));
                File.Move(tmp, statusPath, true);
                statusWriteError = null;
            }
            catch (Exception e)
            {
                if (statusWriteError != e.Message)
                {
                    statusWriteError = e.Message;
                    Log("[wacom] status write failed: " + e.Message, LogLevel.Verbose);
                }
            }
        }

        private sealed class StatusSnapshot
        {
            public string UpdatedUtc { get; set; } = string.Empty;
            public bool HandlerEnabled { get; set; }
            public string ConfigPath { get; set; } = string.Empty;
            public bool ConfigFileFound { get; set; }
            public string? ConfigError { get; set; }
            public IReadOnlyList<string> ConfigWarnings { get; set; } = Array.Empty<string>();
            public string? ConfigLastWriteUtc { get; set; }
            public WacomConfig Config { get; set; } = new WacomConfig();
            public bool HidRunning { get; set; }
            public string? HidError { get; set; }
            public bool DeviceConnected { get; set; }
            public List<StatusDevice> Devices { get; set; } = new List<StatusDevice>();
            public long ReportsSeen { get; set; }
            public long ReportsMapped { get; set; }
            public long ReportsParsedByNative { get; set; }
            public int PressCount { get; set; }
            public bool PenInProximity { get; set; }
            public bool TipHeld { get; set; }
            public int LastRawX { get; set; }
            public int LastRawY { get; set; }
            public double? LastMappedX { get; set; }
            public double? LastMappedY { get; set; }
            public int WindowWidth { get; set; }
            public int WindowHeight { get; set; }
            public bool WindowActive { get; set; }
            public string? StatusWriteError { get; set; }
            public string? LogWriteError { get; set; }
        }

        private sealed class StatusDevice
        {
            public string Product { get; set; } = string.Empty;
            public long VendorId { get; set; }
            public long ProductId { get; set; }
            public long UsagePage { get; set; }
            public long Usage { get; set; }
            public long MaxInputReportSize { get; set; }
            public long MaxFeatureReportSize { get; set; }
            public int OpenResult { get; set; }
        }
    }
}
