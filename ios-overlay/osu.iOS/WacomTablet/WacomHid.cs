// Wacom tablet support for osu!lazer on iOS (OpenTablet-OSU overlay).
// Licensed under the MIT licence (same as osu!).

using System;
using System.Collections.Generic;
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using System.Text;

namespace osu.iOS.WacomTablet
{
    /// <summary>
    /// Raw IOKit / CoreFoundation bindings used to talk to USB HID devices on iOS.
    /// </summary>
    /// <remarks>
    /// IOKit and CoreFoundation are system frameworks on iOS, so they are opened by absolute path with
    /// <see cref="NativeLibrary.TryLoad(string, out IntPtr)"/> and wired up through a <see cref="DllImportResolver"/>.
    /// That keeps startup failures catchable (instead of crashing the process the first time a P/Invoke is hit) and works
    /// with Mono AOT, which the Release build of osu!iOS uses.
    /// </remarks>
    internal static unsafe class HidNative
    {
        private const string iokit_library = "libIOKit.dylib";
        private const string corefoundation_library = "libCoreFoundation.dylib";

        private const string iokit_path = "/System/Library/Frameworks/IOKit.framework/IOKit";
        private const string corefoundation_path = "/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation";

        internal const uint CFStringEncodingUTF8 = 0x08000100;
        internal const int CFNumberSInt32Type = 3;
        internal const int CFNumberSInt64Type = 4;
        internal const int ReportTypeFeature = 2;

        private static bool initialised;
        private static IntPtr iokit_handle;
        private static IntPtr corefoundation_handle;
        private static IntPtr key_callbacks;
        private static IntPtr value_callbacks;
        private static string? load_error;

        /// <summary>
        /// Loads the frameworks (once). Returns <c>null</c> on success or an error description.
        /// </summary>
        internal static string? Load()
        {
            if (initialised)
                return load_error;

            try
            {
                if (!NativeLibrary.TryLoad(iokit_path, out iokit_handle) || iokit_handle == IntPtr.Zero)
                {
                    load_error = $"could not load {iokit_path}";
                    return load_error;
                }

                if (!NativeLibrary.TryLoad(corefoundation_path, out corefoundation_handle) || corefoundation_handle == IntPtr.Zero)
                {
                    load_error = $"could not load {corefoundation_path}";
                    return load_error;
                }

                key_callbacks = NativeLibrary.GetExport(corefoundation_handle, "kCFTypeDictionaryKeyCallBacks");
                value_callbacks = NativeLibrary.GetExport(corefoundation_handle, "kCFTypeDictionaryValueCallBacks");

                NativeLibrary.SetDllImportResolver(typeof(HidNative).Assembly, Resolve);
                initialised = true;
                load_error = null;
            }
            catch (Exception e)
            {
                load_error = "native init failed: " + e.Message;
            }

            return load_error;
        }

        private static IntPtr Resolve(string libraryName, System.Reflection.Assembly assembly, DllImportSearchPath? searchPath)
        {
            if (libraryName == iokit_library)
                return iokit_handle;

            if (libraryName == corefoundation_library)
                return corefoundation_handle;

            return IntPtr.Zero;
        }

        /// <summary>
        /// The CoreFoundation <c>kCFRunLoopCommonModes</c> string. <c>IOHIDManagerScheduleWithRunLoop</c> stores this
        /// pointer without retaining it, so the framework-provided constant (which lives forever) is used.
        /// </summary>
        internal static IntPtr GetCommonRunLoopMode() => CoreFoundation.CFRunLoop.ModeCommon.Handle;

        internal static IntPtr CreateCFString(string value)
        {
            byte[] utf8 = Encoding.UTF8.GetBytes(value + "\0");

            fixed (byte* ptr = utf8)
                return CFStringCreateWithCString(IntPtr.Zero, ptr, CFStringEncodingUTF8);
        }

        internal static IntPtr CreateMatchingDictionary(int vendorId, int productId)
        {
            IntPtr vendorKey = IntPtr.Zero, productKey = IntPtr.Zero, vendorValue = IntPtr.Zero, productValue = IntPtr.Zero;

            try
            {
                int vid = vendorId;
                int pid = productId;

                vendorKey = CreateCFString("VendorID");
                productKey = CreateCFString("ProductID");
                vendorValue = CFNumberCreate(IntPtr.Zero, CFNumberSInt32Type, &vid);
                productValue = CFNumberCreate(IntPtr.Zero, CFNumberSInt32Type, &pid);

                if (vendorKey == IntPtr.Zero || productKey == IntPtr.Zero || vendorValue == IntPtr.Zero || productValue == IntPtr.Zero)
                    return IntPtr.Zero;

                IntPtr* keys = stackalloc IntPtr[2] { vendorKey, productKey };
                IntPtr* values = stackalloc IntPtr[2] { vendorValue, productValue };

                return CFDictionaryCreate(IntPtr.Zero, keys, values, 2, key_callbacks, value_callbacks);
            }
            finally
            {
                if (vendorKey != IntPtr.Zero) CFRelease(vendorKey);
                if (productKey != IntPtr.Zero) CFRelease(productKey);
                if (vendorValue != IntPtr.Zero) CFRelease(vendorValue);
                if (productValue != IntPtr.Zero) CFRelease(productValue);
            }
        }

        internal static string? GetStringProperty(IntPtr device, string key)
        {
            IntPtr cfKey = CreateCFString(key);
            if (cfKey == IntPtr.Zero)
                return null;

            try
            {
                IntPtr value = IOHIDDeviceGetProperty(device, cfKey);

                if (value == IntPtr.Zero || CFGetTypeID(value) != CFStringGetTypeID())
                    return null;

                byte* buffer = stackalloc byte[256];
                buffer[0] = 0;

                if (CFStringGetCString(value, buffer, 256, CFStringEncodingUTF8) == 0)
                    return null;

                return Marshal.PtrToStringUTF8((IntPtr)buffer);
            }
            finally
            {
                CFRelease(cfKey);
            }
        }

        internal static long GetIntProperty(IntPtr device, string key, long fallback = -1)
        {
            IntPtr cfKey = CreateCFString(key);
            if (cfKey == IntPtr.Zero)
                return fallback;

            try
            {
                IntPtr value = IOHIDDeviceGetProperty(device, cfKey);

                if (value == IntPtr.Zero || CFGetTypeID(value) != CFNumberGetTypeID())
                    return fallback;

                long result = 0;
                return CFNumberGetValue(value, CFNumberSInt64Type, &result) != 0 ? result : fallback;
            }
            finally
            {
                CFRelease(cfKey);
            }
        }

        // ---------------------------------------------------------------- CoreFoundation

        [DllImport(corefoundation_library, EntryPoint = "CFRelease")]
        internal static extern void CFRelease(IntPtr cf);

        [DllImport(corefoundation_library, EntryPoint = "CFGetTypeID")]
        internal static extern nint CFGetTypeID(IntPtr cf);

        [DllImport(corefoundation_library, EntryPoint = "CFStringCreateWithCString")]
        internal static extern IntPtr CFStringCreateWithCString(IntPtr allocator, byte* cString, uint encoding);

        [DllImport(corefoundation_library, EntryPoint = "CFStringGetCString")]
        internal static extern byte CFStringGetCString(IntPtr theString, byte* buffer, nint bufferSize, uint encoding);

        [DllImport(corefoundation_library, EntryPoint = "CFStringGetTypeID")]
        internal static extern nint CFStringGetTypeID();

        [DllImport(corefoundation_library, EntryPoint = "CFNumberCreate")]
        internal static extern IntPtr CFNumberCreate(IntPtr allocator, nint theType, void* valuePtr);

        [DllImport(corefoundation_library, EntryPoint = "CFNumberGetValue")]
        internal static extern byte CFNumberGetValue(IntPtr number, nint theType, void* valuePtr);

        [DllImport(corefoundation_library, EntryPoint = "CFNumberGetTypeID")]
        internal static extern nint CFNumberGetTypeID();

        [DllImport(corefoundation_library, EntryPoint = "CFDictionaryCreate")]
        internal static extern IntPtr CFDictionaryCreate(IntPtr allocator, IntPtr* keys, IntPtr* values, nint numValues, IntPtr keyCallBacks, IntPtr valueCallBacks);

        [DllImport(corefoundation_library, EntryPoint = "CFRunLoopGetMain")]
        internal static extern IntPtr CFRunLoopGetMain();

        // ---------------------------------------------------------------- IOKit HID

        [DllImport(iokit_library, EntryPoint = "IOHIDManagerCreate")]
        internal static extern IntPtr IOHIDManagerCreate(IntPtr allocator, uint options);

        [DllImport(iokit_library, EntryPoint = "IOHIDManagerSetDeviceMatching")]
        internal static extern void IOHIDManagerSetDeviceMatching(IntPtr manager, IntPtr matching);

        [DllImport(iokit_library, EntryPoint = "IOHIDManagerRegisterDeviceMatchingCallback")]
        internal static extern void IOHIDManagerRegisterDeviceMatchingCallback(IntPtr manager, IntPtr callback, IntPtr context);

        [DllImport(iokit_library, EntryPoint = "IOHIDManagerRegisterDeviceRemovalCallback")]
        internal static extern void IOHIDManagerRegisterDeviceRemovalCallback(IntPtr manager, IntPtr callback, IntPtr context);

        [DllImport(iokit_library, EntryPoint = "IOHIDManagerRegisterInputReportCallback")]
        internal static extern void IOHIDManagerRegisterInputReportCallback(IntPtr manager, IntPtr callback, IntPtr context);

        [DllImport(iokit_library, EntryPoint = "IOHIDManagerScheduleWithRunLoop")]
        internal static extern void IOHIDManagerScheduleWithRunLoop(IntPtr manager, IntPtr runLoop, IntPtr runLoopMode);

        [DllImport(iokit_library, EntryPoint = "IOHIDManagerUnscheduleFromRunLoop")]
        internal static extern void IOHIDManagerUnscheduleFromRunLoop(IntPtr manager, IntPtr runLoop, IntPtr runLoopMode);

        [DllImport(iokit_library, EntryPoint = "IOHIDManagerOpen")]
        internal static extern int IOHIDManagerOpen(IntPtr manager, uint options);

        [DllImport(iokit_library, EntryPoint = "IOHIDManagerClose")]
        internal static extern int IOHIDManagerClose(IntPtr manager, uint options);

        [DllImport(iokit_library, EntryPoint = "IOHIDDeviceGetProperty")]
        internal static extern IntPtr IOHIDDeviceGetProperty(IntPtr device, IntPtr key);

        [DllImport(iokit_library, EntryPoint = "IOHIDDeviceSetReport")]
        internal static extern int IOHIDDeviceSetReport(IntPtr device, int reportType, nint reportId, byte* report, nint reportLength);
    }

    /// <summary>
    /// Describes a HID device matched by <see cref="WacomHidManager"/>.
    /// </summary>
    internal sealed class WacomHidDeviceInfo
    {
        public IntPtr Device { get; init; }
        public string Product { get; init; } = string.Empty;
        public long VendorId { get; init; }
        public long ProductId { get; init; }
        public long UsagePage { get; init; }
        public long Usage { get; init; }
        public long MaxInputReportSize { get; init; }
        public long MaxFeatureReportSize { get; init; }
        public int OpenResult { get; init; }
    }

    /// <summary>
    /// Watches USB HID devices with a given vendor/product id using a private <c>IOHIDManager</c> and forwards decoded
    /// CTL-672 pen reports. All callbacks run on the main run loop (the same thread the game runs on).
    /// </summary>
    /// <remarks>
    /// The manager itself opens the matched devices, installs its own input-report buffer and schedules them on the run
    /// loop (see Apple's IOHIDManager.c), so no per-device open/registration is needed. The Wacom feature init report
    /// (0x02 0x02) is sent from the device-matching callback, at which point the device is already open.
    /// </remarks>
    internal sealed class WacomHidManager : IDisposable
    {
        private readonly Action<WacomReport> onReport;
        private readonly Action onDevicesChanged;
        private readonly Action<string> log;

        private readonly List<WacomHidDeviceInfo> devices = new List<WacomHidDeviceInfo>();

        private static WacomHidManager? current;

        private IntPtr manager;
        private bool running;
        private bool disposed;
        private int configuredVendorId;
        private int configuredProductId;
        private string? lastError;
        private long reportsReceived;
        private long reportsParsed;
        private int unparsedLogged;

        public WacomHidManager(Action<WacomReport> onReport, Action onDevicesChanged, Action<string> log)
        {
            this.onReport = onReport;
            this.onDevicesChanged = onDevicesChanged;
            this.log = log;
        }

        public bool IsRunning => running;

        public int VendorId => configuredVendorId;

        public int ProductId => configuredProductId;

        public string? LastError => lastError;

        public long ReportsReceived => reportsReceived;

        public long ReportsParsed => reportsParsed;

        public IReadOnlyList<WacomHidDeviceInfo> Devices => devices;

        /// <summary>Number of matched devices that were opened successfully by the manager.</summary>
        public int OpenedDeviceCount
        {
            get
            {
                int count = 0;

                foreach (var d in devices)
                {
                    if (d.OpenResult == 0)
                        count++;
                }

                return count;
            }
        }

        /// <summary>
        /// Starts (or restarts, if the ids changed) listening for the given vendor/product id.
        /// Must be called on the main thread.
        /// </summary>
        public bool Start(int vendorId, int productId)
        {
            if (disposed)
                throw new ObjectDisposedException(nameof(WacomHidManager));

            if (running && configuredVendorId == vendorId && configuredProductId == productId)
                return true;

            Stop();

            string? nativeError = HidNative.Load();

            if (nativeError != null)
            {
                lastError = nativeError;
                SafeLog("[hid] " + nativeError);
                return false;
            }

            IntPtr matching = HidNative.CreateMatchingDictionary(vendorId, productId);

            if (matching == IntPtr.Zero)
            {
                lastError = "could not create HID matching dictionary";
                SafeLog("[hid] " + lastError);
                return false;
            }

            IntPtr newManager = HidNative.IOHIDManagerCreate(IntPtr.Zero, 0);

            if (newManager == IntPtr.Zero)
            {
                HidNative.CFRelease(matching);
                lastError = "IOHIDManagerCreate failed";
                SafeLog("[hid] " + lastError);
                return false;
            }

            // SetDeviceMatching copies/retains whatever it needs, so the dictionary can be released right after.
            HidNative.IOHIDManagerSetDeviceMatching(newManager, matching);
            HidNative.CFRelease(matching);

            manager = newManager;
            configuredVendorId = vendorId;
            configuredProductId = productId;
            lastError = null;
            devices.Clear();
            reportsReceived = 0;
            reportsParsed = 0;
            unparsedLogged = 0;
            current = this;
            running = true;

            try
            {
                IntPtr runLoop = HidNative.CFRunLoopGetMain();
                IntPtr mode = HidNative.GetCommonRunLoopMode();

                // Register everything before opening: IOHIDManagerOpen plus the first enumeration deliver reports and
                // device-matched callbacks on the run loop only, but registering first is the documented order.
                HidNative.IOHIDManagerRegisterDeviceMatchingCallback(manager, DeviceMatchedCallback, IntPtr.Zero);
                HidNative.IOHIDManagerRegisterDeviceRemovalCallback(manager, DeviceRemovedCallback, IntPtr.Zero);
                HidNative.IOHIDManagerRegisterInputReportCallback(manager, InputReportCallback, IntPtr.Zero);
                HidNative.IOHIDManagerScheduleWithRunLoop(manager, runLoop, mode);

                int ret = HidNative.IOHIDManagerOpen(manager, 0);

                if (ret != 0)
                {
                    lastError = $"IOHIDManagerOpen failed (IOReturn 0x{ret:X8})";
                    SafeLog("[hid] " + lastError);
                    Stop();
                    return false;
                }
            }
            catch (Exception e)
            {
                lastError = "HID start failed: " + e.Message;
                SafeLog("[hid] " + lastError);
                Stop();
                return false;
            }

            SafeLog($"[hid] listening for USB HID device {vendorId:X4}:{productId:X4} on the main run loop");
            return true;
        }

        /// <summary>
        /// Stops listening and closes the manager. Safe to call multiple times.
        /// </summary>
        public void Stop()
        {
            if (ReferenceEquals(current, this))
                current = null;

            bool wasRunning = running;
            running = false;

            IntPtr mgr = manager;
            manager = IntPtr.Zero;

            if (mgr != IntPtr.Zero)
            {
                try
                {
                    HidNative.IOHIDManagerClose(mgr, 0);
                }
                catch (Exception e)
                {
                    SafeLog("[hid] IOHIDManagerClose failed: " + e.Message);
                }

                try
                {
                    HidNative.CFRelease(mgr);
                }
                catch (Exception e)
                {
                    SafeLog("[hid] CFRelease(manager) failed: " + e.Message);
                }
            }

            devices.Clear();

            if (wasRunning)
                SafeLog("[hid] stopped");
        }

        public void Dispose()
        {
            if (disposed)
                return;

            Stop();
            disposed = true;
        }

        private void SafeLog(string message)
        {
            try
            {
                log(message);
            }
            catch
            {
                // logging must never take the input path down
            }
        }

        // ---------------------------------------------------------------- native callbacks

        private static unsafe IntPtr DeviceMatchedCallback => (IntPtr)(delegate* unmanaged[Cdecl]<IntPtr, int, IntPtr, IntPtr, void>)&OnDeviceMatched;

        private static unsafe IntPtr DeviceRemovedCallback => (IntPtr)(delegate* unmanaged[Cdecl]<IntPtr, int, IntPtr, IntPtr, void>)&OnDeviceRemoved;

        private static unsafe IntPtr InputReportCallback => (IntPtr)(delegate* unmanaged[Cdecl]<IntPtr, int, IntPtr, int, uint, byte*, nint, void>)&OnInputReport;

        [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
        private static void OnDeviceMatched(IntPtr context, int result, IntPtr sender, IntPtr device)
        {
            WacomHidManager? self = current;

            if (self == null)
                return;

            try
            {
                self.HandleDeviceMatched(device, result);
            }
            catch (Exception e)
            {
                self.SafeLog("[hid] device matched handler error: " + e.Message);
            }
        }

        [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
        private static void OnDeviceRemoved(IntPtr context, int result, IntPtr sender, IntPtr device)
        {
            WacomHidManager? self = current;

            if (self == null)
                return;

            try
            {
                self.HandleDeviceRemoved(device);
            }
            catch (Exception e)
            {
                self.SafeLog("[hid] device removed handler error: " + e.Message);
            }
        }

        [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
        private static unsafe void OnInputReport(IntPtr context, int result, IntPtr sender, int reportType, uint reportId, byte* report, nint reportLength)
        {
            WacomHidManager? self = current;

            if (self == null || !self.running)
                return;

            try
            {
                if (report == null || reportLength <= 0 || reportLength > 1024)
                    return;

                self.HandleInputReport(new ReadOnlySpan<byte>(report, (int)reportLength));
            }
            catch (Exception e)
            {
                self.SafeLog("[hid] input report handler error: " + e.Message);
            }
        }

        // ---------------------------------------------------------------- handlers (main thread)

        private void HandleInputReport(ReadOnlySpan<byte> raw)
        {
            reportsReceived++;

            if (WacomReportParser.TryParse(raw, out WacomReport report))
            {
                reportsParsed++;
                onReport(report);
                return;
            }

            if (unparsedLogged < 4)
            {
                unparsedLogged++;
                SafeLog($"[hid] ignored input report id=0x{raw[0]:X2} len={raw.Length}: {Convert.ToHexString(raw.Slice(0, Math.Min(raw.Length, 16)))}");
            }
        }

        private unsafe void HandleDeviceMatched(IntPtr device, int openResult)
        {
            if (device == IntPtr.Zero)
                return;

            if (devices.Exists(d => d.Device == device))
                return;

            var info = new WacomHidDeviceInfo
            {
                Device = device,
                Product = HidNative.GetStringProperty(device, "Product") ?? "unknown",
                VendorId = HidNative.GetIntProperty(device, "VendorID"),
                ProductId = HidNative.GetIntProperty(device, "ProductID"),
                UsagePage = HidNative.GetIntProperty(device, "PrimaryUsagePage"),
                Usage = HidNative.GetIntProperty(device, "PrimaryUsage"),
                MaxInputReportSize = HidNative.GetIntProperty(device, "MaxInputReportSize"),
                MaxFeatureReportSize = HidNative.GetIntProperty(device, "MaxFeatureReportSize"),
                OpenResult = openResult,
            };

            devices.Add(info);

            SafeLog($"[hid] device matched: \"{info.Product}\" vid=0x{info.VendorId:X4} pid=0x{info.ProductId:X4} usagePage=0x{info.UsagePage:X} usage=0x{info.Usage:X} maxInput={info.MaxInputReportSize} maxFeature={info.MaxFeatureReportSize} openResult=0x{openResult:X8}");

            if (openResult != 0)
            {
                SafeLog("[hid] the device could not be opened (missing HID entitlement or already claimed by another process)");
                onDevicesChanged?.Invoke();
                return;
            }

            // Ask the tablet to start sending pen reports. Same feature report OpenTabletDriver sends for the CTL-672
            // ("AgI=" = 0x02 0x02: report id 0x02, mode byte 0x02). For numbered reports IOHIDDeviceSetReport expects
            // the report id as the first byte of the buffer and as the reportID argument.
            byte* initReport = stackalloc byte[2] { 0x02, 0x02 };
            int ret = HidNative.IOHIDDeviceSetReport(device, HidNative.ReportTypeFeature, 0x02, initReport, 2);

            if (ret == 0)
                SafeLog("[hid] pen mode feature report sent (0x02 0x02)");
            else
                SafeLog($"[hid] feature init report failed (IOReturn 0x{ret:X8}); pen reports may still work");

            onDevicesChanged?.Invoke();
        }

        private void HandleDeviceRemoved(IntPtr device)
        {
            int removed = devices.RemoveAll(d => d.Device == device);

            if (removed > 0)
            {
                SafeLog($"[hid] device removed ({devices.Count} remaining)");
                onDevicesChanged?.Invoke();
            }
        }
    }
}
