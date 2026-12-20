#import "CCMediaSizerRootListController.h"
#import <Preferences/PSSpecifier.h>
#import <spawn.h>
#import <unistd.h>

extern char **environ;

static CFStringRef const kCCMDomain = CFSTR("com.huo1989.ccmediasizer");
static CFStringRef const kCCMChangedNotification = CFSTR("com.huo1989.ccmediasizer/preferencesChanged");

@implementation CCMediaSizerRootListController

- (NSArray *)specifiers {
    if (!_specifiers) {
        _specifiers = [self loadSpecifiersFromPlistName:@"Root" target:self];
    }
    return _specifiers;
}

// 写入偏好后同步刷新偏好域，并通知 SpringBoard 里的 tweak 实时重载
- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier {
    [super setPreferenceValue:value specifier:specifier];
    CFPreferencesAppSynchronize(kCCMDomain);
    CFNotificationCenterPostNotification(
        CFNotificationCenterGetDarwinNotifyCenter(),
        kCCMChangedNotification,
        NULL, NULL, YES
    );
}

// Respring（posix_spawn，rootless 下同样可用）
- (void)respring {
    pid_t pid;
    const char *argv[] = { "killall", "-9", "SpringBoard", NULL };
    posix_spawnp(&pid, "killall", NULL, NULL, (char *const *)argv, environ);
}

// 打开项目源码
- (void)openGitHub {
    [[UIApplication sharedApplication]
        openURL:[NSURL URLWithString:@"https://github.com/Huo1989/ios-jailbreak-tweak-builder"]
        options:@{}
        completionHandler:nil];
}

@end
