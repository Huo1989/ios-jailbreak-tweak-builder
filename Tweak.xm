#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <CoreFoundation/CoreFoundation.h>

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"

// ControlCenterUIKit 私有布局结构（来自 CCSupport / CCAster 公开实现）
typedef struct { NSUInteger x; NSUInteger y; } CCUILayoutPoint;
typedef struct { NSUInteger width; NSUInteger height; } CCUILayoutSize;
typedef struct { CCUILayoutPoint origin; CCUILayoutSize size; } CCUILayoutRect;

static CFStringRef const kCCMDomain = CFSTR("com.huo1989.ccmediasizer");
static CFStringRef const kCCMChangedNotification = CFSTR("com.huo1989.ccmediasizer/preferencesChanged");
static NSString *const kNowPlayingIdentifier = @"com.apple.mediaremote.controlcenter.nowplaying";

static BOOL gEnabled = YES;
static NSInteger gMode = 0;
static NSInteger gWidth = 2;
static NSInteger gHeight = 2;

// 保存 collection controller 用于选择尺寸后立即刷新布局
static __weak UIViewController *gCollectionVC = nil;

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
    // 关键修复①：先同步磁盘偏好缓存，否则读到的是旧值（设置面板改了不生效）
    CFPreferencesAppSynchronize(kCCMDomain);
    gEnabled = CCMReadBool(CFSTR("Enabled"), YES);
    NSInteger mode = CCMReadInteger(CFSTR("SizeMode"), 0);
    NSInteger width = CCMReadInteger(CFSTR("CustomWidth"), 2);
    NSInteger height = CCMReadInteger(CFSTR("CustomHeight"), 2);
    if (mode < 0 || mode > 6) mode = 0;
    if (width < 1) width = 1;
    if (width > 4) width = 4;
    if (height < 1) height = 1;
    if (height > 6) height = 6;
    gMode = mode;
    gWidth = width;
    gHeight = height;
}

static void CCMWriteMode(NSInteger mode) {
    if (mode < 0 || mode > 6) return;
    CFPreferencesSetAppValue(CFSTR("SizeMode"), (__bridge CFPropertyListRef)@(mode), kCCMDomain);
    CFPreferencesAppSynchronize(kCCMDomain);
    CCMLoadPreferences();
}

// mode==0 返回 {0,0} 表示沿用系统默认尺寸
static CCUILayoutSize CCMTargetSize(void) {
    NSUInteger width = 0, height = 0;
    switch (gMode) {
        case 1: width = 1; height = 2; break;
        case 2: width = 2; height = 3; break;
        case 3: width = 3; height = 3; break;
        case 4: width = 2; height = 4; break;
        case 5: width = 4; height = 4; break;
        case 6: width = (NSUInteger)gWidth; height = (NSUInteger)gHeight; break;
        default: return (CCUILayoutSize){0, 0};
    }
    return (CCUILayoutSize){width, height};
}

static BOOL CCMIsNowPlaying(id identifier) {
    if (![identifier isKindOfClass:[NSString class]]) return NO;
    NSString *str = (NSString *)identifier;
    if ([str isEqualToString:kNowPlayingIdentifier]) return YES;
    return [str.lowercaseString containsString:@"nowplaying"];
}

// 从 context 里取 moduleIdentifier（CCaster 验证过的多 key 兜底写法）
static NSString *CCMIdentifierFromContext(id context) {
    if (!context) return nil;
    for (NSString *key in @[@"moduleIdentifier", @"_moduleIdentifier"]) {
        @try {
            id value = [context valueForKey:key];
            if ([value isKindOfClass:[NSString class]] && [value length]) return value;
        } @catch (__unused NSException *e) {}
    }
    @try {
        if ([context respondsToSelector:@selector(moduleIdentifier)]) {
            id value = ((id (*)(id, SEL))objc_msgSend)(context, @selector(moduleIdentifier));
            if ([value isKindOfClass:[NSString class]]) return value;
        }
    } @catch (__unused NSException *e) {}
    return nil;
}

// 关键修复③：改尺寸后请求系统重新布局，让新 footprint 立即生效
static void CCMRefreshLayout(void) {
    UIViewController *collection = gCollectionVC;
    if (!collection) return;
    SEL refreshSEL = NSSelectorFromString(@"requestLayoutSizeUpdate");
    NSMutableArray *queue = [NSMutableArray arrayWithObject:collection];
    while (queue.count) {
        UIViewController *c = queue.firstObject;
        [queue removeObjectAtIndex:0];
        [queue addObjectsFromArray:c.childViewControllers];
        @try {
            id module = [c valueForKey:@"module"];
            id context = [module valueForKey:@"contentModuleContext"];
            if (context && [context respondsToSelector:refreshSEL]) {
                ((void (*)(id, SEL))objc_msgSend)(context, refreshSEL);
            }
        } @catch (__unused NSException *e) {}
    }
    UIView *view = collection.view;
    if (view) {
        [view setNeedsLayout];
        [UIView animateWithDuration:0.25 animations:^{ [view layoutIfNeeded]; }];
    }
}

static void CCMPreferencesChanged(CFNotificationCenterRef center, void *observer,
                                  CFStringRef name, const void *object,
                                  CFDictionaryRef userInfo) {
    CCMLoadPreferences();
    CCMRefreshLayout();
}

%hook CCUIModuleCollectionViewController

// 尺寸 hook 之一：决定模块 footprint
- (CCUILayoutSize)moduleLayoutSizeForContentModuleContext:(id)context forOrientation:(NSInteger)orientation {
    CCUILayoutSize size = %orig;
    gCollectionVC = (UIViewController *)self;
    if (!gEnabled) return size;
    NSString *identifier = CCMIdentifierFromContext(context);
    if (CCMIsNowPlaying(identifier)) {
        CCUILayoutSize target = CCMTargetSize();
        if (target.width > 0 && target.height > 0) size = target;
    }
    return size;
}

// 尺寸 hook 之二（关键修复②）：真正改写布局 rect，CCaster 靠它生效
- (CCUILayoutRect)layoutView:(id)layoutView layoutRectForSubview:(UIView *)subview {
    CCUILayoutRect rect = %orig;
    gCollectionVC = (UIViewController *)self;
    if (!gEnabled || ![subview isKindOfClass:[UIView class]]) return rect;

    // 通过 container 字典反查 subview 对应的 identifier
    NSString *identifier = nil;
    NSDictionary *containers = nil;
    @try { containers = [(id)self valueForKey:@"moduleContainerByIdentifier"]; } @catch (__unused NSException *e) {}
    if (!containers) @try { containers = [(id)self valueForKey:@"moduleContainerViewByIdentifier"]; } @catch (__unused NSException *e) {}
    for (NSString *key in containers) {
        id value = containers[key];
        UIView *candidate = [value isKindOfClass:[UIView class]] ? value : ([value respondsToSelector:@selector(view)] ? [value view] : nil);
        if (candidate == subview) { identifier = key; break; }
    }

    if (CCMIsNowPlaying(identifier)) {
        CCUILayoutSize target = CCMTargetSize();
        if (target.width > 0 && target.height > 0) rect.size = target;
        // 给播放器模块挂长按手势（只挂一次），用 objc_msgSend 避免前向声明告警
        ((void (*)(id, SEL, UIView *))objc_msgSend)(self, @selector(ccm_attachLongPressToView:), subview);
    }
    return rect;
}

// 给播放器模块 view 挂长按手势
- (void)ccm_attachLongPressToView:(UIView *)view {
    static char kCCMAttachKey;
    if (objc_getAssociatedObject(view, &kCCMAttachKey)) return;
    UILongPressGestureRecognizer *lp = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(ccm_showSizeMenu:)];
    lp.minimumPressDuration = 0.5;
    lp.cancelsTouchesInView = YES;
    objc_setAssociatedObject(view, &kCCMAttachKey, lp, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [view addGestureRecognizer:lp];
}

// 长按弹出尺寸选择菜单
- (void)ccm_showSizeMenu:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state != UIGestureRecognizerStateBegan) return;

    UIViewController *presenter = (UIViewController *)self;
    // 找一个在窗口上的 controller 来 present
    UIViewController *walk = (UIViewController *)self;
    while (walk) {
        if (walk.view.window) { presenter = walk; break; }
        walk = walk.parentViewController;
    }
    if (!presenter.view.window) {
        UIWindow *keyWindow = nil;
        for (UIWindow *w in [UIApplication sharedApplication].windows) {
            if (w.isKeyWindow) { keyWindow = w; break; }
        }
        UIViewController *root = keyWindow.rootViewController;
        if (root) presenter = root;
    }

    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"播放器模块尺寸"
                                                                  message:@"选择控制中心「正在播放」模块的宽 × 高"
                                                           preferredStyle:UIAlertControllerStyleActionSheet];
    NSArray *titles = @[
        @"默认（2×2）",
        @"1×2 竖条",
        @"2×3 偏高",
        @"3×3 大方块",
        @"2×4 竖长条",
        @"4×4 超大",
        @"自定义（用设置面板）"
    ];
    for (NSInteger i = 0; i < titles.count; i++) {
        NSInteger mode = i;
        UIAlertAction *action = [UIAlertAction actionWithTitle:titles[i] style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            if (mode == 6) {
                // 自定义：跳到设置面板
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
