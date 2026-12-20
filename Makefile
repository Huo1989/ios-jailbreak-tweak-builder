# ============================================================
# CCMediaSizer - iOS 16 控制中心播放器尺寸自定义
# Rootless (Dopamine / Sileo) 构建配置
# ============================================================

# 目标 SDK 版本与最低系统版本。需要 theos/sdks 里的 iPhoneOS16.5.sdk
TARGET = iphone:clang:16.5:15.0
# 只编 arm64：Linux 交叉工具链的 arm64e slice 用了过时 ABI，
# 在 A12+ 设备的 arm64e SpringBoard 里加载会直接崩溃（安全模式）。
# arm64-only 的 dylib 在 arm64e 设备上由 dyld 兼容加载，是 rootless tweak 的稳妥做法。
ARCHS = arm64

# rootless 方案：deb 安装到 /var/jb，架构标识 iphoneos-arm64
THEOS_PACKAGE_SCHEME = rootless

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = CCMediaSizer

CCMediaSizer_FILES = Tweak.xm
CCMediaSizer_CFLAGS = -fobjc-arc
CCMediaSizer_FRAMEWORKS = UIKit CoreFoundation
# 不链接私有框架：hook 用运行时按类名查找（objc_getClass），无需链接期依赖。
# 多余的私有框架链接会增加 dylib 加载失败进而触发安全模式的风险。

# 只注入 SpringBoard
INSTALL_TARGET_PROCESSES = SpringBoard

include $(THEOS_MAKE_PATH)/tweak.mk

# 偏好设置面板为纯 plist（PreferenceLoader simple approach），不编译 bundle，
# 从根本上避免 arm64e 架构不匹配导致「设置」App 加载面板失败。
after-stage::
	$(ECHO_NOTHING)mkdir -p "$(THEOS_STAGING_DIR)/Library/PreferenceLoader/Preferences"$(ECHO_END)
	$(ECHO_NOTHING)cp "prefs/Resources/CCMediaSizerPrefs.plist" "$(THEOS_STAGING_DIR)/Library/PreferenceLoader/Preferences/CCMediaSizerPrefs.plist"$(ECHO_END)
