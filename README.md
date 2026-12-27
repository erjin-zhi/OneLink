<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Resources/OneLink-Dark.png">
    <img src="Resources/OneLink.png" width="96" alt="唤邻的夜枭图标">
  </picture>
</p>

<h1 align="center">唤邻 · OneLink</h1>
<p align="center"><strong>鼠标在屏幕边缘停一下，点亮旁边的 Mac。</strong></p>
<p align="center">
  <a href="https://github.com/erjin-zhi/OneLink/releases/latest">下载最新版</a> ·
  <a href="https://github.com/erjin-zhi/homebrew-tap#readme">Homebrew</a> ·
  <a href="#第一次配对">第一次配对</a> ·
  <a href="#常见问题">常见问题</a>
</p>

<p align="center">
  <img src="docs/screenshots/edge.gif" width="620" alt="应用内演示，指针停在笔记本右边缘 0.2 秒，右侧 Mac 的屏幕亮起">
</p>

MacBook 在左，Mac mini 在右。右边的屏幕熄灭后，把鼠标移到 MacBook 的右边缘，停留 **0.2 秒**。看到青蓝色光弧展开，唤邻就开始检查另一台 Mac。确认屏幕亮起后，菜单栏的夜枭会短暂睁开双眼。

- **贴合桌面布局**　跟随「通用控制」的屏幕排列，也能手选左、右、上、下。拖动文件、经过热角、跨越本机显示器接缝时不会触发。
- **只在需要时亮屏**　对方已有显示器亮着时会跳过唤醒。你也可以从菜单栏单独检查屏幕状态，或一键「立即唤醒」。
- **两台 Mac 直接连接**　用六位数字配对，在局域网内加密通信。无需云端账号、录屏权限或辅助功能权限，唤醒权限可按设备单独关闭。

## 安装

两台 Mac 都需要安装唤邻。当前安装包适用于 **Apple 芯片 Mac，macOS 13 或更高版本**。从早期测试版升级时，请在两端都换用公开版并重新配对。

**Homebrew**

```sh
brew tap erjin-zhi/tap
brew trust --cask erjin-zhi/tap/onelink  # Homebrew 7 及以上，首次使用时执行
brew install --cask erjin-zhi/tap/onelink
```

**手动安装**　从 [GitHub Releases](https://github.com/erjin-zhi/OneLink/releases/latest) 下载 `.zip`，解压后将「唤邻.app」移入「应用程序」。本版采用本地签名，未经 Apple 公证。首次打开时可能出现系统提示，请先确认下载来源。发布页提供同名 `.sha256` 校验文件。

## 第一次配对

1. 两台 Mac 都登录桌面，连接同一局域网，打开唤邻的设置窗口。系统询问本地网络权限时选择「允许」。
2. 在其中一台 Mac 点「添加 Mac」，选择另一台。在两边核对设备名和**全部六位数字**，一致后分别点「数字一致，确认配对」。如请求来源不明或数字不同，请取消。
3. 看到「已加密直连」后，点设备名下方的方向按钮选边。若使用 [通用控制](https://support.apple.com/zh-cn/102459)，先让指针跨过去一次，再选「跟随通用控制」。
4. 等对方显示器休眠，把指针停在选定的外沿，避开四个角。也可以先点「立即唤醒」验证连接。

<p align="center">
  <img src="docs/screenshots/pairing.png" width="360" alt="唤邻的六位数字配对窗口">
</p>

> 唤邻负责点亮屏幕。若对方已锁屏，仍需在那台 Mac 上解锁。键盘和鼠标跨屏由 macOS 的「通用控制」完成。

## 调成你习惯的样子

<p align="center">
  <img src="docs/screenshots/settings.png" width="46%" alt="浅色设置窗口，展示已配对设备、触发方向和停留时间">
  <img src="docs/screenshots/dark.png" width="46%" alt="深色设置窗口，展示边缘光效、菜单栏和登录启动选项">
</p>
<p align="center"><sub>动图来自内置操作演示。窗口截图使用示例设备、状态和配对码。</sub></p>

| 想做的事 | 在哪里设置 |
| --- | --- |
| 减少误触 | 把「停留时间」调长，可自定义 0.05 到 5 秒。触发后需移开再靠近，同一设备有 12 秒自动唤醒间隔。 |
| 先看看效果 | 点击「边缘光效」旁的「预览」或右下角的「？」。两者都不会唤醒另一台 Mac。 |
| 只让 MacBook 唤醒 Mac mini | 在 MacBook 上点 Mac mini 旁的「…」，取消勾选「允许对方唤醒本机」。Mac mini 上保持勾选。 |
| 暂时停用 | 关闭「边缘唤醒」只暂停本机的碰边操作。手动唤醒与接收请求仍然可用。 |
| 常驻后台 | 开启「登录时自动启动」。关闭窗口后仍会运行，隐藏菜单栏图标后可从访达或聚焦搜索重新打开设置。 |
| 更新唤邻 | 菜单栏点「检查更新…」，或在设置中打开「软件更新」。默认自动检查，可选择「自动下载并在退出时安装」。 |

## 常见问题

**找不到附近的 Mac？**　确认两边都在运行相同版本，且设置窗口已打开。检查本地网络权限和防火墙，访客 Wi-Fi 的设备隔离可能会阻止 Bonjour 发现。

**能点亮关机或深度睡眠的 Mac 吗？**　需要对方已登录、唤邻还在运行、网络可达。它适用于显示器休眠的场景，不发送网络唤醒魔术包。重启后还没登录、切换到其他用户或设备离线时，请先恢复桌面会话。当前仅支持 Mac。

**如何判断方向是否正确？**　点「？」看当前方向的图解。自动模式只读系统的通用控制布局，遇到无法识别的布局或同一边有多个冲突目标时，请手动指定方向。上下排列的自动识别尚未经过双机实测。

**升级后无法读取设备密钥？**　先确认登录钥匙串已解锁，然后点「添加 Mac → 重试读取设备密钥」。如果新版签名变化导致旧密钥持续不可用，可在同一菜单选择「创建新的直连身份…」。确认后请在对方取消旧配对，再重新核对配对码。旧密钥和本机原记录会保留。

<details>
<summary>连接、隐私与更新</summary>

设备通过 Bonjour 发现彼此，使用 TLS 1.3 双向认证。配对码来自当次连接，双方确认后记录对方的公钥，重连时再次核对。设备私钥保存在本机登录钥匙串中，设备名称、对方公钥、显示器标识、唤醒权限和方向保存在本地偏好设置中。

唤邻交换显示器亮灭状态，不采集屏幕内容，不读取或输入登录密码，也不改变系统锁屏策略。配对默认允许双向唤醒，关掉唤醒权限后仍可查询屏幕状态。如需停止连接，请在设备菜单取消配对。对方离线时，也请在另一端移除旧记录。

检查更新时，Sparkle 会访问 GitHub Releases，校验更新源、应用标识和安装包签名。你可以关闭自动检查，保留手动更新。通过 Homebrew 安装的用户也可以运行 `brew upgrade --cask --greedy-auto-updates erjin-zhi/tap/onelink`。

</details>

<details>
<summary>从源码构建</summary>

使用 Xcode 和 Swift 6.4。首次构建时 SwiftPM 会下载 [Swift Certificates](https://github.com/apple/swift-certificates)、[Sparkle](https://sparkle-project.org/) 及其依赖。

```sh
swift test
./scripts/build.sh
open build/唤邻.app
```

构建产物为 `build/唤邻.app` 和 `build/OneLink.zip`。脚本会重新解压 ZIP 并校验代码签名。运行 `build/唤邻.app/Contents/MacOS/OneLink --status` 可查看本机屏幕和设备方向，不会连接或唤醒对方。

维护者发版时同步递增 `Resources/Info.plist` 的版本和构建号，准备 `docs/releases/v版本号.md`，再运行 `./scripts/package-update.sh`。需要钥匙串内与应用公钥匹配的 Sparkle 签名密钥。将生成的 ZIP、SHA-256 文件和 `appcast.xml` 一同上传到对应的 GitHub Release。

</details>
