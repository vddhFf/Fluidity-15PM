#import <Foundation/Foundation.h>

// UI phases reported to SwiftUI. Keep in sync with ContentView.swift.
typedef NS_ENUM(NSInteger, FluidityPhase) {
    FluidityPhaseIdle = 0,
    FluidityPhaseKASLR = 1,
    FluidityPhaseExploit = 2,
    FluidityPhaseFind = 3,
    FluidityPhaseRemoteCall = 4,   // applying settings... (1/3)
    FluidityPhaseDone = 5,
    FluidityPhaseFailed = 6,
    FluidityPhaseRemoteCall2 = 7,  // applying settings... (2/3)
    FluidityPhaseRemoteCall3 = 8,  // applying settings... (3/3)
};

/// YES only on device/build pairs with an exact Terminus profile and an exact
/// arm64e.x1 RemoteCall offset table.
BOOL FluidityIsSupportedDevice(void);

/// Runs KASLR, the kernel exploit (via the KRW engine), and then applies
/// SpringBoard animation speed settings through RemoteCall. Executes on a
/// background queue; the block is called on that queue and must hop to the
/// main queue itself.
void FluidityApplyAnimationSpeed(BOOL enabled, double openSpeed,
                                 double closeSpeed, BOOL syncHome,
                                 void (^phase)(FluidityPhase phase));

/// Runs KASLR and then restores or disables SpringBoard's wallpaper zoom and
/// optionally the iOS 18 open/close app animation through RemoteCall. Executes
/// on a background queue; the block is called on that queue and must hop to the
/// main queue itself.
void FluidityApplyWallpaperZoom(BOOL enabled, BOOL ios18AppAnimation,
                                void (^phase)(FluidityPhase phase));

/// Runs KASLR and then adjusts SpringBoard's Liquid Glass layers and
/// notification-center cover-sheet settings through RemoteCall. Executes on a
/// background queue; the block is called on that queue and must hop to the
/// main queue itself.
void FluidityApplyGlassCleanup(BOOL removeRingShadow, BOOL removeHighlights,
                               BOOL disableNotificationIconFlyIn,
                               BOOL fullBloodedGlass,
                               BOOL enableControlCenterAnimations,
                               void (^phase)(FluidityPhase phase));

/// Attempts to disable thermal throttling through thermalmonitord and reports
/// whether the RemoteCall reached a usable thermal product object.
void FluidityApplyThermalControl(BOOL disableThermalThrottling,
                                 void (^phase)(FluidityPhase phase));
