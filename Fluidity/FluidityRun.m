#import "bridging_header.h"
#import "remotecall/duo_milestone.h"
#import "remotecall/duo_worker_io.h"
#import "krw.h"

static void FluidityLog(NSString *line)
{
    NSLog(@"[Fluidity] %@", line);
    static NSFileHandle *handle;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *path = [NSHomeDirectory()
            stringByAppendingPathComponent:@"Documents/Fluidity.log"];
        [NSFileManager.defaultManager createFileAtPath:path
                                              contents:nil
                                            attributes:nil];
        handle = [NSFileHandle fileHandleForWritingAtPath:path];
        [handle seekToEndOfFile];
    });

    NSData *data = [[line stringByAppendingString:@"\n"]
        dataUsingEncoding:NSUTF8StringEncoding];
    @try {
        [handle writeData:data];
    } @catch (__unused NSException *exception) {
    }
}

static void ReportRemoteCallStage(void (^report)(FluidityPhase),
                                  NSInteger stage)
{
    switch (stage) {
        case 0: report(FluidityPhaseFind); break;
        case 1: report(FluidityPhaseRemoteCall); break;
        case 2: report(FluidityPhaseRemoteCall2); break;
        case 3: report(FluidityPhaseRemoteCall3); break;
        default: break;
    }
}

BOOL FluidityIsSupportedDevice(void)
{
    return krw_duo_remotecall_milestone_is_supported() != NO;
}

static BOOL RunAnimationSpeed(BOOL enabled, double openSpeed,
                              double closeSpeed, BOOL syncHome,
                              void (^report)(FluidityPhase))
{
    RCDuoWorkerIOPrepareLocalToken();
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        RCDuoWorkerIOServer();
    });

    RCDuoWorkerIO io = {.fd = -1};
    NSError *error = nil;
    BOOL connected = RCDuoWorkerIOConnect(&io, NULL, &error);
    BOOL attached = connected && krw_duo_attach_worker_io(&io, &error);
    BOOL passed = attached && krw_duo_apply_animation_speed(
        enabled, openSpeed, closeSpeed, syncHome, ^(NSInteger stage) {
            ReportRemoteCallStage(report, stage);
        }, ^(NSString *line) {
            FluidityLog(line);
        }, &error);

    if (attached) krw_duo_detach_worker_io();
    if (io.fd >= 0 && !krw_duo_worker_io_quarantined()) {
        RCDuoWorkerIOQuiesce(&io, NULL);
        RCDuoWorkerIOClose(&io);
    }
    if (!passed) {
        FluidityLog([NSString stringWithFormat:
            @"animation speed failed: %@",
            error.localizedDescription ?: @"unknown error"]);
    }
    return passed;
}

static BOOL RunWallpaperZoom(BOOL enabled, BOOL ios18AppAnimation,
                             void (^report)(FluidityPhase))
{
    RCDuoWorkerIOPrepareLocalToken();
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        RCDuoWorkerIOServer();
    });

    RCDuoWorkerIO io = {.fd = -1};
    NSError *error = nil;
    BOOL connected = RCDuoWorkerIOConnect(&io, NULL, &error);
    BOOL attached = connected && krw_duo_attach_worker_io(&io, &error);
    BOOL passed = attached && krw_duo_apply_wallpaper_zoom(
        enabled, ios18AppAnimation,
        ^(NSInteger stage) {
            ReportRemoteCallStage(report, stage);
        }, ^(NSString *line) {
            FluidityLog(line);
        }, &error);

    if (attached) krw_duo_detach_worker_io();
    if (io.fd >= 0 && !krw_duo_worker_io_quarantined()) {
        RCDuoWorkerIOQuiesce(&io, NULL);
        RCDuoWorkerIOClose(&io);
    }
    if (!passed) {
        FluidityLog([NSString stringWithFormat:
            @"wallpaper zoom failed: %@",
            error.localizedDescription ?: @"unknown error"]);
    }
    return passed;
}

static BOOL RunGlassCleanup(BOOL removeRingShadow, BOOL removeHighlights,
                            BOOL disableNotificationIconFlyIn,
                            BOOL fullBloodedGlass,
                            BOOL enableControlCenterAnimations,
                            void (^report)(FluidityPhase))
{
    RCDuoWorkerIOPrepareLocalToken();
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        RCDuoWorkerIOServer();
    });

    RCDuoWorkerIO io = {.fd = -1};
    NSError *error = nil;
    BOOL connected = RCDuoWorkerIOConnect(&io, NULL, &error);
    BOOL attached = connected && krw_duo_attach_worker_io(&io, &error);
    BOOL passed = attached && krw_duo_apply_glass_cleanup(
        removeRingShadow, removeHighlights, disableNotificationIconFlyIn,
        fullBloodedGlass, enableControlCenterAnimations,
        ^(NSInteger stage) {
            ReportRemoteCallStage(report, stage);
        }, ^(NSString *line) {
            FluidityLog(line);
        }, &error);

    if (attached) krw_duo_detach_worker_io();
    if (io.fd >= 0 && !krw_duo_worker_io_quarantined()) {
        RCDuoWorkerIOQuiesce(&io, NULL);
        RCDuoWorkerIOClose(&io);
    }
    if (!passed) {
        FluidityLog([NSString stringWithFormat:
            @"glass cleanup failed: %@",
            error.localizedDescription ?: @"unknown error"]);
    }
    return passed;
}

static BOOL RunThermalControl(BOOL disableThermalThrottling,
                              void (^report)(FluidityPhase))
{
    RCDuoWorkerIOPrepareLocalToken();
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        RCDuoWorkerIOServer();
    });

    RCDuoWorkerIO io = {.fd = -1};
    NSError *error = nil;
    BOOL connected = RCDuoWorkerIOConnect(&io, NULL, &error);
    BOOL attached = connected && krw_duo_attach_worker_io(&io, &error);
    BOOL passed = attached && krw_duo_apply_thermal_control(
        disableThermalThrottling,
        ^(NSInteger stage) {
            ReportRemoteCallStage(report, stage);
        }, ^(NSString *line) {
            FluidityLog(line);
        }, &error);

    if (attached) krw_duo_detach_worker_io();
    if (io.fd >= 0 && !krw_duo_worker_io_quarantined()) {
        RCDuoWorkerIOQuiesce(&io, NULL);
        RCDuoWorkerIOClose(&io);
    }
    if (!passed) {
        FluidityLog([NSString stringWithFormat:
            @"thermal control failed: %@",
            error.localizedDescription ?: @"unknown error"]);
    }
    return passed;
}

void FluidityApplyAnimationSpeed(BOOL enabled, double openSpeed,
                                 double closeSpeed, BOOL syncHome,
                                 void (^phase)(FluidityPhase))
{
    void (^report)(FluidityPhase) = [phase copy];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        if (!FluidityIsSupportedDevice()) {
            FluidityLog(@"unsupported device or build");
            report(FluidityPhaseFailed);
            return;
        }

        FluidityLog([NSString stringWithFormat:
            @"requested enabled=%d open=%.2f close=%.2f sync_home=%d",
            enabled ? 1 : 0, openSpeed, closeSpeed, syncHome ? 1 : 0]);
        report(FluidityPhaseKASLR);
        int status = krw_init(^(NSString *line) {
            FluidityLog(line);
            if ([line containsString:@"KASLR RESOLVED"] ||
                [line containsString:@"KASLR CACHE HIT"]) {
                report(FluidityPhaseExploit);
            }
        });
        if (status != KRWStatusOK) {
            FluidityLog([NSString stringWithFormat:@"krw_init failed: %@",
                krw_last_error()]);
            report(FluidityPhaseFailed);
            return;
        }

        KRWInfo info = krw_info();
        FluidityLog([NSString stringWithFormat:
            @"krw ready slide=%#llx base=%#llx",
            info.kernelSlide, info.kernelBase]);

        BOOL passed = RunAnimationSpeed(enabled, openSpeed, closeSpeed,
                                        syncHome, report);
        report(passed ? FluidityPhaseDone : FluidityPhaseFailed);
    });
}

void FluidityApplyWallpaperZoom(BOOL enabled, BOOL ios18AppAnimation,
                                void (^phase)(FluidityPhase))
{
    void (^report)(FluidityPhase) = [phase copy];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        if (!FluidityIsSupportedDevice()) {
            FluidityLog(@"unsupported device or build");
            report(FluidityPhaseFailed);
            return;
        }

        FluidityLog([NSString stringWithFormat:
            @"requested wallpaper zoom enabled=%d ios18_animation=%d",
            enabled ? 1 : 0, ios18AppAnimation ? 1 : 0]);
        report(FluidityPhaseKASLR);
        int status = krw_init(^(NSString *line) {
            FluidityLog(line);
            if ([line containsString:@"KASLR RESOLVED"] ||
                [line containsString:@"KASLR CACHE HIT"]) {
                report(FluidityPhaseExploit);
            }
        });
        if (status != KRWStatusOK) {
            FluidityLog([NSString stringWithFormat:@"krw_init failed: %@",
                krw_last_error()]);
            report(FluidityPhaseFailed);
            return;
        }

        KRWInfo info = krw_info();
        FluidityLog([NSString stringWithFormat:
            @"krw ready slide=%#llx base=%#llx",
            info.kernelSlide, info.kernelBase]);

        BOOL passed = RunWallpaperZoom(enabled, ios18AppAnimation, report);
        report(passed ? FluidityPhaseDone : FluidityPhaseFailed);
    });
}

void FluidityApplyGlassCleanup(BOOL removeRingShadow, BOOL removeHighlights,
                               BOOL disableNotificationIconFlyIn,
                               BOOL fullBloodedGlass,
                               BOOL enableControlCenterAnimations,
                               void (^phase)(FluidityPhase))
{
    void (^report)(FluidityPhase) = [phase copy];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        if (!FluidityIsSupportedDevice()) {
            FluidityLog(@"unsupported device or build");
            report(FluidityPhaseFailed);
            return;
        }

        FluidityLog([NSString stringWithFormat:
            @"requested glass settings ring=%d highlights=%d icon_flyin_disabled=%d full_glass=%d cc_animations=%d",
            removeRingShadow ? 1 : 0, removeHighlights ? 1 : 0,
            disableNotificationIconFlyIn ? 1 : 0,
            fullBloodedGlass ? 1 : 0,
            enableControlCenterAnimations ? 1 : 0]);
        report(FluidityPhaseKASLR);
        int status = krw_init(^(NSString *line) {
            FluidityLog(line);
            if ([line containsString:@"KASLR RESOLVED"] ||
                [line containsString:@"KASLR CACHE HIT"]) {
                report(FluidityPhaseExploit);
            }
        });
        if (status != KRWStatusOK) {
            FluidityLog([NSString stringWithFormat:@"krw_init failed: %@",
                krw_last_error()]);
            report(FluidityPhaseFailed);
            return;
        }

        KRWInfo info = krw_info();
        FluidityLog([NSString stringWithFormat:
            @"krw ready slide=%#llx base=%#llx",
            info.kernelSlide, info.kernelBase]);

        BOOL passed = RunGlassCleanup(removeRingShadow, removeHighlights,
                                      disableNotificationIconFlyIn,
                                      fullBloodedGlass,
                                      enableControlCenterAnimations, report);
        report(passed ? FluidityPhaseDone : FluidityPhaseFailed);
    });
}

void FluidityApplyThermalControl(BOOL disableThermalThrottling,
                                 void (^phase)(FluidityPhase))
{
    void (^report)(FluidityPhase) = [phase copy];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        if (!FluidityIsSupportedDevice()) {
            FluidityLog(@"unsupported device or build");
            report(FluidityPhaseFailed);
            return;
        }

        FluidityLog([NSString stringWithFormat:
            @"requested thermal control disabled=%d",
            disableThermalThrottling ? 1 : 0]);
        report(FluidityPhaseKASLR);
        int status = krw_init(^(NSString *line) {
            FluidityLog(line);
            if ([line containsString:@"KASLR RESOLVED"] ||
                [line containsString:@"KASLR CACHE HIT"]) {
                report(FluidityPhaseExploit);
            }
        });
        if (status != KRWStatusOK) {
            FluidityLog([NSString stringWithFormat:@"krw_init failed: %@",
                krw_last_error()]);
            report(FluidityPhaseFailed);
            return;
        }

        KRWInfo info = krw_info();
        FluidityLog([NSString stringWithFormat:
            @"krw ready slide=%#llx base=%#llx",
            info.kernelSlide, info.kernelBase]);

        BOOL passed = RunThermalControl(disableThermalThrottling, report);
        report(passed ? FluidityPhaseDone : FluidityPhaseFailed);
    });
}
