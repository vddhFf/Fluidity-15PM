#import <Foundation/Foundation.h>

#import "krw.h"
#import "duo_worker_io.h"

NS_ASSUME_NONNULL_BEGIN

/// True only for exact, statically verified arm64e.x1 layouts.
FOUNDATION_EXPORT BOOL krw_duo_remotecall_milestone_is_supported(void);

/// Layout-correct pointer helpers for the worker-side TRO script.
FOUNDATION_EXPORT BOOL RCDuoWorkerIsKernelPointer(uint64_t value);
FOUNDATION_EXPORT uint64_t RCDuoWorkerCanonicalizePointer(uint64_t raw);

/// Routes this module's mapped I/O through the authenticated foreground
/// worker. A failed RPC never falls back to controller-local ANE I/O.
FOUNDATION_EXPORT BOOL krw_duo_attach_worker_io(
    RCDuoWorkerIO *io, NSError **error);
FOUNDATION_EXPORT void krw_duo_detach_worker_io(void);
FOUNDATION_EXPORT BOOL krw_duo_worker_io_quarantined(void);

/// Applies SpringBoard's live SBFluidSwitcherAnimationSettings response values
/// through RemoteCall without hooking or respring. The shared RemoteCall setup
/// retains boot-scoped exception state.
FOUNDATION_EXPORT BOOL krw_duo_apply_animation_speed(
    BOOL enabled, double openSpeed, double closeSpeed, BOOL syncHome,
    void (^ _Nullable progress)(NSInteger stage),
    krw_log_block_t _Nullable logger,
    NSError **error);

/// Restores or disables the wallpaper zoom shown while opening and closing apps
/// and optionally restores the iOS 18 full-screen zoom animation by disabling
/// SpringBoard's Genie transition.
FOUNDATION_EXPORT BOOL krw_duo_apply_wallpaper_zoom(
    BOOL enabled, BOOL ios18AppAnimation,
    void (^ _Nullable progress)(NSInteger stage),
    krw_log_block_t _Nullable logger,
    NSError **error);

/// Adjusts SpringBoard glass layers, the notification-center icon fly-in
/// setting, and the system Liquid Glass appearance through RemoteCall.
FOUNDATION_EXPORT BOOL krw_duo_apply_glass_cleanup(
    BOOL removeRingShadow, BOOL removeHighlights,
    BOOL disableNotificationIconFlyIn, BOOL fullBloodedGlass,
    BOOL enableControlCenterAnimations,
    void (^ _Nullable progress)(NSInteger stage),
    krw_log_block_t _Nullable logger,
    NSError **error);

/// Applies a best-effort thermal-throttling disable to thermalmonitord through
/// RemoteCall. The target may not expose CommonProduct on every iOS build; the
/// result is logged and reported as a normal RemoteCall failure.
FOUNDATION_EXPORT BOOL krw_duo_apply_thermal_control(
    BOOL disableThermalThrottling,
    void (^ _Nullable progress)(NSInteger stage),
    krw_log_block_t _Nullable logger,
    NSError **error);

NS_ASSUME_NONNULL_END
