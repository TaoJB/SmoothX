#import <Foundation/Foundation.h>
#import <CommonCrypto/CommonCrypto.h>
#import <notify.h>

// ---- Darwin notification / shared-state channel names ----
#define SX_STATE "com.taojb.smoothx.state"       // the published switch bitmask (booleans only)
#define SX_HZ "com.taojb.smoothx.hzstate"        // the published custom-Hz value, its own channel so it
                                                  // never collides with the switch bit positions above
#define SX_CHANGED "com.taojb.smoothx/changed"    // "a setting changed, re-publish"
#define SX_HOT "com.taojb.smoothx.hot"            // bit0 = overheating right now, bit1 = latched
#define SX_HARDKILL "com.taojb.smoothx/hardkill"  // thermalmonitord force-disabled the tweak; SpringBoard should alert

// ---- every switch, in bit order (index == bit position in the published state) ----
#define SX_KEYS @[@"enabled",@"fastAnim",@"noAnim",@"noBlur",@"noShadow",@"noMotion",@"fastScroll",@"noIndicator",@"force60",@"triple",@"awake",@"noLPM",@"coolState",@"killThermal",@"guard",@"lowBatt",@"chargeSafe",@"maxBright",@"nativeScale",@"aniso",@"highQoS",@"noBounce",@"noHaptic",@"noTransition",@"cap30",@"dimHot",@"fastWindow",@"continuous",@"lpmSafe",@"timeLimit",@"hotLock",@"nativeRender",@"boostQueues",@"appleThermal",@"lowBatt40",@"autoLock",@"boostGCD",@"noPause",@"safeRate",@"expert",@"noVsync",@"manualResume",@"pulseGuard",@"reportReduceMotion",@"reportReduceTransparency",@"lowRes",@"nightSafe",@"faceDownSafe",@"storageSafe",@"callSafe",@"maxConcurrency",@"forceHDR"]
// switches that show the "⚠️" warning sheet and get cleared first by every safety net.
// pulseGuard is deliberately NOT in here: it is itself a safety control and must
// keep working while everything else is being cut off.
#define SX_STRONG @[@"noAnim",@"force60",@"coolState",@"killThermal",@"maxBright",@"nativeScale",@"aniso",@"highQoS",@"fastWindow",@"continuous",@"nativeRender",@"boostQueues",@"boostGCD",@"noPause",@"expert",@"noVsync",@"maxConcurrency",@"forceHDR"]
// same list as a bitmask (bits 2,8,12,13,17,18,19,20,26,27,31,32,36,37,39,40,50,51)
#define STRONG 3379561792155908ULL

// ---- log used by the SafeNet crash net (see pulseGuard) ----
// Shared by every injected process, so a crash viewed from the Settings app can
// show what happened in some other app or in SpringBoard. Written best-effort:
// a sandboxed third-party app may not be allowed to write outside its own
// container even with code injected into it, in which case this silently does
// nothing there -- SpringBoard and the Settings app are not sandboxed this way
// and should always be able to write it.
static inline void sx_log(NSString *line) {
    NSString *dir = @"/var/mobile/Library/Caches/com.taojb.smoothx";
    [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    NSString *path = [dir stringByAppendingPathComponent:@"safenet.log"];
    NSString *stamp = [NSDateFormatter localizedStringFromDate:NSDate.date dateStyle:NSDateFormatterShortStyle timeStyle:NSDateFormatterMediumStyle];
    NSString *entry = [NSString stringWithFormat:@"%@ | %@\n", stamp, line];
    if (![NSFileManager.defaultManager fileExistsAtPath:path])
        [NSFileManager.defaultManager createFileAtPath:path contents:nil attributes:nil];
    NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:path];
    [fh seekToEndOfFile];
    [fh writeData:[entry dataUsingEncoding:NSUTF8StringEncoding]];
    [fh closeFile];
}
static inline NSString *sx_readLog(void) {
    NSString *path = @"/var/mobile/Library/Caches/com.taojb.smoothx/safenet.log";
    NSString *s = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];
    return s.length ? s : nil;
}

// ---- activation key, 3 tiers ----
// Five checks, in order: (1) shape -- reject empty/absurd input before touching
// crypto at all; (2) an integrity seal over the three tables below, computed
// with a plain CRC-32, so a naive hex-edit of just one table (swapping in your
// own key's hash) breaks the seal unless it's recomputed too; (3) a real
// SHA-256 digest of what was typed; (4) each table is stored de-obfuscated
// (XORed with a position-dependent mask, not a flat constant) so it isn't a
// readable string in the binary; (5) a decoy table that looks like a fourth key
// but is never compared against anything, to waste a casual grep. None of this
// is real DRM -- whoever has this source file can replace kKeyA/B/C and the
// seal and recompile. It only raises the bar for someone with just the IPA.
typedef NS_ENUM(NSInteger, SXKeyTier) { SXTierNone = 0, SXTierNormal = 1, SXTierPremium = 2, SXTierAdmin = 3 };

static const unsigned char kKeyA[32] = {0xE5,0xE9,0x26,0x37,0x03,0x72,0xE7,0x52,0xB7,0x64,0x0D,0x12,0x4C,0xFA,0xAF,0x94,0x13,0xA5,0xF0,0x3D,0x14,0x01,0x7C,0x65,0x58,0x1D,0x4E,0x2E,0xED,0x9B,0xBC,0x62}; // normal
static const unsigned char kKeyB[32] = {0xC4,0xDE,0x4E,0xE5,0x10,0xF5,0xAE,0x32,0x32,0xDD,0xAF,0xBE,0x09,0x98,0xBB,0xF1,0xB5,0xFC,0xD5,0x3D,0x6C,0xF7,0xC5,0x34,0xEE,0x22,0xEB,0xD5,0xE6,0xF4,0x0A,0x40}; // premium
static const unsigned char kKeyC[32] = {0x37,0x37,0xF2,0x0C,0xFE,0x1F,0x9B,0x69,0xD6,0x0A,0x59,0x53,0xD4,0xF9,0x6D,0x7A,0x34,0xF6,0xB6,0x6D,0x37,0xC4,0x67,0xBF,0xB6,0xD7,0x94,0x4E,0xF0,0x62,0x1D,0x4A}; // admin
static const unsigned char kKeyDecoy[32] = {0x0B,0x51,0x2C,0x8A,0x77,0xF4,0x19,0x63,0xA2,0xD0,0x5E,0x9F,0x3C,0x81,0x6D,0x04,0xB7,0x2A,0xE8,0x15,0x99,0x4D,0x70,0xC3,0x6E,0x1B,0x88,0xF2,0x0A,0x5C,0xD9,0x44}; // never checked, see above
static const uint32_t kKeySeal = 0x12726CB7U;

static inline uint32_t sx_crc32(const unsigned char *buf, size_t len) {
    uint32_t crc = 0xFFFFFFFFU;
    for (size_t i = 0; i < len; i++) {
        crc ^= buf[i];
        for (int b = 0; b < 8; b++)
            crc = (crc >> 1) ^ (0xEDB88320U & (uint32_t)(-(int32_t)(crc & 1U)));
    }
    return ~crc;
}

static inline SXKeyTier sx_keyTier(NSString *key) {
    if (key.length == 0 || key.length > 128) return SXTierNone; // (1) shape
    unsigned char all[96];
    memcpy(all, kKeyA, 32); memcpy(all + 32, kKeyB, 32); memcpy(all + 64, kKeyC, 32);
    if (sx_crc32(all, sizeof(all)) != kKeySeal) return SXTierNone; // (2) integrity seal
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    const char *c = key.UTF8String;
    CC_SHA256(c, (CC_LONG)strlen(c), digest); // (3) real digest
    const unsigned char *tabs[3] = {kKeyC, kKeyB, kKeyA};
    SXKeyTier tiers[3] = {SXTierAdmin, SXTierPremium, SXTierNormal};
    for (int t = 0; t < 3; t++) {
        BOOL ok = YES;
        for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) {
            unsigned char expected = tabs[t][i] ^ ((0xA5 + i * 7) & 0xFF); // (4) de-obfuscate
            if (digest[i] != expected) { ok = NO; break; }
        }
        if (ok) return tiers[t];
    }
    (void)kKeyDecoy; // (5) present but intentionally unused
    return SXTierNone;
}
static inline BOOL sx_keyValid(NSString *key) { return sx_keyTier(key) != SXTierNone; }
