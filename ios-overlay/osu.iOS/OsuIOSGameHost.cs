// Wacom tablet support for osu!lazer on iOS (OpenTablet-OSU overlay).
// Licensed under the MIT licence (same as osu!).

using System.Collections.Generic;
using System.Linq;
using osu.Framework.Input.Handlers;
using osu.Framework.Input.Handlers.Mouse;
using osu.Framework.Input.Handlers.Tablet;
using osu.Framework.iOS;
using osu.iOS.WacomTablet;

namespace osu.iOS
{
    /// <summary>
    /// The regular iOS game host, with the Wacom USB tablet handler added to the input pipeline.
    /// </summary>
    /// <remarks>
    /// <see cref="WacomTabletHandler"/> is inserted immediately before the regular <see cref="MouseHandler"/> so that the
    /// default handler ordering gives the tablet priority over any mouse-like reports from the same device.
    /// <see cref="OpenTabletDriverHandler"/> is dropped: it looks for a local OpenTabletDriver daemon, which cannot exist
    /// on iOS, and would only add startup delay and log noise.
    /// </remarks>
    public class OsuIOSGameHost : IOSGameHost
    {
        protected override IEnumerable<InputHandler> CreateAvailableInputHandlers()
        {
            List<InputHandler> handlers = base.CreateAvailableInputHandlers().ToList();

            handlers.RemoveAll(h => h is OpenTabletDriverHandler);

            int mouseIndex = handlers.FindIndex(h => h is MouseHandler);

            if (mouseIndex >= 0)
                handlers.Insert(mouseIndex, new WacomTabletHandler());
            else
                handlers.Add(new WacomTabletHandler());

            return handlers;
        }
    }
}
