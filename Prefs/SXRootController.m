#import <UIKit/UIKit.h>
#import <Preferences/PSListController.h>
#import <Preferences/PSSpecifier.h>
#import "../Shared.h"

@interface SXRootController : PSListController
@end
@implementation SXRootController
// Key check itself lives in Shared.h (sx_keyValid) so the Settings UI and the
// tweak's own runtime (Tweak.x publish()) always agree on the same answer.
- (BOOL)keyValid {
    return sx_keyValid(CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("key"), CFSTR("com.taojb.smoothx"))));
}
- (SXKeyTier)keyTier {
    return sx_keyTier(CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("key"), CFSTR("com.taojb.smoothx"))));
}
- (NSString *)L:(NSString *)k { return [[NSBundle bundleForClass:self.class] localizedStringForKey:k value:k table:nil]; }
- (void)tableView:(UITableView *)tv willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)ip {
    [super tableView:tv willDisplayCell:cell forRowAtIndexPath:ip];
    PSSpecifier *spec = [self specifierAtIndexPath:ip];
    if ([[spec propertyForKey:@"gated"] boolValue] && ![self keyValid]) {
        cell.textLabel.textColor = UIColor.systemGray3Color;
        cell.userInteractionEnabled = YES; // tapping still explains why it's locked
    }
}
- (NSArray *)specifiers {
    if (!_specifiers) _specifiers = [self loadSpecifiersFromPlistName:@"Root" target:self];
    for (PSSpecifier *p in _specifiers) {
        if (p.name.length) p.name = [self L:p.name];
        NSString *f = [p propertyForKey:@"footerText"];
        if (f) [p setProperty:[self L:f] forKey:@"footerText"];
    }
    return _specifiers;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(reloadSpecifiers) name:@"com.taojb.smoothx.keyedit" object:nil];
    UIImage *banner = [UIImage imageNamed:@"banner" inBundle:[NSBundle bundleForClass:self.class] compatibleWithTraitCollection:nil];
    UIImageView *h = [[UIImageView alloc] initWithImage:banner];
    h.frame = CGRectMake(0, 0, 320, 140);
    h.contentMode = UIViewContentModeScaleAspectFit;
    h.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    self.table.tableHeaderView = h;
    // Premium: a passive note, visible only when you open Settings -- no OS
    // notification, no repeating reminder. Admin: nothing shown anywhere, ever.
    // Normal: no banner here, the 30-minute reminder is its own notice.
    if (self.keyTier == SXTierPremium) {
        UILabel *p = [[UILabel alloc] initWithFrame:CGRectMake(0, 112, 320, 24)];
        p.text = [self L:@"premium_note"];
        p.font = [UIFont systemFontOfSize:12];
        p.textColor = UIColor.systemTealColor;
        p.textAlignment = NSTextAlignmentCenter;
        [h addSubview:p];
    }
}
- (void)notifyChange { notify_post(SX_CHANGED); }
- (void)setExpert:(BOOL)on {
    CFPreferencesSetAppValue(CFSTR("expert"), on ? kCFBooleanTrue : kCFBooleanFalse, CFSTR("com.taojb.smoothx"));
    if (on) [self turnOff:@[@"guard"]];
    CFPreferencesAppSynchronize(CFSTR("com.taojb.smoothx"));
    [self notifyChange];
}
- (void)warnStep:(int)step {
    if (step > 3) { [self confirmPhrase]; return; }
    UIAlertController *a = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"⚠️ %d/4", step] message:[self L:[NSString stringWithFormat:@"w%d", step]] preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:[self L:@"cancel"] style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:[self L:@"ok"] style:UIAlertActionStyleDestructive handler:^(id x) { [self warnStep:step + 1]; }]];
    [self presentViewController:a animated:YES completion:nil];
}
- (void)confirmPhrase {
    NSString *need = [self L:@"confirm_phrase"];
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"⚠️ 4/4" message:[NSString stringWithFormat:[self L:@"w4"], need] preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = need;
        tf.autocapitalizationType = UITextAutocapitalizationTypeAllCharacters;
        tf.autocorrectionType = UITextAutocorrectionTypeNo;
    }];
    [a addAction:[UIAlertAction actionWithTitle:[self L:@"cancel"] style:UIAlertActionStyleCancel handler:nil]];
    __weak UIAlertController *wa = a;
    [a addAction:[UIAlertAction actionWithTitle:[self L:@"ok"] style:UIAlertActionStyleDestructive handler:^(id x) {
        NSString *typed = [wa.textFields.firstObject.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if ([typed caseInsensitiveCompare:need] == NSOrderedSame) [self showHold];
        else [self warnStep:1]; // wrong phrase: start the whole sequence over, on purpose
    }]];
    [self presentViewController:a animated:YES completion:nil];
}
- (void)showHold {
    UIViewController *vc = [UIViewController new];
    vc.view.backgroundColor = UIColor.systemBackgroundColor;
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    b.frame = CGRectInset(vc.view.bounds, 30, 0);
    b.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    b.titleLabel.numberOfLines = 0;
    b.titleLabel.textAlignment = NSTextAlignmentCenter;
    b.tintColor = UIColor.systemRedColor;
    [b setTitle:[self L:@"hold"] forState:UIControlStateNormal];
    UILongPressGestureRecognizer *g = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(held:)];
    g.minimumPressDuration = 3;
    [b addGestureRecognizer:g];
    [vc.view addSubview:b];
    [self presentViewController:vc animated:YES completion:nil];
}
- (void)held:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan) return;
    [self setExpert:YES];
    [self dismissViewControllerAnimated:YES completion:nil];
}
- (void)expert {
    if (![self keyValid]) {
        UIAlertController *a = [UIAlertController alertControllerWithTitle:@"🔒" message:[self L:@"need_key"] preferredStyle:UIAlertControllerStyleAlert];
        [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:a animated:YES completion:nil];
        return;
    }
    if (CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("expert"), CFSTR("com.taojb.smoothx"))) == (id)kCFBooleanTrue) {
        [self setExpert:NO];
        UIAlertController *a = [UIAlertController alertControllerWithTitle:@"SmoothX" message:[self L:@"expert_off"] preferredStyle:UIAlertControllerStyleAlert];
        [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:a animated:YES completion:nil];
    } else [self warnStep:1];
}
- (void)turnOff:(NSArray *)keys {
    if (keys.count > 1) CFPreferencesSetAppValue(CFSTR("rate"), NULL, CFSTR("com.taojb.smoothx"));
    for (NSString *k in keys) CFPreferencesSetAppValue((__bridge CFStringRef)k, kCFBooleanFalse, CFSTR("com.taojb.smoothx"));
    CFPreferencesAppSynchronize(CFSTR("com.taojb.smoothx"));
    [self reloadSpecifiers];
}
- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)spec {
    // pulseGuard is the mandatory SafeNet switch: it gets its own short, single
    // confirmation (not the full 4-step forbidden-zone flow) since what it does
    // is explain-the-feature, not scary-enough to need "I understand the risk".
    if ([[spec propertyForKey:@"key"] isEqual:@"pulseGuard"] && [value boolValue]) {
        UIAlertController *a = [UIAlertController alertControllerWithTitle:[self L:@"pulseGuard"] message:[self L:@"pulseGuard_confirm"] preferredStyle:UIAlertControllerStyleAlert];
        [a addAction:[UIAlertAction actionWithTitle:[self L:@"cancel"] style:UIAlertActionStyleCancel handler:^(id x) { [self reloadSpecifier:spec]; }]];
        [a addAction:[UIAlertAction actionWithTitle:[self L:@"ok"] style:UIAlertActionStyleDefault handler:^(id x) {
            [super setPreferenceValue:value specifier:spec];
            [self notifyChange];
        }]];
        [self presentViewController:a animated:YES completion:nil];
        return;
    }
    BOOL isRate = [[spec propertyForKey:@"key"] isEqual:@"rate"];
    BOOL risky = isRate ? [value intValue] > 60 : ([value boolValue] && [[spec propertyForKey:@"strong"] boolValue]);
    if (!risky) {
        [super setPreferenceValue:value specifier:spec];
        if ([value boolValue] && [[spec propertyForKey:@"key"] isEqual:@"guard"]) [self turnOff:SX_STRONG];
        if ([value boolValue] && [[spec propertyForKey:@"key"] isEqual:@"cap30"]) [self turnOff:@[@"force60"]];
        [self notifyChange];
        return;
    }
    UIAlertController *a = [UIAlertController alertControllerWithTitle:[self L:@"warn"] message:[self L:[[spec propertyForKey:@"key"] stringByAppendingString:@"_d"]] preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:[self L:@"cancel"] style:UIAlertActionStyleCancel handler:^(id x) { [self reloadSpecifier:spec]; }]];
    [a addAction:[UIAlertAction actionWithTitle:[self L:@"ok"] style:UIAlertActionStyleDestructive handler:^(id x) {
        [super setPreferenceValue:value specifier:spec];
        [self turnOff:@[@"guard"]];
        if ([[spec propertyForKey:@"key"] isEqual:@"force60"]) [self turnOff:@[@"cap30"]];
        [self notifyChange];
    }]];
    [self presentViewController:a animated:YES completion:nil];
}
- (void)reset {
    CFPreferencesSetAppValue(CFSTR("rate"), NULL, CFSTR("com.taojb.smoothx"));
    for (NSString *k in SX_KEYS)
        CFPreferencesSetAppValue((__bridge CFStringRef)k, NULL, CFSTR("com.taojb.smoothx"));
    CFPreferencesAppSynchronize(CFSTR("com.taojb.smoothx"));
    [self notifyChange];
    [self reloadSpecifiers];
}
- (void)respring { notify_post("com.taojb.smoothx/respring"); }
- (void)viewLog {
    UIViewController *vc = [UIViewController new];
    vc.title = [self L:@"safenet_log"];
    vc.view.backgroundColor = UIColor.systemBackgroundColor;
    UITextView *tv = [[UITextView alloc] initWithFrame:vc.view.bounds];
    tv.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    tv.editable = NO;
    tv.font = [UIFont monospacedSystemFontOfSize:12 weight:UIFontWeightRegular];
    tv.text = sx_readLog() ?: [self L:@"safenet_empty"];
    [vc.view addSubview:tv];
    vc.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:[self L:@"safenet_clear"] style:UIBarButtonItemStylePlain target:self action:@selector(clearLog:)];
    [self.navigationController pushViewController:vc animated:YES];
}
- (void)clearLog:(UIBarButtonItem *)sender {
    [NSFileManager.defaultManager removeItemAtPath:@"/var/mobile/Library/Caches/com.taojb.smoothx/safenet.log" error:nil];
    [self.navigationController popViewControllerAnimated:YES];
}
@end
