# Fluidity

Fluidity is a focused iOS app for tuning SpringBoard's app open/close animation
speed and transition wallpaper zoom live. It uses the Terminus kernel exploit.

> **已添加对 iPhone 15 Pro Max（15pm，`iPhone16,2`）iOS 27.0.1（`24A446`）系统的适配，并加入应用切换壁纸缩放。**
> **iPhone 15 Pro Max (15pm, `iPhone16,2`) / iOS 27.0.1 (`24A446`) support added, with live app-transition wallpaper zoom.**
>
> 未签名 IPA：[latest release](https://github.com/yc2334756386-tech/Fluidity-15PM/releases/latest/download/Fluidity-unsigned.ipa)

## Supported devices

Animation speed and wallpaper zoom controls are available only on the exact
device/build pairs with a verified offset table:

| Device | iOS version | Build |
| --- | --- | --- |
| iPhone Duo (`iPhone19,4`) | 27.1 | `24A94425` |
| iPhone 18 Pro (`iPhone19,2`) | 27.0.1 | `24A446` |
| iPhone 17 Pro (`iPhone18,1`) | 27.2.1 | `24B156` |
| iPhone 15 Pro Max (`iPhone16,2`) | 27.0.1 | `24A446` |

On `iPhone16,2` / `24A446`, the `proc_task` and `thread_ro` task offsets are
resolved from the live kernel at runtime.

## Usage

1. Build and install `Fluidity.xcodeproj`, or install the latest unsigned IPA
   from the download link above.
2. Choose the open and close animation speeds (`1.00x` is stock; lower values
   are slower and smoother, higher values are faster) and tap **应用动画速度**.
3. In **壁纸缩放**, toggle **打开/关闭应用时启用壁纸缩放**, then tap
   **应用壁纸缩放**. This restores the legacy `1.20x` transition zoom
   (disabled uses the current `1.00x` default).
4. In **温控**, toggle **解除温控限制** and tap the thermal button. This calls
   `thermalmonitord`'s `CommonProduct` and requests the `nominal` thermal
   simulation mode. The displayed thermal state comes from
   `ProcessInfo.thermalState` and is refreshed by
   `thermalStateDidChangeNotification`; the apply log records
   `THERMAL PASS/FAIL` and the simulation value. If the process has no
   `CommonProduct` object, the action reports a failure without changing the
   system state.
5. A log is written to `Documents/Fluidity.log` and can be viewed from the
   status section in the app.

Fluidity resolves KASLR, initializes the kernel read/write primitive, connects
to its in-process foreground worker, and uses RemoteCall to divide SpringBoard's
live `SBFluidSwitcherAnimationSettings` response values by the chosen speed. The
wallpaper zoom control edits the live `SBFluidSwitcherAnimationSettings`
`wallpaperScaleInApplication` value and installs the full-screen app-floor
implementation on `SBFullScreenToHomeIconZoomSwitcherModifier` and
`SBHomeScreenZoomSwitcherModifier`, so both opening and closing icon zoom
transitions use it. The iOS 18 app animation and Control Center animation
controls, and their bundled animation dylibs, were removed because they did
not work reliably on iOS 27. The cleanup path re-reads the live `thread_ro`
before clearing its exception-handler pointer, so an app exit no longer leaves
a stale handler pointing into the exited app.

Settings are applied live for the current SpringBoard session. If an apply
fails, reboot before retrying. The app interface is localized to Simplified
Chinese.

## Known limitations on iOS 27

The following requests are documented but not exposed as toggles, because no
usable settings switch is exposed and Fluidity's RemoteCall path cannot inject
code into replayd:

- **1080p screen-recording cap:** replayd skips its hardware resolution limiter
  for system recordings (sessionType 5), so a settings-only cap has no effect.
- **iOS 18-style pull-down UI (Control Center and Notification Center):** the
  old UI classes are gone and ControlCenterUI has no style switch.
- **Thermal control is experimental:** it depends on `thermalmonitord` exposing
  `CommonProduct`; the app shows the request result and the current
  `ProcessInfo` thermal state, but cannot prove that every thermal mitigation
  was lifted.
## Building

- Open `Fluidity.xcodeproj` in Xcode and set your development team.
- The target builds for `arm64e` and iOS 27.0+.
- The kernelcache is downloaded on demand from Apple's firmware CDN by the
  vendored `libgrabkernel2` and cached under the app's Caches directory.

## Cloud build

Every push to `main` builds on GitHub Actions with both `macos-latest` and
`macos-15-intel` runners. Both upload unsigned IPA artifacts, and the
`macos-latest` build publishes a new GitHub Release. The link at the top always
resolves to the latest `Fluidity-unsigned.ipa`.

## Layout

- `Fluidity/FluidityApp.swift`, `ContentView.swift` — SwiftUI interface
- `Fluidity/FluidityRun.m`, `bridging_header.h` — apply pipeline and UI phases
- `Fluidity/remotecall/duo_milestone.{h,m}` — RemoteCall core, animation speed, wallpaper zoom, and thermal control
- `Fluidity/remotecall/duo_worker_io.{h,m}` — authenticated worker I/O
- `Fluidity/remotecall/offsets_24a94425.h` — exact x1 target layouts
- `sources/krw`, `sources/kaslr` — Terminus kernel read/write and KASLR recovery
- `resources/` — ANE HWX templates
- `third_party/` — libgrabkernel2 and partial (MIT)

## Credits

Based on Terminus by 0xjohnny.

- 0xjohnny for the ANE kernel exploit
- ecc521 for the freed-page KASLR slide resolver
- forcequit for the RemoteCall work
- htrowii for ANE research
- weezerOSINT and Zword
- Alfie CG for libgrabkernel2
- opa334 for XPF and Dopamine
- wh1te4ever for darksword-kexploit-fun
- Siguza for libkrw

## License

Fluidity is licensed under the GNU General Public License 3.0. See
[`LICENSE.txt`](LICENSE.txt). Vendored dependencies keep their own licenses in
`third_party/`.
