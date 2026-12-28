// Injected ONLY into thermalmonitord (see SmoothXThermal.plist). This is the one
// process allowed to talk to CommonProduct / AppleSmartBattery, so it owns every
// temperature decision: the soft cut (clearing %STRONG switches), the latch that
// makes that cut stick (manualResume), and the hard kill (disabling the whole
// tweak) if the soft cut alone isn't bringing the phone back down.
#import "Shared.h"

static int token, hotToken;
static uint64_t flags(void) {
    uint64_t s = 0;
    notify_get_state(token, &s);
    return (s & 1) ? s : 0;
}
#define ON(b) (flags() & (1ULL << (b)))

@interface CommonProduct : NSObject
- (void)putDeviceInThermalSimulationMode:(NSString *)mode;
@end
typedef unsigned int io_obj;
extern CFMutableDictionaryRef IOServiceMatching(const char *);
extern io_obj IOServiceGetMatchingService(unsigned int, CFDictionaryRef);
extern CFTypeRef IORegistryEntryCreateCFProperty(io_obj, CFStringRef, CFAllocatorRef, unsigned int);
extern int IOObjectRelease(io_obj);

static CommonProduct *product;
static BOOL forced, hot, latched, prevEnabled;
static int strikes;
static dispatch_source_t pollTimer;

static double batteryTemp(void) {
    io_obj s = IOServiceGetMatchingService(0, IOServiceMatching("AppleSmartBattery"));
    if (!s) return -1;
    NSNumber *n = CFBridgingRelease(IORegistryEntryCreateCFProperty(s, CFSTR("Temperature"), NULL, 0));
    IOObjectRelease(s);
    return n ? n.doubleValue / 100.0 : -1;
}

static void tick(void) {
    double t = batteryTemp();
    BOOL guard = ON(14) != 0;
    if (t < 0 || t >= (guard ? 39 : 43)) hot = YES;
    else if (t <= (guard ? 32 : 39)) hot = NO;

    // manualResume latch: once the guard has had to cut things off for heat,
    // stay cut even after the phone cools back down to 32°C -- only a fresh
    // off-then-on of the master switch clears it. Off by default, see Settings.
    uint64_t raw = 0; notify_get_state(token, &raw);
    BOOL enabledNow = raw & 1;
    if (enabledNow && !prevEnabled) latched = NO;
    prevEnabled = enabledNow;
    if (guard && hot) latched = YES;
    notify_set_state(hotToken, (hot ? 1 : 0) | (latched ? 2 : 0));
    notify_post(SX_HOT);

    // Hard kill: the guard is on and the phone has stayed hot for six checks in a
    // row (roughly 12-30s depending on how fast we're polling, see below) -- the
    // soft cut isn't enough on its own, so switch SmoothX off entirely and let
    // SpringBoard (which has a UI session) show the person why.
    if (guard && hot) {
        if (++strikes >= 6) {
            CFStringRef app = CFSTR("com.taojb.smoothx");
            CFPreferencesSetAppValue(CFSTR("enabled"), kCFBooleanFalse, app);
            CFPreferencesAppSynchronize(app);
            notify_post(SX_CHANGED);
            notify_post(SX_HARDKILL);
            strikes = 0;
        }
    } else {
        strikes = 0;
    }

    // Poll faster while anything risky is actually in effect or the phone is
    // already hot, so the cutoff reacts in ~2s instead of ~5s; back off to 5s
    // once things are calm to save battery. GCD applies this from the timer's
    // next tick, not instantly.
    uint64_t interval = ((raw & STRONG) || hot) ? 2 : 5;
    if (pollTimer) dispatch_source_set_timer(pollTimer, dispatch_time(DISPATCH_TIME_NOW, interval * NSEC_PER_SEC), interval * NSEC_PER_SEC, NSEC_PER_SEC / 2);

    if (!product) return;
    NSString *mode = (hot && guard) ? @"light" : ((ON(13) && !hot) ? @"nominal" : @"off");
    if (![mode isEqualToString:@"off"] || forced) [product putDeviceInThermalSimulationMode:mode];
    forced = ![mode isEqualToString:@"off"];
}

%group Thermal
%hook CommonProduct
- (id)initProduct:(id)data {
    id r = %orig;
    product = r;
    return r;
}
%end
%end

%ctor {
    notify_register_check(SX_STATE, &token);
    notify_register_check(SX_HOT, &hotToken);
    %init(Thermal);
    pollTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    dispatch_source_set_timer(pollTimer, DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC, NSEC_PER_SEC);
    dispatch_source_set_event_handler(pollTimer, ^{ tick(); });
    dispatch_resume(pollTimer);
}
