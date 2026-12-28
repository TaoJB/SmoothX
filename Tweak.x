// Injected two ways (see SmoothX.plist): Bundles=com.apple.UIKit, which reaches
// every regular app AND SpringBoard AND the Settings app (where PreferenceLoader
// loads SXRootController), plus explicit Executables entries for SpringBoard and
// Preferences so those two keep working even if their UIKit bundle ID ever
// changes. %group Apps loads everywhere UIKit is present; %group Risky (the
// GCD/QoS/Metal-internals hooks) loads in SpringBoard too, as requested, plus
// every sandboxed app -- see the %ctor at the bottom for exactly which processes.
#import <UIKit/UIKit.h>
#import <MetalKit/MetalKit.h>
#import <QuartzCore/QuartzCore.h>
#import <Metal/Metal.h>
#import <CallKit/CallKit.h>
#import <signal.h>
#import "Shared.h"

static int token, hotToken, hzToken;
static BOOL isSB;
static uint64_t flags(void) {
    uint64_t s = 0;
    notify_get_state(token, &s);
    if (!(s & 1)) return 0;
    uint64_t h = 0; notify_get_state(hotToken, &h);
    BOOL instantHot = h & 1;
    BOOL latchedHot = h & 2;
    BOOL manualResume = (s >> 41) & 1;
    // Instant heat always clears the risky switches; the latch only keeps them
    // cleared once the phone has cooled back down if manualResume is turned on.
    if (instantHot || (latchedHot && manualResume)) s &= ~STRONG;
    if (instantHot && ((s >> 30) & 1)) s &= ~(1ULL << 10); // hotLock: let the screen sleep right away when hot
    if ((s >> 35) & 1) s &= ~(1ULL << 10); // autoLock: always allow the screen to sleep
    return s;
}
#define ON(b) (flags() & (1ULL << (b)))

// The custom Hz value travels on its own channel (SX_HZ), not packed into the
// switch bitmask, so adding more switches never risks colliding with it again.
// It still respects the exact same hot/latch cutoff as every STRONG switch.
static NSInteger rate(void) {
    uint64_t s = 0; notify_get_state(token, &s);
    if (!(s & 1)) return 0;
    uint64_t h = 0; notify_get_state(hotToken, &h);
    BOOL manualResume = (s >> 41) & 1;
    if ((h & 1) || ((h & 2) && manualResume)) return 0;
    uint64_t hz = 0; notify_get_state(hzToken, &hz);
    return hz & 0xFF;
}
static NSInteger fps(NSInteger f) {
    if (ON(24)) return 30;
    if (rate()) return rate();
    return ON(8) ? 60 : f;
}

%group Apps
%hook UIScreen
- (NSInteger)maximumFramesPerSecond { return rate() ? rate() : %orig; }
%end
%hook UIView
+ (void)animateWithDuration:(NSTimeInterval)d delay:(NSTimeInterval)l options:(UIViewAnimationOptions)o animations:(void (^)(void))a completion:(void (^)(BOOL))c {
    if (ON(2)) { d = 0; l = 0; } else if (ON(1)) { d /= 1.6; l /= 1.6; }
    %orig(d, l, o, a, c);
}
- (void)addMotionEffect:(UIMotionEffect *)e { if (!ON(5)) %orig; }
%end
%hook UIVisualEffectView
- (void)setEffect:(UIVisualEffect *)e { %orig(ON(3) ? nil : e); }
%end
%hook CALayer
- (void)setShadowOpacity:(float)v { %orig(ON(4) ? 0 : v); }
// A gentle one, not a warning-worthy one: downscales how many pixels a layer
// actually renders. Real help for the 6s-12-class hardware this project
// targets, at the cost of slightly softer edges.
- (void)setContentsScale:(CGFloat)v { %orig(ON(45) ? MIN(v, 0.85) : v); }
%end
%hookf(BOOL, UIAccessibilityIsReduceMotionEnabled) {
    // Tells apps that check this flag (a lot of them do) that the system wants
    // less motion, so they skip their own heavy transitions on their own.
    return ON(43) ? YES : %orig();
}
%hookf(BOOL, UIAccessibilityIsReduceTransparencyEnabled) {
    return ON(44) ? YES : %orig();
}
%hook UIScrollView
- (void)didMoveToWindow {
    %orig;
    if (ON(6)) self.decelerationRate = UIScrollViewDecelerationRateFast;
    if (ON(7)) { self.showsVerticalScrollIndicator = NO; self.showsHorizontalScrollIndicator = NO; }
}
%end
%hook CADisplayLink
- (void)setPreferredFramesPerSecond:(NSInteger)f { %orig(fps(f)); }
- (void)setPreferredFrameRateRange:(CAFrameRateRange)r {
    if (ON(24)) r = CAFrameRateRangeMake(30, 30, 30);
    else if (rate() && ON(39)) r = CAFrameRateRangeMake(rate(), rate(), rate());
    else if (rate() || ON(8)) r = CAFrameRateRangeMake(30, fps(60), fps(60));
    %orig(r);
}
- (void)addToRunLoop:(NSRunLoop *)loop forMode:(NSRunLoopMode)m {
    if (rate() || ON(8) || ON(24)) self.preferredFramesPerSecond = fps(60);
    %orig;
}
%end
%hook CAMetalLayer
- (void)setMaximumDrawableCount:(NSUInteger)n { %orig(ON(9) ? 3 : n); }
%end
%hook UIApplication
- (void)setIdleTimerDisabled:(BOOL)v { %orig(ON(10) ? YES : v); }
%end
%hook NSProcessInfo
- (BOOL)isLowPowerModeEnabled { return (!isSB && ON(11)) ? NO : %orig; }
- (NSProcessInfoThermalState)thermalState { return (!isSB && ON(12)) ? NSProcessInfoThermalStateNominal : %orig; }
%end
%hook MTKView
- (void)setPreferredFramesPerSecond:(NSInteger)f { %orig(fps(f)); }
- (void)setContentScaleFactor:(CGFloat)v { %orig(ON(18) ? UIScreen.mainScreen.nativeScale : v); }
%end
%hook UIScrollView
- (void)setBounces:(BOOL)v { %orig(ON(21) ? NO : v); }
%end
%hook UIImpactFeedbackGenerator
- (void)impactOccurred { if (!ON(22)) %orig; }
%end
%hook UISelectionFeedbackGenerator
- (void)selectionChanged { if (!ON(22)) %orig; }
%end
%hook UINavigationController
- (void)pushViewController:(UIViewController *)vc animated:(BOOL)a { %orig(vc, ON(23) ? NO : a); }
- (UIViewController *)popViewControllerAnimated:(BOOL)a { return %orig(ON(23) ? NO : a); }
%end
%hook UIWindow
- (void)becomeKeyWindow {
    %orig;
    self.layer.speed = ON(26) ? 2.0f : 1.0f;
}
%end
%end

%group Risky
%hook MTLSamplerDescriptorInternal
- (id)init {
    id r = %orig;
    if (r && ON(19)) [(MTLSamplerDescriptor *)r setMaxAnisotropy:16];
    return r;
}
- (void)setMaxAnisotropy:(NSUInteger)v { %orig(ON(19) ? 16 : v); }
%end
%hook NSThread
- (void)setQualityOfService:(NSQualityOfService)q { %orig(ON(20) ? NSQualityOfServiceUserInteractive : q); }
- (void)start {
    if (ON(20)) self.qualityOfService = NSQualityOfServiceUserInteractive;
    %orig;
}
%end
%hook MTKView
- (void)didMoveToWindow {
    %orig;
    if (ON(27) && self.window) { self.enableSetNeedsDisplay = NO; self.paused = NO; }
}
%end
%hook CAMetalLayer
- (void)setDrawableSize:(CGSize)size {
    if (ON(31)) {
        CGFloat k = UIScreen.mainScreen.nativeScale;
        size.width = MAX(size.width, self.bounds.size.width * k);
        size.height = MAX(size.height, self.bounds.size.height * k);
    }
    %orig(size);
}
// Compositor layer, one step below CADisplayLink/MTKView: tells the display
// driver not to wait for vblank before presenting a new frame. Can tear the
// image and, combined with force60/noPause, keeps the GPU rendering flat out.
- (void)setDisplaySyncEnabled:(BOOL)v { %orig(ON(40) ? NO : v); }
// Wide-gamut/HDR compositing is a heavier pipeline for the GPU and display
// controller than SDR -- forcing it on for content that didn't ask for it
// is pure extra load, the point of this switch.
- (void)setWantsExtendedDynamicRangeContent:(BOOL)v { %orig(ON(51) ? YES : v); }
%end
%hook NSOperationQueue
- (void)setQualityOfService:(NSQualityOfService)q { %orig(ON(32) ? NSQualityOfServiceUserInteractive : q); }
- (void)addOperation:(NSOperation *)op {
    if (ON(32)) op.qualityOfService = NSQualityOfServiceUserInteractive;
    %orig;
}
// Lets every operation queue run as many jobs in parallel as there are CPU
// cores times 4, instead of whatever the app itself decided was reasonable.
- (void)setMaxConcurrentOperationCount:(NSInteger)n {
    %orig(ON(50) ? (NSInteger)(NSProcessInfo.processInfo.activeProcessorCount * 4) : n);
}
%end
%hookf(dispatch_queue_global_t, dispatch_get_global_queue, intptr_t identifier, uintptr_t f) {
    static __thread BOOL inside;
    if (inside) return %orig(identifier, f);
    inside = YES;
    BOOL boost = ON(36) != 0;
    inside = NO;
    return %orig(boost ? QOS_CLASS_USER_INTERACTIVE : identifier, f);
}
%hook CADisplayLink
- (void)setPaused:(BOOL)v { %orig(ON(37) ? NO : v); }
%end
%end

static void publish(void);
extern CFTypeRef CFUserNotificationCreate(CFAllocatorRef, CFTimeInterval, CFOptionFlags, SInt32 *, CFDictionaryRef);
extern SInt32 CFUserNotificationReceiveResponse(CFTypeRef, CFTimeInterval, CFOptionFlags *);
static void expertReminder(void) {
    NSDictionary *info = @{@"AlertHeader": @"⚠️ SmoothX: FPS chuyên gia đang bật",
        @"AlertMessage": @"Máy có thể nóng và hao pin. Hãy tắt chế độ này.",
        @"DefaultButtonTitle": @"Tắt ngay", @"AlternateButtonTitle": @"Giữ thêm 30 phút"};
    SInt32 err = 0;
    CFTypeRef n = CFUserNotificationCreate(NULL, 0, 0, &err, (__bridge CFDictionaryRef)info);
    if (!n) return;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        CFOptionFlags r = 3;
        CFUserNotificationReceiveResponse(n, 0, &r);
        CFRelease(n);
        if ((r & 3) != 0) return;
        dispatch_async(dispatch_get_main_queue(), ^{
            CFPreferencesSetAppValue(CFSTR("expert"), kCFBooleanFalse, CFSTR("com.taojb.smoothx"));
            publish();
        });
    });
}
static void publish(void) {
    CFStringRef app = CFSTR("com.taojb.smoothx");
    CFPreferencesAppSynchronize(app);
    uint64_t s = 0; NSUInteger i = 0;
    for (NSString *k in SX_KEYS) {
        if (CFPreferencesGetAppBooleanValue((__bridge CFStringRef)k, app, NULL)) s |= 1ULL << i;
        i++;
    }
    UIDevice *dev = UIDevice.currentDevice;
    dev.batteryMonitoringEnabled = YES;
    BOOL low = dev.batteryLevel >= 0 && dev.batteryLevel < 0.2;
    BOOL charging = dev.batteryState == UIDeviceBatteryStateCharging || dev.batteryState == UIDeviceBatteryStateFull;
    if ((((s >> 15) & 1) && low) || (((s >> 16) & 1) && charging)) s &= ~STRONG;
    if (((s >> 28) & 1) && NSProcessInfo.processInfo.lowPowerModeEnabled) s &= ~STRONG;
    // Session limit: switch dangerous items off after 30 minutes
    static NSTimer *limit;
    if (((s >> 29) & 1) && (s & STRONG)) {
        if (!limit) limit = [NSTimer scheduledTimerWithTimeInterval:1800 repeats:NO block:^(NSTimer *x) {
            for (NSString *k in SX_STRONG)
                CFPreferencesSetAppValue((__bridge CFStringRef)k, kCFBooleanFalse, app);
            CFPreferencesSetAppValue(CFSTR("rate"), NULL, app);
            CFPreferencesSetAppValue(CFSTR("customHz"), NULL, app);
            limit = nil;
            publish();
        }];
    } else {
        [limit invalidate];
        limit = nil;
    }
    if (((s >> 33) & 1) && NSProcessInfo.processInfo.thermalState >= NSProcessInfoThermalStateSerious) s &= ~STRONG;
    if (((s >> 34) & 1) && dev.batteryLevel >= 0 && dev.batteryLevel < 0.4) s &= ~STRONG;
    // nightSafe: don't let danger items run unattended overnight (00:00-06:00)
    NSDateComponents *now = [NSCalendar.currentCalendar components:NSCalendarUnitHour fromDate:NSDate.date];
    if (((s >> 46) & 1) && now.hour >= 0 && now.hour < 6) s &= ~STRONG;
    // faceDownSafe: phone face-down on a table/nightstand dissipates heat worse
    static BOOL orientationStarted;
    if (!orientationStarted) { [UIDevice.currentDevice beginGeneratingDeviceOrientationNotifications]; orientationStarted = YES; }
    if (((s >> 47) & 1) && UIDevice.currentDevice.orientation == UIDeviceOrientationFaceDown) s &= ~STRONG;
    // storageSafe: a nearly-full disk often means iOS is already busy churning caches
    if ((s >> 48) & 1) {
        NSNumber *avail = nil;
        [[NSURL fileURLWithPath:NSHomeDirectory()] getResourceValue:&avail forKey:NSURLVolumeAvailableCapacityForImportantUsageKey error:nil];
        if (avail && avail.longLongValue < 1024LL * 1024 * 1024) s &= ~STRONG;
    }
    // callSafe: no reason to keep the GPU/CPU maxed out during a phone call
    if ((s >> 49) & 1) {
        static CXCallObserver *obs;
        if (!obs) obs = [CXCallObserver new];
        for (CXCall *call in obs.calls) if (!call.hasEnded) { s &= ~STRONG; break; }
    }

    // --- forbidden-zone enforcement: key tier + the mandatory SafeNet switch ---
    NSString *keyStr = CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("key"), app));
    SXKeyTier tier = sx_keyTier(keyStr);
    if (tier == SXTierNone) s &= ~(1ULL << 39); // no valid key -> the lock itself cannot be on, whatever the plist says
    BOOL expertOn = (s >> 39) & 1;
    BOOL pulseOn = (s >> 42) & 1;
    static NSTimer *pulseTimer;
    if (expertOn && !pulseOn) {
        // The dangerous FPS lock requires the SafeNet switch too. If it's off while
        // the lock is on, the key is wiped and the lock is forced off -- re-enabling
        // needs the key typed in again. Logged once, not on every publish() call.
        if (keyStr.length) {
            CFPreferencesSetAppValue(CFSTR("key"), NULL, app);
            CFPreferencesSetAppValue(CFSTR("expert"), kCFBooleanFalse, app);
            CFPreferencesAppSynchronize(app);
            sx_log(@"Mã kích hoạt bị xoá: khoá FPS chuyên gia bật trong khi An toàn kép (pulseGuard) tắt.");
        }
        s &= ~(1ULL << 39);
        expertOn = NO;
    }
    if (!(expertOn && pulseOn) && pulseTimer) { [pulseTimer invalidate]; pulseTimer = nil; }
    if (expertOn && pulseOn && !pulseTimer) {
        __block CGFloat phase = 0;
        pulseTimer = [NSTimer scheduledTimerWithTimeInterval:0.5 repeats:YES block:^(NSTimer *x) {
            phase += 0.5;
            // ~4s period, brightness only drifting between 75-95% -- a slow, gentle
            // breathing glow, nowhere near the frequency/contrast that can trigger a
            // photosensitive reaction. Deliberately NOT a rapid strobe.
            CGFloat wave = (sin(phase * 0.4) + 1) / 2.0;
            UIScreen.mainScreen.brightness = 0.75 + wave * 0.2;
        }];
    }
    // Reminder cadence depends on the key's tier: normal nags every 30 minutes,
    // premium and admin stay silent (premium still shows a passive note in
    // Settings itself -- see SXRootController -- admin shows nothing anywhere).
    static NSTimer *remind;
    if (expertOn && tier == SXTierNormal) {
        if (!remind) remind = [NSTimer scheduledTimerWithTimeInterval:1800 repeats:YES block:^(NSTimer *x) { expertReminder(); }];
    } else {
        [remind invalidate];
        remind = nil;
    }

    NSInteger hz = CFPreferencesGetAppIntegerValue(CFSTR("customHz"), app, NULL);
    if (hz <= 0) hz = CFPreferencesGetAppIntegerValue(CFSTR("rate"), app, NULL);
    hz = MIN(MAX(hz, 0), 120);
    // safeRate: broadened to react to either low battery or iOS's own thermal state, not just one
    BOOL under50 = dev.batteryLevel >= 0 && dev.batteryLevel < 0.5;
    BOOL warmish = NSProcessInfo.processInfo.thermalState >= NSProcessInfoThermalStateFair;
    if (((s >> 38) & 1) && (under50 || warmish)) hz = 0;
    if (!expertOn) hz = MIN(hz, 60); // the >60 range is gated behind the forbidden-zone lock itself
    notify_set_state(hzToken, (uint64_t)hz);

    notify_set_state(token, s);
    // Brightness: the expert pulse owns the screen while it's running; otherwise
    // cooling wins over max brightness, then the user's own level is restored.
    static CGFloat saved = -1;
    uint64_t h = 0; notify_get_state(hotToken, &h);
    CGFloat target = (expertOn && pulseOn) ? -2 : ((ON(25) && h) ? 0.4 : (ON(17) ? 1.0 : -1));
    if (target == -2) {
        // leave brightness alone, pulseTimer is driving it
    } else if (target >= 0) {
        if (saved < 0) saved = UIScreen.mainScreen.brightness;
        UIScreen.mainScreen.brightness = target;
    } else if (saved >= 0) {
        UIScreen.mainScreen.brightness = saved;
        saved = -1;
    }
}
static void changed(CFNotificationCenterRef c, void *o, CFStringRef n, const void *ob, CFDictionaryRef i) { publish(); }
static void respring(CFNotificationCenterRef c, void *o, CFStringRef n, const void *ob, CFDictionaryRef i) { exit(0); }
// SafeNet: armed only while pulseGuard is on. Best-effort, not surgical -- a
// crash here can't be symbolicated into "exactly this one hook", so it disables
// every STRONG switch that was active in THIS process at the moment of the
// signal (logged), not just one, then lets the crash continue as normal so the
// OS's own crash reporting still happens.
static void sx_crashHandler(int sig) {
    uint64_t raw = 0; notify_get_state(token, &raw);
    if ((raw >> 42) & 1) {
        NSMutableArray *active = [NSMutableArray array];
        NSUInteger idx = 0;
        for (NSString *k in SX_KEYS) { if ((raw >> idx) & 1) [active addObject:k]; idx++; }
        NSArray *hit = [active filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSString *k, id b) { return [SX_STRONG containsObject:k]; }]];
        sx_log([NSString stringWithFormat:@"SafeNet: %@ (tín hiệu %d) -- đã tắt: %@", NSProcessInfo.processInfo.processName, sig, hit.count ? [hit componentsJoinedByString:@", "] : @"(không có mục nguy hiểm nào đang bật lúc đó)"]);
        CFStringRef app = CFSTR("com.taojb.smoothx");
        for (NSString *k in hit) CFPreferencesSetAppValue((__bridge CFStringRef)k, kCFBooleanFalse, app);
        CFPreferencesAppSynchronize(app);
    }
    signal(sig, SIG_DFL);
    raise(sig);
}
static void hardKillWarning(CFNotificationCenterRef c, void *o, CFStringRef n, const void *ob, CFDictionaryRef i) {
    // thermalmonitord can't reliably show its own UI alert (it has no UI session),
    // so it just disables the tweak and posts SX_HARDKILL; SpringBoard, which does
    // have a session, is the one that actually tells the person what happened.
    NSDictionary *info = @{@"AlertHeader": @"🛑 SmoothX đã tự tắt",
        @"AlertMessage": @"Máy nóng kéo dài dù đã bật Bảo vệ nhiệt, nên SmoothX đã tắt hẳn để an toàn. Hãy để máy nguội rồi bật lại trong Cài đặt nếu muốn.",
        @"DefaultButtonTitle": @"OK"};
    SInt32 err = 0;
    CFTypeRef un = CFUserNotificationCreate(NULL, 0, 0, &err, (__bridge CFDictionaryRef)info);
    if (un) dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        CFOptionFlags r = 0;
        CFUserNotificationReceiveResponse(un, 0, &r);
        CFRelease(un);
    });
}

%ctor {
    notify_register_check(SX_STATE, &token);
    notify_register_check(SX_HOT, &hotToken);
    notify_register_check(SX_HZ, &hzToken);
    int sigs[] = {SIGABRT, SIGSEGV, SIGBUS, SIGILL, SIGTRAP};
    for (size_t si = 0; si < sizeof(sigs) / sizeof(sigs[0]); si++) signal(sigs[si], sx_crashHandler);
    NSString *proc = NSProcessInfo.processInfo.processName;
    if ([proc isEqualToString:@"SpringBoard"]) {
        isSB = YES;
        CFStringRef app = CFSTR("com.taojb.smoothx");
        NSTimeInterval now = NSDate.date.timeIntervalSince1970;
        NSArray *old = CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("launches"), app));
        NSMutableArray *recent = [NSMutableArray arrayWithObject:@(now)];
        if ([old isKindOfClass:NSArray.class])
            for (NSNumber *n in old)
                if (now - n.doubleValue >= 0 && now - n.doubleValue < 90) [recent addObject:n];
        if (recent.count >= 3) {
            CFPreferencesSetAppValue(CFSTR("enabled"), kCFBooleanFalse, app);
            [recent removeAllObjects];
        }
        CFPreferencesSetAppValue(CFSTR("launches"), (__bridge CFArrayRef)recent, app);
        CFPreferencesAppSynchronize(app);
        CFNotificationCenterRef d = CFNotificationCenterGetDarwinNotifyCenter();
        CFNotificationCenterAddObserver(d, NULL, changed, CFSTR(SX_CHANGED), NULL, 0);
        CFNotificationCenterAddObserver(d, NULL, respring, CFSTR("com.taojb.smoothx/respring"), NULL, 0);
        CFNotificationCenterAddObserver(d, NULL, hardKillWarning, CFSTR(SX_HARDKILL), NULL, 0);
        static int watch;
        notify_register_dispatch(SX_HOT, &watch, dispatch_get_main_queue(), ^(int x) {
            static uint64_t last; uint64_t h = 0; notify_get_state(hotToken, &h);
            if (h != last) { last = h; publish(); }
        });
        for (NSNotificationName n in @[UIDeviceBatteryLevelDidChangeNotification, UIDeviceBatteryStateDidChangeNotification, NSProcessInfoPowerStateDidChangeNotification, NSProcessInfoThermalStateDidChangeNotification])
            [NSNotificationCenter.defaultCenter addObserverForName:n object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *x) { publish(); }];
        dispatch_async(dispatch_get_main_queue(), ^{ publish(); });
    }
    %init(Apps);
    if (isSB || [NSBundle.mainBundle.bundlePath containsString:@"/containers/Bundle/Application/"]) {
        %init(Risky);
    }
}
