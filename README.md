<p align="center"><img src="Assets/Bilibili-NEXT-iOS.svg" width="88" height="88" alt="Bilibili NEXT 应用图标"></p>

<h1 align="center">Bilibili NEXT</h1>

<p align="center"><img src="docs/assets/ios-release-badges.svg" width="358" alt="iOS 26+ | 0.2.0 (build 20) | Duo 六态 | MIT"></p>

Bilibili NEXT 是用 SwiftUI 和 AVPlayer 编写的第三方哔哩哔哩客户端。KangQiovo 维护的 iOS 分支提供紧凑的信息流、可选区复制的评论，以及随 Duo 开合、旋转而调整的播放器。[下载 0.2.0（build 20）](https://github.com/KangQiovo/bilibili-next/releases/tag/v0.2.0) | [二改项目](https://github.com/KangQiovo/bilibili-next) | [上游项目](https://github.com/wzk112/Bilibili-NEXT)

## Duo 六种形态全适配

合上 Duo 时在外屏继续浏览或播放，打开后按内屏的可用宽度排列内容。半折时播放器读取系统给出的可用区域，把进度条和按钮放在折痕之外。只有竖向全屏并进入系统座椅态时，才会显示下半屏的大控制台。

下图来自 iOS 27.1 的 Duo 模拟器。合上时展示追番目录，横向和竖向展开两图可对照同一推荐流的列数。书本状和座椅状播放的是同一条视频，便于比较折痕两侧的控件。点图可查看大图。

| 合上 | 打开（竖排） |
| :--- | :--- |
| [<img src="docs/screenshots/duo/outer-portrait.png" width="230" alt="合上 Duo，应用显示在竖向外屏">](docs/screenshots/duo/outer-portrait.png) | [<img src="docs/screenshots/duo/inner-portrait.png" width="230" alt="完全打开 Duo，应用使用竖向内屏">](docs/screenshots/duo/inner-portrait.png) |
| 合上后，追番目录把主推封面、分区筛选和海报行排入较窄的外屏。外屏还支持[横持浏览](docs/screenshots/duo/outer-landscape.png)。 | 这张图的推荐流为四列，状态信息与标题共用一行，底部保留导航。 |

| 打开（横排） | 书本状 |
| :--- | :--- |
| [<img src="docs/screenshots/duo/inner-landscape.png" width="380" alt="完全打开 Duo，应用使用横向内屏">](docs/screenshots/duo/inner-landscape.png) | [<img src="docs/screenshots/duo/book.png" width="380" alt="Duo 书本状内屏">](docs/screenshots/duo/book.png) |
| 这里横向展开为五列，右侧留给导航。播放中打开详情或评论，也能同时观看和阅读。 | 同样横持，半折后的进度条和工具键收拢到折痕一侧。全屏时轻点另一侧可切换操作位置。 |

| 帐篷状 | 座椅状 |
| :--- | :--- |
| [<img src="docs/screenshots/duo/tent.png" width="300" alt="Duo 帐篷状外屏">](docs/screenshots/duo/tent.png) | [<img src="docs/screenshots/duo/seat.png" width="230" alt="Duo 座椅状，上半屏播放、下半屏操作">](docs/screenshots/duo/seat.png) |
| 模拟器横置，铰链开至约 66°，外屏为主显示。支起设备时，视频按外屏可用宽度排布。 | 上半屏保留视频，下半屏提供播放、前后跳转、进度、亮度和音量控制。 |

### 顶部横栏与侧边竖栏

在 Duo 上打开 **我的 → 设置 → 外观**。「Duo 播放页栏位」和「Duo 其他页面栏位」各自保存选择。两处均可选**顶部横栏**或**侧边竖栏**。例如，可以在首页用侧栏保留信息流高度，在播放页用顶栏把右侧宽度留给视频。侧栏按系统可用空间排列。折叠外屏上，轻点视频可收起或恢复顶部控件，视频保持顶边对齐。竖屏首页使用顶栏时，空间允许就把状态信息并入标题行。

| 顶部横栏 | 侧边竖栏 |
| :--- | :--- |
| [<img src="docs/screenshots/duo/bar-top.png" width="300" alt="播放页选择顶部横栏">](docs/screenshots/duo/bar-top.png) | [<img src="docs/screenshots/duo/bar-side.png" width="300" alt="播放页选择侧边竖栏">](docs/screenshots/duo/bar-side.png) |

## 版本与兼容性

| 项目 | 本版情况 |
| --- | --- |
| 上游 iOS 基线 | 合入 iOS **0.1.9（build 14）**。它首次随上游 `v1.1.10` 分发，核对过的 `v1.1.11`、`v1.1.12` 所附 iOS IPA 与它的 SHA-256 相同。 |
| 二改更新对照 | **0.1.7（build 17）→ 0.2.0（build 20）**。这里的 build 17 指本分支此前的移动端构建。 |
| 设备与系统 | arm64，最低 iOS 26.0。Duo 的系统折痕区域布局需要 iOS 27.1 或更高版本。 |
| 构建环境 | Mac、Xcode 27.1 或更高版本、iOS 27.1 或更高版本 SDK、Python 3。 |

上游仓库同时维护 macOS 客户端，桌面与移动端独立编号。查找上游 IPA 时可对照发布页附件和包内版本。这个分支保留共享代码、Mac 工程资料和历史日志，本页的功能与安装说明针对移动端。[已核对的上游 v1.1.12](https://github.com/wzk112/Bilibili-NEXT/releases/tag/v1.1.12) | [本版说明](RELEASE_NOTES.md) | [完整更新日志](CHANGELOG.md)

## 从 0.1.7 升级后

此前的二改已经提供密度可调的信息流、评论选区复制、BV / AV 切换和 Duo 座椅倒影。本版合入上游的推荐反馈、关键词屏蔽、动态视频筛选、观看记录搜索和设置迁移，也带入手动画质记忆与恢复播放进度的修复。二改部分重新安排了座椅控制台和弹幕入口，调整了倒影切换、折叠外屏顶栏、半折时的左右控件，以及信息流下拉刷新和状态保留。[0.2.0 详细清单](CHANGELOG.md)

## 从首页开始

- **推荐、热门与分区**　首页标题、搜索、刷新和一级 Tab 放在同一块毛玻璃背景里。选择「分区」后才展开第二排入口，默认先看直播。隐藏直播后会打开可见栏目。切换 Duo 的显示屏或方向时，首页保留当前选项和已加载的卡片。
- **信息流与目录**　推荐页在紧凑的小卡之间穿插大卡，捏合可调节密度。动态页支持只看视频。追番、影视采用大幅主推封面和横向海报行，普通视频分区保留信息流布局。
- **刷新与筛选**　在信息流顶部下拉，或点刷新按钮。手势可以在「我的 → 设置 → 首页与导航 → 信息流下拉刷新」中单独关闭。推荐卡片的长按菜单提供「不感兴趣」和减少该 UP 主推荐，屏蔽关键词可在设置中管理。
- **观看记录与迁移**　观看记录可按标题、UP 主或 BV 号搜索，也能筛选未看完的视频、移除单条本机记录。换设备时可在「我的 → 设置 → 迁移」中导出或导入偏好 JSON。这份文件只迁移设置。账号登录和下载文件需分别处理。

## 播放、评论与分享

| 想做什么 | 在哪里操作 |
| --- | --- |
| 保持当前方向全屏观看 | 点视频的全屏按钮。竖持时以竖屏进入，转动设备后随系统调整。打开全屏评论后可直接关闭评论面板，继续观看同一视频。 |
| 调画质、弹幕或倍速 | 在 Duo 播放页点三条滑杆图标打开「播放选项」。点「清晰度」「弹幕」或「倍速」可在子菜单中查看带勾的当前设置，点「播放详情」可查看视频流与播放诊断。外屏与展开内屏使用同一菜单。手动选择的画质会保存为偏好。自动画中画与相关推荐可分别设置。 |
| 识别稿件和 UP 主 | BV 号与发布时间同排。轻点编号切换 BV / AV，长按后在菜单中复制 BV 号。作者区域展示头像、UID 和关注状态，长按 UID 可复制。 |
| 查同标签的视频 | 点简介里的视频标签，应用会用标签原文打开站内搜索。从搜索页返回可继续查看原视频。 |
| 复制一段评论 | 长按评论正文，选「复制评论」或「选择复制」。正文含链接时可选「复制链接」。含多个地址时可分别选择。浏览长评论列表时可点「回到评论顶部」。 |
| 把视频发给站内好友 | 点视频分享按钮，选「发给私信」，登录后选择会话。菜单也提供系统分享和复制链接。 |
| 查看评论、动态或私信图片 | 点图片放大，可双指缩放。在 Duo 上，关闭和分享会跟随来源页面的布局。竖栏用勾号表示「完成」，横栏直接显示「完成」。关闭后回到原处。 |
| 查看系统播放信息 | 播放器将当前稿件封面交给系统「正在播放」。锁屏与支持灵动岛的设备按系统样式展示，切换稿件时同步更新。 |

动态、转发中的 IP 表情会按接口提供的资源显示，支持静态和多帧表情。遇到缺失或未知资源时保留原文。

视频保持原始比例，视频窗口外的评论和详情跟随外观设置。横屏详情页把进度条和工具栏放在视频一侧的底部，把空间留给画面。界面中的发送弹幕与打开评论使用不同图标。

在普通播放页写弹幕时，视频保持原有大小。如果键盘弹出后仍能看清输入框，页面停在原来的阅读位置。输入框被挡住时，详情区只滚动到刚好能输入的位置。收起键盘会回到原处，输入期间自己滚动过则保留新位置。

## 半折时的播放操作

- **横向半折**　折痕左右形成两个可用区域。全屏时轻点某一侧，可以把进度条和操作键移到该侧。打开详情或评论时，视频和控制区保留在同一侧，评论使用页面的浅色或深色背景。
- **座椅态**　竖向全屏播放时，只有系统报告上、下两个可用区域才显示大控制台。上方播放视频，下方中央把后退十秒、播放或暂停、前进十秒均匀排在同一块面板上。左右竖条分别调节系统亮度和音量，支持点按和拖动。长按时只有中间的轨道变宽，图标、百分比和按钮外框保持原位。松手后轨道回到原宽。
- **写弹幕与锁定**　座椅控制台左上角齿轮打开播放器设置。点写弹幕按钮后，输入框贴着折痕上沿展开。点纸飞机发送，点键盘向下按钮收起输入法并保留草稿。双气泡打开评论。锁定后轻点画面可唤出解锁按钮。
- **倒影**　座椅控制面板收起或锁定时，下半屏显示带轻微雾面效果的视频倒影。暂停时保留当前帧，面板展开时收起倒影。默认开启，可在 Duo 播放器设置中关闭。此项与 Duo 栏位选项只在支持的机型显示。

Duo 的布局、分区保留和部分输入交互已使用 iOS 27.1 模拟器及本地测试稿件回归。座椅态写弹幕时，输入框、收起和发送按钮在折痕上方。编辑时，视频先向上移，为整张输入卡片留出空间。空间较小时视频按原比例缩小，收起输入框后恢复原位置和大小。键盘位置由系统决定。物理 Duo 上的铰链切换、不同输入法的实际表现、硬件音量与长时间播放功耗仍待设备验证。

## 安装到自己的设备

在发布页的 **Assets** 下载 `Bilibili-NEXT-0.2.0-build20.ipa` 和 `SHA256SUMS.txt`，按安装指南核对校验值。这个 arm64 设备包使用无证书的 ad-hoc 签封。安装前需要用自己的签名身份及匹配的描述文件重签。使用开发签名时，按设备提示启用开发者模式或信任开发者。[下载本版 IPA](https://github.com/KangQiovo/bilibili-next/releases/tag/v0.2.0) | [校验与安装](IOS_INSTALL.md)

**如果使用 Xcode**，打开下方工程，选择 `BilibiliNEXT` target，在 **Signing & Capabilities → Team** 选择自己的团队，按需设置可注册的 Bundle ID，然后选中已连接的设备运行。覆盖旧版时应沿用原签名团队及 Bundle ID。修改 Bundle ID 会创建独立的数据容器。首次打开后，在应用内扫码登录即可使用自己的关注、私信等账号功能。[安装、更新与常见签名问题](IOS_INSTALL.md)

## 从源码构建

请取得**完整仓库**。移动端 target 直接编译 `Sources/BiliGlass` 中的共享代码，并依赖 `Vendor/BiliKitCore`。以下命令均在仓库根目录执行。用 `xcodebuild -version` 与 `xcrun --sdk iphoneos --show-sdk-version` 可核对当前选用的工具链。[iOS Xcode 工程](Apps/iOS/BilibiliNEXT.xcodeproj) | [移动端源码](Apps/iOS/Sources) | [共享源码](Sources/BiliGlass)

**编译模拟器版本**

```sh
zsh Scripts/build-ios.sh
```

该脚本默认构建通用 iOS 模拟器 Debug 应用。若要交互调试，在 Xcode 中打开工程，选择 `BilibiliNEXT` scheme 和具体模拟器，按 ⌘R 运行。

**生成可供重签的设备 Release IPA**

```sh
OUTPUT_DIR="$PWD/.build/ipa" zsh Scripts/package-ios.sh
python3 Scripts/validate-ipa.py --portable .build/ipa/Bilibili-NEXT-0.2.0-iOS-self-sign.ipa
shasum -a 256 .build/ipa/Bilibili-NEXT-0.2.0-iOS-self-sign.ipa
```

打包脚本使用 `generic/platform=iOS` 归档，封装 `Payload/BilibiliNEXT.app`，并验证设备平台、arm64 可执行文件、资源签封及 ZIP 完整性。脚本默认生成的文件名包含 `iOS-self-sign`。包内版本以 `CFBundleShortVersionString` 和 `CFBundleVersion` 为准。如果要导出已签名 IPA，可在 Xcode 选择设备目标，执行 **Product → Archive**，再由 Organizer 按自己团队可用的方式导出。[打包脚本](Scripts/package-ios.sh) | [IPA 校验脚本](Scripts/validate-ipa.py)

## 声明与许可

本分支基于 wzk112 与 Bilibili NEXT 贡献者的开源工作，由 KangQiovo 维护 iOS 二次开发。本项目是独立的第三方客户端，与哔哩哔哩官方无隶属关系。媒体内容和商标归各自权利人所有。应用内「我的 → 设置 → 关于」提供原项目和二改项目入口、更新日志、开源许可及二改声明。[原项目](https://github.com/wzk112/Bilibili-NEXT) | [二改项目](https://github.com/KangQiovo/bilibili-next)

项目源码采用 MIT 许可，保留 `Copyright (c) 2026 Bilibili NEXT contributors`。仓库包含 shiinayane 的 BiliKit-Mac 组件，保留其原始许可。组件版本、改动与其他参考来源列于第三方清单。[项目许可证](LICENSE) | [BiliKit 许可证](Vendor/BiliKitCore/LICENSE) | [第三方组件与致谢](THIRD_PARTY.md)
