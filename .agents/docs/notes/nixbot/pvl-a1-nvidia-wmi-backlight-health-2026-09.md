# `pvl-a1` NVIDIA WMI backlight health failure, 2026-09

## Incident

Nixbot run `aFBveq`, started September 2, 2026 at `16:34:49 +0800`, switched
`pvl-a1` to
`r3a64n79ib38fzra6h1cqf29kv7vjajw-nixos-system-pvl-a1-26.05.20260831.5dfba62`.
Build, closure copy, activation, profile promotion, and bootloader update
succeeded. The run was summarized as `FAIL (health)` because the post-switch
health check found:

```text
systemd-backlight@backlight:nvidia_wmi_ec_backlight.service loaded failed failed
```

Retained diagnostics are under `/var/tmp/nixbot/diag-aFBveq`.

## Why the pre-switch reset did not hide it

The reset worked. At `14:08:20 +0530`, the retained deploy output and target
journal show Nixbot listing this exact failed unit and running the unscoped
`systemctl reset-failed`. That operation clears the recorded failed state; it
does not fix the service, prevent later activation, or exempt the unit from the
post-switch check.

The target submitted activation at `14:08:40 +0530` and completed it at
`14:08:44 +0530`. At `14:09:11 +0530`, `systemd-logind` attempted to write a new
brightness through `nvidia_wmi_ec_backlight` and received `EIO`. The device's
udev state carries
`SYSTEMD_WANTS=systemd-backlight@backlight:nvidia_wmi_ec_backlight.service`, so
the now-reset instance was eligible to start again. Its restore write failed
five times and ended in `start-limit-hit`; the health check therefore observed a
new post-reset failure.

This is the intended reset/health semantic. Ignoring a unit merely because the
same name failed before the switch would also hide services that genuinely fail
again during activation.

## Hardware-facing cause

On the booted Linux 7.2.2 system, the kernel driver reports:

```text
nvidia-wmi-ec-backlight ...: EC backlight control failed: AE_NOT_FOUND
```

The NVIDIA WMI backlight device remains readable and reports current brightness,
but writes through its ACPI/WMI level method fail and are surfaced to userspace
as `EIO`. During validation it was the only device currently exposed under
`/sys/class/backlight`; `amdgpu` logged that it skipped DM backlight
registration, and NVIDIA modeset logged that no NVIDIA native backlight was
available. Physical or firmware-mediated brightness changes can still update the
readable value, so apparent panel brightness changes do not prove that the
userspace write path works.

The same boot recorded this failure at initial backlight restore and after
subsequent failed-state resets. It is therefore a persistent firmware/kernel
interface problem exposed by fresh brightness activity, not stale systemd state
surviving Nixbot's reset.

## September remedy options

Keep the general Nixbot health behavior fail-closed. Do not add a global
backlight exception or a post-switch `reset-failed`, because either would hide
new service failures.

The September workaround kept the failure visible but excluded it from the
system-unit verdict through an exact-name `pvl-a1` inventory entry:

```nix
pvl-a1 = {
  healthCheck.ignore = [
    "systemd-backlight@backlight:nvidia_wmi_ec_backlight.service"
  ];
};
```

Nixbot validated the list and logged exact matches as ignored host policy. The
workaround did not affect user units, similarly named units, activation
diagnostics, or other hosts.

Alternatively, resolve the underlying behavior declaratively on `pvl-a1` after
validating the desired brightness path:

1. Select a working kernel/firmware backlight interface so software brightness
   writes and restore both succeed.
2. If firmware keys are the intended control path and restore through this
   instance is deliberately unnecessary, suppress only
   `systemd-backlight@backlight:nvidia_wmi_ec_backlight.service` on `pvl-a1`.
   This gives up systemd save/restore for that device and does not repair
   `systemd-logind` writes, so it needs an interactive brightness validation.

## September validation

Regression coverage at the time checked valid canonical-resource resolution,
invalid-policy rejection, exact matching, continued failure for similar system
units and user units, multi-unit remote quoting, successful-but-visible ignored
failures, and normalized console output. The packaged Nixbot helper check passed
all 245 tests. The repository diff lint also passed its no-IFD root-output
checks and evaluated all seven affected NixOS hosts.

Diagnosis and implementation made no live unit-state, kernel-module, firmware,
or deployment change.

## 2026-10 follow-up: suppressing the instance

The Nixbot exception kept the failure visible but left the restart storm in
place.

- Retained journal: 5099 `exit-code`, 1780 `start-limit-hit`, 0 successful runs.
- Every successful backlight run belongs to a superseded device
  (`backlight:nvidia_0`, 6 lines, last 2026-07-18) or the ASUS keyboard
  backlight → this instance never worked.
- Each udev/logind trigger costs five failed starts inside the early-boot
  window, enough churn to re-run unrelated one-shots
  (`../hosts/pvl-swap-auto-start-limit-race-2026-10.md`).

Remedy option 2 implemented in `lib/devices/asus-fa401wv.nix` (`pvl-a1` only):
an instance drop-in that skips instead of failing.

```nix
systemd.services."systemd-backlight@backlight:nvidia_wmi_ec_backlight" = {
  overrideStrategy = "asDropin";
  unitConfig.ConditionPathExists = "!/sys/class/backlight/nvidia_wmi_ec_backlight";
};
```

- `overrideStrategy = "asDropin"` required: the package ships the
  `systemd-backlight@.service` template, not this instance; a full generated
  unit would shadow it.
- `pvl-l5` exposes the same device but writes succeed → keeps the unmodified
  template, no drop-in.
- Trade-off (remedy boundary above): systemd save/restore for that one device is
  gone. Firmware brightness keys and logind sysfs writes unaffected; userspace
  writes already fail with `EIO`.
- Option 1 (working backlight interface) still open; needs the interactive
  validation above — a wrong `acpi_backlight=` can leave the panel unusable.
- The October change deliberately retained A1's now-redundant inventory entry.

## Migration candidate: generation-owned rollout health

`ab/system/hardware/devices/asus-fa401wv.nix` adds `rolloutHealth = "ignore"`
inside the exact instance drop-in shown above. The negated sysfs condition still
skips the restore when the device exists; `asDropin` still preserves the vendor
template. The new setting changes the rollout verdict, not brightness handling.
Only `pvl-a1` imports this hardware profile; `pvl-l5` is unchanged. Outside
fleet-managed configurations the standalone profile still installs the same
drop-in without requiring the rollout option.

Local evaluation of the scoped A1 candidate produced exactly one rollout marker:
`ignore/system/systemd-backlight@backlight:nvidia_wmi_ec_backlight.service`
under `/etc/abird/fleet/rollout-health/`. Its rendered drop-in retained the
original `ConditionPathExists`; the inventory contained no A1 exception. Use a
marker-aware controller for the first rollout without that entry. Older
generations have no marker from this edit; no live rollout was performed.

This is an ownership change for A1, not an inventory API deprecation. For units
the host cannot modify, `healthCheck.ignore` remains supported: log the exact
failed system unit but omit it from that host's failed-system verdict. It does
not ignore transitions or user units. A1 does not declare both.
