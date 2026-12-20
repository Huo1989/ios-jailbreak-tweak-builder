#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <CoreFoundation/CoreFoundation.h>
#import <stdio.h>

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"

typedef struct { NSUInteger width; NSUInteger height; } CCUILayoutSize;
typedef struct { NSUInteger x; NSUInteger y; } CCUILayoutPoint;
typedef struct { CCUILayoutPoint origin; CCUILayoutSize size; } CCUILayoutRect;

static CFStringRef const kCCMDomain = CFSTR("com.huo1989.ccmediasizer");
static CFStringRef const kCCMChangedNotification = CFSTR("com.huo1989.ccmediasizer/preferencesChanged");

static BOOL gEnabled = YES;
static NSInteger gMode = 0;
static NSInteger gWidth = 2;
static NSInteger gHeight = 2;

// ============ 诊断计数 ============
static int gHookCallCount = 0;
static int gLongPressAttachCount = 0;
static NSString *gLastIdentifiers = @"(hook 从未被调用)";
static UIWindow *gDiagWindow = nil;

// ---------- 纯 C 日志：不依赖 Foundation，最可靠 ----------
static void CCMCLog(const char *tag, const char *fmt, ...) {
    char buf[2048];
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(buf, sizeof(buf), fmt, ap);
    va_end(ap);
    const char *paths[] = {
        "/var/jb/ccm_inject_proof.txt",
        "/tmp/ccm_debug.log",
        "/var/mobile/Documents/ccm_debug.log",
        NULL
    };
    for (int i = 0; paths[i] != NULL; i++) {
        FILE *f = fopen(paths[i], "a");
        if (f) {
            fprintf(f, "[%s] %s\n", tag, buf);
            fclose(f);
        }
    }
}

// ---------- 强制诊断弹窗：独立 UIWindow，不依赖 SpringBoard 内部 ----------
static void CCMShowDiagPopup(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        @try {
            NSString *msg = [NSString stringWithFormat:
                @"tweak 已注入并运行\n\n"
                "尺寸hook调用次数: %d\n"
                "长按挂载次数: %d\n\n"
                "控制中心模块列表:\n%@\n\n"
                "当前设置: mode=%ld enabled=%d",
                gHookCallCount, gLongPressAttachCount, gLastIdentifiers,
                (long)gMode, gEnabled];

            gDiagWindow = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
            gDiagWindow.windowLevel = UIWindowLevelAlert + 100;
            UIViewController *root = [[UIViewController alloc] init];
            root.view.backgroundColor = [UIColor clearColor];
            gDiagWindow.rootViewController = root;
            [gDiagWindow makeKeyAndVisible];

            UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"CCMediaSizer 诊断"
                                                                          message:msg
                                                                   preferredStyle:UIAlertControllerStyleAlert];
            [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
                gDiagWindow.hidden = YES;
                gDiagWindow = nil;
            }]];
            [root presentViewController:alert animated:YES completion:nil];
            CCMCLog("POPUP", "诊断弹窗已显示");
        } @catch (NSException *e) {
            CCMCLog("POPUP", "弹窗失败: %s", e.reason.UTF8String ?: "unknown");
        }
    });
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

static BOOL CCMIsMusicIdentifier(NSString *ident) {
    if (![ident isKindOfClass:[NSString class]]) return NO;
    NSString *s = ident.lowercaseString;
    if ([s containsString:@"mediaremote.controlcenter.audio"]) return YES;
    if ([s containsString:@"nowplaying"]) return YES;
    if ([s containsString:@"mediacontrols"]) return YES;
    if ([s containsString:@"music"]) return YES;
    return NO;
}

static void CCMRefreshLayout(void) {
    Class vcClass = NSClassFromString(@"CCUIModularControlCenterViewController");
    if (!vcClass) vcClass = NSClassFromString(@"CCUIModularControlCenterOverlayViewController");
    if (!vcClass) { CCMCLog("REFRESH", "找不到 collection controller 类"); return; }
    SEL sharedSEL = NSSelectorFromString(@"_sharedCollectionViewController");
    SEL refreshSEL = NSSelectorFromString(@"_refreshPositionProviders");
    if ([vcClass respondsToSelector:sharedSEL]) {
        id collection = ((id (*)(id, SEL))objc_msgSend)((id)vcClass, sharedSEL);
        if (collection && [collection respondsToSelector:refreshSEL]) {
            ((void (*)(id, SEL))objc_msgSend)(collection, refreshSEL);
            CCMCLog("REFRESH", "已触发 _refreshPositionProviders");
        } else {
            CCMCLog("REFRESH", "collection 不响应 _refreshPositionProviders");
        }
    } else {
        CCMCLog("REFRESH", "类不响应 _sharedCollectionViewController");
    }
}

static void CCMPreferencesChanged(CFNotificationCenterRef center, void *observer,
                                  CFStringRef name, const void *object,
                                  CFDictionaryRef userInfo) {
    CCMLoadPreferences();
    CCMCLog("PREFS", "偏好变更 mode=%ld w=%ld h=%ld enabled=%d", (long)gMode, (long)gWidth, (long)gHeight, gEnabled);
    CCMRefreshLayout();
}

// ================= CCSupport 验证过的尺寸 hook =================
%hook CCUIModuleCollectionViewController

- (NSArray *)_sizesForModuleIdentifiers:(NSArray *)moduleIdentifiers
                moduleInstanceByIdentifier:(NSDictionary *)moduleInstanceByIdentifier
                     interfaceOrientation:(long long)interfaceOrientation {
    NSArray *sizes = %orig;

    gHookCallCount++;
    gLastIdentifiers = [moduleIdentifiers description];
    if (gHookCallCount <= 3) {
        CCMCLog("SIZEHOOK", "第%d次调用, 模块数=%lu", gHookCallCount, (unsigned long)moduleIdentifiers.count);
        CCMCLog("SIZEHOOK", "模块列表=%s", [moduleIdentifiers.description UTF8String]);
    }

    if (!gEnabled || !sizes) return sizes;
    NSMutableArray *sizesM = nil;
    CCUILayoutSize target = CCMTargetSize();
    if (target.width == 0 || target.height == 0) return sizes;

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
        CCMCLog("SIZEHOOK", "命中音乐模块 idx=%lu -> %lux%lu", (unsigned long)idx, (unsigned long)target.width, (unsigned long)target.height);
    }
    return sizesM ?: sizes;
}

- (CCUILayoutRect)layoutView:(id)layoutView layoutRectForSubview:(UIView *)subview {
    CCUILayoutRect rect = %orig;
    if (![subview isKindOfClass:[UIView class]]) return rect;

    NSString *identifier = nil;
    NSDictionary *containers = nil;
    @try { containers = [(id)self valueForKey:@"moduleContainerByIdentifier"]; } @catch (__unused NSException *e) {}
    if (!containers) @try { containers = [(id)self valueForKey:@"moduleContainerViewByIdentifier"]; } @catch (__unused NSException *e) {}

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
    objc_setAssociatedObject(view, &kCCMAttachKey, lp, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [view addGestureRecognizer:lp];
    gLongPressAttachCount++;
    CCMCLog("LONGPRESS", "已挂手势 view=%s", NSStringFromClass(view.class).UTF8String);
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    return YES;
}

- (void)ccm_showSizeMenu:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state != UIGestureRecognizerStateBegan) return;
    CCMCLog("LONGPRESS", "触发菜单");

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

    // 清空并写注入证明（纯 C，最可靠）
    FILE *proof = fopen("/var/jb/ccm_inject_proof.txt", "w");
    if (proof) {
        fprintf(proof, "=== CCMediaSizer 注入证明 ===\n");
        fprintf(proof, "CTOR 已执行, tweak 已注入 SpringBoard\n");
        fclose(proof);
    }
    CCMCLog("CTOR", "tweak 已加载 mode=%ld enabled=%d", (long)gMode, gEnabled);

    CFNotificationCenterAddObserver(
        CFNotificationCenterGetDarwinNotifyCenter(),
        NULL,
        CCMPreferencesChanged,
        kCCMChangedNotification,
        NULL,
        CFNotificationSuspensionBehaviorCoalesce
    );

    // 延迟弹诊断窗（等 SpringBoard UI 就绪）
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        CCMShowDiagPopup();
    });
}

#pragma clang diagnostic pop
