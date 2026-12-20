# ============================================================
# CCMediaSizer - iOS 16 控制中心播放器尺寸自定义
# Rootless (Dopamine / Sileo) 构建配置
# ============================================================

# 目标 SDK 版本与最低系统版本。需要 theos/sdks 里的 iPhoneOS16.5.sdk
TARGET = iphone:clang:16.5:15.0
ARCHS = arm64 arm64e

# rootless 方案：deb 安装到 /var/jb，架构标识 iphoneos-arm64
THEOS_PACKAGE_SCHEME = rootless

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = CCMediaSizer

CCMediaSizer_FILES = Tweak.xm
CCMediaSizer_CFLAGS = -fobjc-arc
CCMediaSizer_FRAMEWORKS = UIKit CoreFoundation
# 控制中心私有框架（已在 iOS 16 rootless 工程 CCAster 中验证可用）
CCMediaSizer_PRIVATE_FRAMEWORKS = ControlCenterServices SpringBoardUIServices

# 只注入 SpringBoard
INSTALL_TARGET_PROCESSES = SpringBoard

include $(THEOS_MAKE_PATH)/tweak.mk

# 偏好设置面板（PreferenceLoader bundle）
SUBPROJECTS += prefs
include $(THEOS_MAKE_PATH)/aggregate.mk
