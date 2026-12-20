#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <CoreFoundation/CoreFoundation.h>

// ---------------------------------------------------------------
// ControlCenterUIKit 的私有布局结构（与真机头文件一致）
// ---------------------------------------------------------------
typedef struct {
    NSUInteger width;
    NSUInteger height;
} CCUILayoutSize;

typedef struct {
    NSUInteger x;
    NSUInteger y;
} CCUILayoutPoint;

typedef struct {
    CCUILayoutPoint origin;
    CCUILayoutSize size;
} CCUILayoutRect;

// ---------------------------------------------------------------
// 偏好设置
// ---------------------------------------------------------------
static CFStringRef const kCCMDomain = CFSTR("com.huo1989.ccmediasizer");
static CFStringRef const kCCMChangedNotification = CFSTR("com.huo1989.ccmediasizer/preferencesChanged");

// 控制中心「正在播放」模块标识符（iOS 16）
static NSString *const kNowPlayingIdentifier = @"com.apple.mediaremote.controlcenter.nowplaying";

typedef struct {
    BOOL enabled;      // 是否启用
    NSInteger mode;    // 0=默认(不改动) 1=1x2 2=2x3 3=3x3 4=2x4 5=4x4 6=自定义
    NSInteger width;   // 自定义宽（列数）
    NSInteger height;  // 自定义高（行数）
} CCMPreferences;

static CCMPreferences gPrefs = { YES, 0, 2, 2 };

static NSInteger CCMReadInteger(CFStringRef key, NSInteger fallback) {
    CFNumberRef number = (CFNumberRef)CFPreferencesCopyAppValue(key, kCCMDomain);
    NSInteger value = fallback;
    if (number != NULL && CFGetTypeID(number) == CFNumberGetTypeID()) {
        if (!CFNumberGetValue(number, kCFNumberNSIntegerType, &value)) {
            value = fallback;
        }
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
    BOOL enabled  = CCMReadBool(CFSTR("Enabled"), YES);
    NSInteger mode = CCMReadInteger(CFSTR("SizeMode"), 0);
    NSInteger width = CCMReadInteger(CFSTR("CustomWidth"), 2);
    NSInteger height = CCMReadInteger(CFSTR("CustomHeight"), 2);

    // 边界保护：控制中心网格为 4 列，行数限制在 1~6
    if (mode < 0 || mode > 6) mode = 0;
    if (width < 1) width = 1;
    if (width > 4) width = 4;
    if (height < 1) height = 1;
    if (height > 6) height = 6;

    gPrefs.enabled = enabled;
    gPrefs.mode = mode;
    gPrefs.width = width;
    gPrefs.height = height;
}

// 设置面板改动偏好后实时刷新（PreferenceLoader 的 PostNotification 会发这个通知）
static void CCMPreferencesChanged(CFNotificationCenterRef center, void *observer,
                                  CFStringRef name, const void *object,
                                  CFDictionaryRef userInfo) {
    CCMLoadPreferences();
}

// 把当前选择换算成 CCUILayoutSize；mode==0 时返回 {0,0}，表示「不覆盖，用系统默认」
static CCUILayoutSize CCMTargetSize(void) {
    NSUInteger width = 0, height = 0;
    switch (gPrefs.mode) {
        case 1: width = 1; height = 2; break;  // 1x2
        case 2: width = 2; height = 3; break;  // 2x3
        case 3: width = 3; height = 3; break;  // 3x3
        case 4: width = 2; height = 4; break;  // 2x4
        case 5: width = 4; height = 4; break;  // 4x4
        case 6: width = (NSUInteger)gPrefs.width; height = (NSUInteger)gPrefs.height; break; // 自定义
        default: return (CCUILayoutSize){0, 0}; // 默认，不改动
    }
    return (CCUILayoutSize){width, height};
}

static BOOL CCMIsNowPlayingIdentifier(NSString *identifier) {
    if (![identifier isKindOfClass:[NSString class]]) return NO;
    if ([identifier isEqualToString:kNowPlayingIdentifier]) return YES;
    // 部分系统版本标识符略有差异，做宽松匹配兜底
    return [identifier.lowercaseString containsString:@"nowplaying"];
}

// ---------------------------------------------------------------
// Hook：控制中心模块尺寸
// ---------------------------------------------------------------
%hook CCUIModuleCollectionViewController

// 这是决定每个模块 footprint（宽高，以网格单元格计）的核心方法
- (CCUILayoutSize)moduleLayoutSizeForContentModuleContext:(id)context forOrientation:(NSInteger)orientation {
    CCUILayoutSize size = %orig;

    if (!gPrefs.enabled) return size;

    NSString *identifier = nil;
    if ([context respondsToSelector:@selector(moduleIdentifier)]) {
        identifier = ((id (*)(id, SEL))objc_msgSend)(context, @selector(moduleIdentifier));
    }

    if (CCMIsNowPlayingIdentifier(identifier)) {
        CCUILayoutSize target = CCMTargetSize();
        if (target.width > 0 && target.height > 0) {
            size = target;
        }
    }
    return size;
}

// 兜底：模块在_collectionView里的实际布局矩形，同步改掉 size，避免只改一半
- (CCUILayoutRect)layoutView:(id)layoutView layoutRectForSubview:(UIView *)subview {
    CCUILayoutRect rect = %orig;

    if (!gPrefs.enabled) return rect;

    NSString *identifier = nil;
    NSDictionary *containers = nil;
    @try {
        containers = [(id)self valueForKey:@"moduleContainerViewByIdentifier"];
    } @catch (__unused NSException *exception) {
        containers = nil;
    }
    if ([containers isKindOfClass:[NSDictionary class]]) {
        for (NSString *key in containers) {
            id value = containers[key];
            UIView *candidate = [value isKindOfClass:[UIView class]]
                ? value
                : ([value respondsToSelector:@selector(view)] ? [value view] : nil);
            if (candidate == subview) { identifier = key; break; }
        }
    }

    if (CCMIsNowPlayingIdentifier(identifier)) {
        CCUILayoutSize target = CCMTargetSize();
        if (target.width > 0 && target.height > 0) {
            rect.size = target;
        }
    }
    return rect;
}

%end

// ---------------------------------------------------------------
// 注入时初始化 + 监听偏好变化
// ---------------------------------------------------------------
%ctor {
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
