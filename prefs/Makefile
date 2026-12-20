# 偏好设置面板 bundle（PreferenceLoader）
# 只编 arm64，避免 Linux 工具链 arm64e ABI 不兼容导致加载崩溃
ARCHS = arm64
TARGET = iphone:clang:16.5:15.0

include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = CCMediaSizerPrefs

CCMediaSizerPrefs_FILES = CCMediaSizerRootListController.m
CCMediaSizerPrefs_FRAMEWORKS = UIKit
CCMediaSizerPrefs_PRIVATE_FRAMEWORKS = Preferences
CCMediaSizerPrefs_INSTALL_PATH = /Library/PreferenceBundles
CCMediaSizerPrefs_CFLAGS = -fobjc-arc
CCMediaSizerPrefs_RESOURCE_DIRS = Resources

include $(THEOS_MAKE_PATH)/bundle.mk

# 把入口 plist 放到 PreferenceLoader 目录，让「设置」里出现面板
after-CCMediaSizerPrefs-stage::
	$(ECHO_NOTHING)mkdir -p "$(THEOS_STAGING_DIR)/Library/PreferenceLoader/Preferences"$(ECHO_END)
	$(ECHO_NOTHING)cp "Resources/CCMediaSizerPrefs.plist" "$(THEOS_STAGING_DIR)/Library/PreferenceLoader/Preferences/CCMediaSizerPrefs.plist"$(ECHO_END)
