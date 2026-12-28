<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Resources/OneLink-Dark.png">
    <img src="Resources/OneLink.png" width="96" alt="唤邻的夜枭图标">
  </picture>
</p>

<h1 align="center">唤邻 · OneLink</h1>
<p align="center"><strong>碰边唤醒旁边的 Mac，用 Touch ID 解锁，用完一键锁定。</strong></p>
<p align="center">
  <a href="https://github.com/erjin-zhi/OneLink/releases/latest">下载最新版</a> ·
  <a href="https://erjin-zhi.github.io/apps/#onelink">应用主页</a> ·
  <a href="https://github.com/erjin-zhi/homebrew-tap#readme">Homebrew</a> ·
  <a href="#第一次配对">第一次配对</a> ·
  <a href="#立即锁定">立即锁定</a> ·
  <a href="#指纹解锁">指纹解锁</a> ·
  <a href="#常见问题">常见问题</a>
</p>

<p align="center">
  <img src="docs/screenshots/edge.gif" width="620" alt="应用内演示，指针停在笔记本右边缘 0.2 秒，右侧 Mac 的屏幕亮起">
</p>

MacBook 在左，Mac mini 在右。右边的屏幕熄灭后，把鼠标移到 MacBook 的右边缘，停留 **0.2 秒**。看到青蓝色光弧展开，唤邻就开始检查另一台 Mac。确认屏幕亮起后，菜单栏的夜枭会短暂睁开双眼。

- **贴合桌面布局**　跟随「通用控制」的屏幕排列，也能手选左、右、上、下。拖动文件、经过热角、跨越本机显示器接缝时不会触发。
- **随时手动唤醒**　左击或右击菜单栏的猫头鹰，点「立即唤醒」。对方屏幕已亮时，唤邻会跳过亮屏操作。需要解锁时，可在本机按指纹。
- **一键锁定**　在另一台 Mac 上单独允许锁定后，点本机猫头鹰 →「立即锁定」。已配对的 Mac 无需重新配对。
- **两台 Mac 直接连接**　用六位数字配对，在局域网内加密通信，无需 SSH 或云端账号。只点亮屏幕无需密码、辅助功能或录屏权限。锁定和指纹解锁由对方分别授权。

## 安装

两台 Mac 都需要运行相同的最新版唤邻，使用 **Apple 芯片和 macOS 13 或更高版本**。想用指纹解锁另一台 Mac，发起端还需设置好 Touch ID。

> **安装前请留意**　1.1.0 使用个人 Apple Development 证书签名，未经 Apple 公证。macOS 可能阻止打开，包括通过 Homebrew 安装的版本。请核对下载来源和发布页的 SHA-256 校验文件。

**Homebrew**

```sh
brew tap erjin-zhi/tap
brew trust --cask erjin-zhi/tap/onelink  # Homebrew 7 及以上，首次使用时执行
brew install --cask erjin-zhi/tap/onelink
```

**手动安装**　从 [GitHub Releases](https://github.com/erjin-zhi/OneLink/releases/latest) 下载 `.zip`，解压后将「唤邻.app」移入「应用程序」。

## 第一次配对

1. 两台 Mac 都登录桌面，连接同一局域网，打开唤邻的主界面。系统询问本地网络权限时选择「允许」。
2. 在其中一台 Mac 点「添加 Mac」，选择另一台。在两边核对设备名和**全部六位数字**，一致后分别点「数字一致，确认配对」。如请求来源不明或数字不同，请取消。
3. 看到「已加密直连」后，点设备名下方的方向按钮选边。若使用 [通用控制](https://support.apple.com/zh-cn/102459)，先让指针跨过去一次，再选「跟随通用控制」。
4. 等对方显示器休眠，把指针停在选定的外沿，避开四个角。也可以先点「立即唤醒」验证连接。

<p align="center">
  <img src="docs/screenshots/pairing.png" width="38%" alt="核对六位配对码，可选的允许对方锁定本机默认关闭">
  <img src="docs/screenshots/main.png" width="54%" alt="主界面显示已连接的 Mac mini、立即唤醒和申请授权">
</p>

配对后默认只允许检查屏幕状态和亮屏。键盘和鼠标跨屏由 macOS「通用控制」完成。手动唤醒和指纹解锁都可以独立使用。

## 立即锁定

例如，从 MacBook 锁定 Mac mini。**从 1.0.0 升级无需重新配对**。请先将两台 Mac 都更新至 1.1.0 或更高版本。

1. 在 **Mac mini** 点猫头鹰 →「进入主界面」，找到 MacBook 那一行，点「…」→ 勾选「允许对方锁定本机」。也可以在菜单栏展开 MacBook 的设备子菜单，或在新配对时勾选。默认关闭。
2. 如有提示，在 **Mac mini** 的「系统设置 → 隐私与安全性 → 辅助功能」中允许唤邻。锁定时，唤邻会选择访达苹果菜单中的「锁屏」，无需保存登录密码或设置 Touch ID。
3. 在 **MacBook** 点猫头鹰 →「立即锁定」。有多台设备时按设备名选择。看到「已锁定」表示 Mac mini 已确认进入锁屏。若显示「未确认锁定」，请查看对方屏幕，唤邻不会自动重试。

<p align="center">
  <img src="docs/screenshots/lock-menu.png" width="189" alt="在 Mac mini 的设备菜单勾选允许对方锁定本机">
  &nbsp;&nbsp;&nbsp;
  <img src="docs/screenshots/menu.png" width="229" alt="在 MacBook 菜单栏点立即锁定，分隔线下方是主界面和设置入口">
</p>
<p align="center"><sub>左侧是 Mac mini 上的设备菜单，右侧是 MacBook 上的猫头鹰菜单。</sub></p>

<p align="center">
  <img src="docs/screenshots/lock-allowed.png" width="48%" alt="Mac mini 已允许指定的 MacBook Pro 锁定本机">
  <img src="docs/screenshots/locked.png" width="48%" alt="MacBook 显示已收到 Mac mini 的锁屏确认">
</p>

权限按设备和方向分别保存。要撤销，在 Mac mini 取消勾选即可。开启或关闭锁定权限都不改变唤醒和指纹解锁授权。反向锁定需在 MacBook 单独开启。鼠标碰边不会触发锁定。

## 指纹解锁

例如，在 MacBook 上验证指纹，解锁旁边的 Mac mini。初次授权时，两台 Mac 都要在桌面，并显示「已加密直连」。

1. **在 MacBook 上申请。** 在 Mac mini 的设备行点「申请授权」→「发送申请」。两分钟内可以撤回。
2. **在 Mac mini 上审核。** 点「审核申请」，核对申请设备。遇到不认识的设备或意外请求，请点「拒绝申请」。
3. **仍在 Mac mini 上开启辅助功能。** 唤邻需要这项系统权限才能操作锁屏密码框。它也能控制其他界面，请只授予可信的应用。点「打开系统设置…」，在「隐私与安全性 → 辅助功能」中开启「唤邻」。若列表里没有，点「＋」从「应用程序」添加。回到唤邻后会自动检测。
4. **在 Mac mini 上保存并允许。** 输入 Mac mini 当前账户的登录密码，点「保存并允许」。开启辅助功能本身不会批准设备。密码只保存在 Mac mini 本地的登录钥匙串中。MacBook 不需要这个密码，也无需为此开启辅助功能。

<p align="center">
  <img src="docs/screenshots/send.png" width="35%" alt="MacBook 上的申请步骤">
  <img src="docs/screenshots/review.png" width="52%" alt="Mac mini 上的审核、辅助功能和密码保存引导">
</p>

以后在 MacBook 上点「立即唤醒」。如果 Mac mini 处于普通锁屏，核对设备名后按 Touch ID。看到「已自动解锁」表示对方已回到桌面。选择「仅亮屏」可跳过这次解锁。**碰边默认只亮屏**，需要时在该设备的「…」菜单开启「碰边唤醒后请求指纹」。

> 只向可信设备授权。目标 Mac 会定向填写系统锁屏密码框，重新核对焦点后用系统回车键提交一次。两步之间焦点仍可能变化，解锁时请勿切换窗口或操作目标 Mac。未能解锁不会自动重试。重启后的首次登录和 FileVault 解锁均不支持。

在 Mac mini 的设备菜单中，可点「更新本机解锁密码…」替换密码，或点「管理或撤销授权…」撤销该设备的授权并删除对应密码。撤销后仍可普通亮屏。反向解锁需要另行授权。

## 调成你习惯的样子

<p align="center">
  <img src="docs/screenshots/settings.png" width="46%" alt="浅色设置窗口，展示图标、边缘唤醒与停留时间">
  <img src="docs/screenshots/dark.png" width="46%" alt="深色设置窗口，展示边缘光效、菜单栏和登录启动选项">
</p>
<p align="center"><sub>动图来自内置操作演示。窗口截图使用示例设备、状态和配对码。</sub></p>

| 想做的事 | 在哪里设置 |
| --- | --- |
| 管理设备 | 点菜单栏猫头鹰 →「进入主界面」。偏好选项另有「设置…」入口，可在猫头鹰和经典双屏图标之间切换。 |
| 减少误触 | 把「停留时间」调长，可自定义 0.05 到 5 秒。触发后需移开再靠近，同一设备有 12 秒自动唤醒间隔。 |
| 先看看效果 | 点击「边缘光效」旁的「预览」或右下角的「？」。两者都不会唤醒另一台 Mac。 |
| 只让 MacBook 唤醒 Mac mini | 在 MacBook 上点 Mac mini 旁的「…」，取消勾选「允许对方唤醒本机」。Mac mini 上保持勾选。 |
| 暂时停用 | 关闭「边缘唤醒」只暂停本机的碰边操作。手动唤醒与接收请求仍然可用。 |
| 常驻后台 | 开启「登录时自动启动」。关闭窗口后仍会运行，隐藏菜单栏图标后可从访达或聚焦搜索重新打开唤邻，点「设置」即可恢复。 |
| 更新唤邻 | 菜单栏点「检查更新…」，或在设置中打开「软件更新」。默认自动检查，可选择「自动下载并在退出时安装」。 |
| 找到代码仓库 | 菜单栏点「应用主页与源码…」，在[唤邻详情](https://erjin-zhi.github.io/apps/#onelink)点「源代码」。主界面和设置底部的「更多应用」可以打开[应用列表](https://erjin-zhi.github.io/apps/)。 |

## 常见问题

**找不到附近的 Mac？**　确认两边都在运行相同版本，且主界面已打开。检查本地网络权限和防火墙，访客 Wi-Fi 的设备隔离可能会阻止 Bonjour 发现。

**点了「立即锁定」却没有锁屏？**　先在要被锁定的 Mac 上找到发起方的设备名，检查「允许对方锁定本机」和唤邻的辅助功能权限。确认已登录当前桌面，访达的苹果菜单中可用「锁屏」。如果系统菜单项无法识别，唤邻会停止操作。

**能点亮关机或深度睡眠的 Mac 吗？**　需要对方已登录、唤邻还在运行、网络可达。它适用于显示器休眠的场景，不发送网络唤醒魔术包。重启后还没登录、切换到其他用户或设备离线时，请先恢复桌面会话。当前仅支持 Mac。

**如何判断方向是否正确？**　点「？」看当前方向的图解。自动模式只读系统的通用控制布局，遇到无法识别的布局或同一边有多个冲突目标时，请手动指定方向。上下排列的自动识别尚未经过双机实测。

**升级后无法读取设备密钥？**　先确认登录钥匙串已解锁，然后点「添加 Mac → 重试读取设备密钥」。如果新版签名变化导致旧密钥持续不可用，可在同一菜单选择「创建新的直连身份…」。确认后请在对方取消旧配对，再重新核对配对码。旧密钥和本机原记录会保留。

<details>
<summary>连接、隐私与更新</summary>

设备通过 Bonjour 发现彼此，使用 TLS 1.3 双向认证。配对码来自当次连接，双方确认后记录对方的公钥，重连时再次核对。设备私钥保存在本机登录钥匙串中，设备名称、对方公钥、显示器标识、唤醒权限、锁定权限和方向保存在本地偏好设置中。

唤邻交换显示器状态，不采集屏幕内容。指纹由 macOS 在本机验证。授权后，每次解锁都要使用安全隔区的密钥签署一次性请求，绑定两台设备、当前加密连接和锁屏会话。目标 Mac 验证通过后，才为本次解锁读取该机保存的密码。登录密码、指纹数据均不通过网络传输。

配对默认允许双向唤醒。关闭「允许对方唤醒本机」时，如有解锁授权会先确认是否一并撤销。关掉唤醒权限后仍可查询屏幕状态。如需停止连接，请在设备菜单取消配对。对方离线时，也请在另一端移除记录。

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

普通源码构建默认使用临时签名，签名变化可能需要重新配对或重新授权。维护者可在本地仓库执行 `git config --local onelink.personalSigning true` 固定使用发布证书。正式打包会强制核验指定的个人证书和团队，找不到匹配证书就停止。

发版时同步递增 `Resources/Info.plist` 的版本和构建号，准备 `docs/releases/v版本号.md`，再运行 `./scripts/package-update.sh`。另需钥匙串内与应用公钥匹配的 Sparkle 签名密钥。将生成的 ZIP、SHA-256 文件和 `appcast.xml` 一同上传到对应的 GitHub Release，核对线上文件后再更新 Homebrew。

</details>
