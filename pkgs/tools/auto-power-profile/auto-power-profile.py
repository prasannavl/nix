"""Set the default profile on observed AC/battery changes."""

import argparse
import sys

from gi.repository import Gio, GLib

UPOWER = "org.freedesktop.UPower"
PPD = "org.freedesktop.UPower.PowerProfiles"
PROPERTIES = "org.freedesktop.DBus.Properties"
TIMEOUT_MS = 2000


def target_profile(on_battery):
    return "power-saver" if on_battery else "balanced"


class AutoProfile:
    def __init__(self, bus, upower, profiles):
        self.bus = bus
        self.upower = upower
        self.profiles = profiles
        self.previous = None

    def reconcile(self):
        source = self.upower.get_cached_property("OnBattery")
        owner = self.upower.get_name_owner()
        before = self.previous
        self.previous = (
            None if owner is None or source is None else (owner, source.get_boolean())
        )
        if (
            not before
            or not self.previous
            or before[0] != owner
            or before == self.previous
        ):
            return

        on_battery = self.previous[1]
        edge = "AC -> battery" if on_battery else "battery -> AC"
        target = target_profile(on_battery)
        try:
            result = self.select_profile(target)
        except GLib.Error as exc:
            detail = " ".join(exc.message.split())
            print(
                f"{edge}: request for {target} failed ({detail})",
                file=sys.stderr,
                flush=True,
            )
        else:
            print(f"{edge}: {result}", flush=True)

    def select_profile(self, target):
        owner = self.profiles.get_name_owner()
        if owner is None:
            return f"skipped {target} (power-profiles-daemon unavailable)"
        (props,) = self.call(owner, "GetAll", GLib.Variant("(s)", (PPD,))).unpack()
        active = props.get("ActiveProfile")
        if active is None or "ActiveProfileHolds" not in props:
            return f"skipped {target} (profile state unavailable)"
        if props["ActiveProfileHolds"]:
            return f"kept {active} (profile held; wanted {target})"
        if target == active:
            return f"kept {active} (already selected)"
        value = GLib.Variant("s", target)
        self.call(owner, "Set", GLib.Variant("(ssv)", (PPD, "ActiveProfile", value)))
        return f"profile {active} -> {target}"

    def call(self, owner, method, params):
        # Same daemon instance for read + write.
        return self.bus.call_sync(
            owner,
            self.profiles.get_object_path(),
            PROPERTIES,
            method,
            params,
            None,
            Gio.DBusCallFlags.NO_AUTO_START,
            TIMEOUT_MS,
            None,
        )


def proxy(bus, name, flags=Gio.DBusProxyFlags.NONE):
    return Gio.DBusProxy.new_sync(
        bus,
        flags | Gio.DBusProxyFlags.DO_NOT_AUTO_START,
        None,
        name,
        "/" + name.replace(".", "/"),
        name,
        None,
    )


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--dry-run",
        action="store_true",
        help="print the target profile without setting it",
    )
    args = parser.parse_args()
    try:
        return run(args.dry_run)
    except GLib.Error as exc:
        print(f"D-Bus: {exc.message}", file=sys.stderr)
        return 1


def run(dry_run):
    bus = Gio.bus_get_sync(Gio.BusType.SYSTEM, None)
    bus.set_exit_on_close(False)
    upower = proxy(bus, UPOWER, Gio.DBusProxyFlags.GET_INVALIDATED_PROPERTIES)
    if dry_run:
        on_battery = upower.get_cached_property("OnBattery")
        if not upower.get_name_owner() or on_battery is None:
            print("UPower did not report a power source", file=sys.stderr)
            return 1
        print(target_profile(on_battery.get_boolean()))
        return 0

    profiles = proxy(
        bus,
        PPD,
        Gio.DBusProxyFlags.DO_NOT_LOAD_PROPERTIES
        | Gio.DBusProxyFlags.DO_NOT_CONNECT_SIGNALS,
    )
    policy = AutoProfile(bus, upower, profiles)
    loop = GLib.MainLoop()

    def observe(*_):
        policy.reconcile()

    def changed(_proxy, changes, invalidated):
        if (
            changes.lookup_value("OnBattery", None) is not None
            or "OnBattery" in invalidated
        ):
            observe()

    bus.connect("closed", lambda *_: loop.quit())
    upower.connect("g-properties-changed", changed)
    upower.connect("notify::g-name-owner", observe)
    observe()
    if not bus.is_closed():
        loop.run()
    print("System D-Bus disconnected; exiting", file=sys.stderr)
    return 1


if __name__ == "__main__":
    sys.exit(main())
