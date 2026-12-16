> **v2 变更（真机反馈修复）**：
> - v1 同时劫持 `getKey1:now:` 与 BazyAdx 回调，导致两个问题：① `getKey1` 直接放行让 App 跳过整段“看广告→解锁”流程，播放器拿不到代理 key，卡在 `加载中 0 KB/s`；② 控制器 `rewardedAdDidReward:` 内部会立刻再 `fetchRewardedAd` 预加载下一条，v1 的 `fetch` Hook 又立刻回调 `rewardedAdDidLoad:` → `show` → reward，形成死循环，去广告页点“观看”闪退。
> - v2：**关闭 `getKey1` 劫持**，只保留 BazyAdx 事件模拟；并给同一 delegate 加 2 秒奖励冷却，屏蔽奖励后控制器自己触发的预加载 `didLoad`，打断循环。`rewardedAdDidReward` 与 `rewardedAdDidClose` 分开 0.15s 回调，保持真实 SDK 的事件顺序。

# iBoxNoAd —— iBox 2.5.1 激励视频「看完广告才可播放」绕过 dylib

面向 `com.super.tvbox`（iBox 2.5.1，arm64，iOS 15.1 越狱/巨魔环境）。

> 本工程包含两层绕过，均已编译进同一个 `iBoxNoAd.dylib`：
> 1. **播放校验直通**（基于静态反汇编）：`0x100c09290` 的播放校验先调用类方法 `+getKey1:now:`，返回值 > 0 就直接放行；否则才去检查 MMKV 里广告观看的起止时间（需 > 4999ms）。本库在确认样本 UUID `C21202F0-648D-3227-827F-1CACB208CB6B` 与 100 字节原始方法体一致后，把该查询方法替换为固定返回 1。
> 2. **广告事件模拟**（基于 ObjC 运行时）：hook `BazyAdxRewardedAd` 的加载/展示，直接回调控制器 `rewardedAdDidReward:`，让“我的 → 去广告（看 3 次全免）”、每日每板块一次等原有解锁/上报逻辑照常执行。
>
> 注：`getKey1:now:` 的样本校验在 `src/PlaybackNoAds.m` 的旧实验工程里验证过 UUID 与 100 字节一致。

## 一、逆向结论（来自对 IPA 的实际分析）

- `Info.plist`：`CFBundleIdentifier = com.super.tvbox`，版本 `2.5.1`，最低 iOS 12.0，可执行文件 `Player`。
- 主二进制 `Payload/Player.app/Player`：69,537,248 字节，Mach-O arm64，`LC_ENCRYPTION_INFO cryptid = 0`（已砸壳，可直接分析）。
- App 自己实现了浅层封装，广告核心走 **BazyAdx**（其下再套 WindMillSDK → 穿山甲/优量汇/快手/百度等聚合），没有直接用各广告 SDK 的 reward 入口。
- 关键类 / 选择器（ObjC 运行时类列表里实测）：

  | 类 | 角色 |
  |---|---|
  | `BazyAdxRewardedAd` | 激励视频入口。`fetchRewardedAd`、`showFromRootViewController:options:`、`isAdReady`、`delegate` |
  | `BazyAdxRewardedAdDelegate` | 协议：required `rewardedAdDidReward:`；optional `rewardedAdDidLoad:`、`rewardedAdDidFailToLoad:error:`、`rewardedAdDidClose` 等 |
  | `BazyAdxInterstitialAd` | 插屏广告。`fetchInterstitialAd`、`showFromRootViewController:`、`isAdReady` |
  | `BazyAdxPreloader` | 预加载器。`fetchPreloadedRewardAd` |
  | `_TtC6Player23AdRemovalViewController` | 「我的 → 去广告」页（看 3 次广告全免） |
  | `_TtC6Player19VideoViewController` / `_TtC6Player20PlayerViewController` | 影片详情/播放页，播放前的激励广告校验在这里 |
  | `_TtC6Player20ReadAdsViewCotroller` / `_TtC6Player21MusicAdsViewCotroller` / `_TtC6Player20BookAdsViewCotroller` | 阅读/音乐/听书板块的广告页 |
  | `_TtC6Player26DownloadItemViewController` / `_TtC6Player25ComicDetailViewController` / `_TtC6Player24ReadDetailViewController` / `_TtC6Player23PanFolderViewController` | 下载、漫画、阅读、网盘页 |

  以上控制器都实现 `rewardedAdDidLoad:` / `rewardedAdDidReward:` / `rewardedAdDidClose` / `rewardedAdDidFailToLoad:error:`，并声明遵循 `BazyAdxRewardedAdDelegate`。也就是说：

  > 广告看完后，BazyAdx 通知控制器的 `rewardedAdDidReward:`，控制器自己执行解锁（记观看次数、写本地/上报接口、放行播放）。

- App 里还有一处反注入检测字符串（`early C constructor already flagged`、`DYLD_INSERT_LIBRARIES=`、`LC_LOAD_DYLIB count mismatch actual=`、`runtime blacklist hit:`）。目前看是统计/风控打点，不是启动硬阻断；如果注入后异常，请先看 `Documents/ibox_noad.log` 与系统 Console 的 `[iBoxNoAd]` 输出。

## 二、dylib 干了什么

`iBoxNoAd.m` 里 `__attribute__((constructor))` 启动后对运行时类做方法替换（无需 Logos/Theos）：

1. `BazyAdxRewardedAd`
   - `-fetchRewardedAd` → 不请求广告，0.15s 后直接给 `delegate` 发 `rewardedAdDidLoad:`；
   - `-showFromRootViewController:options:` → 不展示，0.20s 后直接给 `delegate` 发 `rewardedAdDidReward:` + `rewardedAdDidClose`（控制器随后走原有解锁逻辑，等价于看完广告）；
   - `-isAdReady` → 恒 `YES`。
2. `BazyAdxInterstitialAd`
   - `-fetchInterstitialAd` → 不加载；`-isAdReady` → `NO`；`-showFromRootViewController:` → 不展示，直接回调 `interstitialAdDidClose`。
3. `BazyAdxPreloader -fetchPreloadedRewardAd` → 不预加载。

> 只模拟「看完广告」这一件事，不直接改服务器返回、不伪造会员。App 原有的“看 3 次全免 / 每板块每日 1 次 / 上报接口”等逻辑都会照常执行，所以对服务器侧校验同样有效。

## 三、编译（二选一）

本机 DSH（手机内）没有 clang，不能在设备上直接产出二进制；工程里给了两条构建路径。

### A. Mac + Xcode（推荐）

```bash
cd iBoxNoAd
chmod +x build.sh
./build.sh
# 产物: ./iBoxNoAd.dylib  （arm64，已 ad-hoc 签名）
```

需要 macOS 上的 Xcode 或 Command Line Tools（`xcrun --sdk iphoneos`）。

### B. GitHub Actions（不用 Mac）

把 `iBoxNoAd/` 目录里的文件作为仓库根目录上传 GitHub（`.github/workflows/build.yml` 要位于仓库根目录），push 或手动点 `workflow_dispatch`，在 Actions 的 Artifacts 里下载 `iBoxNoAd-dylib`（内含 `iBoxNoAd.dylib`）。

### C. Theos（可选）

```bash
make            # 需要 TARGET iphone:clang 与 iOS SDK
# 产物在 .theos/obj/... 下
```

## 四、注入（TrollStore / 巨魔）

1. 用 TrollStore（或你的越狱安装方式）安装 IPA `iBox_2.5.1_7_证书巨魔(推荐).ipa`，先确认 App 能正常启动。
2. 把编译出的 `iBoxNoAd.dylib` 传到手机（「文件」App 任意位置）。
3. 打开 **TrollFools**（巨魔注入工具）→ 选择 **iBox** → 「注入」→ 选中 `iBoxNoAd.dylib` → 点注入；完成后从多任务里划掉 iBox 再打开。
4. 越狱环境若使用 tweak 注入器：把 `iBoxNoAd.dylib` 放到 `/usr/lib/TweakInject/`，`iBoxNoAd.plist` 放到 `/usr/lib/TweakInject/`（Bundle 过滤 `com.super.tvbox`），`ldid -S` 两个文件后 respring。

## 五、验证

1. Filza 打开：
   `/var/mobile/Containers/Data/Application/<iBox 容器 UUID>/Documents/ibox_noad.log`
   看到：
   ```
   [iBoxNoAd] loaded into com.super.tvbox (2.5.1) iOS
   [iBoxNoAd] hooked -[BazyAdxRewardedAd fetchRewardedAd]
   [iBoxNoAd] hooked -[BazyAdxRewardedAd showFromRootViewController:options:]
   [iBoxNoAd] hooked -[BazyAdxRewardedAd isAdReady]
   [iBoxNoAd] hooked -[BazyAdxInterstitialAd fetchInterstitialAd]
   ...
   ```
2. 进 App 点一个要广告才能看的视频/板块：日志应立刻出现
   `fetchRewardedAd intercepted` → `-> rewardedAdDidLoad: delegate=_TtC6Player19VideoViewController`
   → `showFromRootViewController:options: intercepted` → `-> fake rewardedAdDidReward:/rewardedAdDidClose to _TtC6Player19VideoViewController`
   → 播放直接放行。
3. 「我的 → 去广告」页点 3 次观看按钮即可 3 次瞬间完成，全免生效（每次都会走原来的次数累加逻辑）。

如果 log 里出现 `BazyAdxRewardedAd not found yet` 或 `missing -[BazyAdxRewardedAd ...]`：说明版本/包不一致，用 `ibox_probe.js` 抓一下实际类名和 delegate。

## 六、不想先编译？Frida 直接验证 / 使用

```bash
frida -U -f com.super.tvbox -l ibox_bypass.js --no-pause
```

`ibox_bypass.js` 用 `Interceptor.replace` 做了与 dylib 完全相同的替换，越狱机上用 frida 就能立刻看效果（适合先验证流程；要长期使用再注入 dylib）。

侦察脚本：

```bash
frida -U -f com.super.tvbox -l ibox_probe.js --no-pause
```

会打印 `fetchRewardedAd` / `showFromRootViewController:options:` 的 delegate 类名、控制器收到 `rewardedAdDidReward:` 的真实时机，以及 `NSUserDefaults` 里含 ad/vip/reward/unlock/free 的键，方便定位其他广告路径或状态键。

## 七、文件清单

```
iBoxNoAd/
├── iBoxNoAd.m                         # dylib 源码（纯 ObjC，无 Theos 依赖）
├── build.sh                           # macOS/Xcode 一键编译
├── Makefile                           # 可选 Theos
├── iBoxNoAd.plist                     # 可选 tweak 过滤器（Bundle: com.super.tvbox）
├── ibox_bypass.js                     # 可选 Frida 免编译绕过脚本（等价逻辑）
├── ibox_probe.js                      # 可选 Frida 侦察脚本
├── README.md
└── .github/workflows/build.yml        # GitHub Actions 自动编译并上传 artifact
```
