#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <CoreFoundation/CoreFoundation.h>

// ControlCenterUIKit 的布局结构
typedef struct {
    NSUInteger width;
    NSUInteger height;
} CCUILayoutSize;

static CFStringRef const kCCMDomain = CFSTR("com.huo1989.ccmediasizer");
static CFStringRef const kCCMChangedNotification = CFSTR("com.huo1989.ccmediasizer/preferencesChanged");
static NSString *const kNowPlayingIdentifier = @"com.apple.mediaremote.controlcenter.nowplaying";

static BOOL gEnabled = YES;
static NSInteger gMode = 0;
static NSInteger gWidth = 2;
static NSInteger gHeight = 2;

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
    CFBooleanRef boolean = (CFBooleanRef)CFPreferencesCopyAppValue(key, kCCMDomain);
    BOOL value = fallback;
    if (boolean != NULL && CFGetTypeID(boolean) == CFBooleanGetTypeID()) {
        value = CFBooleanGetValue(boolean);
        CFRelease(boolean);
    }
    return value;
}

static void CCMLoadPreferences(void) {
    BOOL enabled = CCMReadBool(CFSTR("Enabled"), YES);
    NSInteger mode = CCMReadInteger(CFSTR("SizeMode"), 0);
    NSInteger width = CCMReadInteger(CFSTR("CustomWidth"), 2);
    NSInteger height = CCMReadInteger(CFSTR("CustomHeight"), 2);
    if (mode < 0 || mode > 6) mode = 0;
    if (width < 1) width = 1;
    if (width > 4) width = 4;
    if (height < 1) height = 1;
    if (height > 6) height = 6;
    gEnabled = enabled;
    gMode = mode;
    gWidth = width;
    gHeight = height;
}

static void CCMPreferencesChanged(CFNotificationCenterRef center, void *observer,
                                  CFStringRef name, const void *object,
                                  CFDictionaryRef userInfo) {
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

// 只 hook 决定模块 footprint 的核心方法；移除 layoutView: 兜底 hook 以降低崩溃风险
%hook CCUIModuleCollectionViewController

- (CCUILayoutSize)moduleLayoutSizeForContentModuleContext:(id)context forOrientation:(NSInteger)orientation {
    CCUILayoutSize size = %orig;
    if (!gEnabled) return size;

    id identifier = nil;
    @try {
        if (context && [context respondsToSelector:@selector(moduleIdentifier)]) {
            identifier = ((id (*)(id, SEL))objc_msgSend)(context, @selector(moduleIdentifier));
        }
    } @catch (__unused NSException *exception) {
        return size;
    }

    if (CCMIsNowPlaying(identifier)) {
        CCUILayoutSize target = CCMTargetSize();
        if (target.width > 0 && target.height > 0) size = target;
    }
    return size;
}

%end

%ctor {
    // 关键：定义了 %ctor 就必须显式 %init，否则上面的 %hook 不会生效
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
