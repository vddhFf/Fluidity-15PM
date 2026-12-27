#import "bridging_header.h"
#import "remotecall/duo_milestone.h"
#import "remotecall/duo_worker_io.h"
#import "krw.h"
#import <UIKit/UIKit.h>
#import <stdatomic.h>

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

static _Atomic BOOL gFluidityBusy;

static void FluiditySetIdleTimerDisabled(BOOL disabled)
{
    dispatch_async(dispatch_get_main_queue(), ^{
        UIApplication.sharedApplication.idleTimerDisabled = disabled;
    });
}

static void FluidityCleanupKRW(NSString *reason)
{
    if (!krw_is_ready()) {
        FluidityLog([NSString stringWithFormat:
            @"KRW cleanup (%@): already clean", reason]);
        return;
    }
    int status = krw_deinit();
    FluidityLog([NSString stringWithFormat:
        @"KRW cleanup (%@): status=%d%@", reason, status,
        status == KRWStatusOK ? @"" :
            [NSString stringWithFormat:@" error=%@", krw_last_error()]]);
}

static void FluidityInstallLifecycleHooks(void)
{
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
        [center addObserverForName:UIApplicationDidBecomeActiveNotification
                            object:nil queue:nil
                        usingBlock:^(__unused NSNotification *note) {
            FluiditySetIdleTimerDisabled(YES);
        }];
        [center addObserverForName:UIApplicationDidEnterBackgroundNotification
                            object:nil queue:nil
                        usingBlock:^(__unused NSNotification *note) {
            FluiditySetIdleTimerDisabled(NO);
            if (!atomic_load_explicit(&gFluidityBusy,
                                      memory_order_acquire)) {
                FluidityCleanupKRW(@"backgrounded while idle");
            } else {
                FluidityLog(@"backgrounded while apply is still running; "
                            @"keeping KRW alive so the in-flight RemoteCall "
                            @"can finish instead of wedging the kernel");
            }
        }];
        [center addObserverForName:UIApplicationWillTerminateNotification
                            object:nil queue:nil
                        usingBlock:^(__unused NSNotification *note) {
            if (!atomic_load_explicit(&gFluidityBusy,
                                      memory_order_acquire)) {
                FluidityCleanupKRW(@"app terminating");
            }
        }];
    });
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

static BOOL RunWallpaperZoom(BOOL enabled,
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
        enabled,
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

void FluidityApplyAnimationSpeed(BOOL enabled, double openSpeed,
                                 double closeSpeed, BOOL syncHome,
                                 void (^phase)(FluidityPhase))
{
    void (^report)(FluidityPhase) = [phase copy];
    FluidityInstallLifecycleHooks();
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        atomic_store_explicit(&gFluidityBusy, YES, memory_order_release);
        FluiditySetIdleTimerDisabled(YES);
        if (!FluidityIsSupportedDevice()) {
            FluidityLog(@"unsupported device or build");
            atomic_store_explicit(&gFluidityBusy, NO, memory_order_release);
            report(FluidityPhaseFailed);
            return;
        }

        FluidityLog([NSString stringWithFormat:
            @"requested enabled=%d open=%.2f close=%.2f sync_home=%d",
            enabled ? 1 : 0, openSpeed, closeSpeed, syncHome ? 1 : 0]);
        int status = KRWStatusOK;
        if (krw_is_ready()) {
            FluidityLog(@"reusing live KRW session; skipping KASLR/exploit init");
            report(FluidityPhaseFind);
        } else {
            report(FluidityPhaseKASLR);
            status = krw_init(^(NSString *line) {
                FluidityLog(line);
                if ([line containsString:@"KASLR RESOLVED"] ||
                    [line containsString:@"KASLR CACHE HIT"]) {
                    report(FluidityPhaseExploit);
                }
            });
        }
        if (status != KRWStatusOK) {
            FluidityLog([NSString stringWithFormat:@"krw_init failed: %@",
                krw_last_error()]);
            atomic_store_explicit(&gFluidityBusy, NO, memory_order_release);
            report(FluidityPhaseFailed);
            return;
        }

        KRWInfo info = krw_info();
        FluidityLog([NSString stringWithFormat:
            @"krw ready slide=%#llx base=%#llx",
            info.kernelSlide, info.kernelBase]);

        BOOL passed = RunAnimationSpeed(enabled, openSpeed, closeSpeed,
                                        syncHome, report);
        FluidityLog(passed ?
            @"apply done; KRW session kept alive for Apply Again" :
            @"apply failed; KRW session kept alive for retry");
        atomic_store_explicit(&gFluidityBusy, NO, memory_order_release);
        report(passed ? FluidityPhaseDone : FluidityPhaseFailed);
    });
}

void FluidityApplyWallpaperZoom(BOOL enabled,
                                void (^phase)(FluidityPhase))
{
    void (^report)(FluidityPhase) = [phase copy];
    FluidityInstallLifecycleHooks();
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        atomic_store_explicit(&gFluidityBusy, YES, memory_order_release);
        FluiditySetIdleTimerDisabled(YES);
        if (!FluidityIsSupportedDevice()) {
            FluidityLog(@"unsupported device or build");
            atomic_store_explicit(&gFluidityBusy, NO, memory_order_release);
            report(FluidityPhaseFailed);
            return;
        }

        FluidityLog([NSString stringWithFormat:
            @"requested wallpaper zoom enabled=%d", enabled ? 1 : 0]);
        int status = KRWStatusOK;
        if (krw_is_ready()) {
            FluidityLog(@"reusing live KRW session; skipping KASLR/exploit init");
            report(FluidityPhaseFind);
        } else {
            report(FluidityPhaseKASLR);
            status = krw_init(^(NSString *line) {
                FluidityLog(line);
                if ([line containsString:@"KASLR RESOLVED"] ||
                    [line containsString:@"KASLR CACHE HIT"]) {
                    report(FluidityPhaseExploit);
                }
            });
        }
        if (status != KRWStatusOK) {
            FluidityLog([NSString stringWithFormat:@"krw_init failed: %@",
                krw_last_error()]);
            atomic_store_explicit(&gFluidityBusy, NO, memory_order_release);
            report(FluidityPhaseFailed);
            return;
        }

        KRWInfo info = krw_info();
        FluidityLog([NSString stringWithFormat:
            @"krw ready slide=%#llx base=%#llx",
            info.kernelSlide, info.kernelBase]);

        BOOL passed = RunWallpaperZoom(enabled, report);
        FluidityLog(passed ?
            @"wallpaper apply done; KRW session kept alive for Apply Again" :
            @"wallpaper apply failed; KRW session kept alive for retry");
        atomic_store_explicit(&gFluidityBusy, NO, memory_order_release);
        report(passed ? FluidityPhaseDone : FluidityPhaseFailed);
    });
}
