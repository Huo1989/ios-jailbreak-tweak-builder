#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <CoreFoundation/CoreFoundation.h>

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"

// ControlCenterUIKit 布局结构（与系统一致：两个 NSUInteger）
typedef struct { NSUInteger width; NSUInteger height; } CCUILayoutSize;
typedef struct { NSUInteger x; NSUInteger y; } CCUILayoutPoint;
typedef struct { CCUILayoutPoint origin; CCUILayoutSize size; } CCUILayoutRect;

static CFStringRef const kCCMDomain = CFSTR("com.huo1989.ccmediasizer");
static CFStringRef const kCCMChangedNotification = CFSTR("com.huo1989.ccmediasizer/preferencesChanged");
// 多路径冗余：只要 tweak 被加载，至少有一个路径能写成
static NSArray *const kLogPaths = nil;

static BOOL gEnabled = YES;
static NSInteger gMode = 0;
static NSInteger gWidth = 2;
static NSInteger gHeight = 2;
static int gSizesHookLogCount = 0;   // 限制日志量
static int gLayoutHookLogCount = 0;

// ---------- 诊断日志：多路径冗余，用户可用 Filza 查看发我 ----------
static NSArray *CCMLogPaths(void) {
    return @[@"/tmp/ccm_debug.log",
             @"/var/mobile/Documents/ccm_debug.log",
             @"/var/jb/var/mobile/Documents/ccm_debug.log"];
}

static void CCMLog(NSString *fmt, ...) {
    va_list args;
    va_start(args, fmt);
    NSString *msg = [[NSString alloc] initWithFormat:fmt arguments:args];
    va_end(args);
    NSString *line = [NSString stringWithFormat:@"%@ %@\n", [NSDate.date description], msg];
    NSData *data = [line dataUsingEncoding:NSUTF8StringEncoding];
    for (NSString *path in CCMLogPaths()) {
        @try {
            NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:path];
            if (fh) {
                [fh seekToEndOfFile];
                [fh writeData:data];
                [fh closeFile];
            } else {
                [line writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
            }
        } @catch (__unused NSException *e) {}
    }
}

static void CCMResetLog(void) {
    for (NSString *path in CCMLogPaths()) {
        [@"=== CCMediaSizer 诊断日志 ===\n" writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
    }
}

// ---------- 偏好 ----------
static NSInteger CCMReadInteger(CFStringRef key, NSInteger fallback) {
    CFNumberRef number = (CFNumberRef)CFPreferencesCopyAppValue(key, kCCMDomain);
    NSInteger value = fallback;
    if (number != NULL && CFGetTypeID(number) == CFNumberGetTypeID()) {
        if (!CFNumberGetValue(number, kCFNumberNSIntegerType, &value)) value = fallback;
        CFRelease(number);
    }
    return value;
}

static BOOL CCMReadBool(CFStringRef key, BOOL fallback) {
    Boolean valid = false;
    BOOL value = CFPreferencesGetAppBooleanValue(key, kCCMDomain, &valid);
    return valid ? value : fallback;
}

static void CCMLoadPreferences(void) {
    CFPreferencesAppSynchronize(kCCMDomain);
    gEnabled = CCMReadBool(CFSTR("Enabled"), YES);
    NSInteger mode = CCMReadInteger(CFSTR("SizeMode"), 0);
    NSInteger width = CCMReadInteger(CFSTR("CustomWidth"), 2);
    NSInteger height = CCMReadInteger(CFSTR("CustomHeight"), 2);
    if (mode < 0 || mode > 6) mode = 0;
    if (width < 1) width = 1; if (width > 4) width = 4;
    if (height < 1) height = 1; if (height > 6) height = 6;
    gMode = mode; gWidth = width; gHeight = height;
}

static void CCMWriteMode(NSInteger mode) {
    if (mode < 0 || mode > 6) return;
    CFPreferencesSetAppValue(CFSTR("SizeMode"), (__bridge CFPropertyListRef)@(mode), kCCMDomain);
    CFPreferencesAppSynchronize(kCCMDomain);
    CCMLoadPreferences();
}

// mode==0 返回 {0,0} 表示沿用系统默认
static CCUILayoutSize CCMTargetSize(void) {
    NSUInteger w = 0, h = 0;
    switch (gMode) {
        case 1: w = 1; h = 2; break;
        case 2: w = 2; h = 3; break;
        case 3: w = 3; h = 3; break;
        case 4: w = 2; h = 4; break;
        case 5: w = 4; h = 4; break;
        case 6: w = (NSUInteger)gWidth; h = (NSUInteger)gHeight; break;
        default: return (CCUILayoutSize){0, 0};
    }
    return (CCUILayoutSize){w, h};
}

// 音乐/正在播放模块 identifier（iOS 16 = com.apple.mediaremote.controlcenter.audio）
static BOOL CCMIsMusicIdentifier(NSString *ident) {
    if (![ident isKindOfClass:[NSString class]]) return NO;
    NSString *s = ident.lowercaseString;
    if ([s containsString:@"mediaremote.controlcenter.audio"]) return YES;
    if ([s containsString:@"nowplaying"]) return YES;
    if ([s containsString:@"mediacontrols"]) return YES;
    return NO;
}

// 改尺寸后强制控制中心重排（CCSupport 验证过的刷新方式）
static void CCMRefreshLayout(void) {
    Class vcClass = NSClassFromString(@"CCUIModularControlCenterViewController");
    if (!vcClass) vcClass = NSClassFromString(@"CCUIModularControlCenterOverlayViewController");
    if (!vcClass) { CCMLog(@"刷新失败: 找不到 collection controller 类"); return; }
    SEL sharedSEL = NSSelectorFromString(@"_sharedCollectionViewController");
    SEL refreshSEL = NSSelectorFromString(@"_refreshPositionProviders");
    if ([vcClass respondsToSelector:sharedSEL]) {
        id collection = ((id (*)(id, SEL))objc_msgSend)((id)vcClass, sharedSEL);
        if (collection && [collection respondsToSelector:refreshSEL]) {
            ((void (*)(id, SEL))objc_msgSend)(collection, refreshSEL);
            CCMLog(@"已触发 _refreshPositionProviders");
        } else {
            CCMLog(@"刷新失败: collection 不响应 _refreshPositionProviders");
        }
    } else {
        CCMLog(@"刷新失败: 类不响应 _sharedCollectionViewController");
    }
}

static void CCMPreferencesChanged(CFNotificationCenterRef center, void *observer,
                                  CFStringRef name, const void *object,
                                  CFDictionaryRef userInfo) {
    CCMLoadPreferences();
    CCMLog(@"收到偏好变更通知: mode=%ld w=%ld h=%ld enabled=%d", (long)gMode, (long)gWidth, (long)gHeight, gEnabled);
    CCMRefreshLayout();
}

// ================= CCSupport 验证过的真正尺寸 hook =================
%hook CCUIModuleCollectionViewController

- (NSArray *)_sizesForModuleIdentifiers:(NSArray *)moduleIdentifiers
                moduleInstanceByIdentifier:(NSDictionary *)moduleInstanceByIdentifier
                     interfaceOrientation:(long long)interfaceOrientation {
    NSArray *sizes = %orig;

    if (gSizesHookLogCount < 3) {
        CCMLog(@"[尺寸hook] 调用, 模块数=%lu, 模块列表=%@", (unsigned long)moduleIdentifiers.count, moduleIdentifiers);
        gSizesHookLogCount++;
    }

    if (!gEnabled || !sizes) return sizes;

    NSMutableArray *sizesM = nil;
    CCUILayoutSize target = CCMTargetSize();
    if (target.width == 0 || target.height == 0) return sizes;  // 默认尺寸，不改

    for (NSString *ident in moduleIdentifiers) {
        if (!CCMIsMusicIdentifier(ident)) continue;
        NSUInteger idx = [moduleIdentifiers indexOfObject:ident];
        if (idx == NSNotFound || idx >= sizes.count) continue;
        if (!sizesM) sizesM = [sizes mutableCopy];

        CCUILayoutSize s;
        s.width = target.width;
        s.height = target.height;
        NSValue *newSize = [NSValue valueWithBytes:&s objCType:@encode(CCUILayoutSize)];
        [sizesM replaceObjectAtIndex:idx withObject:newSize];

        CCMLog(@"[尺寸hook] 命中音乐模块 '%@' index=%lu -> %lu x %lu", ident, (unsigned long)idx, (unsigned long)target.width, (unsigned long)target.height);
    }
    return sizesM ?: sizes;
}

// 给播放器模块挂长按手势（用于长按弹菜单）
- (CCUILayoutRect)layoutView:(id)layoutView layoutRectForSubview:(UIView *)subview {
    CCUILayoutRect rect = %orig;
    if (![subview isKindOfClass:[UIView class]]) return rect;

    NSString *identifier = nil;
    NSDictionary *containers = nil;
    @try { containers = [(id)self valueForKey:@"moduleContainerByIdentifier"]; } @catch (__unused NSException *e) {}
    if (!containers) @try { containers = [(id)self valueForKey:@"moduleContainerViewByIdentifier"]; } @catch (__unused NSException *e) {}

    if (gLayoutHookLogCount < 2) {
        CCMLog(@"[布局hook] container keys=%@", containers.allKeys);
        gLayoutHookLogCount++;
    }

    for (NSString *key in containers) {
        id value = containers[key];
        UIView *candidate = [value isKindOfClass:[UIView class]] ? value : ([value respondsToSelector:@selector(view)] ? [value view] : nil);
        if (candidate == subview) { identifier = key; break; }
    }
    if (CCMIsMusicIdentifier(identifier)) {
        ((void (*)(id, SEL, UIView *))objc_msgSend)(self, @selector(ccm_attachLongPressToView:), subview);
    }
    return rect;
}

- (void)ccm_attachLongPressToView:(UIView *)view {
    static char kCCMAttachKey;
    if (objc_getAssociatedObject(view, &kCCMAttachKey)) return;
    UILongPressGestureRecognizer *lp = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(ccm_showSizeMenu:)];
    lp.minimumPressDuration = 0.35;
    lp.cancelsTouchesInView = NO;
    lp.delegate = (id)self;
    objc_setAssociatedObject(lp, &kCCMAttachKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(view, &kCCMAttachKey, lp, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [view addGestureRecognizer:lp];
    CCMLog(@"[长按] 已给播放器 view(%@) 挂手势", NSStringFromClass(view.class));
}

// 允许我的长按和系统手势同时识别，避免被系统展开手势抢先
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    return YES;
}

- (void)ccm_showSizeMenu:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state != UIGestureRecognizerStateBegan) return;
    CCMLog(@"[长按] 触发菜单");

    UIViewController *presenter = (UIViewController *)self;
    UIViewController *walk = (UIViewController *)self;
    while (walk) {
        if (walk.view.window) { presenter = walk; break; }
        walk = walk.parentViewController;
    }

    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"播放器模块尺寸"
                                                                  message:@"选择宽 × 高"
                                                           preferredStyle:UIAlertControllerStyleActionSheet];
    NSArray *titles = @[@"默认 2×2", @"1×2 竖条", @"2×3 偏高", @"3×3 大方块", @"2×4 竖长条", @"4×4 超大", @"自定义(设置面板)"];
    for (NSInteger i = 0; i < titles.count; i++) {
        NSInteger mode = i;
        UIAlertAction *action = [UIAlertAction actionWithTitle:titles[i] style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            if (mode == 6) {
                NSURL *url = [NSURL URLWithString:@"prefs:root=CC%20Media%20Sizer"];
                if ([[UIApplication sharedApplication] canOpenURL:url]) {
                    [[UIApplication sharedApplication] openURL:url options:@{} completionHandler:nil];
                }
                return;
            }
            CCMLog(@"[长按] 选择 mode=%ld", (long)mode);
            CCMWriteMode(mode);
            CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), kCCMChangedNotification, NULL, NULL, TRUE);
            CCMRefreshLayout();
        }];
        [alert addAction:action];
    }
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    if (alert.popoverPresentationController) {
        alert.popoverPresentationController.sourceView = gesture.view;
        alert.popoverPresentationController.sourceRect = gesture.view.bounds;
    }
    [presenter presentViewController:alert animated:YES completion:nil];
}

%end

%ctor {
    %init;
    CCMLoadPreferences();
    CCMResetLog();
    CCMLog(@"=== tweak 已加载, 当前 mode=%ld w=%ld h=%ld enabled=%d ===", (long)gMode, (long)gWidth, (long)gHeight, gEnabled);
    CFNotificationCenterAddObserver(
        CFNotificationCenterGetDarwinNotifyCenter(),
        NULL,
        CCMPreferencesChanged,
        kCCMChangedNotification,
        NULL,
        CFNotificationSuspensionBehaviorCoalesce
    );
}

#pragma clang diagnostic pop
