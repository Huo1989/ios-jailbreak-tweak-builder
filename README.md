# CC Media Sizer

一个用于 **iOS 16（rootless 越狱，如 Dopamine）** 的越狱插件：自定义「控制中心」里正在播放（播放器）模块的宽高尺寸。

支持预设：`默认 2x2`、`1x2`、`2x3`、`3x3`、`2x4`、`4x4`，以及任意自定义宽高。

> ⚠️ **关于编译的产物**：本仓库只提供源码。iOS 越狱插件（`.deb`）**必须在 macOS + Xcode + Theos 环境下编译**，无法在 Linux / 无 iOS SDK 的环境生成。请按下面步骤在你自己的 Mac 上编译安装。

---

## 目录结构

```
.
├── Makefile                  # Theos 主构建配置（rootless）
├── control                   # deb 包元信息（依赖 ellekit / preferenceloader）
├── CCMediaSizer.plist        # 注入过滤：仅 com.apple.springboard
├── Tweak.xm                  # 核心 hook（Logos）
├── prefs/                    # 设置面板（PreferenceLoader bundle）
│   ├── Makefile
│   ├── CCMediaSizerRootListController.{h,m}
│   └── Resources/
│       ├── Root.plist                 # 面板 UI 与尺寸预设
│       └── CCMediaSizerPrefs.plist    # 设置入口
└── README.md
```

---

## 一、编译环境准备（在 macOS 上）

1. **安装 Xcode**（App Store），并 `xcode-select -s /Applications/Xcode.app/Contents/Developer`。
2. **安装 Theos**（官方方式）：

   ```bash
   export THEOS=~/theos
   git clone --recursive https://github.com/theos/theos.git $THEOS
   ```

3. **准备 iOS SDK**（关键）。控制中心私有头文件需要带 PrivateFrameworks 的 SDK，推荐用 Theos 官方 SDK：

   ```bash
   # 下载对应 iOS 版本的 SDK（例如 16.5），解压后放到 $THEOS/sdks/
   # 需包含 iPhoneOS16.5.sdk
   ```

   > Makefile 里写的是 `TARGET = iphone:clang:16.5:15.0`，即使用 `iPhoneOS16.5.sdk`、最低系统 15.0。如果你放的是其他版本 SDK（如 16.0 / 16.6），把 `Makefile` 和 `prefs/Makefile` 里的 `16.5` 改成对应版本即可。

4. **注入库**：Dopamine 默认使用 **ElleKit**，`control` 里已声明依赖 `ellekit`，无需额外改动。

---

## 二、编译

```bash
cd ios-jailbreak-tweak-builder

# 清理 + 打包（rootless）
make clean
make package THEOS_PACKAGE_SCHEME=rootless
```

产物在 `packages/` 目录下，形如：

```
packages/com.huo1989.ccmediasizer_1.0.0_iphoneos-arm64.deb
```

> 若报找不到私有框架头文件，确认 `$THEOS/sdks/iPhoneOS16.5.sdk/System/Library/PrivateFrameworks/` 下存在 `ControlCenterServices.framework` 与 `SpringBoardUIServices.framework`。

---

## 三、安装到手机

前提：iOS 16、已越狱（Dopamine / rootless），且已安装 **Sileo** 与 **PreferenceLoader**。

方式 A —— 用 Sileo：把 `.deb` 传到手机（airdrop / scp / Filza），用 Sileo 打开安装。

方式 B —— 命令行（Mac 上，手机同 Wi-Fi）：

```bash
#  SSH 到手机（rootless 默认用户 root，密码 alpine）
scp packages/com.huo1989.ccmediasizer_*.deb root@<手机IP>:~/ccmediasizer.deb
ssh root@<手机IP> 'dpkg -i ~/ccmediasizer.deb && killall -9 SpringBoard'
```

安装后在 **设置 → CC Media Sizer** 里选择尺寸。

---

## 四、尺寸说明

| 预设 | 宽 x 高（列 x 行） |
|------|------|
| 默认 | 系统原始（2x2） |
| 竖条 | 1 x 2 |
| 偏高 | 2 x 3 |
| 大方块 | 3 x 3 |
| 竖长条 | 2 x 4 |
| 超大 | 4 x 4 |
| 自定义 | 宽 1–4 列，高 1–6 行 |

控制中心网格一般为 **4 列宽**，所以宽度上限 4；高度上限设为 6 行。改完若布局没立即刷新，点设置面板底部的 **Respring**。

---

## 五、实现原理（供二次开发）

- 控制中心每个模块的占位尺寸由 `CCUIModuleCollectionViewController` 的
  `-moduleLayoutSizeForContentModuleContext:forOrientation:` 返回（结构 `CCUILayoutSize { width, height }`）。
- 本插件 hook 该方法，匹配标识符 `com.apple.mediaremote.controlcenter.nowplaying`（正在播放模块），
  按偏好设置返回自定义 `CCUILayoutSize`；同时 hook `-layoutView:layoutRectForSubview:` 兜底同步 `rect.size`。
- 偏好通过 `CFPreferences` 读写，域名 `com.huo1989.ccmediasizer`；设置面板改动后经 Darwin 通知
  `com.huo1989.ccmediasizer/preferencesChanged` 让 tweak 实时重载，无需重注入。
- 参考了开源项目 **CCAster**（rootless iOS 16 控制中心）与 **CCSupport** 的模块尺寸机制。

---

## 六、合规与免责声明

本项目仅用于你在**自己拥有合法越狱权限的设备**上做界面自定义。请遵守所在地区法律法规及相关平台条款。作者不对使用本插件造成的任何后果负责。
